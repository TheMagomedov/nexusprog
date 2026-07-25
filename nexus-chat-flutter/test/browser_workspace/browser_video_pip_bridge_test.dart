import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

import '../features/video_pip/fake_video_pip_platform.dart';
import 'test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only an explicitly authorized direct video URL is eligible', () {
    const allowed = BrowserDirectVideoPolicy(
      allowsPlayback: true,
      allowsPiP: true,
      protectedContent: false,
      viewOnce: false,
      ephemeral: false,
    );
    final direct = _webTab(
      Uri.parse('https://media.example.test/movie.mp4?token=opaque'),
      policy: allowed,
    );
    expect(browserVideoLaunchCandidate(direct)?.asset.canUsePiP, isTrue);

    expect(
      browserVideoLaunchCandidate(
        _webTab(Uri.parse('https://example.test/watch/123'), policy: allowed),
      ),
      isNull,
      reason: 'embedded HTML/JS video is never intercepted',
    );
    expect(
      browserVideoLaunchCandidate(
        _webTab(
          Uri.parse('https://media.example.test/once.mp4'),
          policy: const BrowserDirectVideoPolicy(
            allowsPlayback: true,
            allowsPiP: true,
            protectedContent: false,
            viewOnce: true,
            ephemeral: true,
          ),
        ),
      ),
      isNull,
    );

    final restored = WebTabPayload.fromJson(direct.web!.toJson());
    expect(
      restored.directVideoPolicy,
      isNull,
      reason: 'persisted tabs require fresh source authorization',
    );
  });

  test(
    'system restore reopens the existing tab and the same video session',
    () async {
      final harness = WorkspaceHarness();
      await harness.coordinator.initialize();
      final tabId = await harness.coordinator.openWeb(
        url: Uri.parse('https://media.example.test/movie.m3u8'),
        directVideoPolicy: const BrowserDirectVideoPolicy(
          allowsPlayback: true,
          allowsPiP: true,
          protectedContent: false,
          viewOnce: false,
          ephemeral: false,
        ),
      );
      final handle = _Handle(harness.coordinator);
      final navigator = _Navigator();
      final restore = NexusPiPRestoreCoordinator();
      final platform = FakeNexusVideoPlaybackPlatform();
      final media = MediaSessionCoordinator(nativeBridge: _MediaBridge());
      final store = NexusVideoSessionStore(
        platform: platform,
        mediaSessionCoordinator: media,
        restoreCoordinator: restore,
      );
      final bridge = NexusBrowserVideoPiPBridge(restoreCoordinator: restore);
      addTearDown(() async {
        await store.close();
        store.dispose();
        media.dispose();
        await platform.closeEvents();
        harness.coordinator.dispose();
      });

      expect(
        await bridge.open(
          workspaceHandle: handle,
          tabId: tabId,
          navigator: navigator,
          store: store,
        ),
        isTrue,
      );
      final sessionId = store.activeSession!.id;
      expect(navigator.fullscreenCalls, 1);
      expect(restore.hasBrowserTabRestorer, isTrue);

      harness.coordinator.hideWorkspace();
      platform.emit(
        kind: NexusVideoNativeEventKind.restoreRequested,
        sessionId: sessionId,
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(harness.coordinator.snapshot.activeTabId, tabId);
      expect(harness.coordinator.snapshot.fullscreenVisible, isTrue);
      expect(navigator.workspaceCalls, 1);
      expect(navigator.fullscreenCalls, 2);
      expect(
        platform.calls.where((call) => call.startsWith('create:')),
        hasLength(1),
        reason: 'restore must reuse the original native AVPlayer session',
      );
      expect(platform.calls, contains('restore:$sessionId:true'));

      await store.close();
      await Future<void>.delayed(Duration.zero);
      expect(handle.isReleased, isTrue);
      expect(restore.hasBrowserTabRestorer, isFalse);
    },
  );
}

BrowserWorkspaceTab _webTab(Uri url, {BrowserDirectVideoPolicy? policy}) =>
    BrowserWorkspaceTab(
      id: 'tab-1',
      kind: WorkspaceTabKind.web,
      title: 'Video',
      originalUrl: url,
      displayUrl: url,
      web: WebTabPayload(url: url, directVideoPolicy: policy),
      createdAt: DateTime.utc(2026, 7, 14),
      lastActivatedAt: DateTime.utc(2026, 7, 14),
    );

final class _Handle implements BrowserPiPWorkspaceHandle {
  _Handle(this.workspace);

  @override
  final NexusBrowserWorkspaceCoordinator workspace;

  @override
  DocumentTabCoordinator? get documentCoordinator => null;

  @override
  bool isReleased = false;

  @override
  Future<void> release() async => isReleased = true;
}

final class _Navigator implements BrowserPiPNavigator {
  int workspaceCalls = 0;
  int fullscreenCalls = 0;

  @override
  bool get mounted => true;

  @override
  Future<bool> showFullscreen(NexusVideoSessionStore store) async {
    fullscreenCalls += 1;
    return store.hasActiveSession;
  }

  @override
  Future<bool> showWorkspace(BrowserPiPWorkspaceHandle workspace) async {
    workspaceCalls += 1;
    return workspace.workspace.snapshot.fullscreenVisible;
  }
}

final class _MediaBridge implements MediaSessionNativeBridge {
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
