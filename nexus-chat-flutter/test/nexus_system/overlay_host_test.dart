import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/overlay_host.dart';

void main() {
  test('message feature overlays keep the security-critical z-order', () {
    const ordered = <NexusOverlayLayer>[
      NexusOverlayLayer.background,
      NexusOverlayLayer.messageList,
      NexusOverlayLayer.threadSummary,
      NexusOverlayLayer.transferProgress,
      NexusOverlayLayer.readReceiptHighlight,
      NexusOverlayLayer.replySwipeControl,
      NexusOverlayLayer.replyTransition,
      NexusOverlayLayer.dustDeletion,
      NexusOverlayLayer.sendTransition,
      NexusOverlayLayer.forwardTransition,
      NexusOverlayLayer.composer,
      NexusOverlayLayer.mediaEditor,
      NexusOverlayLayer.fullscreenVideo,
      NexusOverlayLayer.ephemeralTimerSelector,
      NexusOverlayLayer.protectedViewer,
      NexusOverlayLayer.oneTimeViewer,
      NexusOverlayLayer.readReceiptSheet,
      NexusOverlayLayer.alert,
    ];
    for (var index = 1; index < ordered.length; index++) {
      expect(ordered[index].zIndex, greaterThan(ordered[index - 1].zIndex));
    }
  });

  test('controller returns overlays in stable z-order', () {
    final controller = NexusOverlayController();
    controller.show(
      NexusOverlaySpec(
        id: 'menu',
        layer: NexusOverlayLayer.contextMenu,
        builder: (_) => const SizedBox(),
      ),
    );
    controller.show(
      NexusOverlaySpec(
        id: 'hero',
        layer: NexusOverlayLayer.storyHeroTransition,
        builder: (_) => const SizedBox(),
      ),
    );
    controller.show(
      NexusOverlaySpec(
        id: 'alert',
        layer: NexusOverlayLayer.alert,
        builder: (_) => const SizedBox(),
      ),
    );

    expect(controller.entries.map((entry) => entry.id), [
      'hero',
      'menu',
      'alert',
    ]);
  });

  test('same-layer overlays follow presentation order and replace cleanly', () {
    final controller = NexusOverlayController();
    var firstDismissals = 0;
    controller.show(
      NexusOverlaySpec(
        id: 'first',
        layer: NexusOverlayLayer.alert,
        builder: (_) => const SizedBox(),
        onDismiss: () => firstDismissals++,
      ),
    );
    controller.show(
      NexusOverlaySpec(
        id: 'second',
        layer: NexusOverlayLayer.alert,
        builder: (_) => const SizedBox(),
      ),
    );

    expect(controller.entries.map((entry) => entry.id), ['first', 'second']);
    expect(controller.topmost?.id, 'second');

    controller.show(
      NexusOverlaySpec(
        id: 'first',
        layer: NexusOverlayLayer.alert,
        builder: (_) => const SizedBox(),
      ),
    );

    expect(firstDismissals, 1);
    expect(controller.entries.map((entry) => entry.id), ['second', 'first']);
    expect(controller.topmost?.id, 'first');
  });

  test('workspace layers follow the production modal order', () {
    const ordered = <NexusOverlayLayer>[
      NexusOverlayLayer.composer,
      NexusOverlayLayer.bottomTabBar,
      NexusOverlayLayer.twitchMiniPlayer,
      NexusOverlayLayer.chatPeek,
      NexusOverlayLayer.messageEditOverlay,
      NexusOverlayLayer.quickForwardSheet,
      NexusOverlayLayer.fullForwardPreview,
      NexusOverlayLayer.threadScreen,
      NexusOverlayLayer.scheduledMessageSheet,
      NexusOverlayLayer.attachmentSheet,
      NexusOverlayLayer.browserWorkspace,
      NexusOverlayLayer.browserTabSwitcher,
      NexusOverlayLayer.quickViewMenu,
      NexusOverlayLayer.documentPasswordSheet,
      NexusOverlayLayer.twitchFullscreenViewer,
      NexusOverlayLayer.notificationSheet,
      NexusOverlayLayer.alert,
    ];
    // The existing tab bar keeps its widget geometry. This assertion only
    // documents which fullscreen controls cover it.
    final sorted = [...ordered]..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    expect(sorted, ordered);
  });

  testWidgets('fullscreen overlay does not resize existing bottom menu', (
    tester,
  ) async {
    final controller = NexusOverlayController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 390,
          height: 844,
          child: NexusOverlayHost(
            controller: controller,
            layers: const [
              NexusLayerChild(
                id: 'content',
                layer: NexusOverlayLayer.screenContent,
                child: ColoredBox(color: Colors.black),
              ),
              NexusLayerChild(
                id: 'tabs',
                layer: NexusOverlayLayer.bottomTabBar,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    key: ValueKey('tabs'),
                    width: double.infinity,
                    height: 78,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final before = tester.getSize(find.byKey(const ValueKey('tabs')));

    controller.show(
      NexusOverlaySpec(
        id: 'story',
        layer: NexusOverlayLayer.storyHeroTransition,
        opaqueForAccessibility: true,
        builder: (_) => const ColoredBox(color: Colors.black),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byKey(const ValueKey('tabs'))), before);
    expect(before.height, 78);
  });

  testWidgets('opaque overlay blocks hidden background interaction', (
    tester,
  ) async {
    final controller = NexusOverlayController();
    var backgroundTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: NexusOverlayHost(
          controller: controller,
          layers: [
            NexusLayerChild(
              id: 'content',
              layer: NexusOverlayLayer.screenContent,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => backgroundTaps++,
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
      ),
    );

    controller.show(
      NexusOverlaySpec(
        id: 'modal',
        layer: NexusOverlayLayer.alert,
        opaqueForAccessibility: true,
        builder: (_) => const Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: 80, height: 80),
        ),
      ),
    );
    await tester.pump();
    await tester.tapAt(const Offset(200, 500));

    expect(backgroundTaps, 0);
  });
}
