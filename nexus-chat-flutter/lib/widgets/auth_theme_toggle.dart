import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';

class AuthThemeToggle extends StatelessWidget {
  const AuthThemeToggle({
    super.key,
    required this.isDark,
    required this.tooltip,
    required this.onPressed,
  });

  final bool isDark;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: NexusGlassButton(
        width: 74,
        height: 38,
        padding: const EdgeInsets.all(4),
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        onPressed: onPressed,
        semanticLabel: tooltip,
        selected: isDark,
        child: Stack(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Icon(
                Icons.light_mode_rounded,
                size: 17,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.42)
                    : const Color(0xFF1565C0),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Icon(
                Icons.dark_mode_rounded,
                size: 17,
                color: isDark
                    ? const Color(0xFF90CAF9)
                    : Colors.black.withValues(alpha: 0.38),
              ),
            ),
            AnimatedAlign(
              duration: NexusGlassEnvironment.of(context).reduceMotion
                  ? const Duration(milliseconds: 180)
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: isDark ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: NexusGlassTokens.accent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: Icon(
                  isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                  size: 17,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
