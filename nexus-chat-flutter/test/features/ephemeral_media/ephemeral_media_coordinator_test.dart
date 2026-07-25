import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';

import 'test_support.dart';

void main() {
  test(
    'countdown starts on first frame and uses monotonic elapsed time',
    () async {
      final leaseService = FakeLeaseService();
      final securityService = FakeSecurityEventService();
      final loader = FakeLoader();
      final resource = FakeProtectedResource(
        mediaType: EphemeralMediaType.photo,
      );
      final decryptor = FakeDecryptor(resource);
      final temporaryStore = FakeTemporaryFileStore();
      final journal = FakeRecoveryJournal();
      final capture = FakeCaptureMonitor();
      final clock = FakeClock();
      final scheduler = FakeScheduler();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: securityService,
        loader: loader,
        decryptor: decryptor,
        temporaryStore: temporaryStore,
        journal: journal,
        captureMonitor: capture,
        clock: clock,
        scheduler: scheduler,
      );

      await coordinator.open();
      expect(coordinator.state, isA<PreparingFirstFrameEphemeralViewerState>());
      expect(leaseService.viewStartedCalls, 0);
      expect(scheduler.task, isNull);

      await coordinator.firstFramePresented();
      expect(leaseService.viewStartedCalls, 1);
      expect(scheduler.task, isNotNull);
      expect(
        (coordinator.state as ViewingEphemeralViewerState).remaining,
        const Duration(seconds: 10),
      );

      clock.advance(const Duration(seconds: 4), advanceWallClock: false);
      clock.wallNow = DateTime.utc(2035);
      scheduler.task!.tick();
      expect(
        (coordinator.state as ViewingEphemeralViewerState).remaining,
        const Duration(seconds: 6),
      );

      clock.advance(const Duration(seconds: 6), advanceWallClock: false);
      scheduler.task!.tick();
      await coordinator.consume(EphemeralConsumeReason.timerElapsed);
      expect(coordinator.state, isA<ConsumedEphemeralViewerState>());
      expect(leaseService.consumedCalls, 1);
      expect(resource.disposeCalls, 1);
      expect(temporaryStore.deleteCalls, 1);
      expect(decryptor.destroyCalls, 1);
      expect(journal.records, isEmpty);

      await coordinator.shutdown();
      await capture.close();
    },
  );

  test('authoritative view-start deadline shortens local countdown', () async {
    final leaseService = FakeLeaseService()
      ..viewStartReceipt = EphemeralViewStartReceipt(
        serverStartedAt: DateTime.utc(2026, 7, 14, 12),
        serverDeadline: DateTime.utc(2026, 7, 14, 12, 0, 6),
        version: 2,
        contractRevision: 2,
      );
    final capture = FakeCaptureMonitor();
    final coordinator = buildCoordinator(
      leaseService: leaseService,
      securityService: FakeSecurityEventService(),
      loader: FakeLoader(),
      decryptor: FakeDecryptor(
        FakeProtectedResource(mediaType: EphemeralMediaType.photo),
      ),
      temporaryStore: FakeTemporaryFileStore(),
      journal: FakeRecoveryJournal(),
      captureMonitor: capture,
      clock: FakeClock(),
      scheduler: FakeScheduler(),
    );

    await coordinator.open();
    await coordinator.firstFramePresented();

    expect(
      (coordinator.state as ViewingEphemeralViewerState).remaining,
      const Duration(seconds: 6),
    );
    await coordinator.close();
    await coordinator.shutdown();
    await capture.close();
  });

  test(
    'timed view-start without authoritative deadline fails closed',
    () async {
      final leaseService = FakeLeaseService()
        ..viewStartReceipt = EphemeralViewStartReceipt(
          serverStartedAt: DateTime.utc(2026, 7, 14, 12),
          version: 2,
          contractRevision: 2,
        );
      final resource = FakeProtectedResource(
        mediaType: EphemeralMediaType.photo,
      );
      final capture = FakeCaptureMonitor();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: FakeSecurityEventService(),
        loader: FakeLoader(),
        decryptor: FakeDecryptor(resource),
        temporaryStore: FakeTemporaryFileStore(),
        journal: FakeRecoveryJournal(),
        captureMonitor: capture,
        clock: FakeClock(),
        scheduler: FakeScheduler(),
      );

      await coordinator.open();
      await expectLater(
        coordinator.firstFramePresented(),
        throwsA(
          isA<EphemeralCoordinatorException>().having(
            (error) => error.code,
            'code',
            'view_start_rejected',
          ),
        ),
      );

      expect(leaseService.consumedCalls, 1);
      expect(resource.disposeCalls, 1);
      expect(coordinator.state, isA<ConsumedEphemeralViewerState>());
      await coordinator.shutdown();
      await capture.close();
    },
  );

  test(
    'expired lease authorization never downloads or reveals media',
    () async {
      final leaseService = FakeLeaseService(
        lease: EphemeralOpenLease(
          leaseId: 'lease-expired',
          encryptedUrl: Uri.parse('https://cdn.example.test/ciphertext'),
          wrappedKey: 'wrapped-key',
          policy: TimedEphemeralPolicy(10),
          leaseExpiresAt: DateTime.utc(2026, 7, 14, 11, 59, 59),
          version: 1,
          contractRevision: 2,
        ),
      );
      final loader = FakeLoader();
      final capture = FakeCaptureMonitor();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: FakeSecurityEventService(),
        loader: loader,
        decryptor: FakeDecryptor(
          FakeProtectedResource(mediaType: EphemeralMediaType.photo),
        ),
        temporaryStore: FakeTemporaryFileStore(),
        journal: FakeRecoveryJournal(),
        captureMonitor: capture,
        clock: FakeClock(),
        scheduler: FakeScheduler(),
      );

      await coordinator.open();

      expect(loader.calls, 0);
      expect(leaseService.consumedCalls, 1);
      expect(coordinator.protectedResource, isNull);
      expect(coordinator.state, isA<ConsumedEphemeralViewerState>());
      await coordinator.shutdown();
      await capture.close();
    },
  );

  test(
    'background, interruption and close collapse into one consume',
    () async {
      final leaseService = FakeLeaseService();
      final securityService = FakeSecurityEventService();
      final loader = FakeLoader();
      final resource = FakeProtectedResource(
        mediaType: EphemeralMediaType.photo,
      );
      final decryptor = FakeDecryptor(resource);
      final temporaryStore = FakeTemporaryFileStore();
      final journal = FakeRecoveryJournal();
      final capture = FakeCaptureMonitor();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: securityService,
        loader: loader,
        decryptor: decryptor,
        temporaryStore: temporaryStore,
        journal: journal,
        captureMonitor: capture,
        clock: FakeClock(),
        scheduler: FakeScheduler(),
      );

      await coordinator.open();
      await coordinator.firstFramePresented();
      await Future.wait(<Future<void>>[
        coordinator.handleBackground(),
        coordinator.handleInterruption(),
        coordinator.close(),
        coordinator.close(),
      ]);

      expect(leaseService.consumedCalls, 1);
      expect(resource.disposeCalls, 1);
      expect(temporaryStore.deleteCalls, 1);
      expect(decryptor.destroyCalls, 1);
      expect(coordinator.protectedResource, isNull);
      expect(coordinator.state, isA<ConsumedEphemeralViewerState>());

      await coordinator.shutdown();
      await capture.close();
    },
  );

  test(
    'screenshot hides resource, records event, and consumes fail-closed',
    () async {
      final leaseService = FakeLeaseService();
      final securityService = FakeSecurityEventService();
      final loader = FakeLoader();
      final resource = FakeProtectedResource(
        mediaType: EphemeralMediaType.photo,
      );
      final decryptor = FakeDecryptor(resource);
      final temporaryStore = FakeTemporaryFileStore();
      final journal = FakeRecoveryJournal();
      final capture = FakeCaptureMonitor();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: securityService,
        loader: loader,
        decryptor: decryptor,
        temporaryStore: temporaryStore,
        journal: journal,
        captureMonitor: capture,
        clock: FakeClock(),
        scheduler: FakeScheduler(),
      );

      await coordinator.open();
      expect(coordinator.protectedResource, same(resource));
      capture.emit(ScreenCaptureEventType.screenshot);
      await Future<void>.delayed(Duration.zero);
      await coordinator.consume(EphemeralConsumeReason.screenshot);

      expect(securityService.calls, 1);
      expect(
        securityService.types.single,
        EphemeralSecurityEventType.screenshotDetected,
      );
      expect(leaseService.consumedCalls, 1);
      expect(
        leaseService.consumeReasons.single,
        EphemeralConsumeReason.screenshot,
      );
      expect(coordinator.protectedResource, isNull);
      expect(coordinator.state, isA<ConsumedEphemeralViewerState>());

      await coordinator.shutdown();
      await capture.close();
    },
  );

  test(
    'failed consume remains journaled and crash recovery retries same lease',
    () async {
      final leaseService = FakeLeaseService()..failConsume = true;
      final journal = FakeRecoveryJournal();
      final capture = FakeCaptureMonitor();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: FakeSecurityEventService(),
        loader: FakeLoader(),
        decryptor: FakeDecryptor(
          FakeProtectedResource(mediaType: EphemeralMediaType.photo),
        ),
        temporaryStore: FakeTemporaryFileStore(),
        journal: journal,
        captureMonitor: capture,
        clock: FakeClock(),
        scheduler: FakeScheduler(),
      );

      await coordinator.open();
      await coordinator.firstFramePresented();
      await coordinator.close();
      expect(
        journal.records['message-1']?.phase,
        EphemeralRecoveryPhase.pendingConsume,
      );

      leaseService.failConsume = false;
      final report = await EphemeralCrashRecoveryRunner(
        journal: journal,
        leaseService: leaseService,
      ).recover();
      expect(report.recoveredMessageIds, <String>['message-1']);
      expect(report.pendingMessageIds, isEmpty);
      expect(journal.records, isEmpty);
      expect(leaseService.consumedCalls, 2);

      await coordinator.shutdown();
      await capture.close();
    },
  );

  test('active recording prevents even requesting a lease', () async {
    final leaseService = FakeLeaseService();
    final capture = FakeCaptureMonitor()..isCaptured = true;
    final coordinator = buildCoordinator(
      leaseService: leaseService,
      securityService: FakeSecurityEventService(),
      loader: FakeLoader(),
      decryptor: FakeDecryptor(
        FakeProtectedResource(mediaType: EphemeralMediaType.photo),
      ),
      temporaryStore: FakeTemporaryFileStore(),
      journal: FakeRecoveryJournal(),
      captureMonitor: capture,
      clock: FakeClock(),
      scheduler: FakeScheduler(),
    );

    await expectLater(
      coordinator.open(),
      throwsA(
        isA<EphemeralCoordinatorException>().having(
          (error) => error.code,
          'code',
          'capture_active',
        ),
      ),
    );
    expect(leaseService.openCalls, 0);
    expect(coordinator.protectedResource, isNull);

    await coordinator.shutdown();
    await capture.close();
  });

  test(
    'a failure before lease issuance can retry with the same coordinator',
    () async {
      final leaseService = FakeLeaseService()..failOpen = true;
      final capture = FakeCaptureMonitor();
      final coordinator = buildCoordinator(
        leaseService: leaseService,
        securityService: FakeSecurityEventService(),
        loader: FakeLoader(),
        decryptor: FakeDecryptor(
          FakeProtectedResource(mediaType: EphemeralMediaType.photo),
        ),
        temporaryStore: FakeTemporaryFileStore(),
        journal: FakeRecoveryJournal(),
        captureMonitor: capture,
        clock: FakeClock(),
        scheduler: FakeScheduler(),
      );

      await expectLater(
        coordinator.open(),
        throwsA(isA<EphemeralCoordinatorException>()),
      );
      expect(coordinator.state, isA<FailedEphemeralViewerState>());
      leaseService.failOpen = false;

      await coordinator.open();
      expect(leaseService.openCalls, 2);
      expect(coordinator.state, isA<PreparingFirstFrameEphemeralViewerState>());
      await coordinator.close();
      await coordinator.shutdown();
      await capture.close();
    },
  );
}
