import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/integration/nexus_resource_coordinator.dart';
import 'package:nexus_chat/nexus_system/nexus_system.dart';

void main() {
  test('partial rendering updates preserve the resource environment', () async {
    final resources = NexusResourceCoordinator();
    final controller = NexusSystemController(resources: resources);
    addTearDown(() {
      controller.dispose();
      resources.dispose();
    });

    controller.updateRenderingEnvironment(
      lowPowerMode: true,
      thermalState: NexusThermalState.serious,
    );
    await Future<void>.delayed(Duration.zero);
    controller.updateRenderingEnvironment(reduceTransparency: true);
    await Future<void>.delayed(Duration.zero);

    expect(resources.snapshot.value.lowPowerMode, isTrue);
    expect(resources.snapshot.value.thermallyConstrained, isTrue);
    expect(controller.glassBudget.quality, NexusGlassQuality.solid);
  });

  testWidgets('bound overlays follow z-order and interaction revocation', (
    tester,
  ) async {
    final controller = NexusSystemController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: NexusSystemHost(
          controller: controller,
          child: const Text('content', textDirection: TextDirection.ltr),
        ),
      ),
    );

    final viewer = await controller.showOverlay(
      id: 'viewer',
      layer: NexusOverlayLayer.storyHeroTransition,
      activity: NexusActivity.storyViewer,
      opaqueForAccessibility: true,
      builder: (_) => const Text('viewer', textDirection: TextDirection.ltr),
    );
    final tray = await controller.showOverlay(
      id: 'tray',
      layer: NexusOverlayLayer.reactionPicker,
      activity: NexusActivity.storyReactionPicker,
      builder: (_) => const Text('tray', textDirection: TextDirection.ltr),
    );
    await tester.pump();

    expect(viewer?.isActive, isTrue);
    expect(tray?.isActive, isTrue);
    expect(find.text('viewer'), findsOneWidget);
    expect(find.text('tray'), findsOneWidget);

    final alert = await controller.showOverlay(
      id: 'alert',
      layer: NexusOverlayLayer.alert,
      activity: NexusActivity.alert,
      builder: (_) => const Text('alert', textDirection: TextDirection.ltr),
    );
    await tester.pump();

    expect(alert?.isActive, isTrue);
    expect(find.text('viewer'), findsOneWidget);
    expect(find.text('tray'), findsNothing);
    expect(find.text('alert'), findsOneWidget);

    final critical = await controller.showOverlay(
      id: 'critical',
      layer: NexusOverlayLayer.systemCritical,
      activity: NexusActivity.criticalModal,
      builder: (_) => const Text('critical', textDirection: TextDirection.ltr),
    );
    await tester.pump();

    expect(critical?.isActive, isTrue);
    expect(find.text('viewer'), findsNothing);
    expect(find.text('alert'), findsNothing);
    expect(find.text('critical'), findsOneWidget);
  });

  test(
    'memory warning notifies caches and clears optional geometry/glass',
    () async {
      final controller = NexusSystemController();
      addTearDown(controller.dispose);
      var warningCount = 0;
      controller.registerMemoryPressureHandler(() => warningCount++);
      controller.geometry.update(
        kind: NexusGeometryKind.storyAvatar,
        id: 'story-owner',
        frame: const Rect.fromLTWH(1, 2, 44, 44),
        owner: Object(),
      );
      final glass = controller.glassBudget.acquire(
        id: 'story-controls',
        containerId: 'story-viewer',
      );

      await controller.handleMemoryPressure();

      expect(warningCount, 1);
      expect(controller.geometry.count, 0);
      expect(controller.glassBudget.snapshot.controls, 0);
      expect(glass.granted, isTrue);
    },
  );

  testWidgets('scope exposes the shared controller without resizing content', (
    tester,
  ) async {
    final controller = NexusSystemController();
    addTearDown(controller.dispose);
    NexusSystemController? found;

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 240,
            height: 320,
            child: NexusSystemHost(
              controller: controller,
              child: Builder(
                builder: (context) {
                  found = NexusSystemScope.of(context);
                  return const SizedBox.expand(key: Key('content-size'));
                },
              ),
            ),
          ),
        ),
      ),
    );

    expect(found, same(controller));
    expect(
      tester.getSize(find.byKey(const Key('content-size'))),
      const Size(240, 320),
    );
  });

  testWidgets(
    'system rendering environment reaches production glass controls',
    (tester) async {
      final controller = NexusSystemController();
      addTearDown(controller.dispose);
      NexusGlassEnvironmentData? environment;

      await tester.pumpWidget(
        MaterialApp(
          home: NexusSystemHost(
            controller: controller,
            child: Builder(
              builder: (context) {
                environment = NexusGlassEnvironment.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(environment?.lowPowerMode, isFalse);
      expect(environment?.reduceTransparency, isFalse);

      controller.updateRenderingEnvironment(lowPowerMode: true);
      await tester.pump();
      expect(environment?.lowPowerMode, isTrue);

      controller.updateRenderingEnvironment(reduceTransparency: true);
      await tester.pump();
      expect(environment?.reduceTransparency, isTrue);
    },
  );

  test(
    'process arbiter remains usable after a system runtime is disposed',
    () async {
      final interactions = NexusInteractionCoordinator.instance;
      final controller = NexusSystemController(interactions: interactions);
      controller.dispose();

      final permit = await interactions.request(
        NexusActivity.messageSwipeReply,
      );

      expect(permit.granted, isTrue);
      await permit.release();
    },
  );
}
