import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';

class OneTimeModeButton extends StatefulWidget {
  const OneTimeModeButton({
    super.key,
    required this.isActive,
    required this.onPressed,
    this.enabled = true,
    this.visualSize = 46,
    this.touchTargetSize = 52,
    this.activeColor = NexusGlassTokens.accent,
  });

  final bool isActive;
  final VoidCallback? onPressed;
  final bool enabled;
  final double visualSize;
  final double touchTargetSize;
  final Color activeColor;

  @override
  State<OneTimeModeButton> createState() => _OneTimeModeButtonState();
}

class _OneTimeModeButtonState extends State<OneTimeModeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: widget.isActive ? 1 : 0,
    );
    _scale = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1,
          end: 0.88,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 28,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.88,
          end: 1.06,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.06,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 30,
      ),
    ]).animate(_controller);
  }

  @override
  void didUpdateWidget(covariant OneTimeModeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive == widget.isActive) return;
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    if (reduceMotion) {
      _controller.value = widget.isActive ? 1 : 0;
    } else if (widget.isActive) {
      _controller.forward(from: 0);
    } else {
      _controller.reverse(from: 1);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _activate() {
    if (!widget.enabled || widget.onPressed == null) return;
    HapticFeedback.selectionClick();
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.onPressed != null;
    final active = widget.isActive;
    final environment = NexusGlassEnvironment.of(context);
    final foreground = active
        ? widget.activeColor
        : Colors.white.withValues(alpha: enabled ? 0.78 : 0.38);
    final label = active ? 'Один просмотр включён' : 'Включить один просмотр';
    return Semantics(
      button: true,
      enabled: enabled,
      toggled: active,
      label: label,
      value: active ? 'Включён' : 'Выключен',
      hint: enabled
          ? active
                ? 'Дважды нажмите, чтобы выключить'
                : 'Дважды нажмите, чтобы включить'
          : null,
      onTap: enabled ? _activate : null,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: math.max(widget.touchTargetSize, 52),
          child: Center(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) => Transform.scale(
                scale: active ? _scale.value : 1,
                child: child,
              ),
              child: Material(
                color: active
                    ? widget.activeColor.withValues(alpha: 0.19)
                    : Colors.white.withValues(alpha: 0.08),
                shape: CircleBorder(
                  side: BorderSide(
                    color: active
                        ? widget.activeColor.withValues(alpha: 0.92)
                        : Colors.white.withValues(
                            alpha: environment.increaseContrast ? 0.28 : 0.12,
                          ),
                    width: active ? 1.15 : 0.8,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkResponse(
                  key: const Key('one-time-mode-button-hit-target'),
                  onTap: enabled ? _activate : null,
                  radius: widget.touchTargetSize / 2,
                  child: SizedBox.square(
                    dimension: widget.visualSize.clamp(44, 48),
                    child: CustomPaint(
                      painter: _OneTimeRingPainter(
                        color: foreground,
                        active: active,
                        activation: _controller,
                      ),
                      child: Center(
                        // This is an icon-like glyph, not readable content.
                        // Keep its geometry stable under Dynamic Type while
                        // exposing the complete state through Semantics.
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '1',
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: foreground,
                              fontSize: 19,
                              height: 1,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _OneTimeRingPainter extends CustomPainter {
  const _OneTimeRingPainter({
    required this.color,
    required this.active,
    required this.activation,
  }) : super(repaint: activation);

  final Color color;
  final bool active;
  final Animation<double> activation;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) * 0.31;
    final paint = Paint()
      ..color = color.withValues(alpha: active ? 0.9 : 0.62)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    const dashCount = 9;
    const gapRadians = 0.14;
    final dashRadians = math.pi * 2 / dashCount - gapRadians;
    for (var index = 0; index < dashCount; index += 1) {
      final start = -math.pi / 2 + index * math.pi * 2 / dashCount;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        dashRadians,
        false,
        paint,
      );
    }
    if (active && activation.value > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * activation.value,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OneTimeRingPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.active != active ||
      !identical(oldDelegate.activation, activation);
}

class OneTimeModeTooltip extends StatefulWidget {
  const OneTimeModeTooltip({
    super.key,
    required this.message,
    this.title = 'Один просмотр',
    this.anchorLink,
    this.offset = const Offset(0, -8),
    this.visibleDuration = const Duration(milliseconds: 3500),
    this.tail = OneTimeModeTooltipTail.bottomEnd,
    this.onDismissed,
  });

  final String title;
  final String message;
  final LayerLink? anchorLink;
  final Offset offset;
  final Duration visibleDuration;
  final OneTimeModeTooltipTail tail;
  final VoidCallback? onDismissed;

  @override
  State<OneTimeModeTooltip> createState() => _OneTimeModeTooltipState();
}

class _OneTimeModeTooltipState extends State<OneTimeModeTooltip> {
  Timer? _timer;
  Timer? _completionTimer;
  bool _visible = true;
  bool _didNotifyDismissed = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _scheduleDismissal();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
  }

  @override
  void didUpdateWidget(covariant OneTimeModeTooltip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visibleDuration != widget.visibleDuration) {
      _timer?.cancel();
      _scheduleDismissal();
    }
  }

  void _scheduleDismissal() {
    _timer = Timer(widget.visibleDuration, _dismiss);
  }

  void _dismiss() {
    if (!_visible) return;
    _timer?.cancel();
    if (mounted) setState(() => _visible = false);
    if (_reduceMotion) {
      _notifyDismissed();
    } else {
      _completionTimer = Timer(NexusMotionTokens.control, _notifyDismissed);
    }
  }

  void _notifyDismissed() {
    if (_didNotifyDismissed) return;
    _didNotifyDismissed = true;
    widget.onDismissed?.call();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _completionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final reduceMotion = environment.reduceMotion;
    final panel = Semantics(
      liveRegion: true,
      container: true,
      label: '${widget.title}. ${widget.message}',
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(NexusGlassTokens.smallRadius),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: environment.reduceTransparency ? 0 : 18,
              sigmaY: environment.reduceTransparency ? 0 : 18,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: environment.reduceTransparency
                    ? const Color(0xFF191D25)
                    : const Color(0xE6191D25),
                borderRadius: BorderRadius.circular(
                  NexusGlassTokens.smallRadius,
                ),
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: environment.increaseContrast ? 0.24 : 0.1,
                  ),
                ),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x50000000),
                    blurRadius: 22,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(
                    270,
                    math.max(180, MediaQuery.sizeOf(context).width - 32),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.title,
                        style: const TextStyle(
                          color: NexusGlassTokens.primaryText,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.message,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 12.5,
                          height: 1.28,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final tooltip = AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: reduceMotion ? Duration.zero : NexusMotionTokens.control,
      curve: NexusMotionTokens.standard,
      child: IgnorePointer(
        ignoring: !_visible,
        child: GestureDetector(
          key: const Key('one-time-mode-tooltip'),
          behavior: HitTestBehavior.opaque,
          onTap: _dismiss,
          child: _OneTimeTooltipWithTail(tail: widget.tail, child: panel),
        ),
      ),
    );
    final link = widget.anchorLink;
    if (link == null) return tooltip;
    return CompositedTransformFollower(
      link: link,
      showWhenUnlinked: false,
      targetAnchor: Alignment.topCenter,
      followerAnchor: Alignment.bottomCenter,
      offset: widget.offset,
      child: tooltip,
    );
  }
}

enum OneTimeModeTooltipTail { bottomEnd, trailing }

class _OneTimeTooltipWithTail extends StatelessWidget {
  const _OneTimeTooltipWithTail({required this.tail, required this.child});

  final OneTimeModeTooltipTail tail;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const tailSize = 10.0;
    final tailDecoration = BoxDecoration(
      color: const Color(0xF2191D25),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      borderRadius: BorderRadius.circular(2),
    );
    return Padding(
      padding: tail == OneTimeModeTooltipTail.bottomEnd
          ? const EdgeInsets.only(bottom: 6)
          : const EdgeInsets.only(right: 6),
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          child,
          if (tail == OneTimeModeTooltipTail.bottomEnd)
            Positioned(
              right: 22,
              bottom: -4,
              child: Transform.rotate(
                angle: math.pi / 4,
                child: DecoratedBox(
                  decoration: tailDecoration,
                  child: const SizedBox.square(dimension: tailSize),
                ),
              ),
            )
          else
            Positioned(
              right: -4,
              top: 22,
              child: Transform.rotate(
                angle: math.pi / 4,
                child: DecoratedBox(
                  decoration: tailDecoration,
                  child: const SizedBox.square(dimension: tailSize),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Adaptive locked-recorder geometry shared by voice and future note surfaces.
/// The action rail is stable and vertical, while the status/cancel row stays
/// close to the thumb at the bottom of the composer.
class LockedRecordingControls extends StatelessWidget {
  const LockedRecordingControls({
    super.key,
    required this.content,
    required this.status,
    required this.cancelControl,
    required this.pauseControl,
    required this.sendControl,
    this.oneTimeControl,
  });

  final Widget content;
  final Widget status;
  final Widget cancelControl;
  final Widget pauseControl;
  final Widget sendControl;
  final Widget? oneTimeControl;

  @override
  Widget build(BuildContext context) {
    final oneTime = oneTimeControl;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Preserve the compact reference geometry at normal sizes. Under
        // accessibility text sizes (or an unusually narrow composer), stack
        // the status and Cancel controls instead of shrinking readable text.
        final stackedFooter =
            textScale > 1.35 ||
            (constraints.maxWidth.isFinite && constraints.maxWidth < 300);
        final baseHeight = oneTime == null ? 110.0 : 166.0;
        final stackedFooterHeight =
            92.0 + ((textScale - 1.35).clamp(0.0, 1.65) * 28).toDouble();
        final footerHeight = stackedFooter ? stackedFooterHeight : 48.0;
        final railHeight = baseHeight + footerHeight - 48;
        final footer = stackedFooter
            ? SizedBox(
                height: footerHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: status,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: cancelControl,
                    ),
                  ],
                ),
              )
            : SizedBox(
                height: 48,
                child: Row(
                  children: <Widget>[
                    Expanded(child: status),
                    const SizedBox(width: 8),
                    cancelControl,
                  ],
                ),
              );
        return SizedBox(
          key: const Key('locked-recording-controls'),
          height: railHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(child: content),
                      const SizedBox(height: 8),
                      footer,
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 52,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    ...<Widget?>[oneTime].whereType<Widget>(),
                    pauseControl,
                    sendControl,
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
