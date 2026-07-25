import 'package:flutter/material.dart';

/// Сдержанная пилюля реакции в стиле Telegram.
/// Без анимаций, мягкая подложка. «Своя» реакция выделена синей
/// тонкой обводкой и акцентным цветом текста.
class ReactionPill extends StatelessWidget {
  final String emoji;
  final int count;
  final bool isMine;
  final bool isDark;
  final VoidCallback onTap;

  const ReactionPill({
    super.key,
    required this.emoji,
    required this.count,
    required this.isMine,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF1E88E5);
    final bg = isMine
        ? accent.withValues(alpha: isDark ? 0.22 : 0.13)
        : (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.05));
    final textColor = isMine
        ? accent
        : (isDark ? Colors.white70 : Colors.black87);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: isMine
                ? Border.all(color: accent.withValues(alpha: 0.55), width: 1)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 15, height: 1.0)),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isMine ? FontWeight.w700 : FontWeight.w600,
                    color: textColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
