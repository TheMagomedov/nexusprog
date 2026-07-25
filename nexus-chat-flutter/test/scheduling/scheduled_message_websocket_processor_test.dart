import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  late ScheduledMessageRepository repository;
  late ScheduledMessageWebSocketEventProcessor processor;

  setUp(() {
    repository = ScheduledMessageRepository(
      service: const UnsupportedScheduledMessageService(),
      cache: MemoryScheduledMessageCache(),
      ownerId: 'owner-1',
    );
    processor = ScheduledMessageWebSocketEventProcessor(
      repository: repository,
      maximumEventIds: 8,
    );
  });

  tearDown(() async {
    await processor.close();
    repository.dispose();
  });

  test(
    'full schedule event is applied once and stale versions cannot win',
    () async {
      final versionTwo = _message(version: 2);
      final envelope = <String, dynamic>{
        'event': 'scheduled_message_updated',
        'event_id': 'event-update-2',
        'data': versionTwo.toJson(),
      };

      final first = await processor.process(envelope);
      final duplicate = await processor.process(envelope);
      final stale = await processor.process(<String, dynamic>{
        'event': 'scheduled_message_updated',
        'event_id': 'event-update-1',
        'data': _message(
          version: 1,
          status: ScheduledMessageStatus.paused,
        ).toJson(),
      });

      expect(first.disposition, ScheduledWebSocketEventDisposition.applied);
      expect(
        duplicate.disposition,
        ScheduledWebSocketEventDisposition.duplicate,
      );
      expect(stale.disposition, ScheduledWebSocketEventDisposition.applied);
      expect(repository.messages.single.version, 2);
      expect(repository.messages.single.status, ScheduledMessageStatus.active);
    },
  );

  test('derived version key deduplicates events without event id', () async {
    final event = <String, dynamic>{
      'event': 'scheduled_message_created',
      'data': _message(version: 7).toJson(),
    };
    final first = await processor.process(event);
    final second = await processor.process(event);

    expect(first.eventKey, 'schedule:schedule-1:7');
    expect(second.disposition, ScheduledWebSocketEventDisposition.duplicate);
  });

  test('cross-account schedule and delete events are ignored', () async {
    final upsert = await processor.process(<String, dynamic>{
      'event': 'scheduled_message_created',
      'event_id': 'foreign-upsert',
      'data': _message(ownerId: 'owner-2').toJson(),
    });
    await repository.applyRemoteUpsert(_message());
    final deletion = await processor.process(<String, dynamic>{
      'event': 'scheduled_message_deleted',
      'event_id': 'foreign-delete',
      'data': <String, Object?>{
        'schedule_id': 'schedule-1',
        'owner_id': 'owner-2',
        'version': 10,
      },
    });

    expect(upsert.disposition, ScheduledWebSocketEventDisposition.ignored);
    expect(deletion.disposition, ScheduledWebSocketEventDisposition.ignored);
    expect(repository.messages, hasLength(1));
  });

  test('delete obeys repository version boundary and is idempotent', () async {
    await repository.applyRemoteUpsert(_message(version: 4));
    final stale = await processor.process(<String, dynamic>{
      'event': 'scheduled_message_deleted',
      'event_id': 'delete-stale',
      'data': <String, Object?>{
        'schedule_id': 'schedule-1',
        'owner_id': 'owner-1',
        'version': 3,
      },
    });
    final currentEnvelope = <String, dynamic>{
      'event': 'scheduled_message_deleted',
      'event_id': 'delete-current',
      'data': <String, Object?>{
        'schedule_id': 'schedule-1',
        'owner_id': 'owner-1',
        'version': 4,
      },
    };
    final current = await processor.process(currentEnvelope);
    final duplicate = await processor.process(currentEnvelope);

    expect(stale.disposition, ScheduledWebSocketEventDisposition.applied);
    expect(current.disposition, ScheduledWebSocketEventDisposition.applied);
    expect(repository.messages, isEmpty);
    expect(duplicate.disposition, ScheduledWebSocketEventDisposition.duplicate);
  });

  test(
    'scheduled_occurrence_sent emits a receipt but never inserts a message',
    () async {
      await repository.applyRemoteUpsert(_message(version: 1));
      final signals = <ScheduledOccurrenceSignal>[];
      final subscription = processor.occurrences.listen(signals.add);
      final updated = _message(version: 2, occurrenceCount: 1);
      final envelope = <String, dynamic>{
        'event': 'scheduled_occurrence_sent',
        'event_id': 'occurrence-1',
        'data': <String, Object?>{
          'owner_id': 'owner-1',
          'chat_id': 'chat-1',
          'schedule_id': 'schedule-1',
          'occurrence_sequence': 1,
          'message_id': 'canonical-message-99',
          'sent_at': '2027-01-02T06:30:00Z',
          'scheduled_message': updated.toJson(),
        },
      };

      final first = await processor.process(envelope);
      final duplicate = await processor.process(envelope);
      await subscription.cancel();

      expect(
        first.disposition,
        ScheduledWebSocketEventDisposition.occurrenceObserved,
      );
      expect(first.occurrence?.messageId, 'canonical-message-99');
      expect(
        duplicate.disposition,
        ScheduledWebSocketEventDisposition.duplicate,
      );
      expect(signals, hasLength(1));
      expect(signals.single.sequence, 1);
      // Only the existing schedule projection changes. Chat insertion belongs
      // exclusively to the canonical `message` WebSocket handler.
      expect(repository.messages, hasLength(1));
      expect(repository.messages.single.id, 'schedule-1');
      expect(repository.messages.single.version, 2);
      expect(repository.messages.single.occurrenceCount, 1);
    },
  );

  test('occurrence failure has a separate idempotency key', () async {
    await repository.applyRemoteUpsert(_message());
    final result = await processor.process(<String, dynamic>{
      'event': 'scheduled_occurrence_failed',
      'data': <String, Object?>{
        'owner_id': 'owner-1',
        'schedule_id': 'schedule-1',
        'occurrence_sequence': 3,
        'failure_code': 'permission_revoked',
      },
    });

    expect(
      result.disposition,
      ScheduledWebSocketEventDisposition.occurrenceObserved,
    );
    expect(result.eventKey, 'occurrence:failed:schedule-1:3');
    expect(result.occurrence?.failureCode, 'permission_revoked');
    expect(result.occurrence?.kind, ScheduledOccurrenceEventKind.failed);
  });

  test(
    'account-less occurrence for an unknown schedule fails closed',
    () async {
      final result = await processor.process(<String, dynamic>{
        'event': 'scheduled_occurrence_sent',
        'data': <String, Object?>{
          'schedule_id': 'foreign-or-unknown',
          'occurrence_sequence': 1,
          'message_id': 'must-not-leak',
        },
      });

      expect(result.disposition, ScheduledWebSocketEventDisposition.ignored);
    },
  );

  test('events wait for initialization and preserve FIFO ordering', () async {
    await processor.close();
    final ready = Completer<void>();
    processor = ScheduledMessageWebSocketEventProcessor(
      repository: repository,
      beforeProcessing: () => ready.future,
    );
    final first = processor.process(<String, dynamic>{
      'event': 'scheduled_message_updated',
      'event_id': 'fifo-1',
      'data': _message(version: 1).toJson(),
    });
    final second = processor.process(<String, dynamic>{
      'event': 'scheduled_message_updated',
      'event_id': 'fifo-2',
      'data': _message(version: 2).toJson(),
    });
    await Future<void>.delayed(Duration.zero);
    expect(repository.messages, isEmpty);

    ready.complete();
    expect(
      (await first).disposition,
      ScheduledWebSocketEventDisposition.applied,
    );
    expect(
      (await second).disposition,
      ScheduledWebSocketEventDisposition.applied,
    );
    expect(repository.messages.single.version, 2);
  });

  test('malformed and unrelated envelopes fail closed', () async {
    final missingEvent = await processor.process(<String, dynamic>{
      'data': <String, Object?>{},
    });
    final missingSequence = await processor.process(<String, dynamic>{
      'event': 'scheduled_occurrence_sent',
      'data': <String, Object?>{'schedule_id': 'schedule-1'},
    });
    final unrelated = await processor.process(<String, dynamic>{
      'event': 'message',
      'data': <String, Object?>{'id': 'message-1'},
    });

    expect(
      missingEvent.disposition,
      ScheduledWebSocketEventDisposition.malformed,
    );
    expect(
      missingSequence.disposition,
      ScheduledWebSocketEventDisposition.malformed,
    );
    expect(unrelated.disposition, ScheduledWebSocketEventDisposition.ignored);
    expect(repository.messages, isEmpty);
  });

  test('close rejects new events after draining queued work', () async {
    final ready = Completer<void>();
    await processor.close();
    processor = ScheduledMessageWebSocketEventProcessor(
      repository: repository,
      beforeProcessing: () => ready.future,
    );
    final pending = processor.process(<String, dynamic>{
      'event': 'scheduled_message_created',
      'data': _message().toJson(),
    });
    final closing = processor.close();
    ready.complete();
    await closing;

    expect(
      (await pending).disposition,
      ScheduledWebSocketEventDisposition.disposed,
    );
    expect(
      (await processor.process(<String, dynamic>{
        'event': 'message',
      })).disposition,
      ScheduledWebSocketEventDisposition.disposed,
    );
  });

  test(
    'failed persistence is not deduplicated and retry repairs cache',
    () async {
      await processor.close();
      repository.dispose();
      final cache = _FailOnceCache();
      repository = ScheduledMessageRepository(
        service: const UnsupportedScheduledMessageService(),
        cache: cache,
        ownerId: 'owner-1',
      );
      processor = ScheduledMessageWebSocketEventProcessor(
        repository: repository,
      );
      final envelope = <String, dynamic>{
        'event': 'scheduled_message_created',
        'event_id': 'retryable-cache-write',
        'data': _message().toJson(),
      };

      final failed = await processor.process(envelope);
      final retried = await processor.process(envelope);

      expect(failed.disposition, ScheduledWebSocketEventDisposition.failed);
      expect(failed.error, isA<StateError>());
      expect(retried.disposition, ScheduledWebSocketEventDisposition.applied);
      expect(cache.saveAttempts, 2);
      expect(cache.persisted.single.id, 'schedule-1');
    },
  );
}

ScheduledMessage _message({
  String ownerId = 'owner-1',
  int version = 1,
  int occurrenceCount = 0,
  ScheduledMessageStatus status = ScheduledMessageStatus.active,
}) => ScheduledMessage(
  id: 'schedule-1',
  ownerId: ownerId,
  chatId: 'chat-1',
  actionType: ScheduledActionType.sendMessage,
  content: const ScheduledMessageContent(text: 'Scheduled'),
  schedule: const MessageSchedule(
    start: LocalScheduleDate(year: 2027, month: 1, day: 2, hour: 9, minute: 30),
    timeZoneIdentifier: 'Europe/Moscow',
  ),
  status: status,
  createdAt: DateTime.utc(2026, 7, 14),
  updatedAt: DateTime.utc(2026, 7, 14, 12, version),
  nextOccurrenceAt: DateTime.utc(2027, 1, 2, 6, 30),
  occurrenceCount: occurrenceCount,
  version: version,
);

final class _FailOnceCache implements ScheduledMessageCache {
  int saveAttempts = 0;
  List<ScheduledMessage> persisted = const <ScheduledMessage>[];

  @override
  Future<void> clear() async => persisted = const <ScheduledMessage>[];

  @override
  Future<List<ScheduledMessage>> load() async => persisted;

  @override
  Future<void> save(List<ScheduledMessage> messages) async {
    saveAttempts += 1;
    if (saveAttempts == 1) throw StateError('temporary cache failure');
    persisted = List<ScheduledMessage>.unmodifiable(messages);
  }
}
