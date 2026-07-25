import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';
import '../nexus_system/tokens.dart';
import 'domain/message_reference.dart';

@immutable
class ReplySourceTransfer {
  const ReplySourceTransfer({
    required this.reference,
    required this.sourceRect,
    required this.destinationRect,
  });

  final MessageReference reference;
  final Rect sourceRect;
  final Rect destinationRect;

  Rect get previewSourceRect {
    final width = sourceRect.width.clamp(1.0, 280.0);
    final height = sourceRect.height.clamp(1.0, 72.0);
    return Rect.fromCenter(
      center: sourceRect.center,
      width: width,
      height: height,
    );
  }

  bool get shouldFly =>
      (previewSourceRect.center - destinationRect.center).distance <= 480;
}

/// Owns at most one source snapshot, preventing duplicate overlays for the
/// same message while send and reply transitions overlap.
class ReplySourceTransitionController
    extends ValueNotifier<ReplySourceTransfer?> {
  ReplySourceTransitionController() : super(null);

  bool begin(ReplySourceTransfer transfer) {
    if (value != null) return false;
    value = transfer;
    return true;
  }

  void finish(String referenceId) {
    if (value?.reference.id == referenceId) value = null;
  }
}

typedef ReplySourceSnapshotBuilder =
    Widget Function(BuildContext context, MessageReference reference);

class ReplySourceTransitionOverlay extends StatefulWidget {
  const ReplySourceTransitionOverlay({
    super.key,
    required this.controller,
    required this.snapshotBuilder,
    required this.child,
    this.duration = NexusMotionTokens.reflow,
    this.onCompleted,
  });

  final ReplySourceTransitionController controller;
  final ReplySourceSnapshotBuilder snapshotBuilder;
  final Widget child;
  final Duration duration;
  final ValueChanged<MessageReference>? onCompleted;

  @override
  State<ReplySourceTransitionOverlay> createState() =>
      _ReplySourceTransitionOverlayState();
}

class _ReplySourceTransitionOverlayState
    extends State<ReplySourceTransitionOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation;
  ReplySourceTransfer? _transfer;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener(_statusChanged);
    widget.controller.addListener(_controllerChanged);
  }

  @override
  void didUpdateWidget(covariant ReplySourceTransitionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_controllerChanged);
      widget.controller.addListener(_controllerChanged);
    }
    _animation.duration = widget.duration;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    _animation.dispose();
    super.dispose();
  }

  void _controllerChanged() {
    final transfer = widget.controller.value;
    if (transfer == null || _animation.isAnimating) return;
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    _animation.duration = reduceMotion
        ? NexusMotionTokens.reduceMotion
        : widget.duration;
    setState(() => _transfer = transfer);
    _animation.forward(from: 0);
  }

  void _statusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || _transfer == null) return;
    final completed = _transfer!;
    widget.controller.finish(completed.reference.id);
    widget.onCompleted?.call(completed.reference);
    if (mounted) setState(() => _transfer = null);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        if (_transfer != null)
          AnimatedBuilder(
            animation: _animation,
            builder: (context, _) {
              final transfer = _transfer!;
              final reduceMotion = NexusGlassEnvironment.of(
                context,
              ).reduceMotion;
              final curved =
                  (reduceMotion ? Curves.linear : NexusMotionTokens.emphasized)
                      .transform(_animation.value);
              final source = transfer.previewSourceRect;
              final destination = transfer.destinationRect;
              final delta = destination.center - source.center;
              final directionalOffset = delta.distance <= 0
                  ? Offset.zero
                  : delta / delta.distance * 28 * curved;
              final rect = reduceMotion
                  ? destination
                  : transfer.shouldFly
                  ? Rect.lerp(source, destination, curved)!
                  : source.shift(directionalOffset);
              final overlayRender = context.findRenderObject();
              final globalOrigin = overlayRender is RenderBox
                  ? overlayRender.localToGlobal(Offset.zero)
                  : Offset.zero;
              final localRect = rect.shift(-globalOrigin);
              final opacity = reduceMotion || !transfer.shouldFly
                  ? (1 - curved).clamp(0, 1).toDouble()
                  : (1 - ((curved - 0.72) / 0.28).clamp(0, 1)).toDouble();
              return Positioned.fromRect(
                rect: localRect,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: opacity,
                    child: Transform.scale(
                      scale: reduceMotion ? 1 : 1 - curved * 0.04,
                      child: widget.snapshotBuilder(
                        context,
                        transfer.reference,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
