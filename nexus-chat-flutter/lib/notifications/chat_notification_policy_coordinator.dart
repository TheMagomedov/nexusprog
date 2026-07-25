import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../services/websocket_service.dart';
import 'chat_notification_policy.dart';
import 'chat_notification_policy_service.dart';
import 'chat_notification_policy_store.dart';

sealed class ChatMuteFlowState {
  const ChatMuteFlowState();
}

class ChatMuteIdle extends ChatMuteFlowState {
  const ChatMuteIdle();
}

class ChatMuteRevealingActions extends ChatMuteFlowState {
  const ChatMuteRevealingActions(this.chatId, this.progress);
  final String chatId;
  final double progress;
}

class ChatMutePresentingMenu extends ChatMuteFlowState {
  const ChatMutePresentingMenu(this.chatId);
  final String chatId;
}

class ChatMuteSelectingDuration extends ChatMuteFlowState {
  const ChatMuteSelectingDuration(this.chatId);
  final String chatId;
}

class ChatMuteApplying extends ChatMuteFlowState {
  const ChatMuteApplying(this.chatId);
  final String chatId;
}

class ChatMuteApplied extends ChatMuteFlowState {
  const ChatMuteApplied(this.chatId, this.policy);
  final String chatId;
  final ChatNotificationPolicy policy;
}

class ChatMuteUndoAvailable extends ChatMuteFlowState {
  const ChatMuteUndoAvailable(this.chatId, this.previous);
  final String chatId;
  final ChatNotificationPolicy previous;
}

class ChatMuteFailed extends ChatMuteFlowState {
  const ChatMuteFailed(this.chatId, this.error);
  final String chatId;
  final NotificationPolicyError error;
}

@immutable
class ChatNotificationPolicyEvent {
  const ChatNotificationPolicyEvent({
    required this.policy,
    this.previous,
    this.remote = false,
    this.expired = false,
  });

  final ChatNotificationPolicy policy;
  final ChatNotificationPolicy? previous;
  final bool remote;
  final bool expired;
}

class ChatNotificationPolicyCoordinator {
  ChatNotificationPolicyCoordinator({
    required this.service,
    required this.store,
    DateTime Function()? now,
    Duration undoWindow = const Duration(seconds: 4),
  }) : _now = now ?? DateTime.now,
       _undoWindow = undoWindow;

  static final ChatNotificationPolicyCoordinator instance =
      ChatNotificationPolicyCoordinator(
        service: DioChatNotificationPolicyService(),
        store: ChatNotificationPolicyStore(),
      );

  final ChatNotificationPolicyService service;
  final ChatNotificationPolicyStore store;
  final DateTime Function() _now;
  final Duration _undoWindow;
  final ValueNotifier<ChatMuteFlowState> state =
      ValueNotifier<ChatMuteFlowState>(const ChatMuteIdle());
  final StreamController<ChatNotificationPolicyEvent> _events =
      StreamController<ChatNotificationPolicyEvent>.broadcast();
  final Map<String, Future<ChatNotificationPolicy>> _inFlight =
      <String, Future<ChatNotificationPolicy>>{};
  final Map<String, _UndoRecord> _undo = <String, _UndoRecord>{};

  StreamSubscription<WsEvent>? _wsSubscription;
  String _accountId = '';
  bool _disposed = false;
  Duration _serverClockOffset = Duration.zero;

  Stream<ChatNotificationPolicyEvent> get events => _events.stream;
  String get accountId => _accountId;
  DateTime get serverNow => _now().toUtc().add(_serverClockOffset);

  Future<void> configureAccount(
    String accountId, {
    Stream<WsEvent>? webSocketEvents,
  }) async {
    if (_accountId == accountId && _wsSubscription != null) return;
    await _wsSubscription?.cancel();
    for (final record in _undo.values) {
      record.timer.cancel();
    }
    _undo.clear();
    _accountId = accountId;
    _serverClockOffset = Duration.zero;
    if (accountId.isEmpty) return;
    await store.hydrateSwipeAction(accountId);
    _wsSubscription = (webSocketEvents ?? WebSocketService.eventStream).listen(
      ingestWebSocketEvent,
    );
  }

  ChatNotificationPolicy? policyFor(String chatId) =>
      store.policyFor(_accountId, chatId);

  bool isMuted(String chatId, {DateTime? serverNow}) =>
      policyFor(chatId)?.isMutedAt(serverNow ?? this.serverNow) ?? false;

  Future<ChatNotificationPolicy> ensurePolicy(
    String chatId, {
    bool fallbackMuted = false,
    bool refresh = true,
  }) async {
    _requireAccount();
    final hydrated =
        store.policyFor(_accountId, chatId) ??
        await store.hydrate(_accountId, chatId);
    if (!refresh && hydrated != null) return hydrated;
    try {
      final remote = await service.fetch(accountId: _accountId, chatId: chatId);
      _observeServerTime(remote.updatedAt);
      await store.put(remote);
      return store.policyFor(_accountId, chatId) ?? remote;
    } on NotificationPolicyError {
      if (hydrated != null) return hydrated;
      final fallback =
          ChatNotificationPolicy.defaults(
            accountId: _accountId,
            chatId: chatId,
            now: _now(),
          ).copyWith(
            mode: fallbackMuted
                ? ChatNotificationMode.none
                : ChatNotificationMode.all,
            permanentlyMuted: fallbackMuted,
          );
      await store.put(fallback);
      return fallback;
    }
  }

  Future<ChatNotificationPolicy> applyPreset(
    String chatId,
    MuteDurationPreset preset, {
    DateTime? customUntil,
  }) async {
    final now = serverNow;
    final ChatNotificationPolicyPatch patch;
    if (preset == MuteDurationPreset.forever) {
      patch = ChatNotificationPolicyPatch.muteForever();
    } else if (preset == MuteDurationPreset.custom) {
      if (customUntil == null || !customUntil.toUtc().isAfter(now)) {
        throw const NotificationPolicyError(
          NotificationPolicyErrorCode.rejected,
          'Custom mute time must be in the future.',
        );
      }
      patch = ChatNotificationPolicyPatch.muteUntil(
        customUntil,
        preset: preset,
      );
    } else {
      patch = ChatNotificationPolicyPatch.muteUntil(
        preset.resolve(now)!,
        preset: preset,
      );
    }
    return applyPatch(chatId, patch);
  }

  Future<ChatNotificationPolicy> unmute(String chatId) =>
      applyPatch(chatId, ChatNotificationPolicyPatch.unmute());

  Future<ChatNotificationPolicy> reset(String chatId) async {
    final current = await ensurePolicy(chatId, refresh: false);
    state.value = ChatMuteApplying(chatId);
    try {
      final result = await service.reset(
        accountId: _accountId,
        chatId: chatId,
        expectedVersion: current.version,
      );
      _observeServerTime(result.updatedAt);
      await store.put(result);
      state.value = ChatMuteApplied(chatId, result);
      _emit(result, previous: current);
      return result;
    } on NotificationPolicyError catch (error) {
      state.value = ChatMuteFailed(chatId, error);
      rethrow;
    }
  }

  Future<ChatNotificationPolicy> applyPatch(
    String chatId,
    ChatNotificationPolicyPatch patch,
  ) {
    final active = _inFlight[chatId];
    if (active != null) return active;
    final operation = _applyPatch(chatId, patch);
    _inFlight[chatId] = operation;
    unawaited(
      operation.then<void>(
        (_) {
          if (identical(_inFlight[chatId], operation)) {
            _inFlight.remove(chatId);
          }
        },
        onError: (Object _, StackTrace stackTrace) {
          if (identical(_inFlight[chatId], operation)) {
            _inFlight.remove(chatId);
          }
        },
      ),
    );
    return operation;
  }

  Future<ChatNotificationPolicy> _applyPatch(
    String chatId,
    ChatNotificationPolicyPatch patch,
  ) async {
    final current = await ensurePolicy(chatId, refresh: false);
    final optimistic = patch.applyTo(current, now: serverNow);
    state.value = ChatMuteApplying(chatId);
    await store.put(optimistic);
    try {
      final result = await service.update(
        accountId: _accountId,
        chatId: chatId,
        patch: patch,
        expectedVersion: current.version,
        idempotencyKey: _idempotencyKey(chatId),
      );
      _observeServerTime(result.updatedAt);
      if (_accountId != result.accountId) return result;
      await store.put(result);
      _installUndo(chatId, previous: current, applied: result);
      state.value = ChatMuteUndoAvailable(chatId, current);
      _emit(result, previous: current);
      return result;
    } on NotificationPolicyError catch (error) {
      await store.put(current);
      state.value = ChatMuteFailed(chatId, error);
      rethrow;
    }
  }

  Future<ChatNotificationPolicy?> undoLast(String chatId) async {
    final record = _undo.remove(chatId);
    if (record == null || record.expiresAt.isBefore(_now())) return null;
    record.timer.cancel();
    final patch = _patchMatching(record.previous);
    state.value = ChatMuteApplying(chatId);
    try {
      final restored = await service.update(
        accountId: _accountId,
        chatId: chatId,
        patch: patch,
        expectedVersion: record.applied.version,
        idempotencyKey: _idempotencyKey('$chatId-undo'),
      );
      _observeServerTime(restored.updatedAt);
      await store.put(restored);
      state.value = ChatMuteApplied(chatId, restored);
      _emit(restored, previous: record.applied);
      return restored;
    } on NotificationPolicyError catch (error) {
      state.value = ChatMuteFailed(chatId, error);
      rethrow;
    }
  }

  void reportSwipeProgress(String chatId, double progress) {
    state.value = ChatMuteRevealingActions(chatId, progress.clamp(0, 1));
  }

  void reportMenuPresented(String chatId) {
    state.value = ChatMutePresentingMenu(chatId);
  }

  void reportDurationSelection(String chatId) {
    state.value = ChatMuteSelectingDuration(chatId);
  }

  Future<void> setSwipeDefaultAction(ChatSwipeDefaultAction action) async {
    _requireAccount();
    await store.setSwipeAction(_accountId, action);
  }

  void ingestWebSocketEvent(WsEvent event) {
    if (event.event != 'notification_policy_updated' &&
        event.event != 'notification_policy_expired' &&
        event.event != 'global_notification_policy_updated') {
      return;
    }
    if (event.event == 'global_notification_policy_updated') return;
    final envelopeAccount =
        (event.data['account_id'] ?? event.data['accountId'])?.toString();
    if (envelopeAccount != null && envelopeAccount != _accountId) return;
    final raw = event.data['policy'] ?? event.data['data'] ?? event.data;
    if (raw is! Map) return;
    final data = Map<String, dynamic>.from(raw);
    final chatId = (data['chat_id'] ?? data['chatId'] ?? event.chatId)
        ?.toString();
    if (chatId == null || chatId.isEmpty) return;
    final current = policyFor(chatId);
    ChatNotificationPolicy incoming;
    if (event.event == 'notification_policy_expired') {
      final version = _eventVersion(
        data,
        fallback: (current?.version ?? 0) + 1,
      );
      incoming =
          (current ??
                  ChatNotificationPolicy.defaults(
                    accountId: _accountId,
                    chatId: chatId,
                    now: event.receivedAt,
                  ))
              .copyWith(
                mode: ChatNotificationMode.all,
                permanentlyMuted: false,
                clearMutedUntil: true,
                version: version,
                updatedAt: event.receivedAt,
              );
    } else {
      incoming = ChatNotificationPolicy.fromJson(<String, dynamic>{
        'account_id': _accountId,
        'chat_id': chatId,
        ...data,
      });
    }
    if (current != null && incoming.version <= current.version) return;
    final rawServerNow = data['server_now'] ?? data['serverNow'];
    final observedServerNow = rawServerNow == null
        ? incoming.updatedAt
        : DateTime.tryParse(rawServerNow.toString());
    if (observedServerNow != null) _observeServerTime(observedServerNow);
    unawaited(
      store.put(incoming).then((changed) {
        if (changed) {
          _undo.remove(chatId)?.timer.cancel();
          _emit(
            incoming,
            previous: current,
            remote: true,
            expired: event.event == 'notification_policy_expired',
          );
        }
      }),
    );
  }

  void _installUndo(
    String chatId, {
    required ChatNotificationPolicy previous,
    required ChatNotificationPolicy applied,
  }) {
    _undo.remove(chatId)?.timer.cancel();
    final expiresAt = _now().add(_undoWindow);
    final timer = Timer(_undoWindow, () {
      _undo.remove(chatId);
      if (state.value is ChatMuteUndoAvailable) {
        state.value = const ChatMuteIdle();
      }
    });
    _undo[chatId] = _UndoRecord(
      previous: previous,
      applied: applied,
      expiresAt: expiresAt,
      timer: timer,
    );
  }

  void _emit(
    ChatNotificationPolicy policy, {
    ChatNotificationPolicy? previous,
    bool remote = false,
    bool expired = false,
  }) {
    if (_events.isClosed) return;
    _events.add(
      ChatNotificationPolicyEvent(
        policy: policy,
        previous: previous,
        remote: remote,
        expired: expired,
      ),
    );
  }

  ChatNotificationPolicyPatch _patchMatching(ChatNotificationPolicy policy) =>
      ChatNotificationPolicyPatch(
        mode: policy.mode,
        mutedUntil: policy.mutedUntil,
        clearMutedUntil: policy.mutedUntil == null,
        permanentlyMuted: policy.permanentlyMuted,
        notifyOnDirectMentions: policy.notifyOnDirectMentions,
        notifyOnReplies: policy.notifyOnReplies,
        notifyOnFollowedThreads: policy.notifyOnFollowedThreads,
        notifyOnCalls: policy.notifyOnCalls,
        notifyOnPinnedMessages: policy.notifyOnPinnedMessages,
        notifyOnStories: policy.notifyOnStories,
        soundId: policy.soundId,
        clearSoundId: policy.soundId == null,
        showPreview: policy.showPreview,
        includeInBadge: policy.includeInBadge,
      );

  String _idempotencyKey(String chatId) {
    final micros = _now().microsecondsSinceEpoch;
    final entropy = math.Random().nextInt(0x7fffffff).toRadixString(16);
    return 'notification-$chatId-$micros-$entropy';
  }

  int _eventVersion(Map<String, dynamic> data, {required int fallback}) {
    final raw = data['version'];
    if (raw is num) return raw.toInt();
    return int.tryParse('$raw') ?? fallback;
  }

  void _observeServerTime(DateTime value) {
    // Authoritative policy responses carry a server-issued updatedAt. Ignore
    // epoch defaults and absurd legacy values, then use the offset for expiry.
    if (value.year < 2020) return;
    final candidate = value.toUtc().difference(_now().toUtc());
    if (candidate.abs() > const Duration(days: 30)) return;
    _serverClockOffset = candidate;
  }

  void _requireAccount() {
    if (_accountId.isEmpty) {
      throw StateError(
        'Configure an account before using notification policy.',
      );
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _wsSubscription?.cancel();
    for (final record in _undo.values) {
      record.timer.cancel();
    }
    _undo.clear();
    state.dispose();
    await _events.close();
  }
}

class _UndoRecord {
  const _UndoRecord({
    required this.previous,
    required this.applied,
    required this.expiresAt,
    required this.timer,
  });

  final ChatNotificationPolicy previous;
  final ChatNotificationPolicy applied;
  final DateTime expiresAt;
  final Timer timer;
}
