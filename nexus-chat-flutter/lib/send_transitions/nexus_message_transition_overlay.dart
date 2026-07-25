import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import 'message_send_transition_models.dart';
import 'message_transition_snapshot.dart';

/// Returns the final x/y scale for a snapshot. Video notes use a uniform
/// value so their circular clip cannot become an oval while in flight.
Size nexusTransitionTargetScale({
  required MessageTransitionContent content,
  required Rect source,
  required Rect destination,
}) {
  final width = destination.width / math.max(1, source.width);
  final height = destination.height / math.max(1, source.height);
  if (content == MessageTransitionContent.videoNote) {
    final uniform = math.min(width, height);
    return Size.square(uniform);
  }
  return Size(width, height);
}

class NexusMessageTransitionFlightSpec {
  const NexusMessageTransitionFlightSpec({
    required this.clientMessageId,
    required this.content,
    required this.source,
    required this.destination,
    required this.duration,
    required this.springResponse,
    required this.springDampingFraction,
    required this.sourceCornerRadius,
    required this.destinationCornerRadius,
    required this.onProgress,
    this.snapshot,
    this.safePlaceholder,
    this.fadeOnly = false,
  });

  final String clientMessageId;
  final MessageTransitionContent content;
  final Rect source;
  final Rect destination;
  final MessageTransitionSnapshot? snapshot;
  final MessageTransitionProtectedPlaceholder? safePlaceholder;
  final Duration duration;
  final double springResponse;
  final double springDampingFraction;
  final double sourceCornerRadius;
  final double destinationCornerRadius;
  final ValueChanged<double> onProgress;
  final bool fadeOnly;
}

/// An opaque transition visual that cannot contain source pixels.
///
/// This is used for disappearing media and explicit no-capture requests. It
/// stays public so widget/security tests can assert that the protected path is
/// active without inspecting private overlay internals.
class MessageTransitionSafePlaceholder extends StatelessWidget {
  const MessageTransitionSafePlaceholder({
    super.key,
    required this.content,
    required this.style,
  });

  final MessageTransitionContent content;
  final MessageTransitionProtectedPlaceholder style;

  @override
  Widget build(BuildContext context) {
    final icon = switch (content) {
      MessageTransitionContent.photo ||
      MessageTransitionContent.video ||
      MessageTransitionContent.videoNote => Icons.timer_outlined,
      MessageTransitionContent.voice => Icons.graphic_eq_rounded,
      _ => Icons.shield_outlined,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.backgroundColor,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            style.backgroundColor,
            Color.alphaBlend(
              style.accentColor.withValues(alpha: 0.18),
              style.backgroundColor,
            ),
          ],
        ),
      ),
      child: Center(child: Icon(icon, color: style.accentColor, size: 24)),
    );
  }
}

class NexusMessageTransitionFlightResult {
  const NexusMessageTransitionFlightResult({
    required this.droppedFrames,
    this.cancelled = false,
  });

  final int droppedFrames;
  final bool cancelled;
}

final class _ActiveFlight {
  _ActiveFlight(this.spec)
    : completer = Completer<NexusMessageTransitionFlightResult>();

  final NexusMessageTransitionFlightSpec spec;
  final Completer<NexusMessageTransitionFlightResult> completer;
}

/// Owns one root [OverlayEntry] and renders every active flight inside it.
class NexusMessageTransitionOverlayController {
  final Map<String, _ActiveFlight> _active = <String, _ActiveFlight>{};
  final ValueNotifier<List<_ActiveFlight>> _flights =
      ValueNotifier<List<_ActiveFlight>>(const <_ActiveFlight>[]);
  OverlayState? _overlay;
  OverlayEntry? _entry;
  bool _disposed = false;

  int get activeCount => _active.length;

  Future<NexusMessageTransitionFlightResult> present(
    OverlayState overlay,
    NexusMessageTransitionFlightSpec spec,
  ) {
    if (_disposed) {
      return Future<NexusMessageTransitionFlightResult>.error(
        StateError('Message transition overlay is disposed'),
      );
    }
    if (_active.containsKey(spec.clientMessageId)) {
      return Future<NexusMessageTransitionFlightResult>.error(
        StateError('Flight already active for ${spec.clientMessageId}'),
      );
    }
    if (_overlay != null &&
        !identical(_overlay, overlay) &&
        _active.isNotEmpty) {
      return Future<NexusMessageTransitionFlightResult>.error(
        StateError('Active flights belong to a different root overlay'),
      );
    }
    _overlay = overlay;
    _ensureEntry(overlay);
    final flight = _ActiveFlight(spec);
    _active[spec.clientMessageId] = flight;
    _publish();
    return flight.completer.future;
  }

  bool cancel(String clientMessageId) {
    final flight = _active.remove(clientMessageId);
    if (flight == null) return false;
    if (!flight.completer.isCompleted) {
      flight.completer.complete(
        const NexusMessageTransitionFlightResult(
          droppedFrames: 0,
          cancelled: true,
        ),
      );
    }
    _publish();
    _removeEntryWhenIdle();
    return true;
  }

  void _ensureEntry(OverlayState overlay) {
    if (_entry != null) return;
    final entry = OverlayEntry(
      builder: (_) => NexusMessageTransitionOverlay(controller: this),
    );
    _entry = entry;
    overlay.insert(entry);
  }

  void _finish(String clientMessageId, int droppedFrames) {
    final flight = _active.remove(clientMessageId);
    if (flight == null) return;
    if (!flight.completer.isCompleted) {
      flight.completer.complete(
        NexusMessageTransitionFlightResult(droppedFrames: droppedFrames),
      );
    }
    _publish();
    _removeEntryWhenIdle();
  }

  void _publish() {
    if (_disposed) return;
    _flights.value = List<_ActiveFlight>.unmodifiable(_active.values);
  }

  void _removeEntryWhenIdle() {
    if (_active.isNotEmpty) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_disposed || _active.isNotEmpty) return;
      _entry?.remove();
      _entry = null;
      _overlay = null;
    });
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final flight in _active.values) {
      if (!flight.completer.isCompleted) {
        flight.completer.complete(
          const NexusMessageTransitionFlightResult(
            droppedFrames: 0,
            cancelled: true,
          ),
        );
      }
    }
    _active.clear();
    _entry?.remove();
    _entry = null;
    _overlay = null;
    _flights.dispose();
  }
}

/// Non-interactive and non-accessible root overlay for all send transitions.
class NexusMessageTransitionOverlay extends StatelessWidget {
  const NexusMessageTransitionOverlay({super.key, required this.controller});

  final NexusMessageTransitionOverlayController controller;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: SizedBox.expand(
          child: ValueListenableBuilder<List<_ActiveFlight>>(
            valueListenable: controller._flights,
            builder: (context, flights, _) => Stack(
              clipBehavior: Clip.none,
              children: [
                for (final flight in flights)
                  _NexusMessageTransitionFlightView(
                    key: ValueKey<String>(flight.spec.clientMessageId),
                    spec: flight.spec,
                    onFinished: (droppedFrames) => controller._finish(
                      flight.spec.clientMessageId,
                      droppedFrames,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NexusMessageTransitionFlightView extends StatefulWidget {
  const _NexusMessageTransitionFlightView({
    super.key,
    required this.spec,
    required this.onFinished,
  });

  final NexusMessageTransitionFlightSpec spec;
  final ValueChanged<int> onFinished;

  @override
  State<_NexusMessageTransitionFlightView> createState() =>
      _NexusMessageTransitionFlightViewState();
}

class _NexusMessageTransitionFlightViewState
    extends State<_NexusMessageTransitionFlightView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController.unbounded(
    vsync: this,
  );
  int _droppedFrames = 0;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
    _controller.addListener(_reportProgress);
    unawaited(_start());
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (timing.totalSpan > const Duration(microseconds: 16667)) {
        _droppedFrames++;
      }
    }
  }

  void _reportProgress() {
    widget.spec.onProgress(_controller.value.clamp(0.0, 1.0).toDouble());
  }

  Future<void> _start() async {
    try {
      if (widget.spec.fadeOnly) {
        await _controller
            .animateTo(
              1,
              duration: widget.spec.duration,
              curve: Curves.easeOutCubic,
            )
            .orCancel;
      } else {
        final response = math.max(0.1, widget.spec.springResponse);
        final angularFrequency = (2 * math.pi) / response;
        final spring = SpringDescription(
          mass: 1,
          stiffness: angularFrequency * angularFrequency,
          damping: 2 * widget.spec.springDampingFraction * angularFrequency,
        );
        await _controller
            .animateWith(
              SpringSimulation(
                spring,
                0,
                1,
                0,
                tolerance: const Tolerance(distance: 0.001, velocity: 0.001),
              ),
            )
            .orCancel;
      }
      if (!mounted || _finished) return;
      _finished = true;
      widget.spec.onProgress(1);
      widget.onFinished(_droppedFrames);
    } on TickerCanceled {
      // Removing a flight is its cancellation mechanism.
    }
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
    _controller
      ..removeListener(_reportProgress)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.spec.snapshot;
    final safePlaceholder = widget.spec.safePlaceholder;
    if ((snapshot == null && safePlaceholder == null) ||
        (widget.spec.fadeOnly && safePlaceholder == null)) {
      return const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final progress = _controller.value.clamp(0.0, 1.0).toDouble();
        final source = widget.spec.source;
        final destination = widget.spec.destination;
        final center = _cubicPoint(source.center, destination.center, progress);
        final translated = center - source.center;
        final targetScale = nexusTransitionTargetScale(
          content: widget.spec.content,
          source: source,
          destination: destination,
        );
        final widthProgress = _dimensionProgress(
          widget.spec.content,
          progress,
          horizontal: true,
        );
        final heightProgress = _dimensionProgress(
          widget.spec.content,
          progress,
          horizontal: false,
        );
        final widthScale = _lerp(1, targetScale.width, widthProgress);
        final heightScale = _lerp(1, targetScale.height, heightProgress);
        final pulse = _contentScale(widget.spec.content, progress);
        final rotation = _contentRotation(
          widget.spec.content,
          progress,
          destination.center.dx - source.center.dx,
        );
        final opacity = 1 - nexusSendTransitionRevealProgress(progress);
        final radius = _lerp(
          widget.spec.sourceCornerRadius,
          widget.spec.destinationCornerRadius,
          progress,
        );

        return Positioned.fromRect(
          rect: source,
          child: RepaintBoundary(
            child: Opacity(
              opacity: opacity,
              child: Transform.translate(
                offset: translated,
                child: Transform.rotate(
                  angle: rotation,
                  alignment: Alignment.center,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.diagonal3Values(
                      widthScale * pulse,
                      heightScale * pulse,
                      1,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(radius),
                      child: SizedBox.expand(
                        child:
                            snapshot?.build(context) ??
                            MessageTransitionSafePlaceholder(
                              key: ValueKey<String>(
                                'safe-transition-${widget.spec.clientMessageId}',
                              ),
                              content: widget.spec.content,
                              style: safePlaceholder!,
                            ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Offset _cubicPoint(Offset start, Offset end, double t) {
    final distance = (end - start).distance;
    final lift = (14 + distance * 0.055).clamp(14.0, 32.0).toDouble();
    final control1 = Offset(
      _lerp(start.dx, end.dx, 0.27),
      math.min(start.dy, end.dy) - lift,
    );
    final control2 = Offset(
      _lerp(start.dx, end.dx, 0.72),
      end.dy - lift * 0.36,
    );
    final inverse = 1 - t;
    return (start * (inverse * inverse * inverse)) +
        (control1 * (3 * inverse * inverse * t)) +
        (control2 * (3 * inverse * t * t)) +
        (end * (t * t * t));
  }

  double _contentScale(MessageTransitionContent content, double progress) {
    final start = switch (content) {
      MessageTransitionContent.sticker => 0.96,
      MessageTransitionContent.largeEmoji => 0.98,
      _ => 0.99,
    };
    final peak = switch (content) {
      MessageTransitionContent.largeEmoji => 1.04,
      MessageTransitionContent.sticker => 1.03,
      _ => 1.015,
    };
    if (progress < 0.55) {
      return _lerp(start, peak, Curves.easeOut.transform(progress / 0.55));
    }
    return _lerp(peak, 1, Curves.easeInOut.transform((progress - 0.55) / 0.45));
  }

  double _dimensionProgress(
    MessageTransitionContent content,
    double progress, {
    required bool horizontal,
  }) {
    if (horizontal) {
      return Curves.easeInOutCubic.transform(progress);
    }
    final start = switch (content) {
      // Long composer text moves as a compact texture first, then reveals the
      // reserved bubble height through its mask near the destination.
      MessageTransitionContent.text ||
      MessageTransitionContent.linkPreview ||
      MessageTransitionContent.mixed => 0.34,
      MessageTransitionContent.voice ||
      MessageTransitionContent.file ||
      MessageTransitionContent.contact ||
      MessageTransitionContent.location ||
      MessageTransitionContent.poll => 0.16,
      _ => 0.0,
    };
    final normalized = ((progress - start) / (1 - start))
        .clamp(0.0, 1.0)
        .toDouble();
    return Curves.easeInOutCubic.transform(normalized);
  }

  double _contentRotation(
    MessageTransitionContent content,
    double progress,
    double horizontalDelta,
  ) {
    final degrees = switch (content) {
      MessageTransitionContent.sticker => 3.0,
      MessageTransitionContent.photo || MessageTransitionContent.video => 1.5,
      _ => 0.0,
    };
    final direction = horizontalDelta < 0 ? -1.0 : 1.0;
    return direction * degrees * (math.pi / 180) * math.sin(math.pi * progress);
  }

  double _lerp(double start, double end, double t) =>
      start + ((end - start) * t);
}
