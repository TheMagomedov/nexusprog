import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';

class OneTimeWaveformDissolve extends StatelessWidget {
  OneTimeWaveformDissolve({
    super.key,
    required List<double> samples,
    required this.progress,
    this.height = 42,
    this.color = const Color(0xFFE7EDF7),
    this.dustColor = NexusGlassTokens.accent,
    this.strokeWidth = 2,
    this.reduceMotion,
  }) : samples = List<double>.unmodifiable(_compactSamples(samples));

  final List<double> samples;
  final double progress;
  final double height;
  final Color color;
  final Color dustColor;
  final double strokeWidth;
  final bool? reduceMotion;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final motionReduced = reduceMotion ?? environment.reduceMotion;
    return RepaintBoundary(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _OneTimeWaveformPainter(
            samples: samples,
            progress: progress.clamp(0.0, 1.0),
            color: color,
            dustColor: dustColor,
            strokeWidth: strokeWidth,
            reduceMotion: motionReduced,
            lowPowerMode: environment.lowPowerMode,
          ),
        ),
      ),
    );
  }
}

List<double> _compactSamples(List<double> source) {
  if (source.isEmpty) return const <double>[];
  const maximumPoints = 96;
  if (source.length <= maximumPoints) {
    return source
        .map(
          (sample) => sample.isFinite ? sample.clamp(0.0, 1.0).toDouble() : 0.0,
        )
        .toList(growable: false);
  }
  final compacted = <double>[];
  for (var bucket = 0; bucket < maximumPoints; bucket += 1) {
    final start = bucket * source.length ~/ maximumPoints;
    final end = math.max(
      start + 1,
      (bucket + 1) * source.length ~/ maximumPoints,
    );
    var peak = 0.0;
    for (var index = start; index < end && index < source.length; index += 1) {
      final sample = source[index];
      if (sample.isFinite) {
        peak = math.max(peak, sample.clamp(0.0, 1.0).toDouble()).toDouble();
      }
    }
    compacted.add(peak);
  }
  return compacted;
}

final class _OneTimeWaveformPainter extends CustomPainter {
  const _OneTimeWaveformPainter({
    required this.samples,
    required this.progress,
    required this.color,
    required this.dustColor,
    required this.strokeWidth,
    required this.reduceMotion,
    required this.lowPowerMode,
  });

  final List<double> samples;
  final double progress;
  final Color color;
  final Color dustColor;
  final double strokeWidth;
  final bool reduceMotion;
  final bool lowPowerMode;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || samples.isEmpty || progress >= 1) return;
    final waveform = _waveformPath(size);
    if (reduceMotion) {
      canvas.drawPath(
        waveform,
        Paint()
          ..color = color.withValues(alpha: 1 - progress)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
      return;
    }

    final dissolveX = size.width * (1 - progress);
    final feather = math.min(22.0, size.width * 0.12);
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.clipRect(Rect.fromLTRB(0, 0, dissolveX, size.height));
    canvas.drawPath(
      waveform,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
    if (feather > 0 && dissolveX > 0) {
      final fadeRect = Rect.fromLTRB(
        math.max(0, dissolveX - feather),
        0,
        dissolveX,
        size.height,
      );
      canvas.drawRect(
        fadeRect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[Colors.white, Colors.transparent],
          ).createShader(fadeRect),
      );
    }
    canvas.restore();

    if (progress > 0.01 && progress < 0.99) {
      final dust = Path();
      final particleCount = lowPowerMode ? 4 : 9;
      for (var index = 0; index < particleCount; index += 1) {
        final phase = index * 1.73 + progress * 9.1;
        final x = dissolveX - 5 + math.sin(phase) * 8;
        final y =
            size.height * (0.12 + index * 0.095) + math.cos(phase * 1.4) * 3;
        final radius = 0.45 + (index % 3) * 0.25;
        dust.addOval(Rect.fromCircle(center: Offset(x, y), radius: radius));
      }
      canvas.drawPath(dust, Paint()..color = dustColor.withValues(alpha: 0.2));
    }
  }

  Path _waveformPath(Size size) {
    final path = Path();
    final center = size.height / 2;
    final denominator = math.max(1, samples.length - 1);
    for (var index = 0; index < samples.length; index += 1) {
      final x = size.width * index / denominator;
      final amplitude = math.max(2.0, samples[index] * size.height * 0.45);
      path.moveTo(x, center - amplitude);
      path.lineTo(x, center + amplitude);
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant _OneTimeWaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.dustColor != dustColor ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.reduceMotion != reduceMotion ||
      oldDelegate.lowPowerMode != lowPowerMode ||
      !listEquals(oldDelegate.samples, samples);
}

class OneTimeCircularProgress extends StatelessWidget {
  const OneTimeCircularProgress({
    super.key,
    required this.progress,
    this.size = 304,
    this.strokeWidth = 2.5,
    this.trackColor = const Color(0x35FFFFFF),
    this.progressColor = NexusGlassTokens.accent,
    this.child,
  });

  /// Remaining progress in 0...1. A one-time video naturally counts down.
  final double progress;
  final double size;
  final double strokeWidth;
  final Color trackColor;
  final Color progressColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _OneTimeCircularProgressPainter(
          progress: progress.clamp(0.0, 1.0),
          strokeWidth: strokeWidth,
          trackColor: trackColor,
          progressColor: progressColor,
        ),
        child: child,
      ),
    ),
  );
}

/// A clear-media-free terminal surface. It keeps the circular silhouette long
/// enough to explain deletion while the protected renderer and key have
/// already been destroyed by the coordinator.
class OneTimeCircularDissolve extends StatelessWidget {
  const OneTimeCircularDissolve({
    super.key,
    required this.progress,
    required this.size,
  });

  final double progress;
  final double size;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _OneTimeCircularDissolvePainter(
            progress: progress.clamp(0.0, 1.0),
            reduceMotion: environment.reduceMotion,
            lowPowerMode: environment.lowPowerMode,
          ),
        ),
      ),
    );
  }
}

final class _OneTimeCircularDissolvePainter extends CustomPainter {
  const _OneTimeCircularDissolvePainter({
    required this.progress,
    required this.reduceMotion,
    required this.lowPowerMode,
  });

  final double progress;
  final bool reduceMotion;
  final bool lowPowerMode;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * 0.48;
    final remaining = 1 - progress;
    if (remaining <= 0) return;
    canvas.drawCircle(
      center,
      radius * (reduceMotion ? (0.96 + remaining * 0.04) : 1),
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            const Color(0xFF313B4B).withValues(alpha: remaining * 0.82),
            const Color(0xFF171C24).withValues(alpha: remaining * 0.7),
            Colors.transparent,
          ],
          stops: const <double>[0, 0.78, 1],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    if (reduceMotion) return;
    final count = lowPowerMode ? 12 : 28;
    final front = radius * (0.74 + progress * 0.25);
    final dustPaint = Paint()
      ..color = const Color(0xFF8CC1FF).withValues(alpha: remaining * 0.25);
    for (var index = 0; index < count; index += 1) {
      final angle = index * 2.399963 + progress * 0.9;
      final jitter = math.sin(index * 7.17 + progress * 5) * radius * 0.045;
      final pointRadius = front + jitter;
      final point =
          center + Offset(math.cos(angle), math.sin(angle)) * pointRadius;
      canvas.drawCircle(point, 0.55 + (index % 3) * 0.35, dustPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _OneTimeCircularDissolvePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.reduceMotion != reduceMotion ||
      oldDelegate.lowPowerMode != lowPowerMode;
}

final class _OneTimeCircularProgressPainter extends CustomPainter {
  const _OneTimeCircularProgressPainter({
    required this.progress,
    required this.strokeWidth,
    required this.trackColor,
    required this.progressColor,
  });

  final double progress;
  final double strokeWidth;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.max(
      0.0,
      math.min(size.width, size.height) / 2 - strokeWidth,
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, paint..color = trackColor);
    if (progress > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        paint..color = progressColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OneTimeCircularProgressPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.progressColor != progressColor;
}
