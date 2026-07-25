import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/one_time_recorded_notes/one_time_recorded_notes.dart';

import 'test_support.dart';

class _FirstAudioSample extends StatefulWidget {
  const _FirstAudioSample(this.callbacks);
  final OneTimePlaybackCallbacks callbacks;

  @override
  State<_FirstAudioSample> createState() => _FirstAudioSampleState();
}

class _FirstAudioSampleState extends State<_FirstAudioSample> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.callbacks.reportFirstAudioSample());
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

void main() {
  testWidgets('mode button exposes toggle semantics and a 52pt hit target', (
    tester,
  ) async {
    var active = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Center(
            child: OneTimeModeButton(
              isActive: active,
              onPressed: () => setState(() => active = !active),
            ),
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Включить один просмотр'), findsOneWidget);
    final hitTarget = tester.getSize(
      find.byKey(const Key('one-time-mode-button-hit-target')),
    );
    expect(hitTarget.width, greaterThanOrEqualTo(44));
    await tester.tap(find.bySemanticsLabel('Включить один просмотр'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel('Один просмотр включён'), findsOneWidget);
  });

  testWidgets('tooltip is adaptive and dismisses exactly once on interaction', (
    tester,
  ) async {
    var dismissals = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(240, 480),
            textScaler: TextScaler.linear(2.2),
            disableAnimations: true,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: OneTimeModeTooltip(
              message:
                  'Получатель сможет прослушать это сообщение только один раз',
              visibleDuration: const Duration(minutes: 1),
              onDismissed: () => dismissals += 1,
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const Key('one-time-mode-tooltip'))).width,
      lessThanOrEqualTo(240),
    );
    await tester.tap(find.byKey(const Key('one-time-mode-tooltip')));
    await tester.pump();
    expect(dismissals, 1);
    await tester.pump(const Duration(minutes: 1));
    expect(dismissals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'locked controls preserve readable AX text without horizontal overflow',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(3)),
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 280,
                child: LockedRecordingControls(
                  content: const ColoredBox(color: Colors.black12),
                  status: const Text(
                    'Запись 0:08',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  cancelControl: TextButton(
                    onPressed: () {},
                    child: const Text('Отмена'),
                  ),
                  oneTimeControl: OneTimeModeButton(
                    isActive: true,
                    onPressed: () {},
                  ),
                  pauseControl: const SizedBox.square(dimension: 46),
                  sendControl: const SizedBox.square(dimension: 52),
                ),
              ),
            ),
          ),
        ),
      );

      expect(
        tester
            .getSize(find.byKey(const Key('locked-recording-controls')))
            .height,
        greaterThan(166),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sender bubble has no playable action while recipient does', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              OneTimeVoiceBubble(
                duration: const Duration(seconds: 8),
                waveform: const <double>[0.2, 0.8, 0.4],
                state: OneTimeNoteState.available,
                isOutgoing: true,
                onOpen: () => opens += 1,
              ),
              OneTimeVoiceBubble(
                duration: const Duration(seconds: 8),
                waveform: const <double>[0.2, 0.8, 0.4],
                state: OneTimeNoteState.available,
                isOutgoing: false,
                onOpen: () => opens += 1,
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      find.bySemanticsLabel(
        'Одноразовое голосовое сообщение, 8 секунд, Не открыто',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Одноразовое голосовое сообщение, 8 секунд'),
      findsOneWidget,
    );
    await tester.tap(find.byType(OneTimeVoiceBubble).first);
    expect(opens, 0);
    await tester.tap(find.byType(OneTimeVoiceBubble).last);
    expect(opens, 1);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('one-time bubbles fit a compact viewport at AX text sizes', (
    tester,
  ) async {
    Widget compactHost(Widget child) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(180, 480),
          textScaler: TextScaler.linear(3),
        ),
        child: Scaffold(body: Center(child: child)),
      ),
    );

    await tester.pumpWidget(
      compactHost(
        OneTimeVoiceBubble(
          duration: const Duration(seconds: 8),
          waveform: const <double>[0.2, 0.8, 0.4],
          state: OneTimeNoteState.delivered,
          isOutgoing: false,
          onOpen: () {},
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const Key('one-time-voice-bubble'))).width,
      lessThanOrEqualTo(148),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      compactHost(
        OneTimeVideoNoteBubble(
          duration: const Duration(seconds: 12),
          state: OneTimeNoteState.available,
          isOutgoing: false,
          onOpen: () {},
          protectedCover: const ColoredBox(color: Colors.orange),
        ),
      ),
    );
    expect(
      find.bySemanticsLabel('Одноразовое видеосообщение, 12 секунд'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.picture_in_picture), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('waveform Reduce Motion paints without particle widgets', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: SizedBox(
            width: 240,
            child: OneTimeWaveformDissolve(
              samples: <double>[0.2, 0.8, 0.5, 1],
              progress: 0.5,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'viewer keeps close action readable on compact AX Reduce Motion layout',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final capture = FakeOneTimeCaptureMonitor();
      final coordinator = OneTimeRecordedNoteCoordinator(
        messageId: 'message-ax',
        deviceId: 'device-1',
        kind: RecordedNoteKind.voice,
        duration: const Duration(seconds: 8),
        leaseManager: OneTimeNoteLeaseManager(
          service: FakeOneTimeService(),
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

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 568),
              textScaler: TextScaler.linear(3),
              disableAnimations: true,
            ),
            child: OneTimeVoiceViewer(
              coordinator: coordinator,
              waveform: const <double>[0.2, 0.8, 0.4, 0.7],
              autoOpen: false,
              rendererBuilder: (context, resource, callbacks) =>
                  const SizedBox.shrink(),
              onDismissed: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final closeSize = tester.getSize(
        find.byKey(const Key('one-time-viewer-close-delete')),
      );
      expect(closeSize.width, lessThanOrEqualTo(256));
      expect(closeSize.height, greaterThanOrEqualTo(100));
      expect(
        find.descendant(
          of: find.byType(OneTimeVoiceViewer),
          matching: find.byType(BlockSemantics),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Закрыть'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      coordinator.dispose();
      await capture.close();
    },
  );

  testWidgets(
    'voice viewer is scroll-safe in landscape at 300 percent text scale',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(568, 320));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = FakeOneTimeService()
        ..lease = testLease(messageId: 'message-landscape-ax');
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final capture = FakeOneTimeCaptureMonitor();
      final coordinator = OneTimeRecordedNoteCoordinator(
        messageId: 'message-landscape-ax',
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

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(568, 320),
              textScaler: TextScaler.linear(3),
              disableAnimations: true,
            ),
            child: OneTimeVoiceViewer(
              coordinator: coordinator,
              waveform: const <double>[0.2, 0.8, 0.4, 0.7],
              autoOpen: false,
              rendererBuilder: (context, resource, callbacks) =>
                  const SizedBox.shrink(),
              onDismissed: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(OneTimeVoiceViewer),
          matching: find.byType(BlockSemantics),
        ),
        findsOneWidget,
      );
      expect(find.text('Закрыть и удалить'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      coordinator.dispose();
      await capture.close();
    },
  );

  testWidgets('failed-before-lease action promises only to close', (
    tester,
  ) async {
    final service = FakeOneTimeService()
      ..requestError = const OneTimeNoteError('transport_failed');
    final temporaryStore = FakeEphemeralTemporaryStore();
    final fileStore = OneTimeNoteFileStore(temporaryStore);
    final capture = FakeOneTimeCaptureMonitor();
    final coordinator = OneTimeRecordedNoteCoordinator(
      messageId: 'message-offline',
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
    try {
      await coordinator.open();
    } on OneTimeNoteError {
      // The failed state is the UI input under test.
    }
    var dismissals = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: OneTimeVoiceViewer(
          coordinator: coordinator,
          waveform: const <double>[0.2, 0.8],
          autoOpen: false,
          rendererBuilder: (context, resource, callbacks) =>
              const SizedBox.shrink(),
          onDismissed: () => dismissals += 1,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Для открытия требуется подключение'), findsOneWidget);
    expect(find.bySemanticsLabel('Закрыть'), findsOneWidget);
    expect(find.bySemanticsLabel('Закрыть и удалить'), findsNothing);
    await tester.tap(find.byKey(const Key('one-time-viewer-close-delete')));
    await tester.pump();
    expect(dismissals, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    coordinator.dispose();
    await capture.close();
  });

  testWidgets(
    'voice viewer starts only from first sample and has no replay UI',
    (tester) async {
      final service = FakeOneTimeService();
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
      await coordinator.open();
      var dismissed = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: OneTimeVoiceViewer(
            coordinator: coordinator,
            waveform: const <double>[0.2, 0.8, 0.4, 0.7],
            autoOpen: false,
            rendererBuilder: (context, resource, callbacks) =>
                _FirstAudioSample(callbacks),
            onDismissed: () => dismissed += 1,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(service.startCalls, 0);
      expect(
        coordinator.state.phase,
        OneTimeRecordedNoteFlowPhase.preparingPlayback,
      );
      expect(
        find.text('Это сообщение можно прослушать только один раз'),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 780));
      await tester.pump();
      expect(service.startCalls, 1);
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.playing);
      expect(find.byType(Slider), findsNothing);
      expect(find.byIcon(Icons.pause), findsNothing);
      expect(find.byIcon(Icons.picture_in_picture), findsNothing);

      await tester.tap(find.byKey(const Key('one-time-viewer-close-delete')));
      await tester.pump();
      await tester.pump();
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.deleted);
      expect(dismissed, 1);
      coordinator.dispose();
    },
  );

  testWidgets(
    'inactive lifecycle immediately removes clear surface and consumes',
    (tester) async {
      final consumeGate = Completer<void>();
      final service = FakeOneTimeService()..consumeGate = consumeGate;
      final temporaryStore = FakeEphemeralTemporaryStore();
      final fileStore = OneTimeNoteFileStore(temporaryStore);
      final capture = FakeOneTimeCaptureMonitor();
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

      await tester.pumpWidget(
        MaterialApp(
          home: OneTimeVoiceViewer(
            coordinator: coordinator,
            waveform: const <double>[0.2, 0.8, 0.4, 0.7],
            autoOpen: false,
            rendererBuilder: (context, resource, callbacks) =>
                _FirstAudioSample(callbacks),
            onDismissed: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        coordinator.state.phase,
        OneTimeRecordedNoteFlowPhase.preparingPlayback,
      );
      expect(service.startCalls, 0);
      expect(find.byType(_FirstAudioSample), findsNothing);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();

      expect(coordinator.clearContentVisible, isFalse);
      expect(coordinator.protectedResource, isNull);
      expect(find.byType(_FirstAudioSample), findsNothing);
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.consuming);
      expect(
        service.consumeReasons.single,
        OneTimeConsumptionReason.applicationBackgrounded,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(service.startCalls, 0);
      expect(find.byType(_FirstAudioSample), findsNothing);

      consumeGate.complete();
      await tester.pump();
      await tester.pump();
      expect(coordinator.state.phase, OneTimeRecordedNoteFlowPhase.deleted);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      coordinator.dispose();
      await capture.close();
    },
  );
}
