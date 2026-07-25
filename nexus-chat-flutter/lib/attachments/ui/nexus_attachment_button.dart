import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';

/// Composer control that supplies the attachment hub's shared-element origin.
class NexusAttachmentButton extends StatefulWidget {
  const NexusAttachmentButton({
    super.key,
    required this.onOpen,
    this.enabled = true,
    this.isRussian = true,
  });

  final ValueChanged<Rect> onOpen;
  final bool enabled;
  final bool isRussian;

  @override
  State<NexusAttachmentButton> createState() => _NexusAttachmentButtonState();
}

class _NexusAttachmentButtonState extends State<NexusAttachmentButton>
    with SingleTickerProviderStateMixin {
  final GlobalKey _originKey = GlobalKey();
  late final AnimationController _reactionController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );

  void _open() {
    if (!widget.enabled) return;
    final renderObject = _originKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final origin = renderObject.localToGlobal(Offset.zero);
    final frame = origin & renderObject.size;
    unawaited(HapticFeedback.lightImpact());
    _reactionController.forward(from: 0);
    widget.onOpen(frame);
  }

  @override
  void dispose() {
    _reactionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    return SizedBox.square(
      key: _originKey,
      dimension: 48,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (!environment.reduceMotion)
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _reactionController,
                builder: (context, _) {
                  final curved = Curves.easeOutCubic.transform(
                    _reactionController.value,
                  );
                  return Opacity(
                    opacity: (1 - curved) * 0.42,
                    child: Transform.scale(
                      scale: 0.9 + curved * 1.75,
                      child: const NexusGlassSurface(
                        width: 48,
                        height: 48,
                        borderRadius: BorderRadius.all(Radius.circular(24)),
                        useNativeIosGlass: false,
                        child: SizedBox.expand(),
                      ),
                    ),
                  );
                },
              ),
            ),
          AnimatedBuilder(
            animation: _reactionController,
            builder: (context, child) {
              if (environment.reduceMotion) return child!;
              final progress = _reactionController.value;
              final compressed = progress <= 0.22
                  ? Curves.easeOutCubic.transform(progress / 0.22)
                  : 1 -
                        Curves.easeOutCubic.transform(
                          ((progress - 0.22) / 0.34).clamp(0.0, 1.0).toDouble(),
                        );
              return Transform.rotate(
                angle: math.sin(math.pi * progress) * (10 * math.pi / 180),
                child: Transform.scale(
                  scale: 1 - 0.09 * compressed,
                  child: child,
                ),
              );
            },
            child: NexusGlassIconButton(
              key: const ValueKey<String>('nexus-attachment-button'),
              icon: CupertinoIcons.paperclip,
              size: 44,
              iconSize: 21,
              onPressed: widget.enabled ? _open : null,
              tooltip: widget.isRussian
                  ? 'Открыть вложения'
                  : 'Open attachments',
              color: NexusGlassTokens.primaryText.withValues(alpha: 0.72),
              useNativeIosGlass: true,
            ),
          ),
        ],
      ),
    );
  }
}
