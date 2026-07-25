import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

import 'fake_video_pip_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'routes chat and browser sources to independent app-level hooks',
    () async {
      final restore = NexusPiPRestoreCoordinator();
      final platform = FakeNexusVideoPlaybackPlatform();
      final media = MediaSessionCoordinator(nativeBridge: _Bridge());
      final store = NexusVideoSessionStore(
        platform: platform,
        mediaSessionCoordinator: media,
        restoreCoordinator: restore,
      );
      addTearDown(() async {
        await store.close();
        store.dispose();
        media.dispose();
        await platform.closeEvents();
      });

      var chatCalls = 0;
      var browserCalls = 0;
      final browserOwner = Object();
      restore.installChatRestorer((_, _) async {
        chatCalls += 1;
        return true;
      });
      restore.registerBrowserTabRestorer(
        owner: browserOwner,
        restorer: (_, _) async {
          browserCalls += 1;
          return true;
        },
      );

      await store.open(sourceContext: testVideoSource, asset: testVideoAsset);
      expect(await restore.restore(testVideoSource, store), isTrue);
      expect(chatCalls, 1);
      expect(browserCalls, 0);

      await store.open(
        sourceContext: const NexusVideoSourceContext.browserTab(
          browserTabId: 'tab-1',
        ),
        asset: testVideoAsset,
      );
      expect(
        await restore.restore(
          const NexusVideoSourceContext.browserTab(browserTabId: 'tab-1'),
          store,
        ),
        isTrue,
      );
      expect(browserCalls, 1);
    },
  );

  test('stale browser owner cannot unregister its replacement', () {
    final restore = NexusPiPRestoreCoordinator();
    final staleOwner = Object();
    final currentOwner = Object();
    Future<bool> handler(_, _) async => true;

    restore.registerBrowserTabRestorer(owner: staleOwner, restorer: handler);
    restore.registerBrowserTabRestorer(owner: currentOwner, restorer: handler);
    restore.unregisterBrowserTabRestorer(staleOwner);
    expect(restore.hasBrowserTabRestorer, isTrue);
    restore.unregisterBrowserTabRestorer(currentOwner);
    expect(restore.hasBrowserTabRestorer, isFalse);
  });
}

final class _Bridge implements MediaSessionNativeBridge {
  @override
  Future<void> background({required bool entering}) async {}

  @override
  Future<void> release(MediaSessionActivity activity) async {}

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async =>
      const <String, Object?>{};

  @override
  void setEventHandler(
    Future<void> Function(String, Map<String, Object?>)? handler,
  ) {}
}
