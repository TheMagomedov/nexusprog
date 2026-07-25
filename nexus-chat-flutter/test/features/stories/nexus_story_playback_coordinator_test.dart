import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/application/nexus_story_playback_coordinator.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_states.dart';

import 'story_test_fixtures.dart';

void main() {
  late _FakePlayerFactory factory;
  late NexusStoryPlaybackCoordinator coordinator;

  setUp(() {
    factory = _FakePlayerFactory();
    coordinator = NexusStoryPlaybackCoordinator(playerFactory: factory);
  });

  tearDown(() async {
    await coordinator.dispose();
  });

  test(
    'keeps exactly one player playing while next video is preloaded',
    () async {
      final first = storyItem(id: 'first', video: true);
      final second = storyItem(id: 'second', video: true);
      final third = storyItem(id: 'third', video: true);

      await coordinator.activate(first, preloadNext: second);

      expect(factory.players, hasLength(2));
      expect(factory.players[0].isPlaying, isTrue);
      expect(factory.players[1].isPrepared, isTrue);
      expect(factory.players[1].isPlaying, isFalse);
      expect(_playingCount(factory.players), 1);

      await coordinator.activate(second, preloadNext: third);

      expect(factory.players, hasLength(3));
      expect(factory.players[0].disposed, isTrue);
      expect(factory.players[1].isPlaying, isTrue);
      expect(factory.players[2].isPrepared, isTrue);
      expect(factory.players[2].isPlaying, isFalse);
      expect(coordinator.activeStoryId, 'second');
      expect(coordinator.preloadedStoryId, 'third');
      expect(_playingCount(factory.players), 1);
    },
  );

  test('ref-counts the same pause reason before resuming playback', () async {
    await coordinator.activate(storyItem(video: true));
    final player = factory.players.single;

    await coordinator.pause(NexusStoryPauseReason.hold);
    await coordinator.pause(NexusStoryPauseReason.hold);
    expect(player.isPlaying, isFalse);
    expect(coordinator.pauseCounts[NexusStoryPauseReason.hold], 2);

    await coordinator.resume(NexusStoryPauseReason.hold);
    expect(player.isPlaying, isFalse);
    expect(coordinator.pauseCounts[NexusStoryPauseReason.hold], 1);

    await coordinator.resume(NexusStoryPauseReason.hold);
    expect(player.isPlaying, isTrue);
    expect(coordinator.pauseCounts, isEmpty);
  });

  test('does not resume while another pause reason remains active', () async {
    await coordinator.activate(storyItem(video: true));
    final player = factory.players.single;

    final holdLease = await coordinator.acquirePause(
      NexusStoryPauseReason.hold,
    );
    await coordinator.handleApplicationBackgrounded(true);
    await coordinator.handleApplicationBackgrounded(true);
    expect(
      coordinator.pauseCounts[NexusStoryPauseReason.applicationBackgrounded],
      1,
    );

    await holdLease.release();
    expect(player.isPlaying, isFalse);

    await coordinator.handleApplicationBackgrounded(false);
    expect(player.isPlaying, isTrue);
  });

  test('pause lease is idempotent', () async {
    await coordinator.activate(storyItem(video: true));
    final lease = await coordinator.acquirePause(
      NexusStoryPauseReason.reactionPicker,
    );

    await lease.release();
    await lease.release();

    expect(coordinator.pauseCounts, isEmpty);
    expect(factory.players.single.isPlaying, isTrue);
  });

  test(
    'mute preference is session-wide for active and preloaded players',
    () async {
      final first = storyItem(id: 'first', video: true);
      final second = storyItem(id: 'second', video: true);
      await coordinator.activate(first, preloadNext: second);

      await coordinator.setMuted(false);

      expect(factory.players.every((player) => player.muted == false), isTrue);
      await coordinator.activate(second);
      expect(factory.players[1].muted, isFalse);
      expect(factory.players[1].isPlaying, isTrue);
    },
  );

  test(
    'photo releases previous video and can still preload next video',
    () async {
      final video = storyItem(id: 'video', video: true);
      final photo = storyItem(id: 'photo');
      final next = storyItem(id: 'next', video: true);
      await coordinator.activate(video);
      final previousPlayer = factory.players.single;

      await coordinator.activate(photo, preloadNext: next);

      expect(previousPlayer.disposed, isTrue);
      expect(coordinator.activeStoryId, 'photo');
      expect(coordinator.hasActivePlayer, isFalse);
      expect(coordinator.preloadedStoryId, 'next');
      expect(_playingCount(factory.players), 0);
    },
  );
}

int _playingCount(Iterable<_FakePlayer> players) =>
    players.where((player) => player.isPlaying).length;

class _FakePlayerFactory implements NexusStoryPlayerFactory {
  final List<_FakePlayer> players = <_FakePlayer>[];

  @override
  _FakePlayer create() {
    final player = _FakePlayer();
    players.add(player);
    return player;
  }
}

class _FakePlayer implements NexusStoryPlayer {
  @override
  bool isPrepared = false;
  @override
  bool isPlaying = false;
  bool disposed = false;
  bool? muted;
  int playCount = 0;
  int pauseCount = 0;
  int prepareCount = 0;

  @override
  Future<void> prepare(NexusStoryVideo media) async {
    expect(disposed, isFalse);
    prepareCount += 1;
    isPrepared = true;
  }

  @override
  Future<void> play() async {
    expect(disposed, isFalse);
    expect(isPrepared, isTrue);
    playCount += 1;
    isPlaying = true;
  }

  @override
  Future<void> pause() async {
    pauseCount += 1;
    isPlaying = false;
  }

  @override
  Future<void> setMuted(bool value) async {
    expect(disposed, isFalse);
    muted = value;
  }

  @override
  Future<void> dispose() async {
    isPlaying = false;
    disposed = true;
  }
}
