import 'dart:async';
import 'dart:ui' show BoxHeightStyle, BoxWidthStyle;

import 'package:flutter/material.dart';

import '../domain/message_reference.dart';

const messageQuoteHighlighterKey = ValueKey<String>(
  'message-quote-highlighter',
);
const messageQuoteHighlightPaintKey = ValueKey<String>(
  'message-quote-highlight-paint',
);

/// Calculates only the active quote's line rectangles. Callers can cache the
/// result with the visible message geometry instead of laying out every row.
abstract final class QuoteHighlightRectCalculator {
  static List<Rect> calculate({
    required InlineSpan text,
    required Utf16TextRange range,
    required double maxWidth,
    required TextDirection textDirection,
    TextAlign textAlign = TextAlign.start,
    int? maxLines,
    TextScaler textScaler = TextScaler.noScaling,
    double horizontalInflation = 2,
    double verticalInflation = 1,
  }) {
    final painter = TextPainter(
      text: text,
      textDirection: textDirection,
      textAlign: textAlign,
      maxLines: maxLines,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    if (range.isEmpty || range.start >= painter.plainText.length) {
      return const <Rect>[];
    }
    final end = range.end.clamp(0, painter.plainText.length);
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: range.start, extentOffset: end),
      boxHeightStyle: BoxHeightStyle.tight,
      boxWidthStyle: BoxWidthStyle.tight,
    );
    return boxes
        .map(
          (box) => Rect.fromLTRB(
            box.left - horizontalInflation,
            box.top - verticalInflation,
            box.right + horizontalInflation,
            box.bottom + verticalInflation,
          ),
        )
        .toList(growable: false);
  }
}

/// Runs a restrained bubble pulse plus a per-line left-to-right quote sweep.
/// With Reduce Motion it shows a static highlight and never scales the bubble.
class MessageQuoteHighlighter extends StatefulWidget {
  const MessageQuoteHighlighter({
    super.key,
    required this.child,
    required this.rangeRects,
    this.active = true,
    this.duration = const Duration(milliseconds: 650),
    this.reduceMotionDuration = const Duration(seconds: 1),
    this.color,
    this.cornerRadius = 5,
    this.bubbleBorderRadius = const BorderRadius.all(Radius.circular(16)),
    this.onFinished,
  });

  final Widget child;
  final List<Rect> rangeRects;
  final bool active;
  final Duration duration;
  final Duration reduceMotionDuration;
  final Color? color;
  final double cornerRadius;
  final BorderRadius bubbleBorderRadius;
  final VoidCallback? onFinished;

  @override
  State<MessageQuoteHighlighter> createState() =>
      _MessageQuoteHighlighterState();
}

class _MessageQuoteHighlighterState extends State<MessageQuoteHighlighter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _reduceMotionTimer;
  bool _staticHighlightVisible = false;
  bool? _lastReduceMotion;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener(_handleAnimationStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_lastReduceMotion == reduceMotion) return;
    _lastReduceMotion = reduceMotion;
    _start(reduceMotion: reduceMotion);
  }

  @override
  void didUpdateWidget(covariant MessageQuoteHighlighter oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    if (widget.active &&
        (!oldWidget.active || oldWidget.rangeRects != widget.rangeRects)) {
      _start(reduceMotion: _lastReduceMotion ?? false);
    } else if (!widget.active && oldWidget.active) {
      _stop();
    }
  }

  void _start({required bool reduceMotion}) {
    _reduceMotionTimer?.cancel();
    _controller.stop();
    if (!widget.active) {
      _staticHighlightVisible = false;
      return;
    }
    if (reduceMotion) {
      _controller.value = 0;
      setState(() => _staticHighlightVisible = true);
      _reduceMotionTimer = Timer(widget.reduceMotionDuration, () {
        if (!mounted) return;
        setState(() => _staticHighlightVisible = false);
        widget.onFinished?.call();
      });
    } else {
      _staticHighlightVisible = false;
      _controller.forward(from: 0);
    }
  }

  void _stop() {
    _reduceMotionTimer?.cancel();
    _controller.stop();
    _controller.value = 0;
    if (_staticHighlightVisible) {
      setState(() => _staticHighlightVisible = false);
    }
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) widget.onFinished?.call();
  }

  @override
  void dispose() {
    _reduceMotionTimer?.cancel();
    _controller
      ..removeStatusListener(_handleAnimationStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    final reduceMotion = _lastReduceMotion ?? false;
    return AnimatedBuilder(
      key: messageQuoteHighlighterKey,
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final progress = reduceMotion
            ? (_staticHighlightVisible ? 0.48 : 1.0)
            : _controller.value;
        final visible =
            widget.active &&
            (reduceMotion ? _staticHighlightVisible : progress < 1);
        final pulse = reduceMotion
            ? 1.0
            : 1 + 0.015 * (1 - (2 * progress - 1).abs());
        final borderOpacity = !visible
            ? 0.0
            : reduceMotion
            ? 0.28
            : (1 - progress).clamp(0.0, 1.0) * 0.5;
        return Transform.scale(
          scale: pulse,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              child!,
              if (visible)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: widget.bubbleBorderRadius,
                        border: Border.all(
                          color: color.withValues(alpha: borderOpacity),
                        ),
                      ),
                    ),
                  ),
                ),
              if (visible && widget.rangeRects.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: messageQuoteHighlightPaintKey,
                      painter: MessageQuoteHighlightPainter(
                        rects: widget.rangeRects,
                        progress: progress,
                        color: color,
                        cornerRadius: widget.cornerRadius,
                        reduceMotion: reduceMotion,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class MessageQuoteHighlightPainter extends CustomPainter {
  const MessageQuoteHighlightPainter({
    required this.rects,
    required this.progress,
    required this.color,
    required this.cornerRadius,
    required this.reduceMotion,
  });

  final List<Rect> rects;
  final double progress;
  final Color color;
  final double cornerRadius;
  final bool reduceMotion;

  @override
  void paint(Canvas canvas, Size size) {
    final sweep = reduceMotion ? 1.0 : (progress / 0.38).clamp(0.0, 1.0);
    final fade = reduceMotion
        ? 1.0
        : progress <= 0.56
        ? 1.0
        : ((1 - progress) / 0.44).clamp(0.0, 1.0);
    final paint = Paint()
      ..color = color.withValues(alpha: 0.24 * fade)
      ..style = PaintingStyle.fill;
    for (final rect in rects) {
      final clipped = Rect.fromLTWH(
        rect.left,
        rect.top,
        rect.width * sweep,
        rect.height,
      ).intersect(Offset.zero & size);
      if (clipped.isEmpty) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(clipped, Radius.circular(cornerRadius)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant MessageQuoteHighlightPainter oldDelegate) {
    return oldDelegate.rects != rects ||
        oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.cornerRadius != cornerRadius ||
        oldDelegate.reduceMotion != reduceMotion;
  }
}
