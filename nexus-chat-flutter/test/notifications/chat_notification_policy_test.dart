import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/notifications/chat_notification_policy.dart';
import 'package:nexus_chat/notifications/chat_notification_policy_coordinator.dart';
import 'package:nexus_chat/notifications/chat_notification_policy_service.dart';
import 'package:nexus_chat/notifications/chat_notification_policy_store.dart';
import 'package:nexus_chat/notifications/notification_reason_resolver.dart';
import 'package:nexus_chat/services/websocket_service.dart';

void main() {
  final now = DateTime.utc(2026, 7, 14, 9);

  group('ChatNotificationPolicy', () {
    test('permanent mute wins over a contradictory stale expiry', () {
      final policy = ChatNotificationPolicy.fromJson(<String, dynamic>{
        'account_id': 'a',
        'chat_id': 'c',
        'mode': 'none',
        'permanently_muted': true,
        'muted_until': now.add(const Duration(hours: 2)).toIso8601String(),
        'version': 4,
        'updated_at': now.toIso8601String(),
      });

      expect(policy.permanentlyMuted, isTrue);
      expect(policy.mutedUntil, isNull);
      expect(policy.isMutedAt(now), isTrue);
    });

    test('all duration presets resolve from absolute server time', () {
      expect(
        MuteDurationPreset.oneHour.resolve(now),
        now.add(const Duration(hours: 1)),
      );
      expect(
        MuteDurationPreset.eightHours.resolve(now),
        now.add(const Duration(hours: 8)),
      );
      expect(
        MuteDurationPreset.oneWeek.resolve(now),
        now.add(const Duration(days: 7)),
      );
      expect(MuteDurationPreset.forever.resolve(now), isNull);
    });

    test('expired finite mute does not clear unread-related preferences', () {
      final policy =
          ChatNotificationPolicy.defaults(
            accountId: 'a',
            chatId: 'c',
            now: now,
          ).copyWith(
            mode: ChatNotificationMode.none,
            mutedUntil: now.subtract(const Duration(seconds: 1)),
            includeInBadge: true,
          );
      expect(policy.isMutedAt(now), isFalse);
      expect(policy.includeInBadge, isTrue);
    });
  });

  group('NotificationReasonResolver', () {
    ChatNotificationPolicy muted({
      bool mentions = true,
      bool replies = true,
      bool threads = true,
    }) => ChatNotificationPolicy.defaults(accountId: 'a', chatId: 'c', now: now)
        .copyWith(
          mode: ChatNotificationMode.none,
          permanentlyMuted: true,
          notifyOnDirectMentions: mentions,
          notifyOnReplies: replies,
          notifyOnFollowedThreads: threads,
        );

    test('deduplicates to direct mention before reply and followed thread', () {
      final result = const NotificationReasonResolver().resolve(
        NotificationReasonContext(
          policy: muted(),
          serverNow: now,
          hasDirectMention: true,
          isImmediateReplyAuthor: true,
          isFollowingThread: true,
        ),
      );
      expect(result.shouldNotify, isTrue);
      expect(result.reason, NotificationReason.directMention);
      expect(result.bypassesChatMute, isTrue);
    });

    test('reply can bypass muted chat only through its own switch', () {
      final enabled = const NotificationReasonResolver().resolve(
        NotificationReasonContext(
          policy: muted(),
          serverNow: now,
          isImmediateReplyAuthor: true,
        ),
      );
      final disabled = const NotificationReasonResolver().resolve(
        NotificationReasonContext(
          policy: muted(replies: false),
          serverNow: now,
          isImmediateReplyAuthor: true,
        ),
      );
      expect(enabled.reason, NotificationReason.replyMention);
      expect(disabled.shouldNotify, isFalse);
    });

    test('thread mute and iOS Focus always suppress delivery', () {
      final threadMuted = const NotificationReasonResolver().resolve(
        NotificationReasonContext(
          policy: muted(),
          serverNow: now,
          isFollowingThread: true,
          threadMuted: true,
        ),
      );
      final focus = const NotificationReasonResolver().resolve(
        NotificationReasonContext(
          policy: muted(),
          serverNow: now,
          hasDirectMention: true,
          systemFocusAllowsDelivery: false,
        ),
      );
      expect(threadMuted.shouldNotify, isFalse);
      expect(focus.shouldNotify, isFalse);
      expect(focus.suppression, 'system_focus');
    });
  });

  group('ChatNotificationPolicyCoordinator', () {
    test('swipe preference and policies stay account scoped', () async {
      final persistence = _MemoryPersistence();
      final store = ChatNotificationPolicyStore(persistence: persistence);
      await store.setSwipeAction('a', ChatSwipeDefaultAction.archive);
      await store.setSwipeAction('b', ChatSwipeDefaultAction.pin);
      await store.put(
        ChatNotificationPolicy.defaults(
          accountId: 'a',
          chatId: 'same-chat',
          now: now,
        ).copyWith(permanentlyMuted: true),
      );

      expect(store.swipeActionFor('a'), ChatSwipeDefaultAction.archive);
      expect(store.swipeActionFor('b'), ChatSwipeDefaultAction.pin);
      expect(store.policyFor('a', 'same-chat'), isNotNull);
      expect(store.policyFor('b', 'same-chat'), isNull);
    });

    test(
      'renders optimistic mute then accepts authoritative server expiry',
      () async {
        final persistence = _MemoryPersistence();
        final store = ChatNotificationPolicyStore(persistence: persistence);
        final service = _ControllablePolicyService();
        final initial = ChatNotificationPolicy.defaults(
          accountId: 'a',
          chatId: 'c',
          now: now,
        ).copyWith(version: 3);
        service.policies['a/c'] = initial;
        final coordinator = ChatNotificationPolicyCoordinator(
          service: service,
          store: store,
          now: () => now,
        );
        await coordinator.configureAccount(
          'a',
          webSocketEvents: const Stream.empty(),
        );
        await coordinator.ensurePolicy('c');

        final blocker = Completer<void>();
        service.blockUpdate = blocker;
        final resultFuture = coordinator.applyPreset(
          'c',
          MuteDurationPreset.oneHour,
        );
        await Future<void>.delayed(Duration.zero);
        expect(store.policyFor('a', 'c')!.isMutedAt(now), isTrue);
        expect(coordinator.state.value, isA<ChatMuteApplying>());

        service.authoritativeUntil = now.add(const Duration(minutes: 59));
        blocker.complete();
        final result = await resultFuture;
        expect(result.mutedUntil, service.authoritativeUntil);
        expect(result.version, 4);
        expect(coordinator.state.value, isA<ChatMuteUndoAvailable>());
        await coordinator.dispose();
      },
    );

    test('undo sends exact previous policy against applied version', () async {
      final service = _ControllablePolicyService();
      final coordinator = ChatNotificationPolicyCoordinator(
        service: service,
        store: ChatNotificationPolicyStore(persistence: _MemoryPersistence()),
        now: () => now,
      );
      service.policies['a/c'] = ChatNotificationPolicy.defaults(
        accountId: 'a',
        chatId: 'c',
        now: now,
      ).copyWith(version: 7, notifyOnReplies: false, soundId: 'quiet');
      await coordinator.configureAccount(
        'a',
        webSocketEvents: const Stream.empty(),
      );
      await coordinator.ensurePolicy('c');
      final muted = await coordinator.applyPreset(
        'c',
        MuteDurationPreset.forever,
      );
      final restored = await coordinator.undoLast('c');

      expect(service.expectedVersions, <int>[7, muted.version]);
      expect(restored!.notifyOnReplies, isFalse);
      expect(restored.soundId, 'quiet');
      expect(restored.isMutedAt(now), isFalse);
      await coordinator.dispose();
    });

    test(
      'failed update rolls optimistic policy back without clearing unread policy',
      () async {
        final service = _ControllablePolicyService()..failUpdate = true;
        final store = ChatNotificationPolicyStore(
          persistence: _MemoryPersistence(),
        );
        final initial = ChatNotificationPolicy.defaults(
          accountId: 'a',
          chatId: 'c',
          now: now,
        ).copyWith(version: 2, includeInBadge: true);
        service.policies['a/c'] = initial;
        final coordinator = ChatNotificationPolicyCoordinator(
          service: service,
          store: store,
          now: () => now,
        );
        await coordinator.configureAccount(
          'a',
          webSocketEvents: const Stream.empty(),
        );
        await coordinator.ensurePolicy('c');

        await expectLater(
          coordinator.applyPreset('c', MuteDurationPreset.oneDay),
          throwsA(isA<NotificationPolicyError>()),
        );
        expect(store.policyFor('a', 'c'), initial);
        expect(coordinator.state.value, isA<ChatMuteFailed>());
        await coordinator.dispose();
      },
    );

    test(
      'failed request never rolls back a newer multi-device event',
      () async {
        final service = _ControllablePolicyService()..failUpdate = true;
        final store = ChatNotificationPolicyStore(
          persistence: _MemoryPersistence(),
        );
        service.policies['a/c'] = ChatNotificationPolicy.defaults(
          accountId: 'a',
          chatId: 'c',
          now: now,
        ).copyWith(version: 2);
        final coordinator = ChatNotificationPolicyCoordinator(
          service: service,
          store: store,
          now: () => now,
        );
        await coordinator.configureAccount(
          'a',
          webSocketEvents: const Stream.empty(),
        );
        await coordinator.ensurePolicy('c');
        final blocker = Completer<void>();
        service.blockUpdate = blocker;
        final request = coordinator.applyPreset('c', MuteDurationPreset.oneDay);
        await Future<void>.delayed(Duration.zero);

        coordinator.ingestWebSocketEvent(
          WsEvent(
            event: 'notification_policy_updated',
            receivedAt: now,
            data: <String, dynamic>{
              'account_id': 'a',
              'policy': <String, dynamic>{
                'chat_id': 'c',
                'mode': 'all',
                'permanently_muted': false,
                'version': 3,
                'updated_at': now.toIso8601String(),
              },
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        blocker.complete();
        await expectLater(request, throwsA(isA<NotificationPolicyError>()));

        expect(store.policyFor('a', 'c')!.version, 3);
        expect(store.policyFor('a', 'c')!.isMutedAt(now), isFalse);
        await coordinator.dispose();
      },
    );

    test(
      'WebSocket sync is account scoped, versioned and expiry safe',
      () async {
        final store = ChatNotificationPolicyStore(
          persistence: _MemoryPersistence(),
        );
        final service = _ControllablePolicyService();
        service.policies['a/c'] = ChatNotificationPolicy.defaults(
          accountId: 'a',
          chatId: 'c',
          now: now,
        ).copyWith(version: 4);
        final coordinator = ChatNotificationPolicyCoordinator(
          service: service,
          store: store,
          now: () => now,
        );
        await coordinator.configureAccount(
          'a',
          webSocketEvents: const Stream.empty(),
        );
        await coordinator.ensurePolicy('c');

        coordinator.ingestWebSocketEvent(
          WsEvent(
            event: 'notification_policy_updated',
            receivedAt: now,
            data: <String, dynamic>{
              'account_id': 'other',
              'policy': <String, dynamic>{'chat_id': 'c', 'version': 99},
            },
          ),
        );
        coordinator.ingestWebSocketEvent(
          WsEvent(
            event: 'notification_policy_updated',
            receivedAt: now,
            data: <String, dynamic>{
              'account_id': 'a',
              'policy': <String, dynamic>{
                'chat_id': 'c',
                'mode': 'none',
                'permanently_muted': true,
                'version': 3,
                'updated_at': now.toIso8601String(),
              },
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(store.policyFor('a', 'c')!.version, 4);

        coordinator.ingestWebSocketEvent(
          WsEvent(
            event: 'notification_policy_expired',
            receivedAt: now.add(const Duration(hours: 1)),
            data: const <String, dynamic>{
              'account_id': 'a',
              'chat_id': 'c',
              'version': 5,
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(store.policyFor('a', 'c')!.version, 5);
        expect(store.policyFor('a', 'c')!.isMutedAt(now), isFalse);
        await coordinator.dispose();
      },
    );
  });
}

class _MemoryPersistence implements ChatNotificationPolicyPersistence {
  final Map<String, ChatNotificationPolicy> policies =
      <String, ChatNotificationPolicy>{};
  final Map<String, ChatSwipeDefaultAction> actions =
      <String, ChatSwipeDefaultAction>{};

  @override
  Future<ChatNotificationPolicy?> read(String accountId, String chatId) async =>
      policies['$accountId/$chatId'];

  @override
  Future<ChatSwipeDefaultAction> readSwipeAction(String accountId) async =>
      actions[accountId] ?? ChatSwipeDefaultAction.mute;

  @override
  Future<void> write(ChatNotificationPolicy policy) async {
    policies['${policy.accountId}/${policy.chatId}'] = policy;
  }

  @override
  Future<void> writeSwipeAction(
    String accountId,
    ChatSwipeDefaultAction action,
  ) async {
    actions[accountId] = action;
  }
}

class _ControllablePolicyService implements ChatNotificationPolicyService {
  final Map<String, ChatNotificationPolicy> policies =
      <String, ChatNotificationPolicy>{};
  final List<int> expectedVersions = <int>[];
  Completer<void>? blockUpdate;
  DateTime? authoritativeUntil;
  bool failUpdate = false;

  @override
  Future<ChatNotificationPolicy> fetch({
    required String accountId,
    required String chatId,
  }) async => policies['$accountId/$chatId']!;

  @override
  Future<ChatNotificationPolicy> reset({
    required String accountId,
    required String chatId,
    required int expectedVersion,
  }) async {
    final result = ChatNotificationPolicy.defaults(
      accountId: accountId,
      chatId: chatId,
    ).copyWith(version: expectedVersion + 1);
    policies['$accountId/$chatId'] = result;
    return result;
  }

  @override
  Future<ChatNotificationPolicy> update({
    required String accountId,
    required String chatId,
    required ChatNotificationPolicyPatch patch,
    required int expectedVersion,
    required String idempotencyKey,
  }) async {
    expectedVersions.add(expectedVersion);
    await blockUpdate?.future;
    blockUpdate = null;
    if (failUpdate) {
      throw const NotificationPolicyError(
        NotificationPolicyErrorCode.network,
        'offline',
      );
    }
    final current = policies['$accountId/$chatId']!;
    var result = patch.applyTo(current, now: DateTime.utc(2026, 7, 14, 9));
    if (authoritativeUntil != null) {
      result = result.copyWith(mutedUntil: authoritativeUntil);
    }
    result = result.copyWith(version: expectedVersion + 1);
    policies['$accountId/$chatId'] = result;
    return result;
  }
}
