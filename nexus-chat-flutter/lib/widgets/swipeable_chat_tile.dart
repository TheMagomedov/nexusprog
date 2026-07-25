import 'package:flutter/material.dart';

import '../models/chat.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_ui.dart';
import 'chat_tile.dart';

/// Чат-плитка со свайп-действиями в стиле Telegram:
/// плоский список без закруглений, тонкий разделитель снизу.
class SwipeableChatTile extends StatelessWidget {
  final Chat chat;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDelete;
  final VoidCallback? onArchive;
  final VoidCallback? onMute;
  final VoidCallback? onFullSwipe;
  final ValueChanged<double>? onSwipeProgress;
  final ChatNotificationPolicy? notificationPolicy;
  final DateTime? serverNow;
  final bool isRussian;

  const SwipeableChatTile({
    super.key,
    required this.chat,
    required this.onTap,
    required this.isRussian,
    this.onLongPress,
    this.onDelete,
    this.onArchive,
    this.onMute,
    this.onFullSwipe,
    this.onSwipeProgress,
    this.notificationPolicy,
    this.serverNow,
  });

  @override
  Widget build(BuildContext context) {
    final hasDelete = onDelete != null;
    final hasArchive = onArchive != null;

    final tile = ChatTile(
      chat: chat,
      onTap: () {
        ChatSwipeSession.instance.close();
        onTap();
      },
      onLongPress: onLongPress == null
          ? null
          : () {
              ChatSwipeSession.instance.close();
              onLongPress!();
            },
      onMuteAction: onMute,
      notificationPolicy: notificationPolicy,
      serverNow: serverNow,
    );

    if (onMute != null) {
      return ChatRowSwipeActions(
        muted:
            notificationPolicy?.isMutedAt(serverNow ?? DateTime.now()) ??
            chat.isMuted,
        onMuteAction: onMute!,
        chatId: chat.id,
        onArchive: onArchive,
        onFullSwipe: onFullSwipe,
        onProgress: onSwipeProgress,
        child: tile,
      );
    }

    if (!hasDelete && !hasArchive) return tile;

    return Dismissible(
      key: ValueKey('swipe-${chat.id}'),
      direction: hasDelete && hasArchive
          ? DismissDirection.horizontal
          : (hasDelete
                ? DismissDirection.startToEnd
                : DismissDirection.endToStart),
      background: hasDelete
          ? _SwipeBg(
              color: const Color(0xFFEF5350),
              icon: Icons.delete_outline_rounded,
              label: isRussian ? 'Удалить' : 'Delete',
              alignment: Alignment.centerLeft,
            )
          : const SizedBox.shrink(),
      secondaryBackground: hasArchive
          ? _SwipeBg(
              color: const Color(0xFFFFA726),
              icon: Icons.archive_outlined,
              label: isRussian ? 'Архив' : 'Archive',
              alignment: Alignment.centerRight,
            )
          : const SizedBox.shrink(),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd && hasDelete) {
          onDelete!();
        } else if (direction == DismissDirection.endToStart && hasArchive) {
          onArchive!();
        }
        return false;
      },
      child: tile,
    );
  }
}

class _SwipeBg extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final AlignmentGeometry alignment;

  const _SwipeBg({
    required this.color,
    required this.icon,
    required this.label,
    required this.alignment,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: color,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 26),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
