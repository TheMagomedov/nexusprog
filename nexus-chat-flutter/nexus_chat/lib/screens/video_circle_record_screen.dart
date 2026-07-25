import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

class VideoCircleRecording {
  final String path;
  final int? durationSeconds;
  final bool muted;

  const VideoCircleRecording({
    required this.path,
    this.durationSeconds,
    this.muted = false,
  });
}

class VideoCircleRecordScreen extends StatefulWidget {
  const VideoCircleRecordScreen({super.key});

  @override
  State<VideoCircleRecordScreen> createState() =>
      _VideoCircleRecordScreenState();
}

class _VideoCircleRecordScreenState extends State<VideoCircleRecordScreen> {
  bool _recording = false;
  String? _previewPath;
  bool _muted = false;
  VideoPlayerController? _controller;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _record() async {
    if (_recording) return;
    setState(() => _recording = true);
    HapticFeedback.mediumImpact();

    try {
      final picked = await ImagePicker().pickVideo(
        source: ImageSource.camera,
        maxDuration: const Duration(seconds: 30),
        preferredCameraDevice: CameraDevice.front,
      );
      if (!mounted) return;
      if (picked == null) {
        setState(() => _recording = false);
        return;
      }
      await _showPreview(picked.path);
    } catch (e) {
      debugPrint('❌ video circle record: $e');
      if (!mounted) return;
      setState(() => _recording = false);
      _showSnackBar('Не удалось записать видеокружок');
    }
  }

  Future<void> _showPreview(String path) async {
    final old = _controller;
    _controller = null;
    await old?.dispose();

    final controller = VideoPlayerController.file(File(path));
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(1);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _previewPath = path;
        _controller = controller;
        _recording = false;
        _muted = false;
      });
    } catch (e) {
      debugPrint('❌ video circle preview: $e');
      await controller.dispose();
      if (!mounted) return;
      setState(() => _recording = false);
      _showSnackBar('Не удалось открыть предпросмотр');
    }
  }

  Future<void> _retake() async {
    final controller = _controller;
    _controller = null;
    await controller?.dispose();
    if (!mounted) return;
    setState(() {
      _previewPath = null;
      _muted = false;
    });
    await _record();
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    await _controller?.setVolume(next ? 0 : 1);
    if (mounted) setState(() => _muted = next);
  }

  void _send() {
    final path = _previewPath;
    if (path == null) return;
    final duration = _controller?.value.duration.inSeconds;
    Navigator.of(context).pop(
      VideoCircleRecording(
        path: path,
        durationSeconds: duration != null && duration > 0 ? duration : null,
        muted: _muted,
      ),
    );
  }

  void _showSnackBar(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final hasPreview = _previewPath != null && controller != null;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF111318), Color(0xFF050506)],
              ),
            ),
          ),
          if (!hasPreview) CustomPaint(painter: const _CircleGuidePainter()),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 18),
              child: Column(
                children: [
                  Row(
                    children: [
                      _IconCircleButton(
                        icon: Icons.close_rounded,
                        onTap: _recording ? null : () => Navigator.pop(context),
                      ),
                      const Spacer(),
                      Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          hasPreview
                              ? _formatDuration(controller.value.duration)
                              : '00:30',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(width: 44),
                    ],
                  ),
                  const Spacer(),
                  Expanded(
                    flex: 8,
                    child: Center(
                      child: hasPreview
                          ? _CircleVideoPreview(
                              controller: controller,
                              muted: _muted,
                            )
                          : _RecordHint(recording: _recording),
                    ),
                  ),
                  const Spacer(),
                  if (!hasPreview)
                    _RecordButton(recording: _recording, onTap: _record)
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _PreviewAction(
                          icon: Icons.refresh_rounded,
                          label: 'Переснять',
                          onTap: _retake,
                        ),
                        const SizedBox(width: 18),
                        _PreviewAction(
                          icon: _muted
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          label: _muted ? 'Без звука' : 'Звук',
                          onTap: _toggleMute,
                        ),
                        const SizedBox(width: 18),
                        _PreviewAction(
                          icon: Icons.send_rounded,
                          label: 'Отправить',
                          onTap: _send,
                          filled: true,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final seconds = duration.inSeconds.clamp(0, 30);
    return '00:${seconds.toString().padLeft(2, '0')}';
  }
}

class _RecordButton extends StatelessWidget {
  final bool recording;
  final VoidCallback onTap;

  const _RecordButton({required this.recording, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 82,
        height: 82,
        decoration: BoxDecoration(
          color: recording ? Colors.white : Colors.red,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 18,
            ),
          ],
        ),
        child: Icon(
          recording
              ? Icons.more_horiz_rounded
              : Icons.fiber_manual_record_rounded,
          color: recording ? Colors.red : Colors.white,
          size: 38,
        ),
      ),
    );
  }
}

class _RecordHint extends StatelessWidget {
  final bool recording;

  const _RecordHint({required this.recording});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 230,
          height: 230,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.06),
            border: Border.all(
              color: recording ? Colors.redAccent : Colors.white70,
              width: 3,
            ),
          ),
          child: Icon(
            recording ? Icons.more_horiz_rounded : Icons.videocam_rounded,
            color: Colors.white,
            size: 64,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          recording ? 'Откройте камеру...' : 'Нажмите кнопку и снимите кружок',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _CircleVideoPreview extends StatelessWidget {
  final VideoPlayerController controller;
  final bool muted;

  const _CircleVideoPreview({required this.controller, required this.muted});

  @override
  Widget build(BuildContext context) {
    final size = math.min(MediaQuery.of(context).size.width * 0.76, 300.0);
    final videoSize = controller.value.size;
    return Stack(
      alignment: Alignment.center,
      children: [
        ClipOval(
          child: SizedBox(
            width: size,
            height: size,
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: videoSize.width == 0 ? size : videoSize.width,
                height: videoSize.height == 0 ? size : videoSize.height,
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
                border: Border.all(color: Colors.white, width: 3),
              ),
            ),
          ),
        ),
        if (muted)
          Positioned(
            right: 18,
            bottom: 22,
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.volume_off_rounded, color: Colors.white),
            ),
          ),
      ],
    );
  }
}

class _PreviewAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled;

  const _PreviewAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: filled ? Colors.white : Colors.white.withValues(alpha: 0.12),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 58,
              height: 58,
              child: Icon(
                icon,
                color: filled ? Colors.black : Colors.white,
                size: 26,
              ),
            ),
          ),
        ),
        const SizedBox(height: 7),
        SizedBox(
          width: 74,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _IconCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;

  const _IconCircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.10),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            icon,
            color: onTap == null ? Colors.white38 : Colors.white,
            size: 24,
          ),
        ),
      ),
    );
  }
}

class _CircleGuidePainter extends CustomPainter {
  const _CircleGuidePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.46);
    final radius = math.min(size.width * 0.42, size.height * 0.30);
    final circle = Rect.fromCircle(center: center, radius: radius);

    final overlay = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(circle);
    canvas.drawPath(
      overlay,
      Paint()..color = Colors.black.withValues(alpha: 0.38),
    );

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = Colors.white.withValues(alpha: 0.84);
    canvas.drawOval(circle, ring);

    final outer = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.26);
    canvas.drawOval(circle.inflate(8), outer);
  }

  @override
  bool shouldRepaint(covariant _CircleGuidePainter oldDelegate) => false;
}
