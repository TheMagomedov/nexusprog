import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../models/message.dart';
import 'api_config.dart';
import 'media_session_coordinator.dart';

class VoicePlaybackSnapshot {
  final String? messageId;
  final String? chatId;
  final String chatTitle;
  final String senderName;
  final MessageAttachment? attachment;
  final bool isMine;
  final bool playing;
  final bool completed;
  final bool busy;
  final Duration position;
  final Duration duration;
  final double speed;

  const VoicePlaybackSnapshot({
    required this.messageId,
    required this.chatId,
    required this.chatTitle,
    required this.senderName,
    required this.attachment,
    required this.isMine,
    required this.playing,
    required this.completed,
    required this.busy,
    required this.position,
    required this.duration,
    required this.speed,
  });

  const VoicePlaybackSnapshot.empty()
    : messageId = null,
      chatId = null,
      chatTitle = '',
      senderName = '',
      attachment = null,
      isMine = false,
      playing = false,
      completed = false,
      busy = false,
      position = Duration.zero,
      duration = Duration.zero,
      speed = 1.0;

  bool get hasMessage => messageId != null && attachment != null;

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    if (completed) return 1;
    return (position.inMilliseconds / total).clamp(0.0, 1.0).toDouble();
  }

  VoicePlaybackSnapshot copyWith({
    String? messageId,
    String? chatId,
    String? chatTitle,
    String? senderName,
    MessageAttachment? attachment,
    bool? isMine,
    bool? playing,
    bool? completed,
    bool? busy,
    Duration? position,
    Duration? duration,
    double? speed,
    bool clearMessage = false,
  }) {
    if (clearMessage) return VoicePlaybackSnapshot.empty();
    return VoicePlaybackSnapshot(
      messageId: messageId ?? this.messageId,
      chatId: chatId ?? this.chatId,
      chatTitle: chatTitle ?? this.chatTitle,
      senderName: senderName ?? this.senderName,
      attachment: attachment ?? this.attachment,
      isMine: isMine ?? this.isMine,
      playing: playing ?? this.playing,
      completed: completed ?? this.completed,
      busy: busy ?? this.busy,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      speed: speed ?? this.speed,
    );
  }
}

class VoicePlaybackService {
  VoicePlaybackService._() {
    _nowPlaying.initialize();
  }

  static final VoicePlaybackService instance = VoicePlaybackService._();

  final ValueNotifier<VoicePlaybackSnapshot> snapshot =
      ValueNotifier<VoicePlaybackSnapshot>(const VoicePlaybackSnapshot.empty());

  AudioPlayer? _player;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  bool _busy = false;
  Future<void> _speedCommands = Future<void>.value();
  double _preferredSpeed = 1.0;
  int _sourceGeneration = 0;
  MediaSessionActivity? _mediaActivity;
  late final _VoiceNowPlayingBridge _nowPlaying = _VoiceNowPlayingBridge(
    enabled: !kIsWeb,
    onPlay: resumeCurrent,
    onPause: pause,
    onSeek: _seekFromNowPlaying,
  );

  Future<void> _seekFromNowPlaying(Duration position) async {
    final current = snapshot.value;
    final total = current.duration.inMilliseconds;
    if (!current.hasMessage || total <= 0) return;
    await seekCurrent(position.inMilliseconds / total);
  }

  Future<bool> _acquireMediaSession(String messageId) async {
    final activity = MediaSessionActivity.voicePlayback(messageId: messageId);
    final result = await MediaSessionCoordinator.instance.request(
      activity,
      hooks: MediaSessionClientHooks(
        onPause: (_) => _pauseFromMediaSession(),
        onStop: (_) => _stopFromMediaSession(),
        onReleaseResources: (_) {
          if (_mediaActivity == activity) _mediaActivity = null;
        },
      ),
    );
    if (!result.acquired) return false;
    _mediaActivity = activity;
    return true;
  }

  Future<void> _pauseFromMediaSession() async {
    final player = _player;
    if (player != null) {
      try {
        await player.pause();
      } catch (_) {}
    }
    if (snapshot.value.hasMessage) {
      _set(snapshot.value.copyWith(playing: false, completed: false));
    }
  }

  Future<void> _stopFromMediaSession() async {
    await _pauseFromMediaSession();
  }

  Future<void> _releaseMediaSession() async {
    final activity = _mediaActivity;
    _mediaActivity = null;
    if (activity != null) {
      await MediaSessionCoordinator.instance.release(activity);
    }
  }

  Future<void> toggle(
    Message message, {
    required String chatId,
    required String chatTitle,
  }) async {
    if (_busy || !acceptsMessage(message)) return;
    final attachment = _voiceAttachmentFor(message);
    final current = snapshot.value;

    if (current.messageId == message.id && _player != null) {
      final player = _player!;
      if (current.playing) {
        await player.pause();
        _set(current.copyWith(playing: false, completed: false, busy: false));
        await _releaseMediaSession();
        return;
      }

      if (current.completed ||
          player.processingState == ProcessingState.completed) {
        await player.seek(Duration.zero);
        _set(
          current.copyWith(
            position: Duration.zero,
            completed: false,
            busy: false,
          ),
        );
      }

      if (!await _acquireMediaSession(message.id)) return;
      await player.setSpeed(current.speed);
      _startPlayer(player, message.id);
      _set(snapshot.value.copyWith(playing: true, completed: false));
      return;
    }

    _busy = true;
    _set(current.copyWith(busy: true));
    try {
      if (!await _acquireMediaSession(message.id)) return;
      await _prepare(
        message,
        attachment,
        chatId: chatId,
        chatTitle: chatTitle,
        playing: true,
      );
      final player = _player;
      if (player == null) return;
      _startPlayer(player, message.id);
      _set(snapshot.value.copyWith(playing: true, completed: false));
    } finally {
      _busy = false;
      if (snapshot.value.busy) _set(snapshot.value.copyWith(busy: false));
    }
  }

  Future<void> pause() async {
    final player = _player;
    if (player == null) return;
    await player.pause();
    _set(snapshot.value.copyWith(playing: false, completed: false));
    await _releaseMediaSession();
  }

  Future<void> resumeCurrent() async {
    final player = _player;
    final current = snapshot.value;
    if (player == null || !current.hasMessage) return;
    if (!await _acquireMediaSession(current.messageId!)) return;
    if (current.completed ||
        player.processingState == ProcessingState.completed) {
      await player.seek(Duration.zero);
      _set(current.copyWith(position: Duration.zero, completed: false));
    }
    await player.setSpeed(current.speed);
    _startPlayer(player, current.messageId!);
    _set(snapshot.value.copyWith(playing: true, completed: false));
  }

  Future<void> toggleCurrent() async {
    if (snapshot.value.playing) {
      await pause();
    } else {
      await resumeCurrent();
    }
  }

  Future<void> seek(
    Message message,
    double fraction, {
    required String chatId,
    required String chatTitle,
  }) async {
    if (_busy || !acceptsMessage(message)) return;
    final attachment = _voiceAttachmentFor(message);
    final needsPlayer =
        snapshot.value.messageId != message.id || _player == null;
    if (needsPlayer) {
      // Seeking a different message prepares it without starting playback.
      // Release the old message's permit first so a paused scrub preview never
      // leaves AVAudioSession owned by a player that has already been disposed.
      await _releaseMediaSession();
      _busy = true;
      _set(snapshot.value.copyWith(busy: true));
      try {
        await _prepare(
          message,
          attachment,
          chatId: chatId,
          chatTitle: chatTitle,
          playing: false,
        );
      } finally {
        _busy = false;
        if (snapshot.value.busy) _set(snapshot.value.copyWith(busy: false));
      }
    }

    final player = _player;
    if (player == null) return;

    var duration = snapshot.value.duration;
    final liveDuration = player.duration;
    if (duration.inMilliseconds <= 0 &&
        liveDuration != null &&
        liveDuration.inMilliseconds > 0) {
      duration = liveDuration;
    }
    if (duration.inMilliseconds <= 0) {
      duration = Duration(seconds: attachment.duration ?? 0);
    }
    if (duration.inMilliseconds <= 0) return;

    final target = Duration(
      milliseconds: (duration.inMilliseconds * fraction.clamp(0.0, 1.0))
          .round(),
    );
    final reachedEnd = target >= duration;
    final safeTarget = reachedEnd && duration.inMilliseconds > 20
        ? duration - const Duration(milliseconds: 20)
        : target;

    await player.seek(safeTarget);
    if (reachedEnd) {
      await player.pause();
    }
    _set(
      snapshot.value.copyWith(
        position: target,
        duration: duration,
        playing: reachedEnd ? false : snapshot.value.playing,
        completed: reachedEnd,
      ),
    );
  }

  Future<void> seekCurrent(double fraction) async {
    final player = _player;
    final current = snapshot.value;
    if (player == null || !current.hasMessage) return;
    final duration = current.duration;
    if (duration.inMilliseconds <= 0) return;
    final target = Duration(
      milliseconds: (duration.inMilliseconds * fraction.clamp(0.0, 1.0))
          .round(),
    );
    final reachedEnd = target >= duration;
    final safeTarget = reachedEnd && duration.inMilliseconds > 20
        ? duration - const Duration(milliseconds: 20)
        : target;
    await player.seek(safeTarget);
    if (reachedEnd) {
      await player.pause();
    }
    _set(
      current.copyWith(
        position: target,
        playing: reachedEnd ? false : current.playing,
        completed: reachedEnd,
      ),
    );
  }

  Future<void> cycleSpeed() async {
    final current = snapshot.value.speed;
    final next = (current - 1.0).abs() < 0.01 ? 2.0 : 1.0;
    await setSpeed(next);
  }

  /// Selects one of the supported voice-message playback rates without
  /// recreating the player or seeking it. This keeps the current position and
  /// the single-player invariant intact.
  Future<void> setSpeed(double speed) {
    final next = _normalizedSpeed(speed);
    _preferredSpeed = next;
    if ((snapshot.value.speed - next).abs() < 0.01) {
      return Future<void>.value();
    }

    final player = _player;
    _set(snapshot.value.copyWith(speed: next));

    final command = _speedCommands.then((_) async {
      if (player == null || _player != player) return;
      try {
        await player.setSpeed(next);
      } catch (e) {
        debugPrint('voice speed failed: $e');
      }
    });
    _speedCommands = command.catchError((_) {});
    return command;
  }

  /// Optional extended cycle used by a long press in the mini player.
  /// A regular tap intentionally stays a strict 1x <-> 2x toggle.
  Future<void> cycleExtendedSpeed() async {
    const speeds = [1.0, 1.5, 2.0];
    final current = snapshot.value.speed;
    final index = speeds.indexWhere((value) => (value - current).abs() < 0.01);
    final next = speeds[(index + 1) % speeds.length];
    await setSpeed(next);
  }

  Future<void> close() async {
    _sourceGeneration += 1;
    await _disposePlayer();
    await _releaseMediaSession();
    _set(const VoicePlaybackSnapshot.empty());
  }

  @visibleForTesting
  double get preferredSpeed => _preferredSpeed;

  Future<void> _prepare(
    Message message,
    MessageAttachment attachment, {
    required String chatId,
    required String chatTitle,
    required bool playing,
  }) async {
    final generation = ++_sourceGeneration;
    await _disposePlayer();
    if (generation != _sourceGeneration) return;
    final player = AudioPlayer();
    _player = player;
    await player.setVolume(1.0);
    _bindStreams(message.id, player);

    Duration? initialDuration;
    try {
      initialDuration = await _loadSource(player, attachment);
    } on PlayerException catch (e) {
      debugPrint('voice source PlayerException: ${e.code} ${e.message}');
      await _handlePreparationFailure(player, generation);
      return;
    } catch (e) {
      debugPrint('voice source failed: $e');
      await _handlePreparationFailure(player, generation);
      return;
    }

    if (_player != player || generation != _sourceGeneration) return;

    final fallback = Duration(seconds: attachment.duration ?? 0);
    final resolvedDuration =
        (initialDuration != null && initialDuration.inMilliseconds > 0)
        ? initialDuration
        : (player.duration != null && player.duration!.inMilliseconds > 0)
        ? player.duration!
        : fallback;

    await player.setSpeed(_preferredSpeed);
    if (_player != player || generation != _sourceGeneration) return;
    _set(
      VoicePlaybackSnapshot(
        messageId: message.id,
        chatId: chatId,
        chatTitle: chatTitle,
        senderName: message.senderName,
        attachment: attachment,
        isMine: message.isMe,
        playing: playing,
        completed: false,
        busy: false,
        position: Duration.zero,
        duration: resolvedDuration,
        speed: _preferredSpeed,
      ),
    );
  }

  Future<void> _handlePreparationFailure(
    AudioPlayer player,
    int generation,
  ) async {
    if (_player == player && generation == _sourceGeneration) {
      await _disposePlayer();
      await _releaseMediaSession();
      _set(const VoicePlaybackSnapshot.empty());
      return;
    }
    // close() or a newer prepare may already have detached this player while
    // setUrl/setFilePath was in flight. Do not clear the newer snapshot.
    try {
      await player.dispose();
    } catch (_) {}
  }

  void _bindStreams(String messageId, AudioPlayer player) {
    unawaited(_positionSub?.cancel());
    unawaited(_durationSub?.cancel());
    unawaited(_playerStateSub?.cancel());

    _positionSub = player
        .createPositionStream(
          minPeriod: const Duration(milliseconds: 33),
          maxPeriod: const Duration(milliseconds: 50),
        )
        .listen((position) {
          if (_player != player || snapshot.value.messageId != messageId) {
            return;
          }
          if (snapshot.value.completed) return;
          final duration = snapshot.value.duration;
          final safePosition = duration > Duration.zero && position > duration
              ? duration
              : position;
          _set(snapshot.value.copyWith(position: safePosition));
        });

    _durationSub = player.durationStream.listen((duration) {
      if (_player != player || snapshot.value.messageId != messageId) return;
      if (duration == null || duration.inMilliseconds <= 0) return;
      _set(snapshot.value.copyWith(duration: duration));
    });

    _playerStateSub = player.playerStateStream.listen((state) {
      if (_player != player || snapshot.value.messageId != messageId) return;
      if (state.processingState == ProcessingState.completed) {
        unawaited(_releaseMediaSession());
        final resolvedDuration =
            player.duration ??
            (snapshot.value.duration > Duration.zero
                ? snapshot.value.duration
                : snapshot.value.position);
        _set(
          snapshot.value.copyWith(
            playing: false,
            completed: true,
            position: resolvedDuration,
            duration: resolvedDuration,
          ),
        );
        return;
      }
      if (snapshot.value.playing != state.playing) {
        _set(
          snapshot.value.copyWith(
            playing: state.playing,
            completed: state.playing ? false : snapshot.value.completed,
          ),
        );
      }
    });
  }

  Future<Duration?> _loadSource(
    AudioPlayer player,
    MessageAttachment attachment,
  ) async {
    final localPath = attachment.localPath;
    if (!kIsWeb &&
        localPath != null &&
        localPath.isNotEmpty &&
        File(localPath).existsSync()) {
      return player.setFilePath(localPath);
    }
    if (attachment.url.isNotEmpty) {
      return player.setUrl(
        ApiConfig.absoluteUrl(attachment.url) ?? attachment.url,
      );
    }
    return null;
  }

  void _startPlayer(AudioPlayer player, String messageId) {
    unawaited(
      player.play().catchError((Object e, StackTrace st) {
        if (_player != player || snapshot.value.messageId != messageId) return;
        debugPrint('voice play failed: $e');
        unawaited(_releaseMediaSession());
        _set(snapshot.value.copyWith(playing: false, completed: false));
      }),
    );
  }

  Future<void> _disposePlayer({bool stopBeforeDispose = true}) async {
    final player = _player;
    _player = null;
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _playerStateSub?.cancel();
    _positionSub = null;
    _durationSub = null;
    _playerStateSub = null;
    if (player == null) return;
    if (stopBeforeDispose) {
      try {
        await player.stop();
      } catch (_) {}
    }
    try {
      await player.dispose();
    } catch (_) {}
  }

  MessageAttachment _voiceAttachmentFor(Message message) {
    return message.attachments.firstWhere(
      _isVoiceAttachment,
      orElse: () => message.attachments.first,
    );
  }

  /// Defense in depth: protected voice is owned exclusively by the one-time
  /// viewer and must never reach just_audio, Now Playing or remote commands.
  @visibleForTesting
  bool acceptsMessage(Message message) =>
      message.attachments.isNotEmpty &&
      !message.isEphemeral &&
      !message.attachments.any((attachment) => attachment.viewOnce);

  bool _isVoiceAttachment(MessageAttachment attachment) {
    final type = attachment.type.trim().toLowerCase();
    final name = (attachment.name ?? attachment.url).trim().toLowerCase();
    return type == 'voice' ||
        type == 'audio' ||
        type.contains('audio') ||
        name.endsWith('.m4a') ||
        name.endsWith('.mp3') ||
        name.endsWith('.wav') ||
        name.endsWith('.ogg') ||
        name.endsWith('.webm');
  }

  void _set(VoicePlaybackSnapshot value) {
    final previous = snapshot.value;
    snapshot.value = value;
    _nowPlaying.publish(value, previous: previous);
  }

  double _normalizedSpeed(double value) {
    if ((value - 1.5).abs() < 0.01) return 1.5;
    if (value >= 1.75) return 2.0;
    return 1.0;
  }
}

/// Thin iOS system-integration bridge for Lock Screen, Control Center and
/// AirPods controls. AVAudioSession remains exclusively owned by
/// [MediaSessionCoordinator]; this class only mirrors metadata and forwards
/// user commands to the already-existing single-player service.
class _VoiceNowPlayingBridge {
  _VoiceNowPlayingBridge({
    required this.enabled,
    required this.onPlay,
    required this.onPause,
    required this.onSeek,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('com.nexus/voice_now_playing');

  final bool enabled;
  final Future<void> Function() onPlay;
  final Future<void> Function() onPause;
  final Future<void> Function(Duration position) onSeek;
  final MethodChannel _channel;

  Timer? _throttle;
  VoicePlaybackSnapshot? _pending;
  VoicePlaybackSnapshot? _lastSent;
  Future<void> _commands = Future<void>.value();
  bool _initialized = false;
  bool _nativeAvailable = true;

  void initialize() {
    if (!enabled || _initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleNativeCommand);
  }

  void publish(
    VoicePlaybackSnapshot value, {
    required VoicePlaybackSnapshot previous,
  }) {
    if (!enabled) return;
    if (!value.hasMessage) {
      _pending = null;
      _throttle?.cancel();
      _throttle = null;
      if (previous.hasMessage || _lastSent?.hasMessage == true) {
        _lastSent = null;
        _enqueue('clear');
      }
      return;
    }

    _pending = value;
    final last = _lastSent;
    final positionJump = last == null
        ? true
        : (value.position - last.position).abs() >
              const Duration(milliseconds: 1250);
    final immediate =
        last == null ||
        value.messageId != last.messageId ||
        value.playing != last.playing ||
        value.completed != last.completed ||
        (value.speed - last.speed).abs() > 0.01 ||
        (last.duration <= Duration.zero && value.duration > Duration.zero) ||
        positionJump;

    if (immediate) {
      _throttle?.cancel();
      _throttle = null;
      _flush();
      return;
    }

    // MPNowPlayingInfoCenter extrapolates elapsed time from playbackRate, so
    // flooding the platform channel at the 20-60 Hz waveform cadence only
    // wastes work. A sub-second correction keeps Lock Screen progress exact.
    _throttle ??= Timer(const Duration(milliseconds: 750), _flush);
  }

  void _flush() {
    _throttle?.cancel();
    _throttle = null;
    final value = _pending;
    _pending = null;
    if (value == null || !value.hasMessage) return;
    _lastSent = value;
    final title = value.senderName.trim().isNotEmpty
        ? value.senderName.trim()
        : value.chatTitle.trim().isNotEmpty
        ? value.chatTitle.trim()
        : 'Nexus';
    final context = value.chatTitle.trim();
    _enqueue('update', <String, Object>{
      'title': title,
      'artist': context.isEmpty
          ? 'Голосовое сообщение · Nexus'
          : 'Голосовое сообщение · $context',
      'duration':
          value.duration.inMicroseconds / Duration.microsecondsPerSecond,
      'position':
          value.position.inMicroseconds / Duration.microsecondsPerSecond,
      'rate': value.speed,
      'playing': value.playing,
    });
  }

  void _enqueue(String method, [Map<String, Object>? arguments]) {
    if (!_nativeAvailable) return;
    _commands = _commands.then((_) async {
      try {
        await _channel.invokeMethod<void>(method, arguments);
      } on MissingPluginException {
        _nativeAvailable = false;
      } on PlatformException catch (error) {
        debugPrint('voice now playing $method failed: ${error.message}');
      } catch (error) {
        // Keep the serialized command chain alive after a transient codec or
        // messenger failure; the next progress/state update may still work.
        debugPrint('voice now playing $method failed: $error');
      }
    });
  }

  Future<Object?> _handleNativeCommand(MethodCall call) async {
    switch (call.method) {
      case 'remotePlay':
        await onPlay();
        return true;
      case 'remotePause':
        await onPause();
        return true;
      case 'remoteSeek':
        final arguments = call.arguments;
        final raw = arguments is Map ? arguments['position'] : null;
        final seconds = raw is num ? raw.toDouble() : double.tryParse('$raw');
        if (seconds == null || !seconds.isFinite) return false;
        final knownDuration = _lastSent?.duration ?? Duration.zero;
        final maximumSeconds = knownDuration > Duration.zero
            ? knownDuration.inMicroseconds / Duration.microsecondsPerSecond
            : const Duration(hours: 24).inSeconds.toDouble();
        final safeSeconds = seconds.clamp(0, maximumSeconds).toDouble();
        await onSeek(
          Duration(
            microseconds: (safeSeconds * Duration.microsecondsPerSecond)
                .round(),
          ),
        );
        return true;
      default:
        return false;
    }
  }
}
