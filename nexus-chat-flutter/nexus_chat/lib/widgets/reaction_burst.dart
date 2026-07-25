import 'package:flutter/material.dart';

/// «Всплеск» реакции — большая эмодзи появляется в центре, увеличивается,
/// поднимается вверх и тает. Используется через Overlay при тапе на эмодзи
/// в picker'е реакций.
class ReactionBurst extends StatefulWidget {
  final String emoji;
  const ReactionBurst({super.key, required this.emoji});

  @override
  State<ReactionBurst> createState() => _ReactionBurstState();
}

class _ReactionBurstState extends State<ReactionBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) {
        final t = _ctrl.value;
        // 0 → 0.35: scale 0 → 1.6 (вспышка)
        // 0.35 → 1: scale 1.6 → 1.2, opacity 1 → 0, translate up
        final scale = t < 0.35
            ? Tween(
                begin: 0.0,
                end: 1.6,
              ).transform(Curves.easeOutBack.transform(t / 0.35))
            : Tween(begin: 1.6, end: 1.2).transform((t - 0.35) / 0.65);
        final opacity = t < 0.35
            ? 1.0
            : (1 - (t - 0.35) / 0.65).clamp(0.0, 1.0);
        final yOffset = t < 0.35 ? 0.0 : -((t - 0.35) / 0.65) * 80.0;
        return Transform.translate(
          offset: Offset(0, yOffset),
          child: Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: scale,
              child: Text(widget.emoji, style: const TextStyle(fontSize: 96)),
            ),
          ),
        );
      },
    );
  }
}
