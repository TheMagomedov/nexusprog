part of 'chat_screen.dart';

const MethodChannel _nexusSystemChannel = MethodChannel(
  'com.nexus.nexus_chat/system',
);

Future<bool> _openAttachmentExternally(MessageAttachment attachment) async {
  try {
    final path = await _ensureAttachmentLocalPath(attachment);
    if (path == null || path.isEmpty) return false;
    final opened = await _nexusSystemChannel.invokeMethod<bool>('openFile', {
      'path': path,
      'mimeType': _mimeForAttachment(attachment),
    });
    return opened == true;
  } catch (e) {
    debugPrint('open attachment failed: $e');
    return false;
  }
}

Future<String?> _ensureAttachmentLocalPath(MessageAttachment attachment) async {
  final local = attachment.localPath;
  if (local != null && local.isNotEmpty && File(local).existsSync()) {
    return local;
  }
  if (attachment.url.isEmpty) return null;
  final refreshed = await MediaUrlRefreshService.instance.refreshAttachment(
    attachment,
  );
  final url = refreshed.url;
  if (url.isEmpty) return null;

  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/${_safeAttachmentFileName(refreshed)}');
  if (file.existsSync() && file.lengthSync() > 0) return file.path;

  final response = await ApiClient.I.dio.download(
    url,
    file.path,
    deleteOnError: true,
    options: Options(
      responseType: ResponseType.bytes,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 300,
    ),
  );
  if ((response.statusCode ?? 0) >= 200 &&
      (response.statusCode ?? 0) < 300 &&
      file.existsSync() &&
      file.lengthSync() > 0) {
    return file.path;
  }
  return null;
}

Future<String?> _saveAttachmentToDownloads(MessageAttachment attachment) async {
  final sourcePath = await _ensureAttachmentLocalPath(attachment);
  if (sourcePath == null || sourcePath.isEmpty) return null;
  final source = File(sourcePath);
  if (!source.existsSync()) return null;
  final name = _safeAttachmentFileName(attachment);

  if (Platform.isAndroid) {
    try {
      final saved = await _nexusSystemChannel
          .invokeMethod<String>('saveFileToDownloads', {
            'path': sourcePath,
            'fileName': name,
            'mimeType': _mimeForAttachment(attachment),
          });
      if (saved != null && saved.isNotEmpty) return saved;
    } catch (e) {
      debugPrint('android media save failed: $e');
    }
  }

  final baseDir = await getApplicationDocumentsDirectory();
  final mediaDir = Directory('${baseDir.path}/NexusChat/Media');
  if (!mediaDir.existsSync()) {
    await mediaDir.create(recursive: true);
  }
  var target = File('${mediaDir.path}/$name');
  if (target.existsSync()) {
    final dot = name.lastIndexOf('.');
    final stem = dot == -1 ? name : name.substring(0, dot);
    final ext = dot == -1 ? '' : name.substring(dot);
    target = File(
      '${mediaDir.path}/${stem}_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
  }
  await source.copy(target.path);
  return target.path;
}

String _safeDisplayPath(String path) {
  final normalized = path.replaceAll('\\', '/');
  final parts = normalized.split('/');
  if (parts.length <= 2) return path;
  return '${parts[parts.length - 2]}/${parts.last}';
}

String _safeAttachmentFileName(MessageAttachment attachment) {
  final rawName = attachment.name?.trim();
  final ext = _attachmentExtForFile(attachment);
  return safeDownloadFileName(
    rawName,
    fallbackStem: 'nexus_${DateTime.now().millisecondsSinceEpoch}',
    fallbackExtension: ext,
    maxLength: 80,
  );
}

String _attachmentExtForFile(MessageAttachment attachment) {
  String from(String? value) {
    return safeFileExtensionFromText(value);
  }

  final nameExt = from(attachment.name);
  if (nameExt.isNotEmpty) return nameExt;
  final urlExt = from(attachment.url);
  if (urlExt.isNotEmpty) return urlExt;
  final localExt = from(attachment.localPath);
  if (localExt.isNotEmpty) return localExt;

  final type = attachment.type.trim().toLowerCase();
  if (type == 'photo' || type.contains('image')) return 'jpg';

  return switch (type) {
    'image' => 'jpg',
    'video' || 'video_circle' || 'video_round' => 'mp4',
    'voice' || 'audio' => 'm4a',
    _ => 'bin',
  };
}

String _mimeForAttachment(MessageAttachment attachment) {
  switch (_attachmentExtForFile(attachment)) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'bmp':
      return 'image/bmp';
    case 'heic':
      return 'image/heic';
    case 'heif':
      return 'image/heif';
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'webm':
      return 'video/webm';
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'm4a':
      return 'audio/mp4';
    case 'pdf':
      return 'application/pdf';
    case 'doc':
      return 'application/msword';
    case 'docx':
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    case 'xls':
      return 'application/vnd.ms-excel';
    case 'xlsx':
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    case 'ppt':
      return 'application/vnd.ms-powerpoint';
    case 'pptx':
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    case 'zip':
      return 'application/zip';
    case 'rar':
      return 'application/vnd.rar';
    case '7z':
      return 'application/x-7z-compressed';
    case 'txt':
      return 'text/plain';
    case 'csv':
      return 'text/csv';
    case 'apk':
      return 'application/vnd.android.package-archive';
    default:
      return '*/*';
  }
}

class _MediaViewerItem {
  final Message message;
  final MessageAttachment attachment;
  final bool isVideo;

  const _MediaViewerItem({
    required this.message,
    required this.attachment,
    required this.isVideo,
  });
}

String _mediaQualityTitle(BuildContext context, MediaUploadQuality quality) {
  switch (quality) {
    case MediaUploadQuality.original:
      return tr(context, 'Оригинал', 'Original');
    case MediaUploadQuality.high:
      return tr(context, 'Высокое', 'High');
    case MediaUploadQuality.balanced:
      return tr(context, 'Баланс', 'Balanced');
    case MediaUploadQuality.dataSaver:
      return tr(context, 'Экономия', 'Data saver');
  }
}

String _mediaQualitySubtitle(BuildContext context, MediaUploadQuality quality) {
  switch (quality) {
    case MediaUploadQuality.original:
      return tr(context, 'Без сжатия', 'No compression');
    case MediaUploadQuality.high:
      return tr(context, 'Лучше качество', 'Better quality');
    case MediaUploadQuality.balanced:
      return tr(context, 'Быстро и четко', 'Fast and clear');
    case MediaUploadQuality.dataSaver:
      return tr(context, 'Меньше размер', 'Smaller file');
  }
}

Widget _buildMediaQualitySelector({
  required BuildContext context,
  required MediaUploadQuality selected,
  required ValueChanged<MediaUploadQuality> onChanged,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        tr(context, 'Качество', 'Quality'),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: MediaUploadQuality.values.map((quality) {
          final isSelected = quality == selected;
          return ChoiceChip(
            selected: isSelected,
            showCheckmark: false,
            label: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_mediaQualityTitle(context, quality)),
                Text(
                  _mediaQualitySubtitle(context, quality),
                  style: TextStyle(
                    fontSize: 11,
                    color: isSelected ? Colors.black54 : Colors.white54,
                  ),
                ),
              ],
            ),
            labelStyle: TextStyle(
              color: isSelected ? Colors.black : Colors.white,
              fontWeight: FontWeight.w700,
            ),
            backgroundColor: Colors.white10,
            selectedColor: Colors.white,
            side: BorderSide(color: isSelected ? Colors.white : Colors.white24),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            onSelected: (_) => onChanged(quality),
          );
        }).toList(),
      ),
    ],
  );
}

class _TelegramMediaViewerPage extends StatefulWidget {
  final String chatTitle;
  final List<_MediaViewerItem> items;
  final int initialIndex;
  final Future<void> Function(Message message)? onForward;
  final bool viewOnceMode;
  final int? viewOnceTtlSeconds;
  final VoidCallback? onViewOnceFinished;

  const _TelegramMediaViewerPage({
    required this.chatTitle,
    required this.items,
    required this.initialIndex,
    this.onForward,
    // Legacy restore-only knobs; secure ephemeral routes use the protected
    // viewer and never enter this generic cache-backed page.
    // ignore: unused_element_parameter
    this.viewOnceMode = false,
    // ignore: unused_element_parameter
    this.viewOnceTtlSeconds,
    // ignore: unused_element_parameter
    this.onViewOnceFinished,
  });

  @override
  State<_TelegramMediaViewerPage> createState() =>
      _TelegramMediaViewerPageState();
}

class _TelegramMediaViewerPageState extends State<_TelegramMediaViewerPage> {
  late final PageController _pageController;
  VideoPlayerController? _controller;
  bool _overlayVisible = true;
  bool _loading = false;
  bool _error = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  int _index = 0;
  double _playbackSpeed = 1.0;
  bool _imageZoomed = false;
  bool _videoZoomed = false;
  int _imageZoomResetSignal = 0;
  int _videoLoadGeneration = 0;
  Timer? _viewOnceTimer;
  StreamSubscription<Map<String, dynamic>>? _screenSecuritySub;
  int _viewOnceRemainingSeconds = 0;
  bool _viewOnceFinished = false;
  bool _screenCaptured = false;
  late final TransformationController _videoZoomController;

  _MediaViewerItem get _item => widget.items[_index];
  bool get _mediaZoomed => _imageZoomed || _videoZoomed;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.items.length - 1);
    _pageController = PageController(initialPage: _index);
    _videoZoomController = TransformationController();
    if (widget.viewOnceMode) {
      _viewOnceRemainingSeconds = (widget.viewOnceTtlSeconds ?? 10)
          .clamp(3, 3600)
          .toInt();
      _startViewOnceTimer();
      unawaited(_enableViewOnceScreenProtection());
    }
    if (_item.isVideo) unawaited(_initVideo());
  }

  Future<void> _enableViewOnceScreenProtection() async {
    await NativeCallService.setScreenSecurityEnabled(true);
    final captured = await NativeCallService.isScreenCaptured();
    if (!mounted || _viewOnceFinished) return;
    if (captured) {
      setState(() => _screenCaptured = true);
      _finishViewOnce();
      return;
    }
    _screenSecuritySub?.cancel();
    _screenSecuritySub = NativeCallService.screenSecurityEvents.listen((event) {
      if (!mounted || _viewOnceFinished || !widget.viewOnceMode) return;
      final type = event['type']?.toString() ?? '';
      if (type == 'screenshot') {
        _finishViewOnce();
        return;
      }
      if (type == 'capture_changed') {
        final captured = _nativeBool(event['captured']);
        if (_screenCaptured != captured) {
          setState(() => _screenCaptured = captured);
        }
        if (captured) _finishViewOnce();
      }
    });
  }

  bool _nativeBool(dynamic value) {
    if (value is bool) return value;
    final text = value?.toString().toLowerCase().trim() ?? '';
    return text == 'true' || text == '1' || text == 'yes';
  }

  void _startViewOnceTimer() {
    _viewOnceTimer?.cancel();
    _viewOnceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _viewOnceFinished) return;
      if (_viewOnceRemainingSeconds <= 1) {
        _finishViewOnce();
        return;
      }
      setState(() => _viewOnceRemainingSeconds--);
    });
  }

  void _finishViewOnce() {
    if (_viewOnceFinished) return;
    _viewOnceFinished = true;
    _viewOnceTimer?.cancel();
    unawaited(_screenSecuritySub?.cancel());
    _screenSecuritySub = null;
    unawaited(NativeCallService.setScreenSecurityEnabled(false));
    widget.onViewOnceFinished?.call();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _initVideo() async {
    final generation = ++_videoLoadGeneration;
    final index = _index;
    final item = _item;
    setState(() => _loading = true);
    try {
      final path = await _ensureAttachmentLocalPath(item.attachment);
      if (path == null || path.isEmpty) throw StateError('empty video path');
      final controller = VideoPlayerController.file(File(path));
      await controller.initialize();
      await controller.setLooping(false);
      await controller.setPlaybackSpeed(_playbackSpeed);
      controller.addListener(_onVideoTick);
      await controller.play();
      if (!mounted || generation != _videoLoadGeneration || index != _index) {
        controller.removeListener(_onVideoTick);
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _duration = controller.value.duration;
        _loading = false;
        _error = false;
      });
    } catch (e) {
      debugPrint('media viewer video failed: $e');
      if (mounted && generation == _videoLoadGeneration && index == _index) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  void _onVideoTick() {
    final controller = _controller;
    if (!mounted || controller == null) return;
    final value = controller.value;
    setState(() {
      _position = value.position;
      _duration = value.duration;
    });
  }

  @override
  void dispose() {
    final controller = _controller;
    controller?.removeListener(_onVideoTick);
    controller?.dispose();
    _viewOnceTimer?.cancel();
    _screenSecuritySub?.cancel();
    if (widget.viewOnceMode) {
      unawaited(NativeCallService.setScreenSecurityEnabled(false));
    }
    _videoZoomController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _openExternal() async {
    final ok = await _openAttachmentExternally(_item.attachment);
    if (!mounted || ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(context, 'Не удалось открыть файл', 'Could not open file'),
        ),
      ),
    );
  }

  Future<void> _downloadCurrent() async {
    try {
      final saved = await _saveAttachmentToDownloads(_item.attachment);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved == null
                ? tr(
                    context,
                    'Не удалось скачать файл',
                    'Could not download file',
                  )
                : '${tr(context, 'Сохранено', 'Saved')}: ${_safeDisplayPath(saved)}',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(context, 'Не удалось скачать файл', 'Could not download file'),
          ),
        ),
      );
    }
  }

  Future<void> _forwardCurrent() async {
    final onForward = widget.onForward;
    if (onForward == null) return;
    final message = _item.message;
    Navigator.of(context).pop();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await onForward(message);
  }

  Future<void> _onPageChanged(int index) async {
    _videoLoadGeneration++;
    final old = _controller;
    old?.removeListener(_onVideoTick);
    await old?.dispose();
    if (!mounted) return;
    _videoZoomController.value = Matrix4.identity();
    setState(() {
      _index = index;
      _controller = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _loading = false;
      _error = false;
      _imageZoomed = false;
      _videoZoomed = false;
      _imageZoomResetSignal++;
    });
    if (_item.isVideo) unawaited(_initVideo());
  }

  Future<void> _toggleVideoPlayback(VideoPlayerController controller) async {
    final value = controller.value;
    if (value.isPlaying) {
      await controller.pause();
    } else {
      final duration = value.duration;
      if (duration > Duration.zero &&
          value.position >= duration - const Duration(milliseconds: 200)) {
        await controller.seekTo(Duration.zero);
      }
      await controller.play();
    }
    if (mounted) {
      setState(() => _overlayVisible = true);
    }
  }

  void _reportVideoZoom() {
    final next = _videoZoomController.value.getMaxScaleOnAxis() > 1.03;
    if (next == _videoZoomed) return;
    setState(() => _videoZoomed = next);
  }

  void _setVideoZoomed(bool zoomed) {
    if (zoomed == _videoZoomed) return;
    setState(() => _videoZoomed = zoomed);
  }

  void _resetMediaZoom() {
    if (_item.isVideo) {
      _videoZoomController.value = Matrix4.identity();
      if (_videoZoomed) setState(() => _videoZoomed = false);
      return;
    }
    setState(() {
      _imageZoomed = false;
      _imageZoomResetSignal++;
    });
  }

  Future<void> _cyclePlaybackSpeed() async {
    const speeds = [1.0, 1.5, 2.0];
    final current = speeds.indexWhere(
      (speed) => (speed - _playbackSpeed).abs() < 0.01,
    );
    final next = speeds[(current + 1) % speeds.length];
    _playbackSpeed = next;
    await _controller?.setPlaybackSpeed(next);
    if (mounted) setState(() {});
  }

  String _formatClock(DateTime time) {
    final t = time.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
  }

  String _formatMediaDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (duration.inHours > 0) {
      return '${duration.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: !_item.isVideo || _mediaZoomed
            ? null
            : () => setState(() => _overlayVisible = !_overlayVisible),
        onVerticalDragEnd: _mediaZoomed
            ? null
            : (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity > 700) Navigator.of(context).pop();
              },
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _pageController,
              physics: _mediaZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: widget.items.length,
              onPageChanged: (index) => unawaited(_onPageChanged(index)),
              itemBuilder: (context, index) {
                final item = widget.items[index];
                return Center(
                  child: item.isVideo
                      ? (index == _index
                            ? _buildVideo(controller)
                            : const SizedBox.shrink())
                      : _buildImage(item.attachment, active: index == _index),
                );
              },
            ),
            if (_overlayVisible || _mediaZoomed) _buildTopBar(),
            if (_overlayVisible && widget.items.length > 1 && !_mediaZoomed)
              _buildMediaRail(
                bottomOffset: _item.isVideo && controller != null ? 78 : 0,
              ),
            if (_overlayVisible && _item.isVideo && controller != null)
              _buildBottomControls(controller),
            if (_overlayVisible && !_item.isVideo && !_imageZoomed)
              _buildImageHint(),
            if (widget.viewOnceMode) _buildViewOnceTimerPill(),
            if (_mediaZoomed) _buildZoomResetButton(),
          ],
        ),
      ),
    );
  }

  Widget _buildMediaRail({required double bottomOffset}) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: bottomOffset,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black.withValues(alpha: 0.62), Colors.transparent],
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 78,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              itemCount: widget.items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = widget.items[index];
                final selected = index == _index;
                return GestureDetector(
                  onTap: () => _pageController.animateToPage(
                    index,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 56,
                    height: 56,
                    padding: EdgeInsets.all(selected ? 2 : 0),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: selected
                          ? Border.all(color: Colors.white, width: 2)
                          : Border.all(color: Colors.white24),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: _buildRailThumb(item),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRailThumb(_MediaViewerItem item) {
    if (item.isVideo) {
      return Stack(
        fit: StackFit.expand,
        children: [
          _VideoThumb(attachment: item.attachment, width: 56, height: 56),
          Container(color: Colors.black.withValues(alpha: 0.18)),
          const Center(
            child: Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 28,
            ),
          ),
        ],
      );
    }

    final local = item.attachment.localPath;
    final localFile = local != null && local.isNotEmpty ? File(local) : null;
    if (localFile != null && localFile.existsSync()) {
      return Image.file(localFile, fit: BoxFit.cover);
    }
    return CachedNetworkImage(
      imageUrl: item.attachment.url,
      fit: BoxFit.cover,
      placeholder: (_, _) => Container(color: Colors.white10),
      errorWidget: (_, _, _) => const ColoredBox(
        color: Colors.white10,
        child: Icon(Icons.broken_image_rounded, color: Colors.white54),
      ),
    );
  }

  Widget _buildImage(MessageAttachment attachment, {required bool active}) {
    return _ZoomableAttachmentImage(
      attachment: attachment,
      resetSignal: _imageZoomResetSignal,
      onTap: active && !_imageZoomed
          ? () => setState(() => _overlayVisible = !_overlayVisible)
          : null,
      onZoomChanged: active
          ? (zoomed) {
              if (!mounted || _imageZoomed == zoomed) return;
              setState(() => _imageZoomed = zoomed);
            }
          : null,
    );
  }

  Widget _buildVideo(VideoPlayerController? controller) {
    if (_loading) {
      return const CircularProgressIndicator(color: Colors.white);
    }
    if (_error || controller == null) {
      return const Icon(
        Icons.videocam_off_rounded,
        color: Colors.white54,
        size: 84,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _videoZoomed
              ? null
              : () => unawaited(_toggleVideoPlayback(controller)),
          child: InteractiveViewer(
            transformationController: _videoZoomController,
            clipBehavior: Clip.none,
            minScale: 1,
            maxScale: 4,
            panEnabled: true,
            scaleEnabled: true,
            boundaryMargin: const EdgeInsets.all(160),
            onInteractionStart: (details) {
              if (details.pointerCount > 1) _setVideoZoomed(true);
            },
            onInteractionUpdate: (_) => _reportVideoZoom(),
            onInteractionEnd: (_) => _reportVideoZoom(),
            child: SizedBox(
              width: viewport.width <= 0 ? double.infinity : viewport.width,
              height: viewport.height <= 0 ? double.infinity : viewport.height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Center(
                    child: AspectRatio(
                      aspectRatio: controller.value.aspectRatio,
                      child: VideoPlayer(controller),
                    ),
                  ),
                  if (!controller.value.isPlaying && !_videoZoomed)
                    Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 52,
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

  Widget _buildTopBar() {
    final fileName = _item.attachment.name?.trim();
    final counter = widget.items.length > 1
        ? ' ${_index + 1}/${widget.items.length}'
        : '';
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black.withValues(alpha: 0.78), Colors.transparent],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 6, 24),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${widget.chatTitle}$counter',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        fileName == null || fileName.isEmpty
                            ? _formatClock(_item.message.timestamp)
                            : '$fileName · ${_formatClock(_item.message.timestamp)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!widget.viewOnceMode)
                  IconButton(
                    icon: const Icon(
                      Icons.forward_rounded,
                      color: Colors.white,
                    ),
                    onPressed: _forwardCurrent,
                  ),
                if (!widget.viewOnceMode)
                  IconButton(
                    icon: const Icon(
                      Icons.download_rounded,
                      color: Colors.white,
                    ),
                    onPressed: _downloadCurrent,
                  ),
                if (_mediaZoomed)
                  IconButton(
                    icon: const Icon(
                      Icons.center_focus_strong_rounded,
                      color: Colors.white,
                    ),
                    onPressed: _resetMediaZoom,
                  ),
                if (!widget.viewOnceMode)
                  IconButton(
                    icon: const Icon(
                      Icons.open_in_new_rounded,
                      color: Colors.white,
                    ),
                    onPressed: _openExternal,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImageHint() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white24),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Text(
                    tr(
                      context,
                      widget.viewOnceMode
                          ? 'Медиа исчезнет после просмотра'
                          : 'Двойной тап или щипок, чтобы приблизить',
                      widget.viewOnceMode
                          ? 'Media will disappear after viewing'
                          : 'Double tap or pinch to zoom',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildViewOnceTimerPill() {
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: IgnorePointer(
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 82),
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.58),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.visibility_off_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${_viewOnceRemainingSeconds}s',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildZoomResetButton() {
    return Positioned(
      right: 18,
      bottom: 18,
      child: SafeArea(
        top: false,
        left: false,
        child: FloatingActionButton.small(
          heroTag: 'media_zoom_reset',
          backgroundColor: Colors.black.withValues(alpha: 0.62),
          foregroundColor: Colors.white,
          elevation: 0,
          tooltip: tr(context, 'Сбросить масштаб', 'Reset zoom'),
          onPressed: _resetMediaZoom,
          child: const Icon(Icons.center_focus_strong_rounded),
        ),
      ),
    );
  }

  Widget _buildBottomControls(VideoPlayerController controller) {
    final durationMs = _duration.inMilliseconds;
    final positionMs = _position.inMilliseconds.clamp(0, durationMs);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black.withValues(alpha: 0.78), Colors.transparent],
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 26, 12, 12),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(
                    controller.value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                  ),
                  onPressed: () => unawaited(_toggleVideoPlayback(controller)),
                ),
                Text(
                  _formatMediaDuration(_position),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2.5,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 5,
                      ),
                    ),
                    child: Slider(
                      value: durationMs <= 0 ? 0 : positionMs.toDouble(),
                      min: 0,
                      max: durationMs <= 0 ? 1 : durationMs.toDouble(),
                      onChanged: durationMs <= 0
                          ? null
                          : (value) => controller.seekTo(
                              Duration(milliseconds: value.round()),
                            ),
                    ),
                  ),
                ),
                Text(
                  _formatMediaDuration(_duration),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                TextButton(
                  onPressed: _cyclePlaybackSpeed,
                  child: Text(
                    '${_playbackSpeed.toStringAsFixed(_playbackSpeed == 1 ? 0 : 1)}x',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoomableAttachmentImage extends StatefulWidget {
  final MessageAttachment attachment;
  final int resetSignal;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onZoomChanged;

  const _ZoomableAttachmentImage({
    required this.attachment,
    required this.resetSignal,
    this.onTap,
    this.onZoomChanged,
  });

  @override
  State<_ZoomableAttachmentImage> createState() =>
      _ZoomableAttachmentImageState();
}

class _ZoomableAttachmentImageState extends State<_ZoomableAttachmentImage> {
  late final TransformationController _controller;
  TapDownDetails? _doubleTapDetails;
  String? _networkUrl;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _controller = TransformationController();
    _networkUrl = widget.attachment.url;
    unawaited(_refreshNetworkUrl());
  }

  @override
  void dispose() {
    widget.onZoomChanged?.call(false);
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ZoomableAttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetSignal != widget.resetSignal ||
        oldWidget.attachment.url != widget.attachment.url ||
        oldWidget.attachment.localPath != widget.attachment.localPath) {
      _networkUrl = widget.attachment.url;
      _controller.value = Matrix4.identity();
      _setZoomed(false);
      unawaited(_refreshNetworkUrl());
    }
  }

  Future<void> _refreshNetworkUrl() async {
    final local = widget.attachment.localPath;
    if (local != null && local.isNotEmpty && File(local).existsSync()) return;
    final next = await MediaUrlRefreshService.instance.refreshAttachment(
      widget.attachment,
    );
    if (!mounted || next.url == _networkUrl) return;
    setState(() => _networkUrl = next.url);
  }

  void _reportZoom() {
    final next = _controller.value.getMaxScaleOnAxis() > 1.03;
    if (next == _zoomed) return;
    _zoomed = next;
    widget.onZoomChanged?.call(next);
  }

  void _setZoomed(bool zoomed) {
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    widget.onZoomChanged?.call(zoomed);
  }

  void _handleDoubleTap() {
    final details = _doubleTapDetails;
    if (_controller.value.getMaxScaleOnAxis() > 1.03 || details == null) {
      _controller.value = Matrix4.identity();
      _setZoomed(false);
      return;
    }
    final position = details.localPosition;
    _controller.value = Matrix4.identity()
      ..setEntry(0, 0, 2.4)
      ..setEntry(1, 1, 2.4)
      ..setEntry(2, 2, 2.4)
      ..setEntry(0, 3, -position.dx * 1.4)
      ..setEntry(1, 3, -position.dy * 1.4);
    _setZoomed(true);
  }

  @override
  Widget build(BuildContext context) {
    final local = widget.attachment.localPath;
    final localFile = local != null && local.isNotEmpty ? File(local) : null;
    final hasLocalFile = localFile != null && localFile.existsSync();
    final imageUrl = _networkUrl ?? widget.attachment.url;
    final image = hasLocalFile
        ? Image.file(localFile, fit: BoxFit.contain)
        : CachedNetworkImage(
            imageUrl: imageUrl,
            fit: BoxFit.contain,
            placeholder: (_, _) =>
                const CircularProgressIndicator(color: Colors.white),
            errorWidget: (_, _, _) => const Icon(
              Icons.broken_image_rounded,
              color: Colors.white54,
              size: 80,
            ),
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _zoomed ? null : widget.onTap,
          onDoubleTapDown: (details) => _doubleTapDetails = details,
          onDoubleTap: _handleDoubleTap,
          child: InteractiveViewer(
            transformationController: _controller,
            clipBehavior: Clip.none,
            minScale: 1,
            maxScale: 6,
            panEnabled: true,
            scaleEnabled: true,
            boundaryMargin: const EdgeInsets.all(160),
            onInteractionStart: (details) {
              if (details.pointerCount > 1) _setZoomed(true);
            },
            onInteractionUpdate: (_) => _reportZoom(),
            onInteractionEnd: (_) => _reportZoom(),
            child: SizedBox(
              width: viewport.width <= 0 ? double.infinity : viewport.width,
              height: viewport.height <= 0 ? double.infinity : viewport.height,
              child: Center(child: image),
            ),
          ),
        );
      },
    );
  }
}

class _VideoPreviewPage extends StatefulWidget {
  final String url;
  final String? localPath;

  // ignore: unused_element_parameter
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
      final controller = await _createController();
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
      debugPrint('video preview failed: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  Future<VideoPlayerController> _createController() async {
    final local = widget.localPath;
    if (local != null && local.isNotEmpty && File(local).existsSync()) {
      return _initializedFileController(local);
    }

    final freshUrl = await MediaUrlRefreshService.instance.freshUrl(widget.url);
    final uri = Uri.tryParse(freshUrl);
    if (uri == null || freshUrl.isEmpty) {
      throw StateError('empty video url');
    }

    final network = VideoPlayerController.networkUrl(uri);
    try {
      await network.initialize();
      return network;
    } catch (_) {
      await network.dispose();
      final downloaded = await _downloadVideoToCache(uri, freshUrl);
      if (downloaded == null) rethrow;
      return _initializedFileController(downloaded);
    }
  }

  Future<VideoPlayerController> _initializedFileController(String path) async {
    final controller = VideoPlayerController.file(File(path));
    await controller.initialize();
    return controller;
  }

  Future<String?> _downloadVideoToCache(Uri uri, String url) async {
    try {
      final dir = await getTemporaryDirectory();
      var ext = uri.path.contains('.') ? uri.path.split('.').last : 'mp4';
      if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext)) ext = 'mp4';
      final path =
          '${dir.path}/nexus_video_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final response = await ApiClient.I.dio.download(
        url,
        path,
        deleteOnError: true,
        options: Options(
          responseType: ResponseType.bytes,
          validateStatus: (s) => s != null && s >= 200 && s < 300,
        ),
      );
      final file = File(path);
      if ((response.statusCode ?? 0) >= 200 &&
          (response.statusCode ?? 0) < 300 &&
          file.existsSync() &&
          file.lengthSync() > 0) {
        return path;
      }
    } catch (e) {
      debugPrint('video cache download failed: $e');
    }
    return null;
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
      resizeToAvoidBottomInset: true,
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
  final List<_PickedChatMedia> items;
  final String chatId;
  final String recipientTitle;
  final MessageReference? replyReference;
  final bool allowEphemeralMedia;
  final String ephemeralUnavailableLabel;

  _MediaSendPreviewPage({
    required List<_PickedChatMedia> items,
    required this.chatId,
    required this.recipientTitle,
    this.replyReference,
    required this.allowEphemeralMedia,
    required this.ephemeralUnavailableLabel,
  }) : assert(items.isNotEmpty),
       items = List<_PickedChatMedia>.unmodifiable(items);

  @override
  State<_MediaSendPreviewPage> createState() =>
      _NexusMediaSendPreviewPageState();
}

class _NexusMediaSendPreviewPageState extends State<_MediaSendPreviewPage> {
  late final String _draftId;
  late UnifiedMediaDraft _draft;
  final Map<String, VideoPlayerController> _videoControllers =
      <String, VideoPlayerController>{};
  MediaSessionActivity? _mediaActivity;
  MediaUploadQuality _quality = MediaUploadQuality.balanced;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    _draftId = 'media-draft-${now.microsecondsSinceEpoch}';
    _draft = MediaEditorDraft(
      id: _draftId,
      chatId: widget.chatId,
      items: <MediaDraftItem>[
        for (var index = 0; index < widget.items.length; index++)
          MediaDraftItem(
            id: '$_draftId:item:$index',
            localUrl: widget.items[index].file.uri,
            type: widget.items[index].isVideo
                ? MediaDraftType.video
                : (widget.items[index].file.path.toLowerCase().endsWith('.gif')
                      ? MediaDraftType.animatedImage
                      : MediaDraftType.photo),
            originalPixelSize: const CodableSize(width: 0, height: 0),
            processingState: MediaProcessingState.ready,
          ),
      ],
      captionDocument: CaptionDocument.empty(),
      replyReference: encodeMediaDraftReplyReference(widget.replyReference),
      createdAt: now,
      modifiedAt: now,
    );
    for (var index = 0; index < _draft.items.length; index++) {
      final item = _draft.items[index];
      if (item.type == MediaDraftType.video) {
        unawaited(_initializeVideo(item, autoPlay: index == 0));
      }
    }
  }

  Future<void> _initializeVideo(
    MediaDraftItem item, {
    required bool autoPlay,
  }) async {
    final controller = VideoPlayerController.file(File.fromUri(item.localUrl));
    try {
      await controller.initialize();
      await controller.setLooping(true);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _videoControllers[item.id] = controller;
      if (!autoPlay) {
        setState(() {});
        return;
      }
      final activity = MediaSessionActivity.mediaEditorPreview(
        draftId: '$_draftId:${item.id}',
        soundEnabled: true,
      );
      _mediaActivity = activity;
      final result = await MediaSessionCoordinator.instance.request(
        activity,
        hooks: MediaSessionClientHooks(
          onPause: (_) => controller.pause(),
          onStop: (_) => controller.pause(),
          onMute: (_) => controller.setVolume(0),
        ),
      );
      if (result.acquired) await controller.play();
      if (mounted) setState(() {});
    } catch (error) {
      debugPrint('media editor preview failed: $error');
      await controller.dispose();
      if (identical(_videoControllers[item.id], controller)) {
        _videoControllers.remove(item.id);
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _toggleVideo(MediaDraftItem item) async {
    final controller = _videoControllers[item.id];
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      final previousActivity = _mediaActivity;
      if (previousActivity != null) {
        await MediaSessionCoordinator.instance.release(previousActivity);
      }
      for (final other in _videoControllers.values) {
        if (!identical(other, controller)) await other.pause();
      }
      final activity = MediaSessionActivity.mediaEditorPreview(
        draftId: '$_draftId:${item.id}',
        soundEnabled: true,
      );
      _mediaActivity = activity;
      final result = await MediaSessionCoordinator.instance.request(
        activity,
        hooks: MediaSessionClientHooks(
          onPause: (_) => controller.pause(),
          onStop: (_) => controller.pause(),
          onMute: (_) => controller.setVolume(0),
        ),
      );
      if (result.acquired) await controller.play();
    }
    if (mounted) setState(() {});
  }

  Future<void> _showQualityPicker() async {
    final selected = await showModalBottomSheet<MediaUploadQuality>(
      context: context,
      backgroundColor: const Color(0xFF111216),
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: _buildMediaQualitySelector(
            context: sheetContext,
            selected: _quality,
            onChanged: (value) => Navigator.pop(sheetContext, value),
          ),
        ),
      ),
    );
    if (mounted && selected != null) setState(() => _quality = selected);
  }

  Future<MediaMessageResult> _selectForSend(MediaMessagePayload payload) async {
    return MediaMessageResult(messageId: payload.clientMessageId, revision: 0);
  }

  void _finishSelection(MediaMessageResult _) {
    if (!mounted) return;
    Navigator.pop(
      context,
      _MediaDraftSendSelection(draft: _draft, quality: _quality),
    );
  }

  Widget _buildMedia(
    BuildContext context,
    MediaDraftItem item,
    int index,
    bool isActive,
  ) {
    if (item.type == MediaDraftType.video) {
      final controller = _videoControllers[item.id];
      if (controller == null || !controller.value.isInitialized) {
        return const Center(
          child: CircularProgressIndicator(color: Colors.white),
        );
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleVideo(item),
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: controller.value.aspectRatio,
                child: VideoPlayer(controller),
              ),
            ),
            if (!controller.value.isPlaying)
              const Center(
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.white,
                  size: 58,
                ),
              ),
          ],
        ),
      );
    }
    final source = File.fromUri(item.localUrl);
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: Image.file(
          source,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(
            Icons.broken_image_outlined,
            color: Colors.white54,
            size: 72,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => NexusMediaEditor(
    initialDraft: _draft,
    recipientTitle: widget.recipientTitle,
    mediaBuilder: _buildMedia,
    onSend: _selectForSend,
    onDraftChanged: (draft) => _draft = draft,
    onSent: _finishSelection,
    onClose: () => Navigator.maybePop(context),
    onMore: _showQualityPicker,
    maximumCaptionLength: 2048,
    allowEphemeralMedia: widget.allowEphemeralMedia,
    ephemeralUnavailableLabel: widget.ephemeralUnavailableLabel,
    sourceId: 'chat:${widget.chatId}:media-editor:$_draftId',
  );

  @override
  void dispose() {
    final activity = _mediaActivity;
    if (activity != null) {
      unawaited(MediaSessionCoordinator.instance.release(activity));
    }
    for (final controller in _videoControllers.values) {
      unawaited(controller.dispose());
    }
    _videoControllers.clear();
    super.dispose();
  }
}

// Kept temporarily as a fallback while old navigation state is restored from
// already serialized routes. It also returns the canonical media draft.
class _LegacyMediaSendPreviewPage extends StatefulWidget {
  final File file;
  final bool isVideo;
  final String chatId;

  const _LegacyMediaSendPreviewPage({
    required this.file,
    required this.isVideo,
    required this.chatId,
  });

  @override
  State<_LegacyMediaSendPreviewPage> createState() =>
      _LegacyMediaSendPreviewPageState();
}

class _LegacyMediaSendPreviewPageState
    extends State<_LegacyMediaSendPreviewPage> {
  VideoPlayerController? _controller;
  final TextEditingController _captionController = TextEditingController();
  bool _loadingVideo = false;
  MediaUploadQuality _selectedQuality = MediaUploadQuality.balanced;
  bool _viewOnce = false;
  int _viewOnceTtlSeconds = 10;

  static const List<int> _viewOnceTtlOptions = [5, 10, 30, 60, 300];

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
      debugPrint('send preview video failed: $e');
      await controller.dispose();
      if (mounted) setState(() => _loadingVideo = false);
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    _controller?.dispose();
    super.dispose();
  }

  String _ttlLabel(int seconds) {
    if (seconds < 60) return '$seconds сек';
    final minutes = seconds ~/ 60;
    return '$minutes мин';
  }

  void _finishLegacySelection() {
    final now = DateTime.now().toUtc();
    final draftId = 'legacy-media-draft-${now.microsecondsSinceEpoch}';
    final draft = MediaEditorDraft(
      id: draftId,
      chatId: widget.chatId,
      items: <MediaDraftItem>[
        MediaDraftItem(
          id: '$draftId:item:0',
          localUrl: widget.file.uri,
          type: widget.isVideo ? MediaDraftType.video : MediaDraftType.photo,
          originalPixelSize: const CodableSize(width: 0, height: 0),
          processingState: MediaProcessingState.ready,
        ),
      ],
      captionDocument: CaptionDocument(
        plainText: _captionController.text.trim(),
      ),
      sendPolicy: _viewOnce
          ? MediaSendPolicy.timed(_viewOnceTtlSeconds)
          : const MediaSendPolicy.normal(),
      createdAt: now,
      modifiedAt: now,
    );
    validateUnifiedMediaDraftForSend(draft);
    Navigator.pop(
      context,
      _MediaDraftSendSelection(draft: draft, quality: _selectedQuality),
    );
  }

  Widget _buildViewOnceTimerSelector() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: !_viewOnce
          ? const SizedBox.shrink()
          : Container(
              key: const ValueKey('view-once-ttl'),
              width: double.infinity,
              margin: const EdgeInsets.only(top: 2, bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.timer_rounded,
                        color: Color(0xFF42A5F5),
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        tr(
                          context,
                          'Удалить после открытия',
                          'Delete after opening',
                        ),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _viewOnceTtlOptions.map((seconds) {
                      final selected = seconds == _viewOnceTtlSeconds;
                      return ChoiceChip(
                        selected: selected,
                        showCheckmark: false,
                        label: Text(_ttlLabel(seconds)),
                        labelStyle: TextStyle(
                          color: selected ? Colors.white : Colors.white70,
                          fontWeight: FontWeight.w800,
                        ),
                        selectedColor: const Color(0xFF1E88E5),
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        side: BorderSide(
                          color: selected
                              ? const Color(0xFF64B5F6)
                              : Colors.white12,
                        ),
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          setState(() => _viewOnceTtlSeconds = seconds);
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          widget.isVideo
              ? tr(context, 'Предпросмотр видео', 'Video preview')
              : tr(context, 'Предпросмотр фото', 'Photo preview'),
        ),
      ),
      body: AnimatedPadding(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: keyboardInset > 0 ? 10 : 0),
        child: Center(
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
      ),
      bottomNavigationBar: AnimatedPadding(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: SafeArea(
          top: false,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.88),
              border: Border(
                top: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 28,
                  offset: const Offset(0, -14),
                ),
              ],
            ),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildMediaQualitySelector(
                    context: context,
                    selected: _selectedQuality,
                    onChanged: (quality) => setState(() {
                      _selectedQuality = quality;
                    }),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _captionController,
                    minLines: 1,
                    maxLines: 3,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: tr(
                        context,
                        'Добавить подпись',
                        'Add a caption',
                      ),
                      hintStyle: const TextStyle(color: Colors.white54),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.09),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: const BorderSide(
                          color: Color(0xFF42A5F5),
                          width: 1.4,
                        ),
                      ),
                      prefixIcon: const Icon(
                        Icons.short_text_rounded,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile.adaptive(
                    value: _viewOnce,
                    onChanged: (value) {
                      HapticFeedback.selectionClick();
                      setState(() => _viewOnce = value);
                    },
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: const Color(0xFF1E88E5),
                    title: Text(
                      tr(context, 'Одноразовый просмотр', 'View once'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    secondary: const Icon(
                      Icons.visibility_off_rounded,
                      color: Colors.white70,
                    ),
                  ),
                  _buildViewOnceTimerSelector(),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(tr(context, 'Отмена', 'Cancel')),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _finishLegacySelection,
                          icon: const Icon(Icons.send_rounded),
                          label: Text(tr(context, 'Отправить', 'Send')),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// VoiceProgressBar lives in lib/widgets/chat/voice_progress_bar.dart.
