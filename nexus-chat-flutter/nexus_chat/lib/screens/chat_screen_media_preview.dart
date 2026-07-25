part of 'chat_screen.dart';

class _VideoPreviewPage extends StatefulWidget {
  final String url;
  final String? localPath;

  const _VideoPreviewPage({required this.url, this.localPath});

  @override
  State<_VideoPreviewPage> createState() => _VideoPreviewPageState();
}

class _VideoPreviewPageState extends State<_VideoPreviewPage> {
  VideoPlayerController? _controller;
  bool _loading = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final local = widget.localPath;
      final VideoPlayerController controller;
      if (local != null && local.isNotEmpty && File(local).existsSync()) {
        controller = VideoPlayerController.file(File(local));
      } else {
        final uri = Uri.tryParse(widget.url);
        if (uri == null || widget.url.isEmpty) {
          throw StateError('empty video url');
        }
        controller = VideoPlayerController.networkUrl(uri);
      }
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (e) {
      debugPrint('❌ video preview: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator(color: Colors.white)
            : _error || controller == null
            ? const Icon(
                Icons.broken_image_rounded,
                color: Colors.white54,
                size: 80,
              )
            : GestureDetector(
                onTap: () {
                  if (controller.value.isPlaying) {
                    controller.pause();
                  } else {
                    controller.play();
                  }
                  setState(() {});
                },
                child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio,
                  child: VideoPlayer(controller),
                ),
              ),
      ),
      floatingActionButton: controller == null || _error
          ? null
          : FloatingActionButton(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              onPressed: () {
                if (controller.value.isPlaying) {
                  controller.pause();
                } else {
                  controller.play();
                }
                setState(() {});
              },
              child: Icon(
                controller.value.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              ),
            ),
    );
  }
}

class _MediaSendPreviewPage extends StatefulWidget {
  final File file;
  final bool isVideo;

  const _MediaSendPreviewPage({required this.file, required this.isVideo});

  @override
  State<_MediaSendPreviewPage> createState() => _MediaSendPreviewPageState();
}

class _MediaSendPreviewPageState extends State<_MediaSendPreviewPage> {
  VideoPlayerController? _controller;
  bool _loadingVideo = false;

  @override
  void initState() {
    super.initState();
    if (widget.isVideo) _initVideo();
  }

  Future<void> _initVideo() async {
    setState(() => _loadingVideo = true);
    final controller = VideoPlayerController.file(widget.file);
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loadingVideo = false;
      });
    } catch (e) {
      debugPrint('❌ send preview video: $e');
      await controller.dispose();
      if (mounted) setState(() => _loadingVideo = false);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          widget.isVideo ? 'Предпросмотр видео' : 'Предпросмотр фото',
        ),
      ),
      body: Center(
        child: widget.isVideo
            ? _loadingVideo
                  ? const CircularProgressIndicator(color: Colors.white)
                  : controller == null
                  ? const Icon(
                      Icons.videocam_off_rounded,
                      color: Colors.white54,
                      size: 80,
                    )
                  : GestureDetector(
                      onTap: () {
                        if (controller.value.isPlaying) {
                          controller.pause();
                        } else {
                          controller.play();
                        }
                        setState(() {});
                      },
                      child: AspectRatio(
                        aspectRatio: controller.value.aspectRatio,
                        child: VideoPlayer(controller),
                      ),
                    )
            : InteractiveViewer(child: Image.file(widget.file)),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context, false),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Выбрать заново'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white30),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.send_rounded),
                  label: const Text('Отправить'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// _VoiceProgressBar и _FillAndThumb перенесены в
// lib/widgets/chat/voice_progress_bar.dart как первый шаг разделения
// этого «божественного объекта» на самостоятельные виджеты.
