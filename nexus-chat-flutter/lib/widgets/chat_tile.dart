import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../models/chat.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_ui.dart';
import '../utils/locale_utils.dart';
import 'avatar.dart';

/// Плитка чата в стиле Telegram: плоский список, квадратные края,
/// без теней и карточек. Разделитель — тонкая полоска снизу.
class ChatTile extends StatelessWidget {
  final Chat chat;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMuteAction;
  final ChatNotificationPolicy? notificationPolicy;
  final DateTime? serverNow;

  const ChatTile({
    super.key,
    required this.chat,
    required this.onTap,
    this.onLongPress,
    this.onMuteAction,
    this.notificationPolicy,
    this.serverNow,
  });

  String _localizedPreview(BuildContext context, String raw) {
    switch (raw) {
      case 'Фото':
        return tr(context, 'Фото', 'Photo');
      case 'Видеокружок':
        return tr(context, 'Видеокружок', 'Video message');
      case 'Видео':
        return tr(context, 'Видео', 'Video');
      case 'Голосовое':
        return tr(context, 'Голосовое', 'Voice message');
      case 'Голосовое сообщение':
        return tr(context, 'Голосовое сообщение', 'Voice message');
      case 'Звонок':
        return tr(context, 'Звонок', 'Call');
      case 'Стикер':
        return tr(context, 'Стикер', 'Sticker');
      case 'Файл':
        return tr(context, 'Файл', 'File');
      case 'Вложение':
        return tr(context, 'Вложение', 'Attachment');
      case 'Канал создан':
        return tr(context, 'Канал создан', 'Channel created');
      case 'Группа создана':
        return tr(context, 'Группа создана', 'Group created');
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (chat.id.isEmpty) return const SizedBox.shrink();

    final displayName = chat.name.trim().isEmpty
        ? tr(context, 'Чат', 'Chat')
        : chat.name;
    final raw = chat.lastMessage?.trim() ?? '';
    final lastMessageText = raw.isNotEmpty
        ? _localizedPreview(context, raw)
        : (chat.type == 'channel'
              ? tr(context, 'Канал создан', 'Channel created')
              : (chat.type == 'group'
                    ? tr(context, 'Группа создана', 'Group created')
                    : tr(context, 'Поздоровайтесь 👋', 'Say hello 👋')));

    final hasUnread = chat.unreadCount > 0;
    // Прозрачный фон — плитка сливается с фоном экрана. Цвет под
    // обводку «зелёной точки онлайна» берём из темы Scaffold,
    // чтобы кружок не имел артефактного контура.
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;

    final tile = Material(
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
                  _ChatTileAvatar(chat: chat, name: displayName),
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
                              if (notificationPolicy?.isMutedAt(
                                    serverNow ?? DateTime.now(),
                                  ) ==
                                  true) ...[
                                const SizedBox(width: 6),
                                ChatMuteStatusIcon(
                                  policy: notificationPolicy!,
                                  serverNow: serverNow ?? DateTime.now(),
                                ),
                              ] else if (chat.isMuted) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.notifications_off_outlined,
                                  size: 14,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black45,
                                ),
                              ],
                              if (chat.isPinned) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.push_pin_rounded,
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
    final muteAction = onMuteAction;
    if (muteAction == null) return tile;
    final muted =
        notificationPolicy?.isMutedAt(serverNow ?? DateTime.now()) ??
        chat.isMuted;
    return Semantics(
      customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
        CustomSemanticsAction(
          label: muted
              ? tr(context, 'Включить уведомления', 'Turn notifications on')
              : tr(context, 'Отключить уведомления', 'Mute notifications'),
        ): muteAction,
      },
      child: tile,
    );
  }

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final messageDay = DateTime(local.year, local.month, local.day);
    final diffDays = today.difference(messageDay).inDays;

    if (diffDays == 0) {
      return '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
    } else if (diffDays == 1) {
      return 'Вчера';
    } else if (diffDays < 7) {
      const days = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
      return days[local.weekday - 1];
    } else {
      return '${local.day.toString().padLeft(2, '0')}.'
          '${local.month.toString().padLeft(2, '0')}';
    }
  }
}

class _ChatTileAvatar extends StatelessWidget {
  final Chat chat;
  final String name;

  const _ChatTileAvatar({required this.chat, required this.name});

  @override
  Widget build(BuildContext context) {
    if (chat.isSavedMessages) {
      return const _SavedMessagesAvatar();
    }

    final groupLike = chat.type == 'group' || chat.type == 'channel';
    final hasOwnAvatar = chat.avatarUrl != null && chat.avatarUrl!.isNotEmpty;
    final participantAvatars = chat.participants
        .map(
          (p) => (
            url: (p['avatar_url'] ?? p['avatarUrl'])?.toString(),
            name:
                p['display_name']?.toString() ??
                p['username']?.toString() ??
                name,
          ),
        )
        .where((p) => (p.url ?? '').isNotEmpty || p.name.trim().isNotEmpty)
        .take(4)
        .toList();

    if (!groupLike || hasOwnAvatar || participantAvatars.length < 2) {
      return Avatar(url: chat.avatarUrl, name: name, radius: 27);
    }

    final bg = Theme.of(context).scaffoldBackgroundColor;
    final count = participantAvatars.length;
    final positions = count >= 4
        ? const [
            (left: 1.0, top: 1.0, radius: 14.0),
            (left: 25.0, top: 1.0, radius: 14.0),
            (left: 1.0, top: 25.0, radius: 14.0),
            (left: 25.0, top: 25.0, radius: 14.0),
          ]
        : count == 3
        ? const [
            (left: 13.0, top: 0.0, radius: 15.0),
            (left: 3.0, top: 25.0, radius: 15.0),
            (left: 23.0, top: 25.0, radius: 15.0),
          ]
        : const [
            (left: 3.0, top: 7.0, radius: 17.0),
            (left: 20.0, top: 20.0, radius: 17.0),
          ];

    return SizedBox(
      width: 54,
      height: 54,
      child: Stack(
        children: [
          for (var i = 0; i < positions.length; i++)
            Positioned(
              left: positions[i].left,
              top: positions[i].top,
              child: _MiniGroupAvatar(
                url: participantAvatars[i].url,
                name: participantAvatars[i].name,
                radius: positions[i].radius,
                borderColor: bg,
              ),
            ),
        ],
      ),
    );
  }
}

class _MiniGroupAvatar extends StatelessWidget {
  final String? url;
  final String name;
  final double radius;
  final Color borderColor;

  const _MiniGroupAvatar({
    required this.url,
    required this.name,
    required this.radius,
    required this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(color: borderColor, shape: BoxShape.circle),
      child: Avatar(url: url, name: name, radius: radius),
    );
  }
}

class _SavedMessagesAvatar extends StatelessWidget {
  const _SavedMessagesAvatar();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 54,
      height: 54,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [Color(0xFF26A69A), Color(0xFF1E88E5)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Icon(Icons.bookmark_rounded, color: Colors.white, size: 28),
    );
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
