import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/nexus_story_models.dart';
import '../domain/nexus_story_states.dart';

abstract interface class NexusStoryPlayer {
  bool get isPrepared;
  bool get isPlaying;

  Future<void> prepare(NexusStoryVideo media);
  Future<void> play();
  Future<void> pause();
  Future<void> setMuted(bool muted);
  Future<void> dispose();
}

abstract interface class NexusStoryPlayerFactory {
  NexusStoryPlayer create();
}

@immutable
class NexusStoryPlaybackSnapshot {
  NexusStoryPlaybackSnapshot({
    required this.activeStoryId,
    required this.preloadedStoryId,
    required this.activeIsPlaying,
    required this.sessionMuted,
    required Map<NexusStoryPauseReason, int> pauseCounts,
    required this.lastPreloadError,
  }) : pauseCounts = Map<NexusStoryPauseReason, int>.unmodifiable(pauseCounts);

  final String? activeStoryId;
  final String? preloadedStoryId;
  final bool activeIsPlaying;
  final bool sessionMuted;
  final Map<NexusStoryPauseReason, int> pauseCounts;
  final Object? lastPreloadError;

  bool get isPaused => pauseCounts.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryPlaybackSnapshot &&
          activeStoryId == other.activeStoryId &&
          preloadedStoryId == other.preloadedStoryId &&
          activeIsPlaying == other.activeIsPlaying &&
          sessionMuted == other.sessionMuted &&
          mapEquals(pauseCounts, other.pauseCounts) &&
          lastPreloadError == other.lastPreloadError;

  @override
  int get hashCode => Object.hash(
    activeStoryId,
    preloadedStoryId,
    activeIsPlaying,
    sessionMuted,
    Object.hashAllUnordered(
      pauseCounts.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    lastPreloadError,
  );
}

class NexusStoryPauseLease {
  NexusStoryPauseLease._(this._coordinator, this.reason);

  NexusStoryPlaybackCoordinator? _coordinator;
  final NexusStoryPauseReason reason;

  bool get isReleased => _coordinator == null;

  Future<void> release() async {
    final coordinator = _coordinator;
    if (coordinator == null) return;
    _coordinator = null;
    await coordinator.resume(reason);
  }
}

class NexusStoryPlaybackCoordinator {
  NexusStoryPlaybackCoordinator({
    required NexusStoryPlayerFactory playerFactory,
    bool? initialMuted,
  }) : _playerFactory = playerFactory,
       _sessionMuted = initialMuted ?? true,
       _mutePreferenceInitialized = initialMuted != null;

  final NexusStoryPlayerFactory _playerFactory;
  final StreamController<NexusStoryPlaybackSnapshot> _snapshots =
      StreamController<NexusStoryPlaybackSnapshot>.broadcast(sync: true);
  final Map<NexusStoryPauseReason, int> _pauseCounts =
      <NexusStoryPauseReason, int>{};

  Future<void> _tail = Future<void>.value();
  NexusStoryPlayer? _activePlayer;
  NexusStoryPlayer? _preloadedPlayer;
  String? _activeStoryId;
  String? _preloadedStoryId;
  bool _sessionMuted;
  bool _mutePreferenceInitialized;
  bool _backgroundPauseHeld = false;
  bool _interruptionPauseHeld = false;
  bool _closed = false;
  Object? _lastPreloadError;

  Stream<NexusStoryPlaybackSnapshot> get snapshots => _snapshots.stream;
  String? get activeStoryId => _activeStoryId;
  String? get preloadedStoryId => _preloadedStoryId;
  bool get sessionMuted => _sessionMuted;
  bool get isPaused => _pauseCounts.isNotEmpty;
  bool get hasActivePlayer => _activePlayer != null;

  Map<NexusStoryPauseReason, int> get pauseCounts =>
      Map<NexusStoryPauseReason, int>.unmodifiable(_pauseCounts);

  NexusStoryPlaybackSnapshot get snapshot => NexusStoryPlaybackSnapshot(
    activeStoryId: _activeStoryId,
    preloadedStoryId: _preloadedStoryId,
    activeIsPlaying: _activePlayer?.isPlaying ?? false,
    sessionMuted: _sessionMuted,
    pauseCounts: _pauseCounts,
    lastPreloadError: _lastPreloadError,
  );

  Future<void> activate(NexusStoryItem story, {NexusStoryItem? preloadNext}) =>
      _enqueue(() async {
        final media = story.media;
        if (media is! NexusStoryVideo) {
          await _releaseActive();
          _activeStoryId = story.id;
          await _ensurePreloaded(preloadNext);
          _emit();
          return;
        }

        if (!_mutePreferenceInitialized) {
          _sessionMuted = media.mutedByDefault;
          _mutePreferenceInitialized = true;
        }

        if (_activeStoryId == story.id && _activePlayer != null) {
          await _activePlayer!.setMuted(_sessionMuted);
          await _applyPlaybackPolicy();
          await _ensurePreloaded(preloadNext);
          _emit();
          return;
        }

        final promoted = _preloadedStoryId == story.id
            ? _preloadedPlayer
            : null;
        if (promoted != null) {
          _preloadedPlayer = null;
          _preloadedStoryId = null;
        }

        await _releaseActive();
        final player = promoted ?? _playerFactory.create();
        try {
          if (!player.isPrepared) await player.prepare(media);
          await player.setMuted(_sessionMuted);
          _activePlayer = player;
          _activeStoryId = story.id;
          await _applyPlaybackPolicy();
        } catch (_) {
          await player.dispose();
          _activePlayer = null;
          _activeStoryId = null;
          rethrow;
        }

        await _ensurePreloaded(preloadNext);
        _emit();
      });

  Future<NexusStoryPauseLease> acquirePause(
    NexusStoryPauseReason reason,
  ) async {
    await pause(reason);
    return NexusStoryPauseLease._(this, reason);
  }

  Future<void> pause(NexusStoryPauseReason reason) => _enqueue(() async {
    _pauseCounts[reason] = (_pauseCounts[reason] ?? 0) + 1;
    await _applyPlaybackPolicy();
    _emit();
  });

  Future<void> resume(NexusStoryPauseReason reason) => _enqueue(() async {
    final count = _pauseCounts[reason] ?? 0;
    if (count <= 1) {
      _pauseCounts.remove(reason);
    } else {
      _pauseCounts[reason] = count - 1;
    }
    await _applyPlaybackPolicy();
    _emit();
  });

  Future<void> setMuted(bool muted) => _enqueue(() async {
    _sessionMuted = muted;
    _mutePreferenceInitialized = true;
    await _activePlayer?.setMuted(muted);
    await _preloadedPlayer?.setMuted(muted);
    _emit();
  });

  Future<void> handleApplicationBackgrounded(bool backgrounded) =>
      _enqueue(() async {
        if (backgrounded == _backgroundPauseHeld) return;
        _backgroundPauseHeld = backgrounded;
        _setSystemPause(
          NexusStoryPauseReason.applicationBackgrounded,
          backgrounded,
        );
        await _applyPlaybackPolicy();
        _emit();
      });

  Future<void> handleSystemInterruption(bool interrupted) => _enqueue(() async {
    if (interrupted == _interruptionPauseHeld) return;
    _interruptionPauseHeld = interrupted;
    _setSystemPause(NexusStoryPauseReason.systemInterruption, interrupted);
    await _applyPlaybackPolicy();
    _emit();
  });

  Future<void> deactivate() => _enqueue(() async {
    await _releaseActive();
    await _releasePreloaded();
    _activeStoryId = null;
    _lastPreloadError = null;
    _emit();
  });

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await _tail;
    await _releaseActive();
    await _releasePreloaded();
    _pauseCounts.clear();
    await _snapshots.close();
  }

  void _setSystemPause(NexusStoryPauseReason reason, bool held) {
    if (held) {
      _pauseCounts[reason] = 1;
    } else {
      _pauseCounts.remove(reason);
    }
  }

  Future<void> _applyPlaybackPolicy() async {
    final active = _activePlayer;
    if (active == null) return;

    // A preloaded controller is prepared but is never allowed to play.
    final preloaded = _preloadedPlayer;
    if (preloaded?.isPlaying == true) await preloaded!.pause();

    if (_pauseCounts.isEmpty) {
      if (!active.isPlaying) await active.play();
    } else if (active.isPlaying) {
      await active.pause();
    } else {
      // Calling pause on a prepared player also protects implementations whose
      // prepare() may have started playback internally.
      await active.pause();
    }
  }

  Future<void> _ensurePreloaded(NexusStoryItem? story) async {
    final media = story?.media;
    if (story == null ||
        media is! NexusStoryVideo ||
        story.id == _activeStoryId) {
      await _releasePreloaded();
      return;
    }
    if (_preloadedStoryId == story.id && _preloadedPlayer != null) {
      await _preloadedPlayer!.setMuted(_sessionMuted);
      if (_preloadedPlayer!.isPlaying) await _preloadedPlayer!.pause();
      return;
    }

    await _releasePreloaded();
    final player = _playerFactory.create();
    try {
      await player.prepare(media);
      await player.setMuted(_sessionMuted);
      await player.pause();
      _preloadedPlayer = player;
      _preloadedStoryId = story.id;
      _lastPreloadError = null;
    } catch (error) {
      _lastPreloadError = error;
      await player.dispose();
    }
  }

  Future<void> _releaseActive() async {
    final player = _activePlayer;
    _activePlayer = null;
    _activeStoryId = null;
    if (player == null) return;
    await player.pause();
    await player.dispose();
  }

  Future<void> _releasePreloaded() async {
    final player = _preloadedPlayer;
    _preloadedPlayer = null;
    _preloadedStoryId = null;
    if (player == null) return;
    await player.pause();
    await player.dispose();
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    if (_closed) {
      return Future<T>.error(
        StateError('Story playback coordinator is closed.'),
      );
    }
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _emit() {
    if (!_snapshots.isClosed) _snapshots.add(snapshot);
  }
}
