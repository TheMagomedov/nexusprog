import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

import 'test_support.dart';

void main() {
  test(
    'concurrent open calls share exactly one server lease request',
    () async {
      final service = FakeOneTimeService();
      service.requestGate = Completer<OneTimeNoteLease>();
      final manager = OneTimeNoteLeaseManager(
        service: service,
        idempotencyKeyFactory: FixedIdempotencyFactory(),
        now: () => DateTime.utc(2026, 7, 14, 12),
      );

      final first = manager.requestLease(
        messageId: 'message-1',
        deviceId: 'device-1',
      );
      final second = manager.requestLease(
        messageId: 'message-1',
        deviceId: 'device-1',
      );
      expect(identical(first, second), isTrue);
      expect(service.requestCalls, 1);

      service.requestGate!.complete(service.lease);
      expect(await first, service.lease);
      expect(await second, service.lease);
    },
  );

  test(
    'lease conflict is surfaced and retry keeps idempotency identity',
    () async {
      final service = FakeOneTimeService()
        ..requestError = const OneTimeNoteProtocolException(
          'lease_conflict',
          statusCode: 409,
        );
      final manager = OneTimeNoteLeaseManager(
        service: service,
        idempotencyKeyFactory: FixedIdempotencyFactory(),
      );

      await expectLater(
        manager.requestLease(messageId: 'message-1', deviceId: 'device-1'),
        throwsA(
          isA<OneTimeNoteProtocolException>().having(
            (error) => error.code,
            'code',
            'lease_conflict',
          ),
        ),
      );
      await expectLater(
        manager.requestLease(messageId: 'message-1', deviceId: 'device-1'),
        throwsA(isA<OneTimeNoteProtocolException>()),
      );

      expect(service.requestCalls, 2);
      expect(service.idempotencyKeys.toSet(), hasLength(1));
    },
  );

  test('first sample is irreversible and consume is idempotent', () async {
    final service = FakeOneTimeService();
    final manager = OneTimeNoteLeaseManager(
      service: service,
      idempotencyKeyFactory: FixedIdempotencyFactory(),
      now: () => DateTime.utc(2026, 7, 14, 12),
    );
    final lease = await manager.requestLease(
      messageId: 'message-1',
      deviceId: 'device-1',
    );

    final receipt = await manager.markPlaybackStarted(lease);
    expect(receipt.version, 2);
    expect(manager.isPlaybackIrreversible('message-1'), isTrue);
    expect(service.startCalls, 1);
    await expectLater(
      manager.requestLease(messageId: 'message-1', deviceId: 'device-1'),
      throwsA(
        isA<OneTimeNoteError>().having(
          (error) => error.code,
          'code',
          'playback_already_committed',
        ),
      ),
    );

    await manager.consume(
      lease,
      reason: OneTimeConsumptionReason.completed,
      lastKnownVersion: receipt.version,
    );
    await manager.consume(
      lease,
      reason: OneTimeConsumptionReason.completed,
      lastKnownVersion: receipt.version,
    );
    expect(service.consumeCalls, 1);
    expect(manager.isConsumed('message-1'), isTrue);
  });

  test('failed playback-start acknowledgement still blocks replay', () async {
    final service = FakeOneTimeService()
      ..startError = const OneTimeNoteProtocolException('transport_failed');
    final manager = OneTimeNoteLeaseManager(
      service: service,
      idempotencyKeyFactory: FixedIdempotencyFactory(),
      now: () => DateTime.utc(2026, 7, 14, 12),
    );
    final lease = await manager.requestLease(
      messageId: 'message-1',
      deviceId: 'device-1',
    );

    await expectLater(
      manager.markPlaybackStarted(lease),
      throwsA(isA<OneTimeNoteProtocolException>()),
    );
    expect(manager.isPlaybackIrreversible('message-1'), isTrue);
    await expectLater(
      manager.requestLease(messageId: 'message-1', deviceId: 'device-1'),
      throwsA(isA<OneTimeNoteError>()),
    );
  });

  test(
    'delete-before-open blocks playback locally and retries one operation',
    () async {
      final service = FakeOneTimeService()
        ..deleteError = const OneTimeNoteProtocolException('transport_failed');
      final keys = FixedIdempotencyFactory();
      final manager = OneTimeNoteLeaseManager(
        service: service,
        idempotencyKeyFactory: keys,
      );

      await expectLater(
        manager.deleteBeforeOpening('message-delete'),
        throwsA(isA<OneTimeNoteProtocolException>()),
      );
      expect(manager.isDeleteBeforeOpenRequested('message-delete'), isTrue);
      await expectLater(
        manager.requestLease(messageId: 'message-delete', deviceId: 'device-1'),
        throwsA(
          isA<OneTimeNoteError>().having(
            (error) => error.code,
            'code',
            'playback_already_committed',
          ),
        ),
      );

      service.deleteError = null;
      await manager.deleteBeforeOpening('message-delete');
      await manager.deleteBeforeOpening('message-delete');
      expect(service.deleteCalls, 2);
      expect(service.idempotencyKeys.toSet(), hasLength(1));
      expect(manager.isConsumed('message-delete'), isTrue);
    },
  );

  test('delete-before-open is rejected once a lease is claimed', () async {
    final service = FakeOneTimeService();
    final manager = OneTimeNoteLeaseManager(
      service: service,
      idempotencyKeyFactory: FixedIdempotencyFactory(),
    );
    await manager.requestLease(messageId: 'message-1', deviceId: 'device-1');

    await expectLater(
      manager.deleteBeforeOpening('message-1'),
      throwsA(
        isA<OneTimeNoteError>().having(
          (error) => error.code,
          'code',
          'delete_requires_unopened_message',
        ),
      ),
    );
    expect(service.deleteCalls, 0);
  });
}
