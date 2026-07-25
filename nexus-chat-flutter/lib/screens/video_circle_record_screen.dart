import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../utils/locale_utils.dart';
import '../widgets/native_liquid_glass_controls.dart';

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
      _showSnackBar(
        tr(
          context,
          'Не удалось записать видеокружок',
          'Could not record video message',
        ),
      );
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
      _showSnackBar(
        tr(
          context,
          'Не удалось открыть предпросмотр',
          'Could not open preview',
        ),
      );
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
              gradient: RadialGradient(
                center: Alignment(0.18, -0.26),
                radius: 1.24,
                colors: [
                  Color(0xFF213C5B),
                  Color(0xFF17152B),
                  Color(0xFF050506),
                ],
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
                      NativeLiquidGlassIconButton(
                        symbol: 'xmark',
                        fallbackIcon: Icons.close_rounded,
                        tooltip: tr(context, 'Закрыть', 'Close'),
                        onPressed: _recording
                            ? null
                            : () => Navigator.pop(context),
                        size: 44,
                        tintColor: Colors.white,
                      ),
                      const Spacer(),
                      SizedBox(
                        width: 86,
                        height: 36,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const Positioned.fill(
                              child: NativeLiquidGlassSurface(
                                width: 86,
                                height: 36,
                                borderRadius: BorderRadius.all(
                                  Radius.circular(18),
                                ),
                              ),
                            ),
                            Center(
                              child: Text(
                                hasPreview
                                    ? _formatDuration(controller.value.duration)
                                    : '00:30',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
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
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween<double>(
                              begin: 0.97,
                              end: 1,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: hasPreview
                            ? _CircleVideoPreview(
                                key: const ValueKey('video-circle-preview'),
                                controller: controller,
                                muted: _muted,
                              )
                            : _RecordHint(
                                key: const ValueKey('video-circle-hint'),
                                recording: _recording,
                              ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (!hasPreview)
                    _RecordButton(recording: _recording, onTap: _record)
                  else
                    SizedBox(
                      height: 96,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const Positioned.fill(
                            child: NativeLiquidGlassSurface(
                              height: 96,
                              borderRadius: BorderRadius.all(
                                Radius.circular(32),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _PreviewAction(
                                    icon: Icons.refresh_rounded,
                                    label: tr(context, 'Переснять', 'Retake'),
                                    onTap: _retake,
                                  ),
                                ),
                                Expanded(
                                  child: _PreviewAction(
                                    icon: _muted
                                        ? Icons.volume_off_rounded
                                        : Icons.volume_up_rounded,
                                    label: _muted
                                        ? tr(context, 'Без звука', 'Muted')
                                        : tr(context, 'Звук', 'Sound'),
                                    onTap: _toggleMute,
                                  ),
                                ),
                                Expanded(
                                  child: _PreviewAction(
                                    icon: Icons.send_rounded,
                                    label: tr(context, 'Отправить', 'Send'),
                                    onTap: _send,
                                    filled: true,
                                  ),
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
    return Semantics(
      button: true,
      label: recording
          ? tr(context, 'Открывается камера', 'Opening camera')
          : tr(context, 'Записать видеокружок', 'Record video message'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 94,
          height: 94,
          child: Stack(
            alignment: Alignment.center,
            children: [
              const Positioned.fill(
                child: NativeLiquidGlassSurface(
                  width: 94,
                  height: 94,
                  borderRadius: BorderRadius.all(Radius.circular(47)),
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: recording ? 58 : 72,
                height: recording ? 58 : 72,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: recording
                        ? const [Colors.white, Color(0xFFD9D9DE)]
                        : const [Color(0xFFFF6961), Color(0xFFFF2D55)],
                  ),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.90),
                    width: 2.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF453A).withValues(alpha: 0.30),
                      blurRadius: 22,
                      spreadRadius: -4,
                    ),
                  ],
                ),
                child: Icon(
                  recording
                      ? Icons.more_horiz_rounded
                      : Icons.fiber_manual_record_rounded,
                  color: recording ? const Color(0xFFFF453A) : Colors.white,
                  size: recording ? 34 : 40,
                ),
              ),
              Positioned(
                top: 9,
                left: 27,
                right: 27,
                child: Container(
                  height: 7,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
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

class _RecordHint extends StatelessWidget {
  final bool recording;

  const _RecordHint({super.key, required this.recording});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final showHint = constraints.maxHeight >= 210;
        final reservedForHint = showHint ? 66.0 : 0.0;
        final maxDiameter = math.min(
          constraints.maxWidth * 0.82,
          math.max(72.0, constraints.maxHeight - reservedForHint),
        );
        final diameter = maxDiameter.clamp(72.0, 286.0).toDouble();
        return Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: diameter,
              height: diameter,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: NativeLiquidGlassSurface(
                      width: diameter,
                      height: diameter,
                      borderRadius: BorderRadius.all(
                        Radius.circular(diameter / 2),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: recording
                                ? const Color(0xFFFF453A)
                                : Colors.white.withValues(alpha: 0.62),
                            width: 2.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.white.withValues(alpha: 0.08),
                              blurRadius: 24,
                              spreadRadius: -8,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Icon(
                    recording
                        ? Icons.more_horiz_rounded
                        : Icons.videocam_rounded,
                    color: Colors.white.withValues(alpha: 0.92),
                    size: diameter * 0.26,
                  ),
                ],
              ),
            ),
            if (showHint) ...[
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Text(
                  recording
                      ? tr(context, 'Открываем камеру…', 'Opening camera…')
                      : tr(
                          context,
                          'Нажмите кнопку и снимите видеокружок',
                          'Tap the button to record a video message',
                        ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.76),
                    fontSize: 15,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CircleVideoPreview extends StatelessWidget {
  final VideoPlayerController controller;
  final bool muted;

  const _CircleVideoPreview({
    super.key,
    required this.controller,
    required this.muted,
  });

  @override
  Widget build(BuildContext context) {
    final videoSize = controller.value.size;
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.sizeOf(context);
        final availableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : media.width;
        final availableHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : media.height * 0.48;
        final outerSize = math.min(availableWidth, availableHeight);
        final size = math.min(math.max(56.0, outerSize - 10), 348.0);
        return Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: size + 10,
              height: size + 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.42),
                    blurRadius: 34,
                    spreadRadius: -10,
                    offset: const Offset(0, 16),
                  ),
                  BoxShadow(
                    color: const Color(0xFF6AB7FF).withValues(alpha: 0.14),
                    blurRadius: 24,
                    spreadRadius: -8,
                  ),
                ],
              ),
            ),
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
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.76),
                      width: 2.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.white.withValues(alpha: 0.10),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (muted)
              Positioned(
                right: math.max(8, size * 0.05),
                bottom: math.max(8, size * 0.06),
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Stack(
                    fit: StackFit.expand,
                    children: const [
                      NativeLiquidGlassSurface(
                        width: 42,
                        height: 42,
                        borderRadius: BorderRadius.all(Radius.circular(21)),
                      ),
                      Icon(Icons.volume_off_rounded, color: Colors.white),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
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
    final tint = filled ? const Color(0xFF0A84FF) : Colors.transparent;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const NativeLiquidGlassSurface(
                    width: 56,
                    height: 56,
                    borderRadius: BorderRadius.all(Radius.circular(28)),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: filled
                          ? const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF45A7FF), Color(0xFF087BEA)],
                            )
                          : null,
                      color: filled ? null : tint,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(
                          alpha: filled ? 0.28 : 0.12,
                        ),
                      ),
                    ),
                    child: Icon(icon, color: Colors.white, size: 26),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: filled ? 0.96 : 0.74),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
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
    final radius = math.min(size.width * 0.44, size.height * 0.34);
    final circle = Rect.fromCircle(center: center, radius: radius);

    final overlay = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(circle);
    canvas.drawPath(
      overlay,
      Paint()..color = Colors.black.withValues(alpha: 0.28),
    );

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = Colors.white.withValues(alpha: 0.62);
    canvas.drawOval(circle, ring);

    final outer = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.16);
    canvas.drawOval(circle.inflate(7), outer);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
