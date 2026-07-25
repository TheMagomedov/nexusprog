import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/interaction_coordinator.dart';

void main() {
  test('critical modal revokes lower-priority activities', () async {
    final coordinator = NexusInteractionCoordinator();
    final viewer = await coordinator.request(NexusActivity.storyViewer);
    expect(viewer.granted, isTrue);

    final critical = await coordinator.request(NexusActivity.criticalModal);

    expect(critical.granted, isTrue);
    expect(viewer.revoked.value, isTrue);
    expect(coordinator.snapshot.value.active, {NexusActivity.criticalModal});
  });

  test('selection blocks story rail gestures', () async {
    final coordinator = NexusInteractionCoordinator();
    final selection = await coordinator.request(
      NexusActivity.messageTextSelection,
    );
    final rail = await coordinator.request(NexusActivity.storyRailInteraction);

    expect(selection.granted, isTrue);
    expect(rail.granted, isFalse);
    expect(rail.denialReason, contains('messageTextSelection'));
  });

  test('story reaction tray requires and coexists with viewer', () async {
    final coordinator = NexusInteractionCoordinator();
    final earlyTray = await coordinator.request(
      NexusActivity.storyReactionPicker,
    );
    expect(earlyTray.granted, isFalse);

    final viewer = await coordinator.request(NexusActivity.storyViewer);
    final tray = await coordinator.request(NexusActivity.storyReactionPicker);

    expect(viewer.granted, isTrue);
    expect(tray.granted, isTrue);
  });

  test('story reply may coordinate its keyboard transition', () async {
    final coordinator = NexusInteractionCoordinator();
    await coordinator.request(NexusActivity.storyViewer);
    final reply = await coordinator.request(NexusActivity.storyReply);
    final keyboard = await coordinator.request(
      NexusActivity.keyboardTransition,
    );

    expect(reply.granted, isTrue);
    expect(keyboard.granted, isTrue);
  });

  test('closing story viewer revokes viewer-owned interactions', () async {
    final coordinator = NexusInteractionCoordinator();
    final viewer = await coordinator.request(NexusActivity.storyViewer);
    final tray = await coordinator.request(NexusActivity.storyReactionPicker);

    await viewer.release();

    expect(tray.revoked.value, isTrue);
    expect(coordinator.snapshot.value.active, isEmpty);
  });

  test('reaction picker and story reply cannot overlap', () async {
    final coordinator = NexusInteractionCoordinator();
    await coordinator.request(NexusActivity.storyViewer);
    await coordinator.request(NexusActivity.storyReactionPicker);

    final reply = await coordinator.request(NexusActivity.storyReply);

    expect(reply.granted, isFalse);
    expect(reply.denialReason, contains('storyReactionPicker'));
  });

  test('reply navigation closes context menu before acquiring', () async {
    final coordinator = NexusInteractionCoordinator();
    final menu = await coordinator.request(NexusActivity.messageContextMenu);
    final navigation = await coordinator.request(NexusActivity.replyNavigation);

    expect(navigation.granted, isTrue);
    expect(menu.revoked.value, isTrue);
    expect(coordinator.snapshot.value.active, {NexusActivity.replyNavigation});
  });

  test(
    'alert dismisses picker while preserving the underlying viewer',
    () async {
      final coordinator = NexusInteractionCoordinator();
      final viewer = await coordinator.request(NexusActivity.storyViewer);
      final tray = await coordinator.request(NexusActivity.storyReactionPicker);

      final alert = await coordinator.request(NexusActivity.alert);

      expect(alert.granted, isTrue);
      expect(viewer.isActive, isTrue);
      expect(tray.revoked.value, isTrue);
      expect(coordinator.snapshot.value.active, {
        NexusActivity.storyViewer,
        NexusActivity.alert,
      });

      final blocked = await coordinator.request(NexusActivity.storyReply);
      expect(blocked.granted, isFalse);
      expect(blocked.denialReason, 'alert is active');
    },
  );

  test('browser keeps an edit draft active underneath fullscreen UI', () async {
    final coordinator = NexusInteractionCoordinator();
    final editing = await coordinator.request(NexusActivity.messageEditing);
    final browser = await coordinator.request(NexusActivity.browserWorkspace);

    expect(editing.granted, isTrue);
    expect(browser.granted, isTrue);
    expect(coordinator.snapshot.value.active, {
      NexusActivity.messageEditing,
      NexusActivity.browserWorkspace,
    });
  });

  test('tab switcher requires and coexists with browser workspace', () async {
    final coordinator = NexusInteractionCoordinator();
    final early = await coordinator.request(NexusActivity.browserTabSwitcher);
    expect(early.granted, isFalse);

    final browser = await coordinator.request(NexusActivity.browserWorkspace);
    final switcher = await coordinator.request(
      NexusActivity.browserTabSwitcher,
    );
    expect(browser.granted, isTrue);
    expect(switcher.granted, isTrue);
  });

  test('closing browser revokes browser-owned transient controls', () async {
    final coordinator = NexusInteractionCoordinator();
    final browser = await coordinator.request(NexusActivity.browserWorkspace);
    final switcher = await coordinator.request(
      NexusActivity.browserTabSwitcher,
    );

    await coordinator.release(NexusActivity.browserWorkspace);

    expect(browser.revoked.value, isTrue);
    expect(switcher.revoked.value, isTrue);
    expect(coordinator.snapshot.value.active, isEmpty);
  });

  test('attachment sheet is allowed while editing a message', () async {
    final coordinator = NexusInteractionCoordinator();
    final editing = await coordinator.request(NexusActivity.messageEditing);
    final attachments = await coordinator.request(
      NexusActivity.attachmentSheet,
    );

    expect(editing.granted, isTrue);
    expect(attachments.granted, isTrue);
  });

  test('active selection wins over swipe reply', () async {
    final coordinator = NexusInteractionCoordinator();
    final selection = await coordinator.request(
      NexusActivity.messageTextSelection,
    );
    final swipe = await coordinator.request(NexusActivity.messageSwipeReply);

    expect(selection.granted, isTrue);
    expect(swipe.granted, isFalse);
  });

  test('quick forward keeps keyboard but blocks notification sheet', () async {
    final coordinator = NexusInteractionCoordinator();
    final forward = await coordinator.request(NexusActivity.quickForwardSheet);
    final keyboard = await coordinator.request(
      NexusActivity.keyboardTransition,
    );
    final notifications = await coordinator.request(
      NexusActivity.notificationSheet,
    );

    expect(forward.granted, isTrue);
    expect(keyboard.granted, isTrue);
    expect(notifications.granted, isFalse);
  });

  test(
    'alert covers browser without destroying its restored tab state',
    () async {
      final coordinator = NexusInteractionCoordinator();
      final browser = await coordinator.request(NexusActivity.browserWorkspace);
      final alert = await coordinator.request(NexusActivity.alert);

      expect(browser.isActive, isTrue);
      expect(alert.granted, isTrue);
      expect(coordinator.snapshot.value.active, {
        NexusActivity.browserWorkspace,
        NexusActivity.alert,
      });
    },
  );
}
