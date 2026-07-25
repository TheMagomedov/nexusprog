import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class VoiceProgressBar extends StatefulWidget {
  final double progress;
  final Color trackColor;
  final Color fillColor;
  final bool enabled;
  final Future<void> Function(double fraction)? onSeekTo;
  final List<double> samples;

  const VoiceProgressBar({
    super.key,
    required this.progress,
    required this.trackColor,
    required this.fillColor,
    required this.enabled,
    this.onSeekTo,
    this.samples = const <double>[],
  });

  @override
  State<VoiceProgressBar> createState() => _VoiceProgressBarState();
}

class _VoiceProgressBarState extends State<VoiceProgressBar>
    with SingleTickerProviderStateMixin {
  static const _progressAnimationDuration = Duration(milliseconds: 90);

  double? _drag;
  late final AnimationController _progressController;
  late Animation<double> _progressAnimation;
  double _visibleProgress = 0;

  @override
  void initState() {
    super.initState();
    _visibleProgress = _clampProgress(widget.progress);
    _progressController = AnimationController(
      vsync: this,
      duration: _progressAnimationDuration,
      value: 1,
    );
    _progressAnimation = AlwaysStoppedAnimation<double>(_visibleProgress);
  }

  @override
  void didUpdateWidget(covariant VoiceProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _clampProgress(widget.progress);
    if (_drag != null) {
      final drag = _clampProgress(_drag!);
      _visibleProgress = drag;
      _progressAnimation = AlwaysStoppedAnimation<double>(drag);
      _progressController.value = 1;
      return;
    }
    if ((next - _visibleProgress).abs() < 0.001) return;

    final start = _progressAnimation.value;
    if (next < start) {
      _progressController.stop();
      _visibleProgress = next;
      _progressAnimation = AlwaysStoppedAnimation<double>(next);
      _progressController.value = 1;
      return;
    }

    final delta = (start - next).abs();
    final duration = _durationForDelta(delta);
    if (duration == Duration.zero) {
      _progressController.stop();
      _visibleProgress = next;
      _progressAnimation = AlwaysStoppedAnimation<double>(next);
      _progressController.value = 1;
      return;
    }
    _progressAnimation = Tween<double>(begin: start, end: next).animate(
      CurvedAnimation(parent: _progressController, curve: Curves.linear),
    );
    _visibleProgress = next;
    _progressController
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _progressController.dispose();
    super.dispose();
  }

  Future<void> _commit(double value) async {
    final onSeekTo = widget.onSeekTo;
    if (onSeekTo != null) await onSeekTo(value);
    if (!mounted) return;
    final next = _clampProgress(value);
    _visibleProgress = next;
    _progressAnimation = AlwaysStoppedAnimation<double>(next);
    _progressController.value = 1;
    setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: SizedBox(
        height: 32,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final geometry = _VoiceWaveformGeometry.fromWidth(width);
            double clamped(double dx) {
              return geometry.fractionForDx(dx);
            }

            final shown = _clampProgress(_drag ?? _progressAnimation.value);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: widget.enabled
                  ? (details) {
                      final value = clamped(details.localPosition.dx);
                      setState(() => _drag = value);
                      _commit(value);
                    }
                  : null,
              onHorizontalDragStart: widget.enabled
                  ? (details) {
                      setState(() => _drag = clamped(details.localPosition.dx));
                    }
                  : null,
              onHorizontalDragUpdate: widget.enabled
                  ? (details) {
                      setState(() => _drag = clamped(details.localPosition.dx));
                    }
                  : null,
              onHorizontalDragEnd: widget.enabled
                  ? (_) => _commit(_drag ?? widget.progress)
                  : null,
              onHorizontalDragCancel: widget.enabled
                  ? () {
                      _commit(_drag ?? widget.progress);
                    }
                  : null,
              child: _drag != null
                  ? _ProgressTrack(
                      progress: shown,
                      geometry: geometry,
                      trackColor: widget.trackColor,
                      fillColor: widget.fillColor,
                      samples: widget.samples,
                      dragging: true,
                    )
                  : AnimatedBuilder(
                      animation: _progressAnimation,
                      builder: (context, _) {
                        return _ProgressTrack(
                          progress: _clampProgress(_progressAnimation.value),
                          geometry: geometry,
                          trackColor: widget.trackColor,
                          fillColor: widget.fillColor,
                          samples: widget.samples,
                          dragging: false,
                        );
                      },
                    ),
            );
          },
        ),
      ),
    );
  }

  double _clampProgress(double value) => value.clamp(0.0, 1.0).toDouble();

  Duration _durationForDelta(double delta) {
    if (delta >= 0.96) return Duration.zero;
    if (delta > 0.20) return const Duration(milliseconds: 110);
    return _progressAnimationDuration;
  }
}

class _ProgressTrack extends StatelessWidget {
  final double progress;
  final _VoiceWaveformGeometry geometry;
  final Color trackColor;
  final Color fillColor;
  final bool dragging;
  final List<double> samples;

  const _ProgressTrack({
    required this.progress,
    required this.geometry,
    required this.trackColor,
    required this.fillColor,
    required this.dragging,
    required this.samples,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _WaveformPainter(
              progress: progress,
              trackColor: trackColor,
              fillColor: fillColor,
              samples: samples,
            ),
          ),
        ),
        _VoiceThumb(
          fraction: progress,
          geometry: geometry,
          color: fillColor,
          bigger: dragging,
        ),
      ],
    );
  }
}

class _VoiceWaveformGeometry {
  final double width;
  final int count;
  final double gap;
  final double barWidth;
  final double startX;
  final double totalWidth;

  const _VoiceWaveformGeometry({
    required this.width,
    required this.count,
    required this.gap,
    required this.barWidth,
    required this.startX,
    required this.totalWidth,
  });

  factory _VoiceWaveformGeometry.fromWidth(double width) {
    if (width <= 0) {
      return const _VoiceWaveformGeometry(
        width: 0,
        count: 0,
        gap: 0,
        barWidth: 0,
        startX: 0,
        totalWidth: 0,
      );
    }

    final rawCount = (width / 5).floor();
    final minCount = width < 90
        ? 8
        : width < 140
        ? 12
        : 18;
    final gap = width < 220 ? 1.5 : 2.0;
    var count = rawCount < minCount
        ? minCount
        : rawCount > 64
        ? 64
        : rawCount;
    while (count > 1 && count * 2.0 + (count - 1) * gap > width) {
      count--;
    }
    final barWidth = count <= 0
        ? 0.0
        : ((width - gap * (count - 1)) / count).clamp(2.0, 4.0).toDouble();
    final totalWidth = count * barWidth + (count - 1) * gap;
    final startX = (width - totalWidth) / 2;

    return _VoiceWaveformGeometry(
      width: width,
      count: count,
      gap: gap,
      barWidth: barWidth,
      startX: startX,
      totalWidth: totalWidth,
    );
  }

  double fractionForDx(double dx) {
    if (totalWidth <= 0) return 0;
    return ((dx - startX) / totalWidth).clamp(0.0, 1.0).toDouble();
  }

  double xForFraction(double fraction) {
    if (totalWidth <= 0) return 0;
    return startX + fraction.clamp(0.0, 1.0).toDouble() * totalWidth;
  }

  double thumbLeft(double fraction, double size) {
    if (width <= 0) return 0;
    final maxLeft = width - size;
    if (maxLeft <= 0) return 0;
    return (xForFraction(fraction) - size / 2).clamp(0.0, maxLeft).toDouble();
  }
}

class _WaveformPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color fillColor;
  final List<double> samples;

  const _WaveformPainter({
    required this.progress,
    required this.trackColor,
    required this.fillColor,
    required this.samples,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final geometry = _VoiceWaveformGeometry.fromWidth(size.width);
    final centerY = size.height / 2;
    final maxHeight = size.height * 0.74;
    final minHeight = size.height * 0.20;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.fill;
    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;

    _paintBars(
      canvas,
      geometry,
      centerY,
      minHeight,
      maxHeight,
      trackPaint,
      samples,
    );

    final fillWidth = geometry.totalWidth * progress.clamp(0.0, 1.0).toDouble();
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(geometry.startX, 0, fillWidth, size.height));
    _paintBars(
      canvas,
      geometry,
      centerY,
      minHeight,
      maxHeight,
      fillPaint,
      samples,
    );
    canvas.restore();
  }

  void _paintBars(
    Canvas canvas,
    _VoiceWaveformGeometry geometry,
    double centerY,
    double minHeight,
    double maxHeight,
    Paint paint,
    List<double> samples,
  ) {
    for (var i = 0; i < geometry.count; i++) {
      final sourceIndex = samples.isEmpty || geometry.count <= 1
          ? -1
          : ((i / (geometry.count - 1)) * (samples.length - 1)).round();
      final seed = ((i * 37 + 19) % 100) / 100.0;
      final smooth = sourceIndex >= 0
          ? samples[sourceIndex].clamp(0.04, 1.0).toDouble()
          : i % 5 == 0
          ? 0.82
          : i % 3 == 0
          ? 0.58
          : 0.36 + seed * 0.42;
      final height = (minHeight + (maxHeight - minHeight) * smooth)
          .clamp(minHeight, maxHeight)
          .toDouble();
      final x = geometry.startX + i * (geometry.barWidth + geometry.gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, centerY - height / 2, geometry.barWidth, height),
        Radius.circular(geometry.barWidth / 2),
      );
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.fillColor != fillColor ||
        // Samples are immutable in message/draft models, so list equality is
        // cheap here and prevents stale bars after a resumed segment.
        !listEquals(oldDelegate.samples, samples);
  }
}

class _VoiceThumb extends StatelessWidget {
  final double fraction;
  final _VoiceWaveformGeometry geometry;
  final Color color;
  final bool bigger;

  const _VoiceThumb({
    required this.fraction,
    required this.geometry,
    required this.color,
    required this.bigger,
  });

  @override
  Widget build(BuildContext context) {
    if (geometry.width <= 0) return const SizedBox.shrink();
    final size = bigger ? 18.0 : 14.0;
    final left = geometry.thumbLeft(fraction, size);
    return Positioned(
      left: left,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.80)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.24),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
      ),
    );
  }
}
