import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../application/nexus_story_playback_coordinator.dart';
import '../domain/nexus_story_models.dart';

typedef NexusVideoControllerBuilder =
    VideoPlayerController Function(NexusStoryVideo media);

/// Production adapter between the Stories playback abstraction and
/// `video_player`. The factory also acts as a small render registry so the
/// viewer can display the controller owned by [NexusStoryPlaybackCoordinator]
/// without creating a second player.
class NexusVideoPlayerFactory extends ChangeNotifier
    implements NexusStoryPlayerFactory {
  NexusVideoPlayerFactory({
    NexusVideoControllerBuilder? controllerBuilder,
    this.httpHeaders = const <String, String>{},
  }) : _controllerBuilder = controllerBuilder;

  final NexusVideoControllerBuilder? _controllerBuilder;
  final Map<String, String> httpHeaders;
  final Map<Uri, NexusVideoPlayerAdapter> _players =
      <Uri, NexusVideoPlayerAdapter>{};

  @override
  NexusVideoPlayerAdapter create() => NexusVideoPlayerAdapter._(this);

  NexusVideoPlayerAdapter? playerFor(NexusStoryVideo media) =>
      _players[media.remoteUri];

  VideoPlayerController? controllerFor(NexusStoryVideo media) =>
      playerFor(media)?.controller;

  VideoPlayerController _makeController(NexusStoryVideo media) {
    return _controllerBuilder?.call(media) ??
        VideoPlayerController.networkUrl(
          media.remoteUri,
          httpHeaders: httpHeaders,
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
        );
  }

  void _register(NexusStoryVideo media, NexusVideoPlayerAdapter player) {
    _players[media.remoteUri] = player;
    notifyListeners();
  }

  void _unregister(NexusVideoPlayerAdapter player) {
    final media = player.media;
    if (media != null && identical(_players[media.remoteUri], player)) {
      _players.remove(media.remoteUri);
      notifyListeners();
    }
  }
}

class NexusVideoPlayerAdapter implements NexusStoryPlayer {
  NexusVideoPlayerAdapter._(this._factory);

  final NexusVideoPlayerFactory _factory;
  VideoPlayerController? _controller;
  NexusStoryVideo? _media;
  bool _disposed = false;

  NexusStoryVideo? get media => _media;
  VideoPlayerController? get controller => _controller;

  @override
  bool get isPrepared => _controller?.value.isInitialized ?? false;

  @override
  bool get isPlaying => _controller?.value.isPlaying ?? false;

  @override
  Future<void> prepare(NexusStoryVideo media) async {
    if (_disposed) throw StateError('The story player is disposed.');
    if (_media?.remoteUri == media.remoteUri && isPrepared) return;
    await _releaseController();
    final controller = _factory._makeController(media);
    _controller = controller;
    _media = media;
    try {
      await controller.initialize();
      await controller.setLooping(false);
      if (_disposed) {
        await controller.dispose();
        return;
      }
      _factory._register(media, this);
    } catch (_) {
      _controller = null;
      _media = null;
      await controller.dispose();
      rethrow;
    }
  }

  @override
  Future<void> play() async {
    final controller = _requireController();
    if (controller.value.position >= controller.value.duration) {
      await controller.seekTo(Duration.zero);
    }
    await controller.play();
  }

  @override
  Future<void> pause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.pause();
  }

  @override
  Future<void> setMuted(bool muted) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.setVolume(muted ? 0 : 1);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _releaseController();
  }

  VideoPlayerController _requireController() {
    final controller = _controller;
    if (_disposed || controller == null || !controller.value.isInitialized) {
      throw StateError('The story video is not prepared.');
    }
    return controller;
  }

  Future<void> _releaseController() async {
    _factory._unregister(this);
    final controller = _controller;
    _controller = null;
    _media = null;
    if (controller == null) return;
    if (controller.value.isInitialized) await controller.pause();
    await controller.dispose();
  }
}

/// Renders the controller already owned by the playback coordinator and keeps
/// the cover visible until an actual frame is available.
class NexusStoryVideoSurface extends StatefulWidget {
  const NexusStoryVideoSurface({
    super.key,
    required this.media,
    required this.factory,
    this.fit = BoxFit.cover,
    this.onBufferingChanged,
  });

  final NexusStoryVideo media;
  final NexusVideoPlayerFactory factory;
  final BoxFit fit;
  final ValueChanged<bool>? onBufferingChanged;

  @override
  State<NexusStoryVideoSurface> createState() => _NexusStoryVideoSurfaceState();
}

class _NexusStoryVideoSurfaceState extends State<NexusStoryVideoSurface> {
  VideoPlayerController? _controller;
  bool? _lastBuffering;

  @override
  void initState() {
    super.initState();
    widget.factory.addListener(_syncController);
    _syncController();
  }

  @override
  void didUpdateWidget(NexusStoryVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.factory != widget.factory) {
      oldWidget.factory.removeListener(_syncController);
      widget.factory.addListener(_syncController);
    }
    if (oldWidget.media.remoteUri != widget.media.remoteUri ||
        oldWidget.factory != widget.factory) {
      _syncController();
    }
  }

  @override
  void dispose() {
    widget.factory.removeListener(_syncController);
    _controller?.removeListener(_handleValue);
    if (_lastBuffering == true) widget.onBufferingChanged?.call(false);
    super.dispose();
  }

  void _syncController() {
    final next = widget.factory.controllerFor(widget.media);
    if (identical(next, _controller)) return;
    _controller?.removeListener(_handleValue);
    _controller = next;
    _controller?.addListener(_handleValue);
    if (mounted) setState(() {});
    _handleValue();
  }

  void _handleValue() {
    final buffering = _controller?.value.isBuffering ?? true;
    if (buffering != _lastBuffering) {
      _lastBuffering = buffering;
      widget.onBufferingChanged?.call(buffering);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final value = controller?.value;
    final ready = value?.isInitialized ?? false;
    final hasFrame =
        ready &&
        ((value?.position ?? Duration.zero) > Duration.zero ||
            (value?.isPlaying ?? false));

    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          widget.media.previewUri.toString(),
          key: ValueKey<String>('story-video-cover-${widget.media.remoteUri}'),
          fit: widget.fit,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black),
        ),
        if (ready)
          AnimatedOpacity(
            opacity: hasFrame ? 1 : 0,
            duration: const Duration(milliseconds: 100),
            child: FittedBox(
              fit: widget.fit,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: value!.size.width,
                height: value.size.height,
                child: VideoPlayer(controller!),
              ),
            ),
          ),
        if (ready && (value?.isBuffering ?? false))
          const Center(
            child: SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
          ),
      ],
    );
  }
}
