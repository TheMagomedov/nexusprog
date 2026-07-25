import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';

import 'test_support.dart';

class _FirstFrameWidget extends StatefulWidget {
  const _FirstFrameWidget({required this.onFirstFrame});
  final VoidCallback onFirstFrame;

  @override
  State<_FirstFrameWidget> createState() => _FirstFrameWidgetState();
}

class _FirstFrameWidgetState extends State<_FirstFrameWidget> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onFirstFrame();
    });
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(
    key: Key('injected-photo-renderer'),
    color: Color(0xFF102030),
  );
}

final class _BlockingSecurityService
    implements EphemeralMediaSecurityEventService {
  final Completer<void> completer = Completer<void>();

  @override
  Future<void> recordSecurityEvent({
    required String messageId,
    required String leaseId,
    required EphemeralSecurityEventType type,
    required DateTime occurredAt,
    required String idempotencyKey,
  }) => completer.future;
}

void main() {
  testWidgets('protected bubble never builds a clear image or caption', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EphemeralMediaBubble(
            mediaType: EphemeralMediaType.photo,
            policy: const ViewOnceEphemeralPolicy(),
            state: const UnopenedEphemeralMessageState(),
            isOutgoing: false,
            onOpen: () => taps += 1,
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.byType(RawImage), findsNothing);
    expect(find.text('Фото'), findsOneWidget);
    expect(find.textContaining('secret caption'), findsNothing);
    expect(
      find.bySemanticsLabel(
        'Исчезающее фото, один просмотр, Не открыто, '
        'Дважды нажмите, чтобы открыть',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(EphemeralMediaBubble));
    expect(taps, 1);
  });

  testWidgets('bubble explains fail-closed runtime without claiming an open', (
    tester,
  ) async {
    var explanations = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EphemeralMediaBubble(
            mediaType: EphemeralMediaType.video,
            policy: TimedEphemeralPolicy(10),
            state: const UnopenedEphemeralMessageState(),
            isOutgoing: false,
            unavailableLabel: 'Защищённый просмотр сейчас недоступен',
            onUnavailable: () => explanations += 1,
          ),
        ),
      ),
    );

    expect(find.byType(Image), findsNothing);
    expect(find.byType(RawImage), findsNothing);
    expect(find.text('Защищённый просмотр сейчас недоступен'), findsOneWidget);
    expect(find.text('Дважды нажмите, чтобы открыть'), findsNothing);
    await tester.tap(find.byType(EphemeralMediaBubble));
    expect(explanations, 1);
  });

  testWidgets(
    'timer picker is configurable and states capture limits honestly',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      EphemeralMediaPolicy? confirmed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EphemeralTimerPicker(
              availableSeconds: const <int>[5, 1, 3, 3],
              initialPolicy: const ViewOnceEphemeralPolicy(),
              onConfirm: (policy) => confirmed = policy,
              onCancel: () {},
            ),
          ),
        ),
      );

      expect(
        find.textContaining('не может полностью предотвратить'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('ephemeral-policy-3')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('ephemeral-policy-confirm')));
      expect(confirmed, TimedEphemeralPolicy(3));
      expect(find.byKey(const Key('ephemeral-policy-3')), findsOneWidget);
    },
  );

  testWidgets('viewer renders only injected protected resource after open', (
    tester,
  ) async {
    final leaseService = FakeLeaseService();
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
    var dismissed = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: EphemeralMediaViewer(
          coordinator: coordinator,
          senderName: 'Иван',
          autoOpen: false,
          photoRenderer: (context, resource, firstFrame) =>
              _FirstFrameWidget(onFirstFrame: firstFrame),
          videoRenderer: (context, resource, firstFrame) =>
              _FirstFrameWidget(onFirstFrame: firstFrame),
          onDismissed: () => dismissed += 1,
          caption: EphemeralCaptionDocument(plainText: 'protected caption'),
          captionPlacement: EphemeralCaptionPlacement.above,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('injected-photo-renderer')), findsOneWidget);
    expect(find.text('protected caption'), findsOneWidget);
    expect(coordinator.state, isA<ViewingEphemeralViewerState>());
    expect(leaseService.viewStartedCalls, 1);

    await tester.tap(find.byKey(const Key('ephemeral-viewer-close')));
    await tester.pump();
    await coordinator.consume(EphemeralConsumeReason.viewerClosed);
    await tester.pump();
    await tester.pump();
    expect(dismissed, 1);

    await coordinator.shutdown();
    await capture.close();
  });

  testWidgets('capture state replaces renderer with an opaque overlay', (
    tester,
  ) async {
    final leaseService = FakeLeaseService();
    final capture = FakeCaptureMonitor();
    final security = _BlockingSecurityService();
    final coordinator = buildCoordinator(
      leaseService: leaseService,
      securityService: security,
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
    await tester.pumpWidget(
      MaterialApp(
        home: EphemeralMediaViewer(
          coordinator: coordinator,
          senderName: 'Иван',
          autoOpen: false,
          photoRenderer: (context, resource, firstFrame) => const ColoredBox(
            key: Key('injected-photo-renderer'),
            color: Color(0xFF102030),
          ),
          videoRenderer: (context, resource, firstFrame) => const ColoredBox(
            key: Key('injected-video-renderer'),
            color: Color(0xFF102030),
          ),
          onDismissed: () {},
        ),
      ),
    );
    await tester.pump();
    capture.emit(ScreenCaptureEventType.captureStarted);
    await tester.pump();

    expect(find.byKey(const Key('ephemeral-capture-overlay')), findsOneWidget);
    expect(find.byKey(const Key('injected-photo-renderer')), findsNothing);
    expect(
      find.text('Просмотр недоступен во время записи экрана'),
      findsOneWidget,
    );

    security.completer.complete();
    await tester.pump();
    await tester.pump();
    await coordinator.consume(EphemeralConsumeReason.screenCapture);
    await coordinator.shutdown();
    await capture.close();
  });

  testWidgets('Reduce Motion uses fade/scale instead of particle dissolve', (
    tester,
  ) async {
    final dissolveGate = Completer<void>();
    final capture = FakeCaptureMonitor();
    final coordinator = buildCoordinator(
      leaseService: FakeLeaseService(),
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
      protectedDissolveDuration: const Duration(milliseconds: 450),
      delay: (_) => dissolveGate.future,
    );
    await coordinator.open();
    await coordinator.firstFramePresented();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: EphemeralMediaViewer(
            coordinator: coordinator,
            senderName: 'Иван',
            autoOpen: false,
            photoRenderer: (context, resource, firstFrame) => const SizedBox(),
            videoRenderer: (context, resource, firstFrame) => const SizedBox(),
            onDismissed: () {},
          ),
        ),
      ),
    );

    unawaited(coordinator.close());
    await tester.pump();
    expect(
      find.byKey(const Key('ephemeral-reduced-motion-dissolve')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('ephemeral-protected-dissolve')), findsNothing);

    dissolveGate.complete();
    await tester.pump();
    await tester.pump();
    await coordinator.shutdown();
    await capture.close();
  });
}
