import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../nexus_system/tokens.dart';
import 'domain/message_reference.dart';
import 'swipe_reply_controller.dart';
import 'swipe_reply_state.dart';
import 'widgets/reply_swipe_indicator.dart';

enum ReplyGesturePriorityOwner {
  none,
  textSelection,
  mediaZoom,
  album,
  waveform,
  videoProgress,
  listSwipeAction,
}

/// Documented arbitration order shared by bubble integrations.
enum MessageGesturePriority {
  activeTextSelection,
  mediaZoom,
  albumPaging,
  waveformScrubbing,
  videoProgressScrubbing,
  listSwipeAction,
  swipeReply,
  verticalChatScroll,
}

const List<MessageGesturePriority> messageGesturePriorityGraph =
    <MessageGesturePriority>[
      MessageGesturePriority.activeTextSelection,
      MessageGesturePriority.mediaZoom,
      MessageGesturePriority.albumPaging,
      MessageGesturePriority.waveformScrubbing,
      MessageGesturePriority.videoProgressScrubbing,
      MessageGesturePriority.listSwipeAction,
      MessageGesturePriority.swipeReply,
      MessageGesturePriority.verticalChatScroll,
    ];

@immutable
class SwipeReplyPolicy {
  const SwipeReplyPolicy({
    this.canReply = true,
    this.isDeletedPlaceholder = false,
    this.isProtectedSystemEvent = false,
    this.isDustSnapActive = false,
    this.isSendTransitionActive = false,
    this.isTextSelectionActive = false,
  });

  final bool canReply;
  final bool isDeletedPlaceholder;
  final bool isProtectedSystemEvent;
  final bool isDustSnapActive;
  final bool isSendTransitionActive;
  final bool isTextSelectionActive;

  bool get allowsSwipeReply =>
      canReply &&
      !isDeletedPlaceholder &&
      !isProtectedSystemEvent &&
      !isDustSnapActive &&
      !isSendTransitionActive &&
      !isTextSelectionActive;
}

typedef ReplyPriorityResolver =
    ReplyGesturePriorityOwner Function(Offset localPosition);
typedef ReplyGestureCommitted =
    FutureOr<void> Function(MessageReference reference, Rect sourceRect);

/// Observes raw pointer events instead of winning the gesture arena. Vertical
/// scroll and inner media recognizers therefore keep ownership unless the
/// directional lock positively identifies a logical trailing swipe.
class MessageSwipeReplyGesture extends StatefulWidget {
  const MessageSwipeReplyGesture({
    super.key,
    required this.reference,
    required this.controller,
    required this.onReply,
    required this.child,
    this.policy = const SwipeReplyPolicy(),
    this.priorityResolver,
    this.returnDuration = NexusMotionTokens.control,
  });

  final MessageReference reference;
  final SwipeReplyController controller;
  final ReplyGestureCommitted onReply;
  final Widget child;
  final SwipeReplyPolicy policy;
  final ReplyPriorityResolver? priorityResolver;
  final Duration returnDuration;

  @override
  State<MessageSwipeReplyGesture> createState() =>
      _MessageSwipeReplyGestureState();
}

class _MessageSwipeReplyGestureState extends State<MessageSwipeReplyGesture>
    with SingleTickerProviderStateMixin {
  static const CustomSemanticsAction _replySemanticsAction =
      CustomSemanticsAction(label: 'Ответить');
  late final AnimationController _returnController;
  Animation<double>? _returnAnimation;
  VelocityTracker? _velocityTracker;
  int? _pointer;
  double _renderedOffset = 0;
  bool _committing = false;

  bool get _isThisMessage =>
      widget.controller.state.messageId == widget.reference.messageId;

  @override
  void initState() {
    super.initState();
    _returnController = AnimationController(vsync: this);
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant MessageSwipeReplyGesture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    _returnController.dispose();
    super.dispose();
  }

  void _handleControllerChanged() {
    if (!mounted || _returnController.isAnimating) return;
    final state = widget.controller.state;
    final next = state.messageId == widget.reference.messageId
        ? state.offset
        : 0.0;
    if (next != _renderedOffset) setState(() => _renderedOffset = next);
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null || !widget.policy.allowsSwipeReply) return;
    final owner =
        widget.priorityResolver?.call(event.localPosition) ??
        ReplyGesturePriorityOwner.none;
    if (owner != ReplyGesturePriorityOwner.none) return;
    final direction = Directionality.of(context);
    if (!widget.controller.start(
      reference: widget.reference,
      textDirection: direction,
    )) {
      return;
    }
    _pointer = event.pointer;
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _move(PointerMoveEvent event) {
    if (_pointer != event.pointer) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    widget.controller.update(event.delta);
  }

  void _up(PointerUpEvent event) {
    if (_pointer != event.pointer) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    final velocity = _velocityTracker?.getVelocity().pixelsPerSecond.dx ?? 0;
    final decision = widget.controller.end(velocityX: velocity);
    _pointer = null;
    _velocityTracker = null;
    unawaited(_animateHome(decision));
  }

  void _cancel(PointerCancelEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    _velocityTracker = null;
    widget.controller.cancel();
    unawaited(_animateHome(const SwipeReplyDecision.cancelled()));
  }

  Future<void> _animateHome(SwipeReplyDecision decision) async {
    if (!mounted) return;
    _committing = decision.committed;
    final begin = _renderedOffset;
    final media = MediaQuery.maybeOf(context);
    final reduceMotion =
        (media?.disableAnimations ?? false) ||
        (media?.accessibleNavigation ?? false);
    final renderObject = context.findRenderObject();
    final box = renderObject is RenderBox ? renderObject : null;
    final sourceRect = box == null || !box.hasSize
        ? Rect.zero
        : box.localToGlobal(Offset.zero) & box.size;
    _returnController
      ..duration = reduceMotion ? Duration.zero : widget.returnDuration
      ..reset();
    _returnAnimation = Tween<double>(begin: begin, end: 0).animate(
      CurvedAnimation(
        parent: _returnController,
        curve: reduceMotion ? Curves.linear : NexusMotionTokens.emphasized,
      ),
    )..addListener(_tickReturn);

    Future<void> transfer = Future<void>.value();
    if (decision.committed && decision.reference != null) {
      widget.controller.beginTransfer();
      // The preview begins while the bubble is settling. A short lead-in
      // preserves cause-and-effect while keeping the complete choreography
      // inside the 260–360 ms interaction budget.
      transfer = Future<void>.delayed(
        reduceMotion ? Duration.zero : const Duration(milliseconds: 36),
        () => widget.onReply(decision.reference!, sourceRect),
      );
    }
    await Future.wait<void>(<Future<void>>[
      _returnController.forward(),
      transfer,
    ]);
    _returnAnimation?.removeListener(_tickReturn);
    _returnAnimation = null;
    if (!mounted) return;
    setState(() => _renderedOffset = 0);
    if (decision.committed && decision.reference != null) {
      if (mounted) widget.controller.complete();
    } else {
      widget.controller.reset();
    }
    _committing = false;
  }

  void _tickReturn() {
    if (!mounted) return;
    setState(() => _renderedOffset = _returnAnimation?.value ?? 0);
  }

  Future<void> _semanticReply() async {
    if (!widget.policy.allowsSwipeReply || widget.controller.hasActiveGesture) {
      return;
    }
    widget.controller.start(
      reference: widget.reference,
      textDirection: Directionality.of(context),
    );
    widget.controller.beginTransfer();
    final renderObject = context.findRenderObject();
    final box = renderObject is RenderBox ? renderObject : null;
    final sourceRect = box == null || !box.hasSize
        ? Rect.zero
        : box.localToGlobal(Offset.zero) & box.size;
    await widget.onReply(widget.reference, sourceRect);
    if (mounted) widget.controller.complete();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final media = MediaQuery.maybeOf(context);
    final reduceMotion =
        (media?.disableAnimations ?? false) ||
        (media?.accessibleNavigation ?? false);
    final dx = direction == TextDirection.ltr
        ? -_renderedOffset
        : _renderedOffset;
    final state = widget.controller.state;
    final active = _isThisMessage || _returnController.isAnimating;
    final progress = active ? state.progress : 0.0;
    final armed =
        active &&
        (state.phase == SwipeReplyPhase.armed ||
            state.phase == SwipeReplyPhase.returning ||
            _committing);
    final bubbleScale = 1 - progress.clamp(0.0, 1.0) * 0.008;
    return Semantics(
      customSemanticsActions: widget.policy.allowsSwipeReply
          ? <CustomSemanticsAction, VoidCallback>{
              _replySemanticsAction: () => unawaited(_semanticReply()),
            }
          : const <CustomSemanticsAction, VoidCallback>{},
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _cancel,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            if (active && _renderedOffset > 8)
              PositionedDirectional(
                end: 8,
                child: IgnorePointer(
                  child: ReplySwipeControl(
                    progress: progress,
                    armed: armed,
                    reduceMotion: reduceMotion,
                  ),
                ),
              ),
            Transform.translate(
              offset: Offset(dx, 0),
              child: Transform.scale(
                scale: reduceMotion ? 1 : bubbleScale,
                alignment: Alignment.center,
                child: widget.child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
