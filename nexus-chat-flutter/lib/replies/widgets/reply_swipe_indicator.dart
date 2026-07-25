import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../nexus_system/tokens.dart';

class ReplySwipeIndicator extends StatefulWidget {
  const ReplySwipeIndicator({
    super.key,
    required this.progress,
    required this.armed,
    this.color = NexusColorTokens.blue,
    this.reduceMotion = false,
  });

  final double progress;
  final bool armed;
  final Color color;
  final bool reduceMotion;

  @override
  State<ReplySwipeIndicator> createState() => _ReplySwipeIndicatorState();
}

/// Canonical control name used by the Replies 2.0 gesture choreography.
/// The old indicator name remains available to avoid a parallel UI system.
class ReplySwipeControl extends ReplySwipeIndicator {
  const ReplySwipeControl({
    super.key,
    required super.progress,
    required super.armed,
    super.color,
    super.reduceMotion,
  });
}

class _ReplySwipeIndicatorState extends State<ReplySwipeIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce;
  late final Animation<double> _bounceScale;

  @override
  void initState() {
    super.initState();
    _bounce = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _bounceScale = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 1, end: 1.12),
        weight: 45,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 1.12, end: 1),
        weight: 55,
      ),
    ]).animate(CurvedAnimation(parent: _bounce, curve: Curves.easeOut));
    if (widget.armed) _bounce.forward();
  }

  @override
  void didUpdateWidget(covariant ReplySwipeIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.armed && !oldWidget.armed) _bounce.forward(from: 0);
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final normalized = widget.progress.clamp(0.0, 1.0);
    // 14 pt starts the reveal and 32 pt completes the first phase for the
    // canonical 55 pt threshold. This keeps the control visually attached to
    // the finger instead of popping in near the end.
    final reveal = ((normalized - 0.255) / 0.327).clamp(0.0, 1.0);
    final settle = ((normalized - 0.582) / 0.418).clamp(0.0, 1.0);
    final logicalRotation = Directionality.of(context) == TextDirection.rtl
        ? 12.0
        : -12.0;
    return ReplySwipeProgressRing(
      // The ring starts with the control around 14 pt and closes at the arm
      // threshold instead of appearing only at the very end of the gesture.
      progress: ((normalized - 0.25) / 0.75).clamp(0.0, 1.0),
      color: widget.color,
      trackColor: Theme.of(
        context,
      ).colorScheme.onSurface.withValues(alpha: 0.14 * reveal),
      child: AnimatedBuilder(
        animation: _bounceScale,
        builder: (context, _) {
          final motionScale =
              (0.68 + reveal * 0.24 + settle * 0.08) *
              (widget.reduceMotion ? 1 : _bounceScale.value);
          return ReplySwipeArrow(
            opacity: reveal,
            scale: widget.reduceMotion ? 1 : motionScale,
            rotation: widget.reduceMotion ? 0 : logicalRotation * (1 - reveal),
            color: widget.color,
          );
        },
      ),
    );
  }
}

class ReplySwipeArrow extends StatelessWidget {
  const ReplySwipeArrow({
    super.key,
    required this.opacity,
    required this.scale,
    required this.rotation,
    required this.color,
  });

  final double opacity;
  final double scale;
  final double rotation;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity.clamp(0, 1),
      child: Transform.rotate(
        angle: rotation * math.pi / 180,
        child: Transform.scale(
          scale: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                color.withValues(alpha: 0.88),
                NexusColorTokens.surface.withValues(alpha: 0.96),
              ),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: 10,
                  spreadRadius: -4,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: const SizedBox.square(
              dimension: 38,
              child: Icon(Icons.reply_rounded, color: Colors.white, size: 21),
            ),
          ),
        ),
      ),
    );
  }
}

class ReplySwipeProgressRing extends StatelessWidget {
  const ReplySwipeProgressRing({
    super.key,
    required this.progress,
    required this.color,
    this.trackColor = Colors.transparent,
    required this.child,
  });

  final double progress;
  final Color color;
  final Color trackColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _RingPainter(progress.clamp(0, 1), color, trackColor),
      child: Padding(padding: const EdgeInsets.all(3), child: child),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.progress, this.color, this.trackColor);

  final double progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final bounds = (Offset.zero & size).deflate(1);
    if (trackColor.a > 0) {
      canvas.drawArc(
        bounds,
        -math.pi / 2,
        math.pi * 2,
        false,
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2;
    canvas.drawArc(bounds, -math.pi / 2, math.pi * 2 * progress, false, paint);
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.trackColor != trackColor;
}
