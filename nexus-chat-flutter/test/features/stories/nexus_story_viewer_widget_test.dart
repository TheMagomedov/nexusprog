import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/features/stories/application/nexus_story_playback_coordinator.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_states.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_video_player.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_viewer.dart';
import 'package:nexus_chat/services/media_session_coordinator.dart';

import 'story_test_fixtures.dart';

void main() {
  late NexusStoryPlaybackCoordinator playback;
  late NexusVideoPlayerFactory videoFactory;

  setUp(() {
    videoFactory = NexusVideoPlayerFactory();
  });

  Widget buildViewer(
    List<NexusStoryOwnerGroup> groups, {
    VoidCallback? onClose,
  }) {
    // Construct serialized coordinators inside the widget-test fake-async zone;
    // a Future tail created by the outer setUp zone cannot be advanced by pump.
    playback = NexusStoryPlaybackCoordinator(
      playerFactory: _UnusedPlayerFactory(),
    );
    return MaterialApp(
      theme: ThemeData.dark(),
      home: NexusGlassEnvironment(
        reduceTransparency: true,
        child: NexusStoryViewer(
          groups: groups,
          currentUserId: 'me',
          playbackCoordinator: playback,
          videoPlayerFactory: videoFactory,
          heroEnabled: false,
          photoDuration: const Duration(seconds: 30),
          onClose: onClose ?? () {},
          onReact: (_, _) {},
        ),
      ),
    );
  }

  testWidgets('tap thirds navigates segments and horizontal swipe owners', (
    tester,
  ) async {
    final groups = <NexusStoryOwnerGroup>[
      _group('alice', <NexusStoryItem>[
        storyItem(id: 'alice-1', ownerId: 'alice'),
        storyItem(id: 'alice-2', ownerId: 'alice'),
      ]),
      _group('bob', <NexusStoryItem>[storyItem(id: 'bob-1', ownerId: 'bob')]),
    ];
    await tester.pumpWidget(buildViewer(groups));
    await tester.pump(const Duration(milliseconds: 80));

    expect(find.text('Nexus story alice-1'), findsOneWidget);

    await tester.tapAt(const Offset(760, 330));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('Nexus story alice-2'), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey<String>('nexus-story-viewer-gesture')),
      const Offset(-280, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();

    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Nexus story bob-1'), findsOneWidget);
  });

  testWidgets('long press pauses and release resumes progress', (tester) async {
    await tester.pumpWidget(
      buildViewer(<NexusStoryOwnerGroup>[
        _group('alice', <NexusStoryItem>[
          storyItem(id: 'alice-1', ownerId: 'alice'),
        ]),
      ]),
    );
    await tester.pump(const Duration(milliseconds: 80));

    final viewer = find.byKey(
      const ValueKey<String>('nexus-story-viewer-gesture'),
    );
    final gesture = await tester.startGesture(tester.getCenter(viewer));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    // The long-press recognizer wins the arena at the timeout; give the
    // coordinator's serialized pause operation one microtask turn as well.
    await tester.pump();
    expect(playback.pauseCounts[NexusStoryPauseReason.hold], 1);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(playback.pauseCounts[NexusStoryPauseReason.hold], isNull);
  });

  testWidgets('interactive swipe down dismisses viewer', (tester) async {
    var closed = 0;
    final group = _group('alice', <NexusStoryItem>[
      storyItem(id: 'alice-1', ownerId: 'alice'),
    ]);
    await tester.pumpWidget(
      buildViewer(<NexusStoryOwnerGroup>[group], onClose: () => closed += 1),
    );
    await tester.pump(const Duration(milliseconds: 80));

    await tester.drag(
      find.byKey(const ValueKey<String>('nexus-story-viewer-gesture')),
      const Offset(0, 280),
    );
    await tester.pump(const Duration(milliseconds: 80));

    expect(closed, 1);
  });

  testWidgets('audible story preempts voice and releases only its activity', (
    tester,
  ) async {
    final playerFactory = _FakePlayerFactory();
    playback = NexusStoryPlaybackCoordinator(
      playerFactory: playerFactory,
      initialMuted: false,
    );
    final bridge = _FakeMediaSessionBridge();
    final mediaSession = MediaSessionCoordinator(nativeBridge: bridge);
    var voiceStopped = 0;
    await mediaSession.request(
      const MediaSessionActivity.voicePlayback(messageId: 'voice-1'),
      hooks: MediaSessionClientHooks(onStop: (_) => voiceStopped += 1),
    );
    final group = _group('alice', <NexusStoryItem>[
      storyItem(id: 'alice-video', ownerId: 'alice', video: true),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: NexusStoryViewer(
            groups: <NexusStoryOwnerGroup>[group],
            currentUserId: 'me',
            playbackCoordinator: playback,
            videoPlayerFactory: videoFactory,
            mediaSessionCoordinator: mediaSession,
            heroEnabled: false,
            onClose: () {},
            onReact: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(voiceStopped, 1);
    expect(mediaSession.currentActivity.isStoryVideo, isTrue);
    expect(mediaSession.currentActivity.soundEnabled, isTrue);
    expect(playerFactory.player.isPlaying, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 80));
    expect(mediaSession.currentActivity.isIdle, isTrue);
    expect(
      bridge.released.where((activity) => activity.isStoryVideo),
      hasLength(1),
    );
    mediaSession.dispose();
  });

  testWidgets('muted story coexists with active voice playback', (
    tester,
  ) async {
    playback = NexusStoryPlaybackCoordinator(
      playerFactory: _FakePlayerFactory(),
      initialMuted: true,
    );
    final bridge = _FakeMediaSessionBridge();
    final mediaSession = MediaSessionCoordinator(nativeBridge: bridge);
    var voiceStopped = 0;
    await mediaSession.request(
      const MediaSessionActivity.voicePlayback(messageId: 'voice-2'),
      hooks: MediaSessionClientHooks(onStop: (_) => voiceStopped += 1),
    );
    final group = _group('alice', <NexusStoryItem>[
      storyItem(id: 'muted-video', ownerId: 'alice', video: true),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: NexusStoryViewer(
            groups: <NexusStoryOwnerGroup>[group],
            currentUserId: 'me',
            playbackCoordinator: playback,
            videoPlayerFactory: videoFactory,
            mediaSessionCoordinator: mediaSession,
            heroEnabled: false,
            onClose: () {},
            onReact: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(voiceStopped, 0);
    expect(mediaSession.currentActivity.isVoicePlayback, isTrue);
    expect(playback.sessionMuted, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 80));
    // A muted story never owned the session, so its teardown cannot release
    // the still-playing voice activity.
    expect(mediaSession.currentActivity.isVoicePlayback, isTrue);
    mediaSession.dispose();
  });

  testWidgets('sound toggle releases and re-requests story media activity', (
    tester,
  ) async {
    final playerFactory = _FakePlayerFactory();
    playback = NexusStoryPlaybackCoordinator(
      playerFactory: playerFactory,
      initialMuted: false,
    );
    final bridge = _FakeMediaSessionBridge();
    final mediaSession = MediaSessionCoordinator(nativeBridge: bridge);
    final group = _group('alice', <NexusStoryItem>[
      storyItem(id: 'toggle-video', ownerId: 'alice', video: true),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: NexusStoryViewer(
            groups: <NexusStoryOwnerGroup>[group],
            currentUserId: 'me',
            playbackCoordinator: playback,
            videoPlayerFactory: videoFactory,
            mediaSessionCoordinator: mediaSession,
            heroEnabled: false,
            onClose: () {},
            onReact: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(mediaSession.currentActivity.soundEnabled, isTrue);
    await tester.tap(find.byTooltip('Выключить звук'));
    await tester.pump(const Duration(milliseconds: 100));

    final storyRequests = bridge.requested
        .where((activity) => activity.isStoryVideo)
        .toList();
    expect(storyRequests, hasLength(2));
    expect(storyRequests.last.soundEnabled, isFalse);
    expect(playback.sessionMuted, isTrue);
    expect(mediaSession.currentActivity.soundEnabled, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      bridge.released.where((activity) => activity.isStoryVideo),
      hasLength(2),
    );
    mediaSession.dispose();
  });

  testWidgets('background deactivates and foreground reacquires story video', (
    tester,
  ) async {
    final playerFactory = _FakePlayerFactory();
    playback = NexusStoryPlaybackCoordinator(
      playerFactory: playerFactory,
      initialMuted: false,
    );
    final bridge = _FakeMediaSessionBridge();
    final mediaSession = MediaSessionCoordinator(nativeBridge: bridge);
    final group = _group('alice', <NexusStoryItem>[
      storyItem(id: 'lifecycle-video', ownerId: 'alice', video: true),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: NexusStoryViewer(
            groups: <NexusStoryOwnerGroup>[group],
            currentUserId: 'me',
            playbackCoordinator: playback,
            videoPlayerFactory: videoFactory,
            mediaSessionCoordinator: mediaSession,
            heroEnabled: false,
            onClose: () {},
            onReact: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(playerFactory.player.isPlaying, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 100));
    expect(mediaSession.currentActivity.isIdle, isTrue);
    expect(playerFactory.player.isPlaying, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));
    expect(mediaSession.currentActivity.isStoryVideo, isTrue);
    expect(playerFactory.player.isPlaying, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 80));
    mediaSession.dispose();
  });

  testWidgets('empty owner groups close safely without indexing stories', (
    tester,
  ) async {
    var closed = 0;
    await tester.pumpWidget(
      buildViewer(const <NexusStoryOwnerGroup>[], onClose: () => closed += 1),
    );
    await tester.pump();
    expect(closed, 1);
    expect(find.text('Нет доступных историй'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

NexusStoryOwnerGroup _group(String id, List<NexusStoryItem> stories) {
  return NexusStoryOwnerGroup(
    owner: NexusStoryOwnerSummary(
      id: id,
      displayName: id[0].toUpperCase() + id.substring(1),
    ),
    stories: stories,
    unseenCount: stories.length,
    latestStoryDate: storyTestNow,
    isMuted: false,
  );
}

class _UnusedPlayerFactory implements NexusStoryPlayerFactory {
  @override
  NexusStoryPlayer create() => throw StateError('No videos in this test.');
}

class _FakePlayerFactory implements NexusStoryPlayerFactory {
  final _FakePlayer player = _FakePlayer();

  @override
  NexusStoryPlayer create() => player;
}

class _FakePlayer implements NexusStoryPlayer {
  @override
  bool isPlaying = false;
  @override
  bool isPrepared = false;

  @override
  Future<void> prepare(NexusStoryVideo media) async => isPrepared = true;

  @override
  Future<void> play() async => isPlaying = true;

  @override
  Future<void> pause() async => isPlaying = false;

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> dispose() async => isPlaying = false;
}

class _FakeMediaSessionBridge implements MediaSessionNativeBridge {
  final List<MediaSessionActivity> requested = <MediaSessionActivity>[];
  final List<MediaSessionActivity> released = <MediaSessionActivity>[];
  Future<void> Function(String, Map<String, Object?>)? handler;

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async {
    requested.add(activity);
    return const <String, Object?>{'audio_category': 'test'};
  }

  @override
  Future<void> release(MediaSessionActivity activity) async {
    released.add(activity);
  }

  @override
  Future<void> background({required bool entering}) async {}

  @override
  void setEventHandler(
    Future<void> Function(String, Map<String, Object?>)? handler,
  ) {
    this.handler = handler;
  }
}
