import 'package:flutter/material.dart';
import '../models/chat.dart';
import 'avatar.dart';

/// Плитка чата в стиле Telegram: плоский список, квадратные края,
/// без теней и карточек. Разделитель — тонкая полоска снизу.
class ChatTile extends StatelessWidget {
  final Chat chat;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const ChatTile({
    super.key,
    required this.chat,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (chat.id.isEmpty) return const SizedBox.shrink();

    final displayName = chat.name.trim().isEmpty ? 'Чат' : chat.name;
    final raw = chat.lastMessage?.trim() ?? '';
    final lastMessageText = raw.isNotEmpty
        ? raw
        : (chat.type == 'channel'
              ? 'Канал создан'
              : (chat.type == 'group'
                    ? 'Группа создана'
                    : 'Поздоровайтесь 👋'));

    final hasUnread = chat.unreadCount > 0;
    // Прозрачный фон — плитка сливается с фоном экрана. Цвет под
    // обводку «зелёной точки онлайна» берём из темы Scaffold,
    // чтобы кружок не имел артефактного контура.
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        splashColor: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.04),
        highlightColor: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.black.withValues(alpha: 0.025),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Avatar(url: chat.avatarUrl, name: displayName, radius: 27),
                  if (chat.type == 'personal' && chat.isOnline)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: const Color(0xFF4CAF50),
                          shape: BoxShape.circle,
                          border: Border.all(color: scaffoldBg, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  displayName,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 16,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF1A1A2E),
                                  ),
                                ),
                              ),
                              if (chat.isMuted) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.notifications_off_outlined,
                                  size: 14,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black45,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (chat.lastMessageTime != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(chat.lastMessageTime!),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: hasUnread
                                  ? const Color(0xFF1E88E5)
                                  : (isDark ? Colors.white54 : Colors.black45),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            lastMessageText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.2,
                              color: isDark
                                  ? Colors.white60
                                  : const Color(0xFF6E6E80),
                            ),
                          ),
                        ),
                        if (hasUnread) ...[
                          const SizedBox(width: 6),
                          _UnreadBadge(
                            count: chat.unreadCount,
                            muted: chat.isMuted,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final moscow = time.toUtc().add(const Duration(hours: 3));
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    final diff = now.difference(moscow);

    if (diff.inDays == 0) {
      return '${moscow.hour.toString().padLeft(2, '0')}:'
          '${moscow.minute.toString().padLeft(2, '0')}';
    } else if (diff.inDays == 1) {
      return 'Вчера';
    } else if (diff.inDays < 7) {
      const days = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
      return days[moscow.weekday - 1];
    } else {
      return '${moscow.day.toString().padLeft(2, '0')}.'
          '${moscow.month.toString().padLeft(2, '0')}';
    }
  }
}

class _UnreadBadge extends StatelessWidget {
  final int count;
  final bool muted;
  const _UnreadBadge({required this.count, this.muted = false});

  @override
  Widget build(BuildContext context) {
    // Для muted-чатов бейдж серый, для обычных — синий, как в Telegram.
    final color = muted ? const Color(0xFF8E8E93) : const Color(0xFF1E88E5);
    return Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(11),
      ),
      alignment: Alignment.center,
      child: Text(
        count > 99 ? '99+' : count.toString(),
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
