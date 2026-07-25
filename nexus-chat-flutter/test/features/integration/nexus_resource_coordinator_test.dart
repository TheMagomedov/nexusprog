import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/integration/nexus_resource_coordinator.dart';

void main() {
  test('only one Twitch WebView receives a permit', () async {
    final coordinator = NexusResourceCoordinator();
    final first = await coordinator.request(
      NexusResourceActivity.twitchStream,
      ownerId: 'stream-1',
    );
    final second = await coordinator.request(
      NexusResourceActivity.twitchMiniPlayer,
      ownerId: 'stream-2',
    );

    expect(first.granted, isTrue);
    expect(second.granted, isFalse);
    await coordinator.releasePermit(first);
    final afterRelease = await coordinator.request(
      NexusResourceActivity.twitchMiniPlayer,
      ownerId: 'stream-2',
    );
    expect(afterRelease.granted, isTrue);
    coordinator.dispose();
  });

  test(
    'one Twitch owner can transfer the retained WebView between modes',
    () async {
      final coordinator = NexusResourceCoordinator();
      final fullscreen = await coordinator.request(
        NexusResourceActivity.twitchStream,
        ownerId: 'session-1',
      );
      final mini = await coordinator.request(
        NexusResourceActivity.twitchMiniPlayer,
        ownerId: 'session-1',
      );
      final pip = await coordinator.request(
        NexusResourceActivity.systemPictureInPicture,
        ownerId: 'session-1',
      );

      expect(fullscreen.granted, isTrue);
      expect(mini.granted, isTrue);
      expect(pip.granted, isTrue);
      expect(coordinator.snapshot.value.twitchActive, isTrue);
      coordinator.dispose();
    },
  );

  test(
    'low power mode lowers transfers without disabling mini-player',
    () async {
      final coordinator = NexusResourceCoordinator();
      await coordinator.updateEnvironment(
        lowPowerMode: true,
        thermallyConstrained: false,
      );

      expect(coordinator.effectiveBudget.maxForegroundTransfers, 2);
      expect(coordinator.effectiveBudget.allowDynamicGlass, isFalse);
      final twitch = await coordinator.request(
        NexusResourceActivity.twitchMiniPlayer,
        ownerId: 'stream-1',
      );
      expect(twitch.granted, isTrue);
      expect(coordinator.effectiveBudget.maxAnimatedForwardCards, 0);
      final forwarding = await coordinator.request(
        NexusResourceActivity.quickForward,
        ownerId: 'forward-1',
      );
      expect(forwarding.granted, isTrue);
      coordinator.dispose();
    },
  );

  test('Twitch buffering only deprioritizes background work', () {
    const budget = NexusNetworkBudget();
    const resources = NexusUnifiedResourceBudget();
    final currentUpload = budget.resolve(
      NexusNetworkWorkKind.currentMessageUpload,
      twitchActive: true,
      twitchBuffering: true,
      constrainedNetwork: true,
      resources: resources,
    );
    final background = budget.resolve(
      NexusNetworkWorkKind.backgroundDownload,
      twitchActive: true,
      twitchBuffering: true,
      constrainedNetwork: true,
      resources: resources,
    );

    expect(currentUpload.priority, 900);
    expect(background.priority, lessThan(250));
    expect(background.suspended, isFalse);
  });

  test('streaming and constrained network also lower thumbnail priority', () {
    const budget = NexusNetworkBudget();
    const resources = NexusUnifiedResourceBudget();
    final thumbnail = budget.resolve(
      NexusNetworkWorkKind.thumbnail,
      twitchActive: true,
      twitchBuffering: true,
      constrainedNetwork: true,
      resources: resources,
    );

    expect(thumbnail.priority, lessThan(450));
    expect(thumbnail.suspended, isFalse);
  });
}
