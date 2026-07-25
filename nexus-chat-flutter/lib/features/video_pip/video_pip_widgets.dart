import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/tokens.dart';
import 'video_pip_coordinator.dart';
import 'video_pip_models.dart';

const String nexusVideoPlayerPlatformViewType =
    'com.nexus/video_playback/player_layer';

/// Attaches the native session's existing AVPlayerLayer to this Flutter
/// surface. Rebuilding this widget never creates another AVPlayer.
class NexusVideoPlayerSurface extends StatelessWidget {
  const NexusVideoPlayerSurface({
    super.key,
    required this.sessionId,
    this.unsupportedBuilder,
  });

  final String sessionId;
  final WidgetBuilder? unsupportedBuilder;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return unsupportedBuilder?.call(context) ??
          const ColoredBox(color: Colors.black);
    }
    return UiKitView(
      viewType: nexusVideoPlayerPlatformViewType,
      creationParams: <String, Object>{'sessionId': sessionId},
      creationParamsCodec: const StandardMessageCodec(),
    );
  }
}

/// Nexus Glass wrapper around Apple's standard PiP start/stop template image.
/// The image comes from AVPictureInPictureController rather than a hand-drawn
/// imitation, while the 48 pt target and pressed response stay in Nexus UI.
class NexusPiPButton extends StatefulWidget {
  const NexusPiPButton({
    super.key,
    required this.coordinator,
    this.onStartPiP,
    this.onError,
  });

  final NexusVideoPlaybackCoordinator coordinator;
  final Future<void> Function()? onStartPiP;
  final ValueChanged<Object>? onError;

  @override
  State<NexusPiPButton> createState() => _NexusPiPButtonState();
}

class _NexusPiPButtonState extends State<NexusPiPButton> {
  Uint8List? _startImage;
  Uint8List? _stopImage;
  bool _requestInFlight = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSystemImages());
  }

  @override
  void didUpdateWidget(NexusPiPButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator != widget.coordinator) {
      _startImage = null;
      _stopImage = null;
      unawaited(_loadSystemImages());
    }
  }

  Future<void> _loadSystemImages() async {
    Uint8List? start;
    Uint8List? stop;
    try {
      final images = await Future.wait<Uint8List?>(<Future<Uint8List?>>[
        widget.coordinator.pictureInPictureButtonImage(active: false),
        widget.coordinator.pictureInPictureButtonImage(active: true),
      ]);
      start = images[0];
      stop = images[1];
    } on Object {
      // Material fallback is used on tests/non-iOS or older native bridges.
    }
    if (!mounted) return;
    setState(() {
      _startImage = start;
      _stopImage = stop;
    });
  }

  Future<void> _activate({required bool active}) async {
    if (_requestInFlight) return;
    setState(() => _requestInFlight = true);
    try {
      unawaited(HapticFeedback.lightImpact());
      if (active) {
        await widget.coordinator.stopPiP();
      } else {
        await (widget.onStartPiP?.call() ?? widget.coordinator.startPiP());
      }
    } catch (error) {
      widget.onError?.call(error);
    } finally {
      if (mounted) setState(() => _requestInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.coordinator,
      builder: (context, _) {
        final session = widget.coordinator.activeSession;
        final active =
            session?.pipState == NexusPiPState.active ||
            session?.pipState == NexusPiPState.suspended;
        final transitioning =
            _requestInFlight ||
            session?.pipState == NexusPiPState.starting ||
            session?.pipState == NexusPiPState.restoring ||
            session?.pipState == NexusPiPState.stopping;
        final enabled =
            !transitioning &&
            (active ||
                (widget.coordinator.isPiPSupported &&
                    session?.asset.canUsePiP == true &&
                    session?.isPiPPossible == true &&
                    session?.isExternalPlaybackActive == false &&
                    session?.accessRevoked == false));
        final label = active
            ? 'Вернуть видео в приложение'
            : 'Включить картинку в картинке';
        final hint = _disabledHint(
          coordinator: widget.coordinator,
          session: session,
          transitioning: transitioning,
        );
        final image = active ? _stopImage : _startImage;

        return Semantics(
          excludeSemantics: true,
          button: true,
          enabled: enabled,
          label: label,
          hint: enabled ? null : hint,
          value: transitioning ? 'Выполняется' : null,
          liveRegion: transitioning,
          child: Tooltip(
            message: enabled ? label : hint,
            child: NexusGlassButton(
              key: const ValueKey<String>('nexus-pip-button'),
              width: 48,
              height: 48,
              padding: EdgeInsets.zero,
              onPressed: enabled
                  ? () => unawaited(_activate(active: active))
                  : null,
              haptic: false,
              loading: transitioning,
              expandForDynamicType: false,
              semanticLabel: label,
              loadingSemanticLabel: 'Включение картинки в картинке',
              child: image == null
                  ? Icon(
                      active
                          ? Icons.picture_in_picture_rounded
                          : Icons.picture_in_picture_alt_rounded,
                      color: Colors.white,
                      size: 23,
                    )
                  : Image.memory(
                      image,
                      width: 23,
                      height: 23,
                      color: Colors.white,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.high,
                    ),
            ),
          ),
        );
      },
    );
  }

  static String _disabledHint({
    required NexusVideoPlaybackCoordinator coordinator,
    required NexusVideoPlaybackSession? session,
    required bool transitioning,
  }) {
    if (transitioning) return 'Подождите завершения перехода';
    if (!coordinator.isPiPSupported) {
      return 'Устройство не поддерживает картинку в картинке';
    }
    if (session == null) return 'Видео ещё не готово';
    if (session.accessRevoked) return 'Доступ к видео отозван';
    if (!session.asset.canUsePiP) return 'Для этого видео режим недоступен';
    if (session.isExternalPlaybackActive) {
      return 'Видео воспроизводится на внешнем экране';
    }
    return 'Видео подготавливается';
  }
}

/// Fullscreen regular-video surface. It intentionally owns only controls and
/// a native layer attachment; session lifetime belongs to the coordinator.
class NexusFullscreenVideoSurface extends StatefulWidget {
  const NexusFullscreenVideoSurface({
    super.key,
    required this.coordinator,
    required this.onClose,
    this.onStartPiP,
    this.onPiPStarted,
    this.onPiPError,
    this.onPlaybackError,
  });

  final NexusVideoPlaybackCoordinator coordinator;
  final VoidCallback onClose;
  final Future<void> Function()? onStartPiP;
  final VoidCallback? onPiPStarted;
  final ValueChanged<Object>? onPiPError;
  final ValueChanged<Object>? onPlaybackError;

  @override
  State<NexusFullscreenVideoSurface> createState() =>
      _NexusFullscreenVideoSurfaceState();
}

class _NexusFullscreenVideoSurfaceState
    extends State<NexusFullscreenVideoSurface>
    with SingleTickerProviderStateMixin {
  bool _controlsVisible = true;
  bool _didReportPiPStarted = false;
  bool _menuOpen = false;
  bool _isScrubbing = false;
  bool _bufferingVisible = false;
  double? _scrubPositionMs;
  String? _reportedPiPError;
  String? _reportedPlaybackError;
  String? _subtitleSessionId;
  bool _subtitleLoadInFlight = false;
  List<NexusVideoSubtitleTrack> _subtitleTracks =
      const <NexusVideoSubtitleTrack>[];
  Timer? _hideTimer;
  late final AnimationController _bufferingDelayController;

  @override
  void initState() {
    super.initState();
    _bufferingDelayController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addStatusListener(_bufferingDelayStatusChanged);
    widget.coordinator.addListener(_coordinatorChanged);
    _scheduleSubtitleLoad();
  }

  void _bufferingDelayStatusChanged(AnimationStatus status) {
    if (!mounted || status != AnimationStatus.completed) return;
    if (widget.coordinator.activeSession?.playbackState ==
        NexusVideoPlaybackState.buffering) {
      setState(() => _bufferingVisible = true);
    }
  }

  @override
  void didUpdateWidget(NexusFullscreenVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator != widget.coordinator) {
      oldWidget.coordinator.removeListener(_coordinatorChanged);
      widget.coordinator.addListener(_coordinatorChanged);
      _subtitleSessionId = null;
      _subtitleTracks = const <NexusVideoSubtitleTrack>[];
      _reportedPlaybackError = null;
      _reportedPiPError = null;
      _scheduleSubtitleLoad();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_keepsControlsVisibleForAccessibility) {
      _hideTimer?.cancel();
      if (!_controlsVisible) setState(() => _controlsVisible = true);
    } else {
      _scheduleHide();
    }
  }

  bool get _keepsControlsVisibleForAccessibility =>
      MediaQuery.maybeOf(context)?.accessibleNavigation ?? false;

  void _coordinatorChanged() {
    if (!mounted) return;
    final session = widget.coordinator.activeSession;
    _scheduleSubtitleLoad();
    _updateBuffering(
      session?.playbackState == NexusVideoPlaybackState.buffering,
    );

    if (session?.pipState == NexusPiPState.active) {
      _hideTimer?.cancel();
      if (_controlsVisible) setState(() => _controlsVisible = false);
      if (!_didReportPiPStarted) {
        _didReportPiPStarted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onPiPStarted?.call();
        });
      }
    } else {
      _didReportPiPStarted = false;
    }

    final playbackState = session?.playbackState;
    if (playbackState == NexusVideoPlaybackState.paused ||
        playbackState == NexusVideoPlaybackState.ready ||
        playbackState == NexusVideoPlaybackState.completed ||
        playbackState == NexusVideoPlaybackState.failed) {
      _hideTimer?.cancel();
      if (!_controlsVisible) setState(() => _controlsVisible = true);
    } else if (playbackState == NexusVideoPlaybackState.playing) {
      _scheduleHide();
    }

    final errorCode = session?.errorCode;
    if (session?.pipState == NexusPiPState.failed &&
        errorCode != null &&
        errorCode != _reportedPiPError) {
      _reportedPiPError = errorCode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onPiPError?.call(NexusVideoPolicyException(errorCode));
        }
      });
    }
    if (session?.playbackState == NexusVideoPlaybackState.failed &&
        errorCode != null &&
        errorCode != _reportedPlaybackError) {
      _reportedPlaybackError = errorCode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onPlaybackError?.call(NexusVideoPolicyException(errorCode));
        }
      });
    }
  }

  void _updateBuffering(bool buffering) {
    if (!buffering) {
      _bufferingDelayController.reset();
      if (_bufferingVisible) setState(() => _bufferingVisible = false);
      return;
    }
    if (_bufferingVisible || _bufferingDelayController.isAnimating) return;
    _bufferingDelayController.forward(from: 0);
  }

  void _scheduleSubtitleLoad() {
    if (!mounted || _subtitleLoadInFlight) return;
    final session = widget.coordinator.activeSession;
    if (session == null || session.id == _subtitleSessionId) return;
    final itemReady = switch (session.playbackState) {
      NexusVideoPlaybackState.ready ||
      NexusVideoPlaybackState.playing ||
      NexusVideoPlaybackState.paused ||
      NexusVideoPlaybackState.buffering => true,
      _ => false,
    };
    if (!itemReady) return;
    _subtitleLoadInFlight = true;
    unawaited(_loadSubtitleTracks(session.id));
  }

  Future<void> _loadSubtitleTracks(String sessionId) async {
    List<NexusVideoSubtitleTrack> tracks = const <NexusVideoSubtitleTrack>[];
    try {
      tracks = await widget.coordinator.subtitleTracks();
    } on Object {
      // A video without a legible AVMediaSelectionGroup has no CC control.
    }
    if (!mounted) return;
    final activeSessionId = widget.coordinator.activeSession?.id;
    setState(() {
      _subtitleLoadInFlight = false;
      if (activeSessionId == sessionId) {
        _subtitleSessionId = sessionId;
        _subtitleTracks = tracks;
      }
    });
  }

  Future<void> _selectSubtitleTrack(String? trackId) async {
    try {
      await widget.coordinator.selectSubtitleTrack(trackId);
      final sessionId = widget.coordinator.activeSession?.id;
      if (sessionId == null) return;
      final tracks = await widget.coordinator.subtitleTracks();
      if (!mounted || widget.coordinator.activeSession?.id != sessionId) return;
      setState(() => _subtitleTracks = tracks);
    } catch (error) {
      widget.onPlaybackError?.call(error);
    }
  }

  void _toggleControls() {
    final session = widget.coordinator.activeSession;
    if (_controlsVisible && session?.isPlaying != true) return;
    setState(() => _controlsVisible = !_controlsVisible);
    _scheduleHide();
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  void _setMenuOpen(bool open) {
    if (_menuOpen == open) return;
    setState(() => _menuOpen = open);
    if (open) {
      _hideTimer?.cancel();
    } else {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_controlsVisible ||
        !mounted ||
        _keepsControlsVisibleForAccessibility ||
        _menuOpen ||
        _isScrubbing ||
        widget.coordinator.activeSession?.isPlaying != true) {
      return;
    }
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          !_keepsControlsVisibleForAccessibility &&
          !_menuOpen &&
          !_isScrubbing &&
          widget.coordinator.activeSession?.isPlaying == true) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  Future<void> _togglePlayback(NexusVideoPlaybackSession session) async {
    try {
      final active =
          session.playbackState == NexusVideoPlaybackState.playing ||
          session.playbackState == NexusVideoPlaybackState.buffering;
      if (active) {
        await widget.coordinator.pause();
      } else {
        await widget.coordinator.play();
      }
      _showControls();
    } catch (error) {
      widget.onPlaybackError?.call(error);
    }
  }

  Future<void> _commitSeek(double value) async {
    final target = Duration(milliseconds: value.round());
    try {
      await widget.coordinator.seek(target);
    } catch (error) {
      widget.onPlaybackError?.call(error);
    } finally {
      if (mounted) {
        setState(() {
          _isScrubbing = false;
          _scrubPositionMs = null;
        });
        _scheduleHide();
      }
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _bufferingDelayController
      ..removeStatusListener(_bufferingDelayStatusChanged)
      ..dispose();
    widget.coordinator.removeListener(_coordinatorChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glassEnvironment = NexusGlassEnvironment.of(context);
    return AnimatedBuilder(
      animation: widget.coordinator,
      builder: (context, _) {
        final session = widget.coordinator.activeSession;
        if (session == null) {
          return const ColoredBox(
            color: Colors.black,
            child: Center(child: CircularProgressIndicator.adaptive()),
          );
        }
        final durationMs = session.duration.inMilliseconds;
        final nativePositionMs = session.position.inMilliseconds.clamp(
          0,
          durationMs <= 0 ? 0 : durationMs,
        );
        final displayedPositionMs = (_scrubPositionMs ?? nativePositionMs)
            .clamp(0, durationMs <= 0 ? 0 : durationMs)
            .toDouble();
        final animationDuration = glassEnvironment.reduceMotion
            ? const Duration(milliseconds: 110)
            : NexusMotionTokens.control;

        return Material(
          color: Colors.black,
          child: Semantics(
            container: true,
            label: 'Полноэкранное видео',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  NexusVideoPlayerSurface(sessionId: session.id),
                  _PlaybackStateOverlay(
                    session: session,
                    showBuffering: _bufferingVisible,
                  ),
                  IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: AnimatedOpacity(
                      key: const ValueKey<String>('nexus-video-controls'),
                      opacity: _controlsVisible ? 1 : 0,
                      duration: animationDuration,
                      curve: NexusMotionTokens.standard,
                      child: _VideoControlsChrome(
                        session: session,
                        displayedPositionMs: displayedPositionMs,
                        durationMs: durationMs,
                        subtitleTracks: _subtitleTracks,
                        coordinator: widget.coordinator,
                        onClose: widget.onClose,
                        onStartPiP: widget.onStartPiP,
                        onPiPError: widget.onPiPError,
                        onTogglePlayback: () =>
                            unawaited(_togglePlayback(session)),
                        onScrubStart: (value) {
                          _hideTimer?.cancel();
                          setState(() {
                            _isScrubbing = true;
                            _scrubPositionMs = value;
                          });
                        },
                        onScrubChanged: (value) {
                          setState(() => _scrubPositionMs = value);
                        },
                        onScrubEnd: (value) => unawaited(_commitSeek(value)),
                        onSpeedSelected: (rate) async {
                          try {
                            await widget.coordinator.setRate(rate);
                          } catch (error) {
                            widget.onPlaybackError?.call(error);
                          }
                        },
                        onSubtitleSelected: _selectSubtitleTrack,
                        onMenuVisibilityChanged: _setMenuOpen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PlaybackStateOverlay extends StatelessWidget {
  const _PlaybackStateOverlay({
    required this.session,
    required this.showBuffering,
  });

  final NexusVideoPlaybackSession session;
  final bool showBuffering;

  @override
  Widget build(BuildContext context) {
    if (session.playbackState == NexusVideoPlaybackState.failed ||
        session.accessRevoked) {
      final deleted =
          session.errorCode == 'message_deleted' ||
          session.errorCode == 'rights_changed' ||
          session.accessRevoked;
      return ColoredBox(
        color: Colors.black.withValues(alpha: 0.72),
        child: Center(
          child: Semantics(
            liveRegion: true,
            label: deleted
                ? 'Исходное видео больше недоступно'
                : 'Не удалось воспроизвести видео',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  deleted
                      ? Icons.lock_outline_rounded
                      : Icons.error_outline_rounded,
                  color: Colors.white70,
                  size: 38,
                ),
                const SizedBox(height: 12),
                Text(
                  deleted
                      ? 'Исходное видео больше недоступно'
                      : 'Не удалось воспроизвести видео',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final loading = session.playbackState == NexusVideoPlaybackState.loading;
    if (!loading && !showBuffering) return const SizedBox.shrink();
    return IgnorePointer(
      child: Center(
        child: Semantics(
          label: loading ? 'Видео загружается' : 'Видео буферизуется',
          child: NexusGlassSurface(
            key: const ValueKey<String>('nexus-video-buffering-indicator'),
            width: 52,
            height: 52,
            borderRadius: BorderRadius.circular(26),
            configuration: const NexusGlassConfiguration(
              tint: Color(0x52000000),
              blurSigma: 14,
            ),
            child: const Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoControlsChrome extends StatelessWidget {
  const _VideoControlsChrome({
    required this.session,
    required this.displayedPositionMs,
    required this.durationMs,
    required this.subtitleTracks,
    required this.coordinator,
    required this.onClose,
    required this.onStartPiP,
    required this.onPiPError,
    required this.onTogglePlayback,
    required this.onScrubStart,
    required this.onScrubChanged,
    required this.onScrubEnd,
    required this.onSpeedSelected,
    required this.onSubtitleSelected,
    required this.onMenuVisibilityChanged,
  });

  final NexusVideoPlaybackSession session;
  final double displayedPositionMs;
  final int durationMs;
  final List<NexusVideoSubtitleTrack> subtitleTracks;
  final NexusVideoPlaybackCoordinator coordinator;
  final VoidCallback onClose;
  final Future<void> Function()? onStartPiP;
  final ValueChanged<Object>? onPiPError;
  final VoidCallback onTogglePlayback;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubChanged;
  final ValueChanged<double> onScrubEnd;
  final Future<void> Function(double rate) onSpeedSelected;
  final Future<void> Function(String? trackId) onSubtitleSelected;
  final ValueChanged<bool> onMenuVisibilityChanged;

  @override
  Widget build(BuildContext context) {
    final playingOrBuffering =
        session.playbackState == NexusVideoPlaybackState.playing ||
        session.playbackState == NexusVideoPlaybackState.buffering;
    final playable =
        !session.accessRevoked &&
        session.playbackState != NexusVideoPlaybackState.loading &&
        session.playbackState != NexusVideoPlaybackState.failed;
    final seekable = playable && durationMs > 0;
    final position = Duration(milliseconds: displayedPositionMs.round());
    final duration = Duration(milliseconds: durationMs);
    final remaining = duration - position;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xA6000000),
            Colors.transparent,
            Color(0xD9000000),
          ],
          stops: <double>[0, 0.46, 1],
        ),
      ),
      child: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                _RoundVideoControl(
                  tooltip: 'Закрыть видео',
                  icon: Icons.close_rounded,
                  onPressed: onClose,
                ),
                const Spacer(),
                NexusPiPButton(
                  coordinator: coordinator,
                  onStartPiP: onStartPiP,
                  onError: onPiPError,
                ),
              ],
            ),
            Expanded(
              child: Center(
                child: _PrimaryPlaybackButton(
                  playing: playingOrBuffering,
                  completed:
                      session.playbackState ==
                      NexusVideoPlaybackState.completed,
                  enabled: playable,
                  onPressed: onTogglePlayback,
                ),
              ),
            ),
            NexusGlassSurface(
              borderRadius: BorderRadius.circular(20),
              configuration: const NexusGlassConfiguration(
                tint: Color(0x4A000000),
                blurSigma: 16,
                borderOpacity: 0.08,
                shadowOpacity: 0.2,
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _VideoTimeline(
                    position: position,
                    duration: duration,
                    remaining: remaining,
                    displayedPositionMs: displayedPositionMs,
                    durationMs: durationMs,
                    seekable: seekable,
                    onScrubStart: onScrubStart,
                    onScrubChanged: onScrubChanged,
                    onScrubEnd: onScrubEnd,
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      spacing: 0,
                      children: <Widget>[
                        _VideoSpeedControl(
                          rate: session.rate,
                          enabled: playable,
                          onSelected: onSpeedSelected,
                          onMenuVisibilityChanged: onMenuVisibilityChanged,
                        ),
                        if (subtitleTracks.isNotEmpty)
                          _VideoSubtitleControl(
                            tracks: subtitleTracks,
                            enabled: playable,
                            onSelected: onSubtitleSelected,
                            onMenuVisibilityChanged: onMenuVisibilityChanged,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoTimeline extends StatelessWidget {
  const _VideoTimeline({
    required this.position,
    required this.duration,
    required this.remaining,
    required this.displayedPositionMs,
    required this.durationMs,
    required this.seekable,
    required this.onScrubStart,
    required this.onScrubChanged,
    required this.onScrubEnd,
  });

  final Duration position;
  final Duration duration;
  final Duration remaining;
  final double displayedPositionMs;
  final int durationMs;
  final bool seekable;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubChanged;
  final ValueChanged<double> onScrubEnd;

  @override
  Widget build(BuildContext context) {
    final elapsed = _VideoTimeLabel(value: _durationLabel(position));
    final left = _VideoTimeLabel(
      value:
          '-${_durationLabel(remaining.isNegative ? Duration.zero : remaining)}',
    );
    final slider = _buildSlider(context);
    final largeText = MediaQuery.textScalerOf(context).scale(12) >= 19;
    if (largeText) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          slider,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[elapsed, left],
            ),
          ),
        ],
      );
    }
    return Row(
      children: <Widget>[
        elapsed,
        Expanded(child: slider),
        left,
      ],
    );
  }

  Widget _buildSlider(BuildContext context) => Semantics(
    label: 'Позиция видео',
    child: SliderTheme(
      data: SliderTheme.of(context).copyWith(
        activeTrackColor: Colors.white,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.28),
        disabledActiveTrackColor: Colors.white38,
        disabledInactiveTrackColor: Colors.white12,
        thumbColor: Colors.white,
        overlayColor: Colors.white12,
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      ),
      child: Slider(
        value: displayedPositionMs,
        max: durationMs <= 0 ? 1 : durationMs.toDouble(),
        onChangeStart: seekable ? onScrubStart : null,
        onChanged: seekable ? onScrubChanged : null,
        onChangeEnd: seekable ? onScrubEnd : null,
        semanticFormatterCallback: (value) =>
            '${_durationLabel(Duration(milliseconds: value.round()))} из ${_durationLabel(duration)}',
      ),
    ),
  );
}

class _PrimaryPlaybackButton extends StatelessWidget {
  const _PrimaryPlaybackButton({
    required this.playing,
    required this.completed,
    required this.enabled,
    required this.onPressed,
  });

  final bool playing;
  final bool completed;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = playing
        ? 'Пауза'
        : completed
        ? 'Воспроизвести снова'
        : 'Воспроизвести';
    return NexusGlassButton(
      width: 64,
      height: 64,
      padding: EdgeInsets.zero,
      onPressed: enabled ? onPressed : null,
      semanticLabel: label,
      expandForDynamicType: false,
      child: Icon(
        playing
            ? Icons.pause_rounded
            : completed
            ? Icons.replay_rounded
            : Icons.play_arrow_rounded,
        color: Colors.white,
        size: 36,
      ),
    );
  }
}

class _VideoTimeLabel extends StatelessWidget {
  const _VideoTimeLabel({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 46),
    child: Text(
      value,
      textAlign: TextAlign.center,
      maxLines: 1,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
      ),
    ),
  );
}

class _VideoSpeedControl extends StatelessWidget {
  const _VideoSpeedControl({
    required this.rate,
    required this.enabled,
    required this.onSelected,
    required this.onMenuVisibilityChanged,
  });

  static const List<double> _rates = <double>[0.5, 1, 1.5, 2];

  final double rate;
  final bool enabled;
  final Future<void> Function(double rate) onSelected;
  final ValueChanged<bool> onMenuVisibilityChanged;

  @override
  Widget build(BuildContext context) {
    final label = '${_formatRate(rate)}×';
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Скорость воспроизведения $label',
      hint: 'Открывает список скоростей',
      child: SizedBox.square(
        dimension: 48,
        child: ExcludeSemantics(
          child: PopupMenuButton<double>(
            tooltip: 'Скорость воспроизведения',
            enabled: enabled,
            initialValue: _nearestSupportedRate(rate),
            onOpened: () => onMenuVisibilityChanged(true),
            onCanceled: () => onMenuVisibilityChanged(false),
            onSelected: (value) {
              onMenuVisibilityChanged(false);
              unawaited(onSelected(value));
            },
            itemBuilder: (_) => _rates
                .map(
                  (value) => CheckedPopupMenuItem<double>(
                    value: value,
                    checked: value == _nearestSupportedRate(rate),
                    child: Text('${_formatRate(value)}×'),
                  ),
                )
                .toList(growable: false),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: enabled ? Colors.white : Colors.white38,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static double _nearestSupportedRate(double value) => _rates.reduce(
    (current, candidate) => (candidate - value).abs() < (current - value).abs()
        ? candidate
        : current,
  );

  static String _formatRate(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);
}

class _VideoSubtitleControl extends StatelessWidget {
  const _VideoSubtitleControl({
    required this.tracks,
    required this.enabled,
    required this.onSelected,
    required this.onMenuVisibilityChanged,
  });

  static const String _offValue = '__nexus_subtitles_off__';

  final List<NexusVideoSubtitleTrack> tracks;
  final bool enabled;
  final Future<void> Function(String? trackId) onSelected;
  final ValueChanged<bool> onMenuVisibilityChanged;

  @override
  Widget build(BuildContext context) {
    final selected = tracks.where((track) => track.isSelected).firstOrNull;
    final label = selected == null
        ? 'Субтитры выключены'
        : 'Субтитры: ${selected.displayName}';
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      hint: 'Открывает список субтитров',
      child: SizedBox.square(
        dimension: 48,
        child: ExcludeSemantics(
          child: PopupMenuButton<String>(
            tooltip: 'Субтитры',
            enabled: enabled,
            initialValue: selected?.id ?? _offValue,
            onOpened: () => onMenuVisibilityChanged(true),
            onCanceled: () => onMenuVisibilityChanged(false),
            onSelected: (value) {
              onMenuVisibilityChanged(false);
              unawaited(onSelected(value == _offValue ? null : value));
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              CheckedPopupMenuItem<String>(
                value: _offValue,
                checked: selected == null,
                child: const Text('Выключены'),
              ),
              ...tracks.map(
                (track) => CheckedPopupMenuItem<String>(
                  value: track.id,
                  checked: track.id == selected?.id,
                  child: Text(track.displayName),
                ),
              ),
            ],
            child: Icon(
              Icons.closed_caption_rounded,
              color: enabled ? Colors.white : Colors.white38,
              size: 23,
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundVideoControl extends StatelessWidget {
  const _RoundVideoControl({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => NexusGlassIconButton(
    icon: icon,
    onPressed: onPressed,
    tooltip: tooltip,
    size: 48,
    iconSize: 23,
    color: Colors.white,
  );
}

String _durationLabel(Duration value) {
  final safe = value.isNegative ? Duration.zero : value;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '${safe.inMinutes}:$seconds';
}
