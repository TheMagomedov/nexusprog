import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/application/screen_capture_monitor.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

import 'test_support.dart';

void main() {
  test(
    'open, first audio sample and completion securely clean resources',
    () async {
      final service = FakeOneTimeService();
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final nativeCrypto = FakeEphemeralCryptoStore();
      final crypto = OneTimeNoteCryptoStore(
        cryptoStore: nativeCrypto,
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      );
      final sink = FakePendingConsumptionSink();
      final coordinator = OneTimeRecordedNoteCoordinator(
        messageId: 'message-1',
        deviceId: 'device-1',
        kind: RecordedNoteKind.voice,
        duration: const Duration(seconds: 8),
        leaseManager: OneTimeNoteLeaseManager(
          service: service,
          idempotencyKeyFactory: FixedIdempotencyFactory(),
          now: () => DateTime.utc(2026, 7, 14, 12),
        ),
        loader: FakeOneTimeLoader(),
        cryptoStore: crypto,
        fileStore: fileStore,
        pendingConsumptionSink: sink,
        captureMonitor: FakeOneTimeCaptureMonitor(),
        dissolveDuration: Duration.zero,
        now: () => DateTime.utc(2026, 7, 14, 12, 0, 2),
      );

      await coordinator.open();
      expect(
        coordinator.state.phase,
        OneTimeRecordedNoteFlowPhase.preparingPlayback,
      );
      expect(coordinator.protectedResource, isNotNull);
      expect(nativeCrypto.decryptCalls, 1);
      expect(nativeCrypto.decryptKeyId, 'installed-key-lease-message-1');
      expect(
        nativeCrypto.rawKey,
        isNull,
        reason: 'raw key fallback is forbidden',
      );

      await coordinator.reportFirstAudioSample();
      expect(coordinator.playbackIrreversible, isTrue);
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.playing);
      coordinator.reportRemaining(const Duration(seconds: 3));
      expect(coordinator.state.remaining, const Duration(seconds: 3));

      await coordinator.completePlayback();
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.deleted);
      expect(coordinator.protectedResource, isNull);
      expect(service.startCalls, 1);
      expect(service.consumeCalls, 1);
      expect(service.consumeReasons.single, OneTimeConsumptionReason.completed);
      expect(sink.records, isEmpty);
      expect(temporaryStore.deletedIds, contains('downloaded-encrypted'));
      expect(temporaryStore.deletedIds, contains(startsWith('message-1-m4a-')));
      expect(
        nativeCrypto.deletedKeys,
        contains('installed-key-lease-message-1'),
      );
      coordinator.dispose();
    },
  );

  test(
    'offline consume stays durable but local replay is impossible',
    () async {
      final service = FakeOneTimeService()
        ..consumeError = const OneTimeNoteProtocolException('transport_failed');
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final crypto = OneTimeNoteCryptoStore(
        cryptoStore: FakeEphemeralCryptoStore(),
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      );
      final sink = FakePendingConsumptionSink();
      final coordinator = OneTimeRecordedNoteCoordinator(
        messageId: 'message-1',
        deviceId: 'device-1',
        kind: RecordedNoteKind.voice,
        duration: const Duration(seconds: 8),
        leaseManager: OneTimeNoteLeaseManager(
          service: service,
          idempotencyKeyFactory: FixedIdempotencyFactory(),
          now: () => DateTime.utc(2026, 7, 14, 12),
        ),
        loader: FakeOneTimeLoader(),
        cryptoStore: crypto,
        fileStore: fileStore,
        pendingConsumptionSink: sink,
        captureMonitor: FakeOneTimeCaptureMonitor(),
        dissolveDuration: Duration.zero,
        now: () => DateTime.utc(2026, 7, 14, 12, 0, 2),
      );

      await coordinator.open();
      await coordinator.reportFirstAudioSample();
      await coordinator.handleApplicationBackgrounded();

      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.deleted);
      expect(coordinator.clearContentVisible, isFalse);
      expect(sink.records.keys, contains('message-1'));
      expect(
        sink.records['message-1']?.reason,
        OneTimeConsumptionReason.applicationBackgrounded,
      );
      await expectLater(
        coordinator.open(),
        throwsA(
          isA<OneTimeNoteError>().having(
            (error) => error.code,
            'code',
            'playback_already_committed',
          ),
        ),
      );
      coordinator.dispose();
    },
  );

  test(
    'screenshot after playback start hides clear media and consumes fail-closed',
    () async {
      final consumeGate = Completer<void>();
      final service = FakeOneTimeService()..consumeGate = consumeGate;
      final capture = FakeOneTimeCaptureMonitor();
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final coordinator = OneTimeRecordedNoteCoordinator(
        messageId: 'message-1',
        deviceId: 'device-1',
        kind: RecordedNoteKind.voice,
        duration: const Duration(seconds: 8),
        leaseManager: OneTimeNoteLeaseManager(
          service: service,
          idempotencyKeyFactory: FixedIdempotencyFactory(),
          now: () => DateTime.utc(2026, 7, 14, 12),
        ),
        loader: FakeOneTimeLoader(),
        cryptoStore: OneTimeNoteCryptoStore(
          cryptoStore: FakeEphemeralCryptoStore(),
          fileStore: fileStore,
          keyUnwrapper: FakeKeyUnwrapper(),
        ),
        fileStore: fileStore,
        pendingConsumptionSink: FakePendingConsumptionSink(),
        captureMonitor: capture,
        dissolveDuration: Duration.zero,
      );

      await coordinator.open();
      await coordinator.reportFirstAudioSample();
      expect(coordinator.clearContentVisible, isTrue);

      capture.emit(ScreenCaptureEventType.screenshot);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.clearContentVisible, isFalse);
      expect(coordinator.protectedResource, isNull);
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.consuming);
      expect(service.consumeCalls, 1);
      expect(
        service.consumeReasons.single,
        OneTimeConsumptionReason.securityPolicy,
      );
      expect(capture.owners, isEmpty);

      consumeGate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.deleted);
      await expectLater(
        coordinator.open(),
        throwsA(
          isA<OneTimeNoteError>().having(
            (error) => error.code,
            'code',
            'playback_already_committed',
          ),
        ),
      );
      coordinator.dispose();
      await capture.close();
    },
  );

  test('active screen capture blocks before requesting a lease', () async {
    final service = FakeOneTimeService();
    final capture = FakeOneTimeCaptureMonitor()..captured = true;
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);
    final coordinator = OneTimeRecordedNoteCoordinator(
      messageId: 'message-1',
      deviceId: 'device-1',
      kind: RecordedNoteKind.videoNote,
      duration: const Duration(seconds: 8),
      leaseManager: OneTimeNoteLeaseManager(
        service: service,
        idempotencyKeyFactory: FixedIdempotencyFactory(),
        now: () => DateTime.utc(2026, 7, 14, 12),
      ),
      loader: FakeOneTimeLoader(),
      cryptoStore: OneTimeNoteCryptoStore(
        cryptoStore: FakeEphemeralCryptoStore(),
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      ),
      fileStore: fileStore,
      pendingConsumptionSink: FakePendingConsumptionSink(),
      captureMonitor: capture,
      dissolveDuration: Duration.zero,
    );

    await expectLater(
      coordinator.open(),
      throwsA(
        isA<OneTimeNoteError>().having(
          (error) => error.code,
          'code',
          'screen_capture_active',
        ),
      ),
    );
    expect(service.requestCalls, 0);
    expect(coordinator.protectedResource, isNull);
    expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.failed);
    expect(capture.owners, isEmpty);
    coordinator.dispose();
    await capture.close();
  });

  test('protected file store delegates crash cleanup', () async {
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);

    expect(
      await fileStore.cleanupAfterCrash(
        maximumAge: const Duration(minutes: 30),
        now: DateTime.utc(2026, 7, 14, 12),
      ),
      2,
    );
    expect(temporaryStore.cleanupCalls, 1);
    expect(await fileStore.cleanupOnLogout(), 2);
    expect(temporaryStore.cleanupCalls, 2);
  });

  test(
    'closing while lease is in flight consumes the eventual claim',
    () async {
      final service = FakeOneTimeService()
        ..requestGate = Completer<OneTimeNoteLease>();
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final coordinator = OneTimeRecordedNoteCoordinator(
        messageId: 'message-1',
        deviceId: 'device-1',
        kind: RecordedNoteKind.voice,
        duration: const Duration(seconds: 8),
        leaseManager: OneTimeNoteLeaseManager(
          service: service,
          idempotencyKeyFactory: FixedIdempotencyFactory(),
          now: () => DateTime.utc(2026, 7, 14, 12),
        ),
        loader: FakeOneTimeLoader(),
        cryptoStore: OneTimeNoteCryptoStore(
          cryptoStore: FakeEphemeralCryptoStore(),
          fileStore: fileStore,
          keyUnwrapper: FakeKeyUnwrapper(),
        ),
        fileStore: fileStore,
        pendingConsumptionSink: FakePendingConsumptionSink(),
        captureMonitor: FakeOneTimeCaptureMonitor(),
        dissolveDuration: Duration.zero,
      );

      final opening = coordinator.open();
      await coordinator.closeAndDelete();
      service.requestGate!.complete(service.lease);
      await opening;

      expect(service.consumeCalls, 1);
      expect(
        service.consumeReasons.single,
        OneTimeConsumptionReason.closedByUser,
      );
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.deleted);
      coordinator.dispose();
    },
  );

  test('video notes commit only from the first rendered video frame', () async {
    final service = FakeOneTimeService();
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);
    final coordinator = OneTimeRecordedNoteCoordinator(
      messageId: 'message-1',
      deviceId: 'device-1',
      kind: RecordedNoteKind.videoNote,
      duration: const Duration(seconds: 8),
      leaseManager: OneTimeNoteLeaseManager(
        service: service,
        idempotencyKeyFactory: FixedIdempotencyFactory(),
        now: () => DateTime.utc(2026, 7, 14, 12),
      ),
      loader: FakeOneTimeLoader(),
      cryptoStore: OneTimeNoteCryptoStore(
        cryptoStore: FakeEphemeralCryptoStore(),
        fileStore: fileStore,
        keyUnwrapper: FakeKeyUnwrapper(),
      ),
      fileStore: fileStore,
      pendingConsumptionSink: FakePendingConsumptionSink(),
      captureMonitor: FakeOneTimeCaptureMonitor(),
      dissolveDuration: Duration.zero,
    );

    await coordinator.open();
    await expectLater(
      coordinator.reportFirstAudioSample(),
      throwsA(
        isA<OneTimeNoteError>().having(
          (error) => error.code,
          'code',
          'wrong_playback_signal',
        ),
      ),
    );
    expect(service.startCalls, 0);
    await coordinator.reportFirstVideoFrame();
    expect(service.startCalls, 1);
    await coordinator.closeAndDelete();
    coordinator.dispose();
  });
}
