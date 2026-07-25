import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

enum MessageReplySwipeDirection { right, left }

enum _DirectionalLock { pending, horizontal, vertical }

typedef MessageReplyIndicatorBuilder =
    Widget Function(BuildContext context, double progress, bool armed);

/// Direction-locked reply gesture that observes raw pointer movement without
/// stealing vertical drags from an ancestor scrollable.
class MessageReplyGesture extends StatefulWidget {
  const MessageReplyGesture({
    super.key,
    required this.child,
    required this.onReply,
    this.onThresholdHaptic,
    this.onOffsetChanged,
    this.indicatorBuilder,
    this.direction = MessageReplySwipeDirection.right,
    this.maxOffset = 60,
    this.threshold = 52,
    this.revealStart = 20,
    this.activationSlop = 8,
    this.directionalLockRatio = 1.15,
    this.returnDuration = const Duration(milliseconds: 190),
    this.enabled = true,
    this.replySemanticLabel = 'Reply to message',
  }) : assert(maxOffset > 0),
       assert(threshold > 0 && threshold <= maxOffset),
       assert(revealStart >= 0 && revealStart < threshold),
       assert(activationSlop >= 0),
       assert(directionalLockRatio >= 1);

  final Widget child;
  final VoidCallback onReply;
  final VoidCallback? onThresholdHaptic;
  final ValueChanged<double>? onOffsetChanged;
  final MessageReplyIndicatorBuilder? indicatorBuilder;
  final MessageReplySwipeDirection direction;
  final double maxOffset;
  final double threshold;
  final double revealStart;
  final double activationSlop;
  final double directionalLockRatio;
  final Duration returnDuration;
  final bool enabled;
  final String replySemanticLabel;

  @override
  State<MessageReplyGesture> createState() => _MessageReplyGestureState();
}

class _MessageReplyGestureState extends State<MessageReplyGesture>
    with SingleTickerProviderStateMixin {
  late final AnimationController _offsetController;
  int? _pointer;
  Offset _origin = Offset.zero;
  double _originOffset = 0;
  _DirectionalLock _lock = _DirectionalLock.pending;
  bool _thresholdHapticSent = false;

  double get _unsignedOffset => _offsetController.value * widget.maxOffset;
  double get _directionSign =>
      widget.direction == MessageReplySwipeDirection.right ? 1 : -1;

  @override
  void initState() {
    super.initState();
    _offsetController = AnimationController(
      vsync: this,
      lowerBound: 0,
      upperBound: 1,
      value: 0,
    )..addListener(_notifyOffset);
  }

  @override
  void didUpdateWidget(covariant MessageReplyGesture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) _cancelGesture();
    if (oldWidget.maxOffset != widget.maxOffset) {
      _setOffset(_unsignedOffset.clamp(0, widget.maxOffset));
    }
  }

  void _notifyOffset() {
    widget.onOffsetChanged?.call(_unsignedOffset);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled || _pointer != null) return;
    _offsetController.stop();
    _pointer = event.pointer;
    _origin = event.position;
    _originOffset = _unsignedOffset;
    _lock = _DirectionalLock.pending;
    _thresholdHapticSent = false;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || !widget.enabled) return;
    final delta = event.position - _origin;
    if (_lock == _DirectionalLock.pending) {
      final horizontal = delta.dx.abs();
      final vertical = delta.dy.abs();
      if (horizontal < widget.activationSlop &&
          vertical < widget.activationSlop) {
        return;
      }
      if (horizontal >= vertical * widget.directionalLockRatio) {
        _lock = _DirectionalLock.horizontal;
      } else if (vertical >= horizontal * widget.directionalLockRatio) {
        _lock = _DirectionalLock.vertical;
        _animateHome();
        return;
      } else {
        return;
      }
    }
    if (_lock != _DirectionalLock.horizontal) return;

    final directionalDelta = delta.dx * _directionSign;
    final next = (_originOffset + directionalDelta).clamp(
      0.0,
      widget.maxOffset,
    );
    _setOffset(next);
    if (!_thresholdHapticSent && next >= widget.threshold) {
      _thresholdHapticSent = true;
      widget.onThresholdHaptic?.call();
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final shouldReply =
        widget.enabled &&
        _lock == _DirectionalLock.horizontal &&
        _unsignedOffset >= widget.threshold;
    _clearPointer();
    _animateHome();
    if (shouldReply) widget.onReply();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _clearPointer();
    _animateHome();
  }

  void _clearPointer() {
    _pointer = null;
    _lock = _DirectionalLock.pending;
    _originOffset = 0;
  }

  void _cancelGesture() {
    _clearPointer();
    _animateHome();
  }

  void _setOffset(double value) {
    _offsetController.value = (value / widget.maxOffset).clamp(0.0, 1.0);
  }

  void _animateHome() {
    _offsetController.animateTo(
      0,
      duration: widget.returnDuration,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _offsetController
      ..removeListener(_notifyOffset)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final semanticAction = CustomSemanticsAction(
      label: widget.replySemanticLabel,
    );
    return Semantics(
      customSemanticsActions: widget.enabled
          ? <CustomSemanticsAction, VoidCallback>{
              semanticAction: widget.onReply,
            }
          : const <CustomSemanticsAction, VoidCallback>{},
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: AnimatedBuilder(
          animation: _offsetController,
          child: widget.child,
          builder: (context, child) {
            final offset = _unsignedOffset;
            final revealDenominator = widget.threshold - widget.revealStart;
            final progress = ((offset - widget.revealStart) / revealDenominator)
                .clamp(0.0, 1.0);
            final armed = offset >= widget.threshold;
            final indicator = widget.indicatorBuilder?.call(
              context,
              progress,
              armed,
            );
            return Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                if (progress > 0)
                  Positioned(
                    left: widget.direction == MessageReplySwipeDirection.right
                        ? 10
                        : null,
                    right: widget.direction == MessageReplySwipeDirection.left
                        ? 10
                        : null,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: progress,
                        child:
                            indicator ?? _DefaultReplyIndicator(armed: armed),
                      ),
                    ),
                  ),
                Transform.translate(
                  key: const ValueKey<String>('message-reply-transform'),
                  offset: Offset(offset * _directionSign, 0),
                  child: child,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DefaultReplyIndicator extends StatelessWidget {
  const _DefaultReplyIndicator({required this.armed});

  final bool armed;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AnimatedScale(
      scale: armed ? 1.08 : 1,
      duration: const Duration(milliseconds: 100),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(CupertinoIcons.reply, size: 18, color: color),
        ),
      ),
    );
  }
}
