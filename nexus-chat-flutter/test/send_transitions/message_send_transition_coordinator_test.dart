import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/send_transitions/send_transitions.dart';

void main() {
  test('network acknowledgements never regress terminal or upload state', () {
    final coordinator = MessageSendTransitionCoordinator();
    addTearDown(coordinator.dispose);

    coordinator.markUploading('media', 0.72);
    coordinator.markUploading('media', 0.31);
    coordinator.markAwaitingServer('media');
    expect(coordinator.stateFor('media'), const OutgoingMessageUploading(0.72));

    coordinator.markDelivered('media');
    coordinator.markFailed(
      'media',
      const SendFailure(code: 'late_error', message: 'late error'),
    );
    expect(coordinator.stateFor('media'), const OutgoingMessageDelivered());

    coordinator.markRead('media');
    coordinator.markDelivered('media');
    expect(coordinator.stateFor('media'), const OutgoingMessageRead());

    coordinator.markFailed(
      'retry',
      const SendFailure(code: 'offline', message: 'offline'),
    );
    coordinator.markAwaitingServer('retry');
    expect(
      coordinator.stateFor('retry'),
      const OutgoingMessageAwaitingServer(),
    );
  });

  testWidgets('optimistic destination receives one shared-element handoff', (
    tester,
  ) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final analytics = <MessageSendTransitionAnalyticsEvent>[];
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
      analytics: analytics.add,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-1',
        content: MessageTransitionContent.text,
        duration: const Duration(milliseconds: 80),
        springResponse: 0.1,
        onReserveDestination: () =>
            harnessKey.currentState!.reserveDestination('local-1'),
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );
    coordinator.markDelivered('local-1');
    final result = await _pumpUntilComplete(tester, handle.completed);
    await tester.pump();

    expect(result.outcome, MessageSendTransitionOutcome.completed);
    expect(snapshots.captureCount, 1);
    expect(snapshots.releaseCount, 1);
    expect(snapshots.capturedSnapshot, isNull);
    expect(coordinator.debugRetainedPixelSnapshotCount, 0);
    expect(harnessKey.currentState!.sourceCleared, isTrue);
    expect(destinationRegistry.isHidden('local-1'), isFalse);
    expect(coordinator.stateFor('local-1'), const OutgoingMessageDelivered());
    expect(find.byType(NexusMessageTransitionOverlay), findsNothing);
    expect(
      analytics.map((event) => event.kind),
      containsAllInOrder([
        MessageSendTransitionAnalyticsKind.preparationStarted,
        MessageSendTransitionAnalyticsKind.sourceCaptured,
        MessageSendTransitionAnalyticsKind.animationStarted,
        MessageSendTransitionAnalyticsKind.animationCompleted,
      ]),
    );
  });

  testWidgets('Reduce Motion skips the snapshot and fades the real bubble', (
    tester,
  ) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-reduced',
        content: MessageTransitionContent.photo,
        reduceMotion: true,
        onReserveDestination: () =>
            harnessKey.currentState!.reserveDestination('local-reduced'),
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );
    final result = await _pumpUntilComplete(tester, handle.completed);

    expect(result.outcome, MessageSendTransitionOutcome.completed);
    expect(snapshots.captureCount, 0);
    expect(
      destinationRegistry.presentationFor('local-reduced'),
      const MessageDestinationPresentation.visible(),
    );
  });

  testWidgets('none policy never invokes pixel provider and flies safe UI', (
    tester,
  ) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-no-snapshot',
        content: MessageTransitionContent.photo,
        snapshotPolicy: MessageTransitionSnapshotPolicy.none,
        springResponse: 0.5,
        onReserveDestination: () =>
            harnessKey.currentState!.reserveDestination('local-no-snapshot'),
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );

    for (
      var frame = 0;
      frame < 30 &&
          find.byType(MessageTransitionSafePlaceholder).evaluate().isEmpty;
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(snapshots.captureCount, 0);
    expect(snapshots.releaseCount, 0);
    expect(coordinator.debugRetainedPixelSnapshotCount, 0);
    expect(find.byType(MessageTransitionSafePlaceholder), findsOneWidget);

    handle.cancel();
    final result = await handle.completed;
    expect(result.outcome, MessageSendTransitionOutcome.cancelled);
    expect(coordinator.debugRetainedPixelSnapshotCount, 0);
  });

  testWidgets('protected policy retains no clear source image', (tester) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-protected',
        content: MessageTransitionContent.video,
        snapshotPolicy: MessageTransitionSnapshotPolicy.protectedBlurred,
        protectedPlaceholder: MessageTransitionProtectedPlaceholder(
          backgroundColor: Color(0xFF111217),
          accentColor: Color(0xFF7DA9FF),
        ),
        springResponse: 0.5,
        onReserveDestination: () =>
            harnessKey.currentState!.reserveDestination('local-protected'),
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );

    for (
      var frame = 0;
      frame < 30 &&
          find.byType(MessageTransitionSafePlaceholder).evaluate().isEmpty;
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(coordinator.debugRetainedPixelSnapshotCount, 0);
    }

    expect(snapshots.captureCount, 0);
    expect(snapshots.capturedSnapshot, isNull);
    expect(coordinator.debugRetainedPixelSnapshotCount, 0);
    expect(find.byType(MessageTransitionSafePlaceholder), findsOneWidget);

    final result = await _pumpUntilComplete(tester, handle.completed);
    expect(result.outcome, MessageSendTransitionOutcome.completed);
    expect(snapshots.releaseCount, 0);
    expect(coordinator.debugRetainedPixelSnapshotCount, 0);
  });

  testWidgets('cancellation releases a normal snapshot immediately', (
    tester,
  ) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-cancel-release',
        content: MessageTransitionContent.photo,
        springResponse: 1,
        onReserveDestination: () =>
            harnessKey.currentState!.reserveDestination('local-cancel-release'),
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );
    for (
      var frame = 0;
      frame < 30 && coordinator.debugRetainedPixelSnapshotCount == 0;
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(coordinator.debugRetainedPixelSnapshotCount, 1);
    expect(snapshots.capturedSnapshot, isNotNull);

    handle.cancel();

    expect(snapshots.releaseCount, 1);
    expect(snapshots.capturedSnapshot, isNull);
    expect(coordinator.debugRetainedPixelSnapshotCount, 0);
    expect(
      (await handle.completed).outcome,
      MessageSendTransitionOutcome.cancelled,
    );
    await tester.pump();
  });

  testWidgets('missing destination geometry uses a bounded fallback', (
    tester,
  ) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final analytics = <MessageSendTransitionAnalyticsEvent>[];
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
      analytics: analytics.add,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-fallback',
        content: MessageTransitionContent.file,
        duration: const Duration(milliseconds: 48),
        geometryTimeout: Duration.zero,
        onReserveDestination: () {},
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );
    final result = await _pumpUntilComplete(tester, handle.completed);

    expect(result.outcome, MessageSendTransitionOutcome.fallback);
    expect(result.reason, 'destination_geometry_timeout');
    expect(
      analytics.where(
        (event) =>
            event.kind == MessageSendTransitionAnalyticsKind.geometryTimeout,
      ),
      hasLength(1),
    );
    expect(
      analytics.where(
        (event) =>
            event.kind == MessageSendTransitionAnalyticsKind.fallbackUsed,
      ),
      hasLength(1),
    );
  });

  testWidgets('forget waits for an active visual handoff to finish', (
    tester,
  ) async {
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    final snapshots = _FakeSnapshotProvider();
    final coordinator = MessageSendTransitionCoordinator(
      sourceRegistry: sourceRegistry,
      destinationRegistry: destinationRegistry,
      snapshotProvider: snapshots,
    );
    addTearDown(() {
      coordinator.dispose();
      sourceRegistry.dispose();
      destinationRegistry.dispose();
      snapshots.dispose();
    });
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );

    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-forget',
        content: MessageTransitionContent.text,
        duration: const Duration(milliseconds: 48),
        onReserveDestination: () =>
            harnessKey.currentState!.reserveDestination('local-forget'),
        onSourceCaptured: harnessKey.currentState!.clearSource,
      ),
    );
    coordinator.markDelivered('local-forget');

    expect(coordinator.forget('local-forget'), isFalse);
    await _pumpUntilComplete(tester, handle.completed);
    expect(coordinator.stateFor('local-forget'), const OutgoingMessageDraft());
  });

  testWidgets('dispose settles an in-flight transition without late access', (
    tester,
  ) async {
    final harnessKey = GlobalKey<_TransitionHarnessState>();
    final sourceRegistry = MessageSourceGeometryRegistry();
    final destinationRegistry = MessageDestinationGeometryRegistry();
    await tester.pumpWidget(
      _TransitionHarness(
        key: harnessKey,
        sourceRegistry: sourceRegistry,
        destinationRegistry: destinationRegistry,
      ),
    );
    final coordinator = MessageSendTransitionCoordinator();
    final handle = coordinator.begin(
      harnessKey.currentState!.transitionContext,
      MessageSendTransitionRequest(
        sourceId: 'composer',
        clientMessageId: 'local-dispose',
        content: MessageTransitionContent.text,
        onReserveDestination: () async {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        },
      ),
    );

    coordinator.dispose();

    expect(
      (await handle.completed).outcome,
      MessageSendTransitionOutcome.cancelled,
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.takeException(), isNull);
    sourceRegistry.dispose();
    destinationRegistry.dispose();
  });
}

Future<MessageSendTransitionResult> _pumpUntilComplete(
  WidgetTester tester,
  Future<MessageSendTransitionResult> future,
) async {
  MessageSendTransitionResult? result;
  Object? error;
  future.then(
    (value) => result = value,
    onError: (Object value) => error = value,
  );
  for (var frame = 0; frame < 120 && result == null && error == null; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (error != null) throw error!;
  expect(result, isNotNull, reason: 'transition did not settle in 120 frames');
  return result!;
}

class _TransitionHarness extends StatefulWidget {
  const _TransitionHarness({
    super.key,
    required this.sourceRegistry,
    required this.destinationRegistry,
  });

  final MessageSourceGeometryRegistry sourceRegistry;
  final MessageDestinationGeometryRegistry destinationRegistry;

  @override
  State<_TransitionHarness> createState() => _TransitionHarnessState();
}

class _TransitionHarnessState extends State<_TransitionHarness> {
  bool showDestination = false;
  bool sourceCleared = false;
  String? destinationId;
  late BuildContext transitionContext;

  void reserveDestination(String clientMessageId) {
    setState(() {
      destinationId = clientMessageId;
      showDestination = true;
    });
  }

  void clearSource() => setState(() => sourceCleared = true);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            transitionContext = context;
            return Stack(
              children: [
                if (showDestination && destinationId != null)
                  Align(
                    alignment: Alignment.topRight,
                    child: MessageTransitionDestination(
                      clientMessageId: destinationId!,
                      registry: widget.destinationRegistry,
                      child: const ColoredBox(
                        color: Colors.blue,
                        child: SizedBox(width: 156, height: 64),
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: MessageTransitionSource(
                    sourceId: 'composer',
                    registry: widget.sourceRegistry,
                    child: SizedBox(
                      width: 210,
                      height: 48,
                      child: ColoredBox(
                        color: sourceCleared ? Colors.transparent : Colors.grey,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FakeSnapshotProvider implements MessageTransitionSnapshotProvider {
  int captureCount = 0;
  int releaseCount = 0;
  bool disposed = false;
  MessageTransitionSnapshot? capturedSnapshot;

  @override
  Future<MessageTransitionSnapshot?> capture({
    required String captureId,
    required String sourceId,
    required MessageSourceGeometryRegistry sourceRegistry,
    required double devicePixelRatio,
  }) async {
    captureCount++;
    return capturedSnapshot = MessageTransitionSnapshot.widget(
      logicalSize: const Size(210, 48),
      // Intentionally clear/red: protected tests prove this path is never
      // reached, rather than merely obscuring an already-retained source.
      builder: (_) => const ColoredBox(color: Colors.red),
    );
  }

  @override
  void release(String captureId) {
    releaseCount++;
    capturedSnapshot?.dispose();
    capturedSnapshot = null;
  }

  @override
  void dispose() {
    disposed = true;
    capturedSnapshot?.dispose();
    capturedSnapshot = null;
  }
}
