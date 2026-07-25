import 'package:flutter/material.dart';

enum NexusDustSnapMode { standard, compact, confidential }

/// Shared disappearance renderer for message deletion and protected media.
///
/// Confidential mode never snapshots or paints [child]. The caller must have
/// already released decoded frames and receives only an abstract particle
/// field, so a clear frame cannot survive in the transition layer.
class NexusDustSnap extends StatelessWidget {
  const NexusDustSnap({
    super.key,
    required this.progress,
    this.mode = NexusDustSnapMode.standard,
    this.reduceMotion = false,
    this.child,
    this.backgroundColor = Colors.transparent,
  });

  final double progress;
  final NexusDustSnapMode mode;
  final bool reduceMotion;
  final Widget? child;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    final safeProgress = progress.clamp(0.0, 1.0);
    final visible = 1 - safeProgress;
    if (reduceMotion) {
      final safeChild = mode == NexusDustSnapMode.confidential
          ? const _ConfidentialDissolvePlaceholder()
          : child ?? const SizedBox.shrink();
      return ColoredBox(
        color: backgroundColor,
        child: Transform.scale(
          scale: 0.96 + 0.04 * visible,
          child: Opacity(opacity: visible, child: safeChild),
        ),
      );
    }

    return ColoredBox(
      color: backgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (mode != NexusDustSnapMode.confidential && child != null)
            Opacity(opacity: visible, child: child),
          IgnorePointer(
            child: CustomPaint(
              painter: NexusDustSnapPainter(
                progress: safeProgress,
                confidential: mode == NexusDustSnapMode.confidential,
                compact: mode == NexusDustSnapMode.compact,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfidentialDissolvePlaceholder extends StatelessWidget {
  const _ConfidentialDissolvePlaceholder();

  @override
  Widget build(BuildContext context) => const Center(
    child: Icon(Icons.auto_awesome, color: Colors.white70, size: 42),
  );
}

class NexusDustSnapPainter extends CustomPainter {
  const NexusDustSnapPainter({
    required this.progress,
    required this.confidential,
    this.compact = false,
  });

  final double progress;
  final bool confidential;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()..style = PaintingStyle.fill;
    final particleCount = confidential ? 72 : (compact ? 48 : 96);
    for (var i = 0; i < particleCount; i++) {
      final x = ((i * 53) % 97) / 97 * size.width;
      final baseY = ((i * 31) % 89) / 89 * size.height;
      final y = baseY - progress * (24 + (i % 7) * 6);
      final opacity = ((1 - progress) * (0.2 + (i % 5) * 0.12)).clamp(0.0, 1.0);
      paint.color = confidential
          ? Color.fromRGBO(100 + (i % 3) * 45, 170, 255, opacity)
          : Color.fromRGBO(120 + (i % 4) * 28, 150, 220, opacity);
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(x, y),
          width: 1.5 + (i % 3),
          height: 1.5 + (i % 4),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant NexusDustSnapPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.confidential != confidential ||
      oldDelegate.compact != compact;
}
