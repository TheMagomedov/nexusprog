import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/threads/domain/message_thread_summary.dart';
import 'package:nexus_chat/threads/reply_thread_service.dart';
import 'package:nexus_chat/threads/thread_controller.dart';
import 'package:nexus_chat/threads/thread_read_tracker.dart';
import 'package:nexus_chat/threads/thread_realtime_event.dart';

import 'thread_test_support.dart';

void main() {
  TestThreadMessage message(
    String id, {
    int? server,
    int? client,
    String? clientId,
  }) => TestThreadMessage(
    id: id,
    serverSequence: server,
    clientSequence: client,
    clientMessageId: clientId,
    date: DateTime.utc(2026, 7, 14, 12, 0, client ?? server ?? 0),
  );

  test('initial server replies sort by sequence', () async {
    final service = FakeReplyThreadService()
      ..nextPage = ThreadPage<TestThreadMessage>(
        messages: <TestThreadMessage>[
          message('three', server: 3),
          message('one', server: 1),
          message('two', server: 2),
        ],
        nextCursor: null,
        summary: testSummary(count: 3),
      );
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: service,
      identity: testThreadIdentity(),
    );
    await controller.loadInitial();
    expect(controller.messages.map((item) => item.id), <String>[
      'one',
      'two',
      'three',
    ]);
    expect(controller.state.phase, ThreadScreenPhase.ready);
  });

  test('optimistic ACK replaces in place without jumping', () {
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: FakeReplyThreadService(),
      identity: testThreadIdentity(),
    );
    controller.appendOptimistic(
      message('local-a', client: 1, clientId: 'client-a'),
    );
    controller.appendOptimistic(
      message('local-b', client: 2, clientId: 'client-b'),
    );

    controller.applyAcknowledgement(
      clientMessageId: 'client-a',
      acknowledged: message('server-a', server: 100, clientId: 'client-a'),
    );

    expect(controller.messages.map((item) => item.id), <String>[
      'server-a',
      'local-b',
    ]);
  });

  test('read tracker advances only for actually visible replies', () async {
    final service = FakeReplyThreadService();
    final tracker = ThreadReadTracker<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: service,
      debounce: Duration.zero,
    );
    tracker.reportVisibility(sequence: 10, fraction: 0.49);
    await tracker.flush();
    expect(service.readSequences, isEmpty);

    tracker.reportVisibility(sequence: 8, fraction: 0.8);
    tracker.reportVisibility(sequence: 12, fraction: 0.8);
    await tracker.flush();
    expect(service.readSequences, <int>[12]);
    tracker.dispose();
  });

  test('read tracker cancels dwell while route is not readable', () async {
    final service = FakeReplyThreadService();
    final tracker = ThreadReadTracker<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: service,
      debounce: const Duration(days: 1),
    );

    tracker.reportVisibility(sequence: 7, fraction: 1);
    tracker.setReadAllowed(false);
    await tracker.flush();
    expect(service.readSequences, isEmpty);

    tracker.setReadAllowed(true);
    tracker.reportVisibility(
      sequence: 7,
      fraction: 1,
      crossedSafeBoundary: false,
    );
    await tracker.flush();
    expect(service.readSequences, isEmpty);

    tracker.reportVisibility(sequence: 7, fraction: 1);
    await tracker.flush();
    expect(service.readSequences, <int>[7]);
    tracker.dispose();
  });

  test(
    'read tracker contains errors and retries the maximum sequence',
    () async {
      final service = _ControlledRetryReadService();
      final tracker = ThreadReadTracker<TestThreadMessage>(
        chatId: 'chat',
        rootMessageId: 'root',
        service: service,
        debounce: Duration.zero,
        retryBaseDelay: Duration.zero,
        maximumRetryDelay: Duration.zero,
        maxAutomaticRetryAttempts: 2,
      );

      tracker.reportVisibility(sequence: 10, fraction: 1);
      await service.firstAttemptStarted.future;
      tracker.reportVisibility(sequence: 20, fraction: 1);
      await Future<void>.delayed(Duration.zero);
      tracker.setReadAllowed(false);
      service.failFirstAttempt();
      await Future<void>.delayed(Duration.zero);
      tracker.setReadAllowed(true);
      await service.successfulRetry.future.timeout(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);

      expect(service.attemptedSequences, <int>[10, 20]);
      expect(tracker.lastAcknowledgedSequence, 20);
      expect(tracker.highestVisibleSequence, 20);
      expect(tracker.lastError, isNull);
      expect(tracker.consecutiveFailures, 0);
      tracker.dispose();
    },
  );

  test(
    'read tracker bounds automatic retries and retains failed cursor',
    () async {
      final service = _AlwaysFailingReadService(expectedAttempts: 3);
      final tracker = ThreadReadTracker<TestThreadMessage>(
        chatId: 'chat',
        rootMessageId: 'root',
        service: service,
        debounce: Duration.zero,
        retryBaseDelay: Duration.zero,
        maximumRetryDelay: Duration.zero,
        maxAutomaticRetryAttempts: 2,
      );

      tracker.reportVisibility(sequence: 42, fraction: 1);
      await service.retryBudgetExhausted.future.timeout(
        const Duration(seconds: 1),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(service.attemptedSequences, <int>[42, 42, 42]);
      expect(tracker.lastAcknowledgedSequence, 0);
      expect(tracker.highestVisibleSequence, 42);
      expect(tracker.lastError, isA<StateError>());
      expect(tracker.consecutiveFailures, 3);
      tracker.dispose();
    },
  );

  test('1000 replies sort within the performance budget', () async {
    final service = FakeReplyThreadService()
      ..nextPage = ThreadPage<TestThreadMessage>(
        messages: List<TestThreadMessage>.generate(
          1000,
          (index) => message('m-$index', server: 1000 - index),
        ),
        nextCursor: null,
      );
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: service,
      identity: testThreadIdentity(),
    );
    final stopwatch = Stopwatch()..start();
    await controller.loadInitial();
    stopwatch.stop();
    expect(controller.messages, hasLength(1000));
    expect(controller.messages.first.serverSequence, 1);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('WebSocket delete and summary events apply by root', () {
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: FakeReplyThreadService(),
      identity: testThreadIdentity(),
    )..appendOptimistic(message('reply'));
    controller.updateSummary(testSummary(count: 1, unread: 1));

    controller.applyRealtimeEvent(
      ThreadRealtimeEvent.fromJson(<String, dynamic>{
        'type': 'thread_reply_deleted',
        'chat_id': 'chat',
        'thread_root_message_id': 'root',
        'message_id': 'reply',
      }),
    );
    controller.applyRealtimeEvent(
      ThreadRealtimeEvent.fromJson(<String, dynamic>{
        'type': 'thread_summary_updated',
        'chat_id': 'chat',
        'thread_root_message_id': 'root',
        'summary': <String, dynamic>{
          'reply_count': 4,
          'unread_reply_count': 2,
          'participant_ids': <String>['a'],
        },
      }),
    );

    expect(controller.messages, isEmpty);
    expect(controller.summary!.replyCount, 4);
    expect(controller.summary!.unreadReplyCount, 2);
  });

  test('thread following is independent and updates backend', () async {
    final service = FakeReplyThreadService();
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: service,
      identity: testThreadIdentity(),
    )..updateSummary(testSummary());
    await controller.setFollowing(true);
    expect(controller.summary!.followed, isTrue);
    expect(controller.summary!.muted, isFalse);
    expect(service.followingValues, <bool>[true]);
  });

  test(
    'thread mute is independent from following and updates backend',
    () async {
      final service = FakeReplyThreadService();
      final controller =
          ThreadController<TestThreadMessage>(
            chatId: 'chat',
            rootMessageId: 'root',
            service: service,
            identity: testThreadIdentity(),
          )..updateSummary(
            MessageThreadSummary(
              rootMessageId: 'root',
              replyCount: 2,
              unreadReplyCount: 0,
              participantIds: const <String>['a'],
              followed: true,
            ),
          );

      await controller.setMuted(true);

      expect(controller.summary!.followed, isTrue);
      expect(controller.summary!.muted, isTrue);
      expect(service.mutedValues, <bool>[true]);
    },
  );

  test('realtime notification events are versioned and idempotent', () {
    final controller =
        ThreadController<TestThreadMessage>(
          chatId: 'chat',
          rootMessageId: 'root',
          service: FakeReplyThreadService(),
          identity: testThreadIdentity(),
        )..updateSummary(
          MessageThreadSummary(
            rootMessageId: 'root',
            replyCount: 2,
            unreadReplyCount: 0,
            participantIds: const <String>[],
            version: 3,
          ),
        );

    controller.applyRealtimeEvent(
      ThreadRealtimeEvent.fromJson(<String, dynamic>{
        'type': 'thread_notification_updated',
        'event_id': 'event-5',
        'version': 5,
        'chat_id': 'chat',
        'thread_root_message_id': 'root',
        'muted': true,
      }),
    );
    controller.applyRealtimeEvent(
      ThreadRealtimeEvent.fromJson(<String, dynamic>{
        'type': 'thread_notification_updated',
        'event_id': 'event-4',
        'version': 4,
        'chat_id': 'chat',
        'thread_root_message_id': 'root',
        'muted': false,
      }),
    );
    controller.applyRealtimeEvent(
      ThreadRealtimeEvent.fromJson(<String, dynamic>{
        'type': 'thread_notification_updated',
        'event_id': 'event-5',
        'version': 6,
        'chat_id': 'chat',
        'thread_root_message_id': 'root',
        'muted': false,
      }),
    );

    expect(controller.summary!.muted, isTrue);
    expect(controller.summary!.version, 5);
    expect(controller.lastRealtimeVersion, 5);
  });
}

class _ControlledRetryReadService extends FakeReplyThreadService {
  final Completer<void> firstAttemptStarted = Completer<void>();
  final Completer<void> _releaseFirstAttempt = Completer<void>();
  final Completer<void> successfulRetry = Completer<void>();
  final List<int> attemptedSequences = <int>[];

  @override
  Future<void> markThreadRead({
    required String chatId,
    required String rootMessageId,
    required int upToSequence,
  }) async {
    attemptedSequences.add(upToSequence);
    if (attemptedSequences.length == 1) {
      firstAttemptStarted.complete();
      await _releaseFirstAttempt.future;
      throw StateError('offline');
    }
    if (!successfulRetry.isCompleted) successfulRetry.complete();
  }

  void failFirstAttempt() {
    if (!_releaseFirstAttempt.isCompleted) _releaseFirstAttempt.complete();
  }
}

class _AlwaysFailingReadService extends FakeReplyThreadService {
  _AlwaysFailingReadService({required this.expectedAttempts});

  final int expectedAttempts;
  final List<int> attemptedSequences = <int>[];
  final Completer<void> retryBudgetExhausted = Completer<void>();

  @override
  Future<void> markThreadRead({
    required String chatId,
    required String rootMessageId,
    required int upToSequence,
  }) async {
    attemptedSequences.add(upToSequence);
    if (attemptedSequences.length == expectedAttempts &&
        !retryBudgetExhausted.isCompleted) {
      retryBudgetExhausted.complete();
    }
    throw StateError('offline');
  }
}
