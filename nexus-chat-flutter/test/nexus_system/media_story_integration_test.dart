import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('audible story preempts active voice playback', () async {
    final bridge = _Bridge();
    final coordinator = MediaSessionCoordinator(nativeBridge: bridge);
    final stops = <MediaSessionConflictReason>[];
    await coordinator.request(
      const MediaSessionActivity.voicePlayback(messageId: 'voice-1'),
      hooks: MediaSessionClientHooks(onStop: stops.add),
    );

    final result = await coordinator.request(
      const MediaSessionActivity.storyVideo(
        mediaId: 'story-1',
        soundEnabled: true,
      ),
    );

    expect(result.outcome, MediaSessionRequestOutcome.acquired);
    expect(stops, [MediaSessionConflictReason.preemptedByStoryVideo]);
    expect(coordinator.currentActivity.isStoryVideo, isTrue);
    coordinator.dispose();
  });

  test('muted story coexists when voice already owns audio', () async {
    final bridge = _Bridge();
    final coordinator = MediaSessionCoordinator(nativeBridge: bridge);
    var muted = false;
    await coordinator.request(
      const MediaSessionActivity.voicePlayback(messageId: 'voice-1'),
    );

    final result = await coordinator.request(
      const MediaSessionActivity.storyVideo(
        mediaId: 'story-1',
        soundEnabled: false,
      ),
      hooks: MediaSessionClientHooks(onMute: (_) => muted = true),
    );

    expect(result.outcome, MediaSessionRequestOutcome.allowedMuted);
    expect(muted, isTrue);
    expect(coordinator.currentActivity.isVoicePlayback, isTrue);
    coordinator.dispose();
  });

  test('starting voice does not pause an already muted story', () async {
    final bridge = _Bridge();
    final coordinator = MediaSessionCoordinator(nativeBridge: bridge);
    var pauses = 0;
    await coordinator.request(
      const MediaSessionActivity.storyVideo(
        mediaId: 'story-1',
        soundEnabled: false,
      ),
      hooks: MediaSessionClientHooks(onPause: (_) => pauses++),
    );

    final result = await coordinator.request(
      const MediaSessionActivity.voicePlayback(messageId: 'voice-1'),
    );

    expect(result.outcome, MediaSessionRequestOutcome.acquired);
    expect(pauses, 0);
    expect(coordinator.currentActivity.isVoicePlayback, isTrue);
    expect(bridge.events, [
      'request:storyVideo',
      'release:storyVideo',
      'request:voicePlayback',
    ]);
    coordinator.dispose();
  });

  test('camera capture pauses story and becomes exclusive owner', () async {
    final bridge = _Bridge();
    final coordinator = MediaSessionCoordinator(nativeBridge: bridge);
    final pauses = <MediaSessionConflictReason>[];
    await coordinator.request(
      const MediaSessionActivity.storyVideo(
        mediaId: 'story-1',
        soundEnabled: true,
      ),
      hooks: MediaSessionClientHooks(onPause: pauses.add),
    );

    final result = await coordinator.request(
      const MediaSessionActivity.mediaCapture(draftId: 'capture-1'),
    );

    expect(result.outcome, MediaSessionRequestOutcome.acquired);
    expect(pauses, [MediaSessionConflictReason.preemptedByRecording]);
    expect(
      coordinator.currentActivity.kind,
      MediaSessionActivityKind.mediaCapture,
    );
    coordinator.dispose();
  });
}

class _Bridge implements MediaSessionNativeBridge {
  final events = <String>[];

  @override
  Future<void> background({required bool entering}) async {
    events.add('background:$entering');
  }

  @override
  Future<void> release(MediaSessionActivity activity) async {
    events.add('release:${activity.kind.name}');
  }

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async {
    events.add('request:${activity.kind.name}');
    return const <String, Object?>{};
  }

  @override
  void setEventHandler(
    Future<void> Function(String event, Map<String, Object?> arguments)?
    handler,
  ) {}
}
