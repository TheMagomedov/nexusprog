import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/send_transitions/send_transitions.dart';

void main() {
  testWidgets('100 progress ticks do not rebuild destination bubble content', (
    tester,
  ) async {
    final registry = MessageDestinationGeometryRegistry();
    addTearDown(registry.dispose);
    registry.reserve('stable-client-id');
    var bubbleBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTransitionDestination(
            clientMessageId: 'stable-client-id',
            registry: registry,
            child: Builder(
              builder: (_) {
                bubbleBuilds++;
                return const SizedBox(width: 180, height: 72);
              },
            ),
          ),
        ),
      ),
    );
    expect(bubbleBuilds, 1);

    for (var tick = 0; tick <= 100; tick++) {
      registry.setRevealProgress('stable-client-id', tick / 100);
      await tester.pump(const Duration(milliseconds: 8));
    }

    expect(bubbleBuilds, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('three flights share one non-interactive root overlay', (
    tester,
  ) async {
    BuildContext? hostContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            hostContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );
    final controller = NexusMessageTransitionOverlayController();
    addTearDown(controller.dispose);
    final overlay = Overlay.of(hostContext!, rootOverlay: true);
    final futures = <Future<NexusMessageTransitionFlightResult>>[];

    for (var index = 0; index < 3; index++) {
      futures.add(
        controller.present(
          overlay,
          NexusMessageTransitionFlightSpec(
            clientMessageId: 'flight-$index',
            content: MessageTransitionContent.text,
            source: Rect.fromLTWH(24, 700.0 - index * 4, 180, 48),
            destination: Rect.fromLTWH(190, 480.0 - index * 80, 170, 64),
            snapshot: MessageTransitionSnapshot.widget(
              logicalSize: const Size(180, 48),
              builder: (_) => const ColoredBox(color: Colors.blue),
            ),
            duration: const Duration(milliseconds: 80),
            springResponse: 0.1,
            springDampingFraction: 0.9,
            sourceCornerRadius: 22,
            destinationCornerRadius: 16,
            onProgress: (_) {},
          ),
        ),
      );
    }
    await tester.pump();

    expect(controller.activeCount, 3);
    expect(find.byType(NexusMessageTransitionOverlay), findsOneWidget);
    expect(find.byType(IgnorePointer), findsWidgets);

    for (var frame = 0; frame < 120 && controller.activeCount > 0; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await Future.wait(futures);
    await tester.pump();

    expect(controller.activeCount, 0);
    expect(find.byType(NexusMessageTransitionOverlay), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
}
