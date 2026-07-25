import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../services/media_session_coordinator.dart';
import '../services/video_note_playback_service.dart';
import '../utils/locale_utils.dart';

/// Production inline player for circular video notes.
///
/// The original API ([url], [localPath], [size], [durationSeconds]) remains
/// source-compatible. Message metadata and one-view lifecycle are optional so
/// call sites can migrate independently.
class VideoCircle extends StatefulWidget {
  const VideoCircle({
    super.key,
    this.url,
    this.localPath,
    this.size = 220,
    this.durationSeconds,
    this.messageId,
    this.viewOnce = false,
    this.time,
    this.status,
    this.onViewOnceConsumed,
    this.onVisibilityChanged,
  });

  final String? url;
  final String? localPath;
  final double size;
  final int? durationSeconds;

  /// Stable server-side id. A private instance id is used while it is absent.
  final String? messageId;
  final bool viewOnce;
  final String? time;
  final String? status;
  final FutureOr<void> Function()? onViewOnceConsumed;
  final ValueChanged<bool>? onVisibilityChanged;

  @override
  State<VideoCircle> createState() => _VideoCircleState();
}

class _VideoCircleState extends State<VideoCircle>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final Object _playbackOwner = Object();
  final VideoNotePlaybackService _playback = VideoNotePlaybackService.shared;
  final MediaSessionCoordinator _mediaSession =
      MediaSessionCoordinator.instance;

  VideoPlayerController? _controller;
  late final AnimationController _consumeAnimation;
  late String _playbackId;

  bool _isInitialized = false;
  bool _isError = false;
  bool _completed = false;
  bool _completionHandled = false;
  bool _isConsuming = false;
  bool _consumed = false;
  bool _consumedCallbackSent = false;
  bool _startedViewOncePlayback = false;
  bool? _lastReportedVisibility;
  MediaSessionActivity? _ownedMediaActivity;

  int _sourceGeneration = 0;
  int _lastUiTickMicros = 0;
  int _lastVisibilityTickMicros = 0;
  Future<void> _toggleTail = Future<void>.value();

  bool get _hasSource =>
      (widget.url?.trim().isNotEmpty ?? false) ||
      (widget.localPath?.trim().isNotEmpty ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _playbackId = _idFor(widget);
    _consumeAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 540),
    );
    unawaited(_initializeSource(_sourceGeneration));
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisibility());
  }

  @override
  void didUpdateWidget(covariant VideoCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged =
        oldWidget.url != widget.url || oldWidget.localPath != widget.localPath;
    final identityChanged = oldWidget.messageId != widget.messageId;
    if (identityChanged) {
      final previousId = _playbackId;
      unawaited(_releaseMediaSessionOwnership());
      _playbackId = _idFor(widget);
      unawaited(
        _playback.deactivate(messageId: previousId, owner: _playbackOwner),
      );
    }
    if (sourceChanged) {
      unawaited(_reloadSource());
    }
    if (oldWidget.viewOnce != widget.viewOnce) {
      _completionHandled = false;
      _consumed = false;
      _isConsuming = false;
      _consumedCallbackSent = false;
      _startedViewOncePlayback = false;
      _consumeAnimation.reset();
    }
    if (oldWidget.onVisibilityChanged != widget.onVisibilityChanged) {
      _lastReportedVisibility = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisibility());
  }

  String _idFor(VideoCircle value) {
    final id = value.messageId?.trim();
    if (id != null && id.isNotEmpty) return id;
    return 'video-note-${identityHashCode(this)}';
  }

  Future<void> _reloadSource() async {
    final generation = ++_sourceGeneration;
    await _releaseController();
    if (!mounted || generation != _sourceGeneration) return;
    _resetPlaybackLifecycle();
    await _initializeSource(generation);
  }

  void _resetPlaybackLifecycle() {
    _completed = false;
    _completionHandled = false;
    _isConsuming = false;
    _consumed = false;
    _consumedCallbackSent = false;
    _startedViewOncePlayback = false;
    _consumeAnimation.reset();
  }

  Future<void> _initializeSource(int generation) async {
    if (!_hasSource) {
      if (mounted && generation == _sourceGeneration) {
        setState(() {
          _isInitialized = false;
          _isError = false;
        });
      }
      return;
    }

    if (mounted && generation == _sourceGeneration) {
      setState(() {
        _isError = false;
      });
    }

    VideoPlayerController? controller;
    try {
      final localPath = widget.localPath?.trim();
      if (localPath != null && localPath.isNotEmpty) {
        final file = File(localPath);
        if (!await file.exists()) {
          throw StateError('Local video note file does not exist');
        }
        controller = VideoPlayerController.file(file);
      } else {
        final uri = Uri.tryParse(widget.url?.trim() ?? '');
        if (uri == null || !uri.hasScheme) {
          throw const FormatException('Invalid video note URL');
        }
        controller = VideoPlayerController.networkUrl(uri);
      }

      controller.addListener(_handleControllerTick);
      await controller.initialize().timeout(const Duration(seconds: 15));
      await controller.setLooping(false);
      await controller.setVolume(0);

      if (!mounted || generation != _sourceGeneration) {
        controller.removeListener(_handleControllerTick);
        await controller.dispose();
        return;
      }

      setState(() {
        _controller = controller;
        _isInitialized = true;
        _isError = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisibility());
    } catch (error, stackTrace) {
      debugPrint('VideoCircle initialization failed: $error\n$stackTrace');
      try {
        controller?.removeListener(_handleControllerTick);
        await controller?.dispose();
      } catch (_) {}
      if (mounted && generation == _sourceGeneration) {
        setState(() {
          _controller = null;
          _isInitialized = false;
          _isError = true;
        });
      }
    }
  }

  void _handleControllerTick() {
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final value = controller.value;

    if (value.hasError && !_isError) {
      setState(() {
        _isError = true;
      });
      unawaited(_releaseFailedPlayback(controller));
      return;
    }

    final now = DateTime.now().microsecondsSinceEpoch;
    if (now - _lastVisibilityTickMicros >= 180000) {
      _lastVisibilityTickMicros = now;
      _checkVisibility();
    }

    final duration = value.duration;
    final nearEnd =
        duration > Duration.zero &&
        value.position >= duration - const Duration(milliseconds: 90);
    if ((value.isCompleted || (nearEnd && !value.isPlaying)) &&
        !_completionHandled) {
      _completionHandled = true;
      unawaited(_handlePlaybackCompleted());
    }

    if (now - _lastUiTickMicros >= 33000) {
      _lastUiTickMicros = now;
      setState(() {});
    }
  }

  Future<void> _handlePlaybackCompleted() async {
    final controller = _controller;
    try {
      await controller?.setVolume(0);
    } catch (_) {}
    await _playback.deactivate(messageId: _playbackId, owner: _playbackOwner);
    await _releaseMediaSessionOwnership();
    if (!mounted) return;

    if (widget.viewOnce) {
      await _consumeViewOnce();
    } else {
      setState(() => _completed = true);
    }
  }

  Future<void> _consumeViewOnce() async {
    if (_isConsuming || _consumed) return;
    setState(() => _isConsuming = true);
    unawaited(HapticFeedback.lightImpact());

    if (!mounted) return;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _consumeAnimation.duration = reduceMotion
        ? const Duration(milliseconds: 180)
        : const Duration(milliseconds: 540);
    await _consumeAnimation.forward(from: 0);
    if (!mounted) return;
    setState(() {
      _isConsuming = false;
      _consumed = true;
    });

    // Let the local disappear animation finish before the owner removes the
    // message from its list/cache. Calling the callback first made the widget
    // disappear immediately and skipped the one-view particle transition.
    await _notifyViewOnceConsumed();
  }

  Future<void> _notifyViewOnceConsumed() async {
    if (_consumedCallbackSent) return;
    _consumedCallbackSent = true;
    try {
      await widget.onViewOnceConsumed?.call();
    } catch (error, stackTrace) {
      debugPrint('VideoCircle consume callback failed: $error\n$stackTrace');
    }
  }

  Future<void> _togglePlayback() async {
    final result = _toggleTail.then<void>((_) => _performTogglePlayback());
    _toggleTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await result;
  }

  Future<void> _performTogglePlayback() async {
    final controller = _controller;
    if (controller == null || !_isInitialized || _isConsuming || _consumed) {
      return;
    }

    unawaited(HapticFeedback.selectionClick());
    try {
      if (controller.value.isPlaying) {
        await _pauseFromCoordinator();
        await _playback.deactivate(
          messageId: _playbackId,
          owner: _playbackOwner,
        );
        await _releaseMediaSessionOwnership();
        return;
      }

      final mediaActivity = _mediaActivityForCurrentMessage();
      final mediaResult = await _mediaSession.request(
        mediaActivity,
        hooks: MediaSessionClientHooks(
          onPause: (_) => _pauseFromCoordinator(),
          onStop: (_) => _stopFromMediaSession(),
          onReleaseResources: (_) => _pauseFromCoordinator(),
        ),
      );
      if (!mediaResult.acquired) return;
      _ownedMediaActivity = mediaActivity;

      await _playback.activate(
        messageId: _playbackId,
        owner: _playbackOwner,
        pause: _pauseFromCoordinator,
      );
      if (!mounted || controller != _controller) {
        await _playback.deactivate(
          messageId: _playbackId,
          owner: _playbackOwner,
        );
        await _releaseMediaSessionOwnership();
        return;
      }

      final duration = controller.value.duration;
      final atEnd =
          duration > Duration.zero &&
          controller.value.position >=
              duration - const Duration(milliseconds: 90);
      if (_completed || atEnd) {
        if (widget.viewOnce && _completionHandled) return;
        await controller.seekTo(Duration.zero);
        _completed = false;
        _completionHandled = false;
      }
      await controller.setVolume(1);
      await controller.play();
      if (widget.viewOnce) {
        _startedViewOncePlayback = true;
      }
      if (mounted) setState(() {});
    } catch (error, stackTrace) {
      debugPrint('VideoCircle playback failed: $error\n$stackTrace');
      await _playback.deactivate(messageId: _playbackId, owner: _playbackOwner);
      await _releaseMediaSessionOwnership();
      if (mounted) setState(() => _isError = true);
    }
  }

  MediaSessionActivity _mediaActivityForCurrentMessage() {
    if (widget.viewOnce) {
      return MediaSessionActivity.oneTimeVideoNotePlayback(
        messageId: _playbackId,
      );
    }
    return MediaSessionActivity.normalVideoPlayback(
      sessionId: 'video-note:$_playbackId',
    );
  }

  Future<void> _releaseMediaSessionOwnership() async {
    final activity = _ownedMediaActivity;
    if (activity == null) return;
    _ownedMediaActivity = null;
    await _mediaSession.release(activity);
  }

  Future<void> _stopFromMediaSession() async {
    await _pauseFromCoordinator();
    await _playback.deactivate(messageId: _playbackId, owner: _playbackOwner);
    if (widget.viewOnce && _startedViewOncePlayback) {
      if (mounted) {
        await _consumeViewOnce();
      } else {
        await _notifyViewOnceConsumed();
      }
    }
  }

  Future<void> _pauseFromCoordinator() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.pause();
      await controller.setVolume(0);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _releaseFailedPlayback(VideoPlayerController controller) async {
    if (_controller != controller) return;
    await _pauseFromCoordinator();
    await _playback.deactivate(messageId: _playbackId, owner: _playbackOwner);
    await _releaseMediaSessionOwnership();
  }

  void _checkVisibility() {
    if (!mounted) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return;
    }

    final topLeft = renderObject.localToGlobal(Offset.zero);
    final rect = topLeft & renderObject.size;
    final viewport = Offset.zero & MediaQuery.sizeOf(context);
    final intersection = rect.intersect(viewport);
    final visible =
        !intersection.isEmpty &&
        intersection.width > 1 &&
        intersection.height > 1;

    if (_lastReportedVisibility != visible) {
      _lastReportedVisibility = visible;
      widget.onVisibilityChanged?.call(visible);
    }
    if (!visible &&
        ((_controller?.value.isPlaying ?? false) ||
            (widget.viewOnce && _startedViewOncePlayback))) {
      unawaited(_pauseBecauseHidden());
    }
  }

  Future<void> _pauseBecauseHidden() async {
    await _pauseFromCoordinator();
    await _playback.deactivate(messageId: _playbackId, owner: _playbackOwner);
    await _releaseMediaSessionOwnership();
    if (widget.viewOnce && _startedViewOncePlayback) {
      await _consumeViewOnce();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        ((_controller?.value.isPlaying ?? false) ||
            (widget.viewOnce && _startedViewOncePlayback))) {
      unawaited(_pauseBecauseHidden());
    }
  }

  Future<void> _releaseController({bool consumeStartedViewOnce = false}) async {
    await _playback.deactivate(messageId: _playbackId, owner: _playbackOwner);
    await _releaseMediaSessionOwnership();
    final controller = _controller;
    _controller = null;
    _isInitialized = false;
    if (controller != null) {
      try {
        controller.removeListener(_handleControllerTick);
        await controller.setVolume(0);
        await controller.pause();
        await controller.dispose();
      } catch (_) {}
    }
    if (consumeStartedViewOnce && widget.viewOnce && _startedViewOncePlayback) {
      await _notifyViewOnceConsumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_lastReportedVisibility == true) {
      widget.onVisibilityChanged?.call(false);
    }
    _consumeAnimation.dispose();
    unawaited(_releaseController(consumeStartedViewOnce: true));
    super.dispose();
  }

  String _formatDuration(int seconds) {
    final safe = math.max(0, seconds);
    final minutes = (safe ~/ 60).toString().padLeft(2, '0');
    final remainder = (safe % 60).toString().padLeft(2, '0');
    return '$minutes:$remainder';
  }

  double _resolvedSize(BuildContext context) {
    final available = math.max(120.0, MediaQuery.sizeOf(context).width - 24);
    final requested = widget.size.clamp(190.0, 240.0).toDouble();
    return math.min(requested, available);
  }

  @override
  Widget build(BuildContext context) {
    final size = _resolvedSize(context);
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    if (_consumed) {
      return AnimatedSize(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        child: const SizedBox.shrink(),
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Widget content;
    if (_isError) {
      content = _placeholder(size, isDark, error: true);
    } else if (!_isInitialized || _controller == null) {
      content = _loadingPlaceholder(size, isDark);
    } else {
      content = _player(_controller!, size);
    }

    final consumedOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: _consumeAnimation,
        curve: reduceMotion
            ? Curves.easeOut
            : const Interval(0.18, 1, curve: Curves.easeInCubic),
      ),
    );
    final consumedScale = Tween<double>(begin: 1, end: 0.92).animate(
      CurvedAnimation(parent: _consumeAnimation, curve: Curves.easeInOutCubic),
    );

    return AnimatedSize(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: FadeTransition(
        opacity: consumedOpacity,
        child: ScaleTransition(
          scale: consumedScale,
          child: Stack(
            children: [
              content,
              if (_isConsuming && !reduceMotion)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipOval(
                      child: AnimatedBuilder(
                        animation: _consumeAnimation,
                        builder: (context, _) => CustomPaint(
                          painter: _VideoNoteParticlePainter(
                            progress: _consumeAnimation.value,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _player(VideoPlayerController controller, double size) {
    final value = controller.value;
    final positionMs = value.position.inMilliseconds.toDouble();
    final durationMs = math.max(1, value.duration.inMilliseconds).toDouble();
    final progress = (positionMs / durationMs).clamp(0.0, 1.0);
    final remaining = math.max(0, (value.duration - value.position).inSeconds);
    final duration = widget.durationSeconds ?? value.duration.inSeconds;
    final displayedSeconds = value.isPlaying ? remaining : duration;
    final videoWidth = value.size.width == 0 ? size : value.size.width;
    final videoHeight = value.size.height == 0 ? size : value.size.height;

    final action = value.isPlaying
        ? tr(context, 'Пауза видеосообщения', 'Pause video message')
        : tr(context, 'Воспроизвести видеосообщение', 'Play video message');
    final oneViewSuffix = widget.viewOnce
        ? tr(context, ', один просмотр', ', view once')
        : '';

    return Semantics(
      button: true,
      enabled: !_isConsuming,
      label: '$action$oneViewSuffix',
      value: _formatDuration(displayedSeconds),
      hint: value.isPlaying
          ? tr(context, 'Коснитесь, чтобы остановить', 'Tap to pause')
          : tr(context, 'Коснитесь, чтобы воспроизвести', 'Tap to play'),
      onTap: () => unawaited(_togglePlayback()),
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () => unawaited(_togglePlayback()),
          child: SizedBox.square(
            dimension: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                ClipOval(
                  child: SizedBox.square(
                    dimension: size,
                    child: FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(
                        width: videoWidth,
                        height: videoHeight,
                        child: VideoPlayer(controller),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.28),
                            blurRadius: 18,
                            spreadRadius: -7,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ProgressRingPainter(
                        progress: progress,
                        visible: value.isPlaying || progress > 0,
                        paused: !value.isPlaying,
                      ),
                    ),
                  ),
                ),
                if (!value.isPlaying) const _CompactPlayButton(),
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: _MetadataCapsule(
                    icon: widget.viewOnce
                        ? Icons.looks_one_rounded
                        : (value.isPlaying
                              ? Icons.volume_up_rounded
                              : Icons.play_arrow_rounded),
                    text: _formatDuration(displayedSeconds),
                  ),
                ),
                if ((widget.time?.isNotEmpty ?? false) ||
                    (widget.status?.isNotEmpty ?? false))
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: _MetadataCapsule(
                      text: [
                        if (widget.time?.isNotEmpty ?? false) widget.time!,
                        if (widget.status?.isNotEmpty ?? false) widget.status!,
                      ].join(' '),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _loadingPlaceholder(double size, bool isDark) {
    return Semantics(
      label: tr(context, 'Видеосообщение загружается', 'Loading video message'),
      liveRegion: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF17191F) : const Color(0xFFE9ECF2),
          shape: BoxShape.circle,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
        alignment: Alignment.center,
        child: SizedBox.square(
          dimension: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }

  Widget _placeholder(double size, bool isDark, {required bool error}) {
    return Semantics(
      label: tr(
        context,
        'Не удалось воспроизвести видеосообщение',
        'Could not play video message',
      ),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF17191F)
              : Colors.black.withValues(alpha: 0.05),
          shape: BoxShape.circle,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
        alignment: Alignment.center,
        child: Icon(
          error ? Icons.broken_image_outlined : Icons.play_arrow_rounded,
          size: 34,
          color: isDark ? Colors.white54 : Colors.black45,
        ),
      ),
    );
  }
}

class _CompactPlayButton extends StatelessWidget {
  const _CompactPlayButton();

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0xC9212329),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 0.8,
            ),
          ),
          alignment: Alignment.center,
          child: const Padding(
            padding: EdgeInsets.only(left: 2),
            child: Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 28,
            ),
          ),
        ),
      ),
    );
  }
}

class _MetadataCapsule extends StatelessWidget {
  const _MetadataCapsule({required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 24),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xC91B1D22),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.10),
              width: 0.7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 12,
                  color: Colors.white.withValues(alpha: 0.9),
                ),
                const SizedBox(width: 3),
              ],
              Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressRingPainter extends CustomPainter {
  const _ProgressRingPainter({
    required this.progress,
    required this.visible,
    required this.paused,
  });

  final double progress;
  final bool visible;
  final bool paused;

  @override
  void paint(Canvas canvas, Size size) {
    if (!visible) return;
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - 2;
    final track = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawCircle(center, radius, track);

    if (progress <= 0) return;
    final active = Paint()
      ..color = paused ? const Color(0xB30A84FF) : const Color(0xFF0A84FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      progress.clamp(0.0, 1.0) * math.pi * 2,
      false,
      active,
    );
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.visible != visible ||
        oldDelegate.paused != paused;
  }
}

class _VideoNoteParticlePainter extends CustomPainter {
  const _VideoNoteParticlePainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final eased = Curves.easeInCubic.transform(progress.clamp(0.0, 1.0));
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2;
    final clip = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    canvas.save();
    canvas.clipPath(clip);

    const count = 36;
    for (var index = 0; index < count; index++) {
      final angle = index * 2.399963229728653;
      final seedRadius = radius * (0.12 + ((index * 37) % 79) / 100);
      final origin =
          center + Offset(math.cos(angle), math.sin(angle)) * seedRadius;
      final drift = Offset(
        radius * (0.18 + (index % 5) * 0.035) * eased,
        -radius * (0.05 + (index % 7) * 0.018) * eased,
      );
      final particleRadius = 1.2 + (index % 4) * 0.55;
      final paint = Paint()
        ..color = Color.lerp(
          const Color(0xFF0A84FF),
          Colors.white,
          (index % 5) / 6,
        )!.withValues(alpha: (1 - eased) * 0.72);
      canvas.drawCircle(
        origin + drift,
        particleRadius * (1 - eased * 0.35),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VideoNoteParticlePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
