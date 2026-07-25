import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'domain/message_thread_summary.dart';
import 'reply_thread_service.dart';
import 'thread_realtime_event.dart';

@immutable
class ThreadMessageIdentity<T> {
  const ThreadMessageIdentity({
    required this.id,
    required this.serverSequence,
    required this.clientSequence,
    required this.clientMessageId,
    required this.timestamp,
  });

  final String Function(T message) id;
  final int? Function(T message) serverSequence;
  final int? Function(T message) clientSequence;
  final String? Function(T message) clientMessageId;
  final DateTime Function(T message) timestamp;
}

enum ThreadScreenPhase {
  closed,
  loading,
  presenting,
  ready,
  loadingMore,
  replying,
  dismissing,
  failed,
}

@immutable
class ThreadError {
  const ThreadError(this.message, {this.cause});

  final String message;
  final Object? cause;
}

@immutable
class ThreadScreenState {
  const ThreadScreenState._({
    required this.phase,
    this.rootMessageId,
    this.progress = 0,
    this.error,
  });

  const ThreadScreenState.closed() : this._(phase: ThreadScreenPhase.closed);

  const ThreadScreenState.loading(String rootId)
    : this._(phase: ThreadScreenPhase.loading, rootMessageId: rootId);

  const ThreadScreenState.presenting(String rootId, double progress)
    : this._(
        phase: ThreadScreenPhase.presenting,
        rootMessageId: rootId,
        progress: progress,
      );

  const ThreadScreenState.ready(String rootId)
    : this._(
        phase: ThreadScreenPhase.ready,
        rootMessageId: rootId,
        progress: 1,
      );

  const ThreadScreenState.loadingMore(String rootId)
    : this._(phase: ThreadScreenPhase.loadingMore, rootMessageId: rootId);

  const ThreadScreenState.replying(String rootId)
    : this._(phase: ThreadScreenPhase.replying, rootMessageId: rootId);

  const ThreadScreenState.dismissing(String rootId, double progress)
    : this._(
        phase: ThreadScreenPhase.dismissing,
        rootMessageId: rootId,
        progress: progress,
      );

  const ThreadScreenState.failed(String rootId, ThreadError error)
    : this._(
        phase: ThreadScreenPhase.failed,
        rootMessageId: rootId,
        error: error,
      );

  final ThreadScreenPhase phase;
  final String? rootMessageId;
  final double progress;
  final ThreadError? error;
}

class ThreadController<T> extends ChangeNotifier {
  ThreadController({
    required this.chatId,
    required this.rootMessageId,
    required ReplyThreadService<T> service,
    required ThreadMessageIdentity<T> identity,
  }) : _service = service,
       _identity = identity;

  final String chatId;
  final String rootMessageId;
  final ReplyThreadService<T> _service;
  final ThreadMessageIdentity<T> _identity;

  final List<T> _messages = <T>[];
  List<T> get messages => List<T>.unmodifiable(_messages);

  ThreadScreenState _state = const ThreadScreenState.closed();
  ThreadScreenState get state => _state;

  MessageThreadSummary? _summary;
  MessageThreadSummary? get summary => _summary;

  String? _nextCursor;
  bool get hasMore => _nextCursor != null && _nextCursor!.isNotEmpty;
  bool _loading = false;
  bool _followingMutation = false;
  bool _mutedMutation = false;
  bool _disposed = false;
  int _lastRealtimeVersion = 0;
  final LinkedHashSet<String> _recentEventIds = LinkedHashSet<String>();
  bool get followingMutationInFlight => _followingMutation;
  bool get mutedMutationInFlight => _mutedMutation;
  int get lastRealtimeVersion => _lastRealtimeVersion;

  Future<void> loadInitial() async {
    if (_loading) return;
    _loading = true;
    _setState(ThreadScreenState.loading(rootMessageId));
    try {
      final page = await _service.fetchThread(
        chatId: chatId,
        rootMessageId: rootMessageId,
      );
      if (_disposed) return;
      _messages
        ..clear()
        ..addAll(_deduplicatedSorted(page.messages));
      _nextCursor = page.nextCursor;
      _summary = page.summary;
      final summaryVersion = page.summary?.version ?? 0;
      if (summaryVersion > _lastRealtimeVersion) {
        _lastRealtimeVersion = summaryVersion;
      }
      _setState(ThreadScreenState.ready(rootMessageId));
    } catch (error) {
      if (_disposed) return;
      _setState(
        ThreadScreenState.failed(
          rootMessageId,
          ThreadError('Не удалось загрузить ответы', cause: error),
        ),
      );
    } finally {
      _loading = false;
    }
  }

  Future<void> loadMore() async {
    final cursor = _nextCursor;
    if (_loading || cursor == null || cursor.isEmpty) return;
    _loading = true;
    _setState(ThreadScreenState.loadingMore(rootMessageId));
    try {
      final page = await _service.fetchThread(
        chatId: chatId,
        rootMessageId: rootMessageId,
        cursor: cursor,
      );
      if (_disposed) return;
      _mergePage(page.messages);
      _nextCursor = page.nextCursor;
      if (page.summary != null) {
        updateSummary(page.summary!);
        if (page.summary!.version > _lastRealtimeVersion) {
          _lastRealtimeVersion = page.summary!.version;
        }
      }
      _setState(ThreadScreenState.ready(rootMessageId));
    } catch (error) {
      if (_disposed) return;
      _setState(
        ThreadScreenState.failed(
          rootMessageId,
          ThreadError('Не удалось загрузить больше ответов', cause: error),
        ),
      );
    } finally {
      _loading = false;
    }
  }

  void appendOptimistic(T message) {
    if (_disposed) return;
    if (_indexOfId(_identity.id(message)) != -1) return;
    _messages.add(message);
    notifyListeners();
  }

  Future<T> sendOptimistic({
    required T optimistic,
    required SendThreadReplyRequest request,
  }) async {
    if (_disposed) throw StateError('ThreadController is disposed');
    appendOptimistic(optimistic);
    final acknowledged = await _service.sendReply(
      chatId: chatId,
      request: request,
    );
    if (_disposed) return acknowledged;
    applyAcknowledgement(
      clientMessageId: request.clientMessageId,
      acknowledged: acknowledged,
    );
    return acknowledged;
  }

  /// Replaces optimistic content in place. Server sequence never causes a
  /// visual jump after ACK; a later full refresh may reconcile order silently.
  void applyAcknowledgement({
    required String clientMessageId,
    required T acknowledged,
  }) {
    if (_disposed) return;
    final index = _messages.indexWhere(
      (item) => _identity.clientMessageId(item) == clientMessageId,
    );
    if (index >= 0) {
      _messages[index] = acknowledged;
    } else {
      upsertRemote(acknowledged);
      return;
    }
    notifyListeners();
  }

  void upsertRemote(T message) {
    if (_disposed) return;
    final existing = _indexOfId(_identity.id(message));
    if (existing >= 0) {
      _messages[existing] = message;
      notifyListeners();
      return;
    }
    final sequence = _identity.serverSequence(message);
    if (sequence == null) {
      _messages.add(message);
    } else {
      final insertion = _messages.indexWhere((item) {
        final current = _identity.serverSequence(item);
        return current != null && current > sequence;
      });
      if (insertion < 0) {
        _messages.add(message);
      } else {
        _messages.insert(insertion, message);
      }
    }
    notifyListeners();
  }

  void removeById(String messageId) {
    if (_disposed) return;
    _messages.removeWhere((message) => _identity.id(message) == messageId);
    notifyListeners();
  }

  void updateSummary(MessageThreadSummary summary) {
    if (_disposed) return;
    if (summary.rootMessageId != rootMessageId) return;
    final current = _summary;
    if (current != null && summary.version < current.version) return;
    if (current == summary) return;
    _summary = summary;
    notifyListeners();
  }

  Future<void> setFollowing(bool following) async {
    if (_disposed) return;
    if (_followingMutation || _summary?.followed == following) return;
    _followingMutation = true;
    final previous = _summary;
    if (previous != null) {
      _summary = previous.copyWith(followed: following);
      notifyListeners();
    }
    try {
      await _service.setThreadFollowing(
        chatId: chatId,
        rootMessageId: rootMessageId,
        following: following,
      );
    } catch (_) {
      if (_disposed) rethrow;
      _summary = previous;
      notifyListeners();
      rethrow;
    } finally {
      _followingMutation = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setMuted(bool muted) async {
    if (_disposed) return;
    if (_mutedMutation || _summary?.muted == muted) return;
    _mutedMutation = true;
    final previous = _summary;
    if (previous != null) {
      _summary = previous.copyWith(muted: muted);
      notifyListeners();
    }
    try {
      await _service.setThreadMuted(
        chatId: chatId,
        rootMessageId: rootMessageId,
        muted: muted,
      );
    } catch (_) {
      if (_disposed) rethrow;
      _summary = previous;
      notifyListeners();
      rethrow;
    } finally {
      _mutedMutation = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Applies a decoded WebSocket event. The app-level message codec remains
  /// the only owner of T, so this controller never invents a second Message.
  void applyRealtimeEvent(ThreadRealtimeEvent event, {T? decodedMessage}) {
    if (_disposed) return;
    if (event.chatId != chatId || event.rootMessageId != rootMessageId) return;
    final eventId = event.eventId;
    if (eventId != null && _recentEventIds.contains(eventId)) return;
    if (event.version > 0 && event.version <= _lastRealtimeVersion) return;
    if (eventId != null) {
      _recentEventIds.add(eventId);
      if (_recentEventIds.length > 256) {
        _recentEventIds.remove(_recentEventIds.first);
      }
    }
    if (event.version > 0) _lastRealtimeVersion = event.version;
    switch (event.type) {
      case ThreadRealtimeEventType.replyAdded:
      case ThreadRealtimeEventType.replyEdited:
        if (decodedMessage != null) upsertRemote(decodedMessage);
        return;
      case ThreadRealtimeEventType.replyDeleted:
        final id = event.messageId;
        if (id != null) removeById(id);
        return;
      case ThreadRealtimeEventType.summaryUpdated:
        final next = event.summary;
        if (next != null) {
          updateSummary(
            event.version > next.version
                ? next.copyWith(version: event.version)
                : next,
          );
        }
        return;
      case ThreadRealtimeEventType.readUpdated:
        final next = event.summary;
        if (next != null) {
          updateSummary(
            event.version > next.version
                ? next.copyWith(version: event.version)
                : next,
          );
        }
        return;
      case ThreadRealtimeEventType.followingUpdated:
        final following = event.following;
        final current = _summary;
        if (following != null && current != null) {
          updateSummary(
            current.copyWith(
              followed: following,
              version: event.version > current.version
                  ? event.version
                  : current.version,
            ),
          );
        }
        return;
      case ThreadRealtimeEventType.notificationUpdated:
        final muted = event.muted;
        final current = _summary;
        if (muted != null && current != null) {
          updateSummary(
            current.copyWith(
              muted: muted,
              version: event.version > current.version
                  ? event.version
                  : current.version,
            ),
          );
        }
        return;
    }
  }

  void _mergePage(Iterable<T> incoming) {
    final ids = _messages.map(_identity.id).toSet();
    final fresh = incoming.where((item) => ids.add(_identity.id(item)));
    _messages.addAll(fresh);
    final optimistic = _messages
        .where((item) => _identity.serverSequence(item) == null)
        .toList(growable: false);
    final server =
        _messages
            .where((item) => _identity.serverSequence(item) != null)
            .toList(growable: false)
          ..sort(_compareServer);
    _messages
      ..clear()
      ..addAll(server)
      ..addAll(optimistic);
  }

  List<T> _deduplicatedSorted(Iterable<T> source) {
    final byId = <String, T>{};
    for (final message in source) {
      byId[_identity.id(message)] = message;
    }
    final values = byId.values.toList(growable: false);
    values.sort((a, b) {
      final serverA = _identity.serverSequence(a);
      final serverB = _identity.serverSequence(b);
      if (serverA != null && serverB != null) return serverA.compareTo(serverB);
      if (serverA != null) return -1;
      if (serverB != null) return 1;
      final clientA = _identity.clientSequence(a);
      final clientB = _identity.clientSequence(b);
      if (clientA != null && clientB != null) return clientA.compareTo(clientB);
      return _identity.timestamp(a).compareTo(_identity.timestamp(b));
    });
    return values;
  }

  int _compareServer(T a, T b) =>
      _identity.serverSequence(a)!.compareTo(_identity.serverSequence(b)!);

  int _indexOfId(String id) =>
      _messages.indexWhere((message) => _identity.id(message) == id);

  void _setState(ThreadScreenState value) {
    if (_disposed) return;
    _state = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
