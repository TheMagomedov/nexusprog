import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/chat.dart';
import '../services/auth_service.dart';
import '../services/chat_cache_service.dart';
import '../services/chat_service.dart';
import 'avatar.dart';

/// Универсальный bottom-sheet с действиями над чатом.
///
/// Используется и для меню "три точки" в AppBar, и для long-press в списке чатов.
/// Действия адаптируются под тип чата (personal / group / channel) и роль
/// текущего пользователя (owner / admin / member).
class ChatActionsSheet {
  ChatActionsSheet._();

  /// Показать меню. Возвращает [Future] которая завершается при закрытии.
  ///
  /// [showArchive] — показывать пункт "В архив" (актуально только из списка
  /// чатов, не из самого экрана чата).
  ///
  /// [onDeleteRequested] — если задан, при подтверждении удаления sheet
  /// просто вызовет колбек и закроется, а сам DELETE-запрос делать
  /// должен родитель (обычно — для реализации undo через SnackBar).
  /// Если null — sheet делает запрос сам (дефолтное поведение).
  static Future<void> show(
    BuildContext context, {
    required Chat chat,
    required String currentUserId,
    required bool isRussian,
    bool showArchive = false,
    VoidCallback? onProfile,
    VoidCallback? onInfo,
    VoidCallback? onManage,
    VoidCallback? onShare,
    VoidCallback? onClearHistory,
    VoidCallback? onArchive,
    VoidCallback? onChatRemoved,
    ValueChanged<bool>? onMuteChanged,
    ValueChanged<bool>? onDeleteRequested,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) => _ChatActionsSheetContent(
        chat: chat,
        currentUserId: currentUserId,
        isRussian: isRussian,
        showArchive: showArchive,
        onProfile: onProfile,
        onInfo: onInfo,
        onManage: onManage,
        onShare: onShare,
        onClearHistory: onClearHistory,
        onArchive: onArchive,
        onChatRemoved: onChatRemoved,
        onMuteChanged: onMuteChanged,
        onDeleteRequested: onDeleteRequested,
      ),
    );
  }
}

class _ChatActionsSheetContent extends StatefulWidget {
  final Chat chat;
  final String currentUserId;
  final bool isRussian;
  final bool showArchive;
  final VoidCallback? onProfile;
  final VoidCallback? onInfo;
  final VoidCallback? onManage;
  final VoidCallback? onShare;
  final VoidCallback? onClearHistory;
  final VoidCallback? onArchive;
  final VoidCallback? onChatRemoved;
  final ValueChanged<bool>? onMuteChanged;
  final ValueChanged<bool>? onDeleteRequested;

  const _ChatActionsSheetContent({
    required this.chat,
    required this.currentUserId,
    required this.isRussian,
    required this.showArchive,
    this.onProfile,
    this.onInfo,
    this.onManage,
    this.onShare,
    this.onClearHistory,
    this.onArchive,
    this.onChatRemoved,
    this.onMuteChanged,
    this.onDeleteRequested,
  });

  @override
  State<_ChatActionsSheetContent> createState() =>
      _ChatActionsSheetContentState();
}

class _ChatActionsSheetContentState extends State<_ChatActionsSheetContent> {
  late bool _isMuted = widget.chat.isMuted;
  bool _muteBusy = false;

  bool get _isAdmin =>
      widget.chat.myRole == 'owner' || widget.chat.myRole == 'admin';
  bool get _isOwner => widget.chat.myRole == 'owner';

  String _t(String ru, String en) => widget.isRussian ? ru : en;

  Future<void> _toggleMute() async {
    if (_muteBusy) return;
    final next = !_isMuted;
    setState(() {
      _isMuted = next;
      _muteBusy = true;
    });
    HapticFeedback.lightImpact();
    final auth = Provider.of<AuthService>(context, listen: false);
    final svc = ChatService(authService: auth);
    final ok = await svc.setChatMuted(widget.chat.id, next);
    if (!mounted) return;
    if (!ok) {
      setState(() => _isMuted = !next);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('Не удалось обновить', 'Failed to update'))),
      );
    } else {
      widget.onMuteChanged?.call(next);
    }
    setState(() => _muteBusy = false);
  }

  Future<void> _onDeletePressed() async {
    // Показываем диалог поверх sheet'a — НЕ закрываем sheet раньше,
    // иначе context инвалидируется и showDialog не сработает.
    final action = await _askDeleteAction();
    if (action == null || !mounted) return;
    final forEveryone = action == _DeleteAction.forEveryone;

    // Если родитель хочет управлять удалением сам (для undo) —
    // делегируем ему и просто закрываемся.
    if (widget.onDeleteRequested != null) {
      if (mounted) Navigator.pop(context);
      widget.onDeleteRequested!(forEveryone);
      return;
    }

    // Дефолтное поведение — sheet сам делает DELETE-запрос.
    final auth = Provider.of<AuthService>(context, listen: false);
    final svc = ChatService(authService: auth);
    final onRemoved = widget.onChatRemoved;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failedMsg = _t('Не удалось удалить', 'Failed to delete');

    if (mounted) Navigator.pop(context);

    final ok = await svc.deleteChat(widget.chat.id, forEveryone: forEveryone);
    if (ok) {
      try {
        final cached = await ChatCacheService.loadCachedChats();
        await ChatCacheService.saveChats(
          cached.where((c) => c.id != widget.chat.id).toList(),
        );
      } catch (_) {}
      onRemoved?.call();
    } else {
      messenger?.showSnackBar(SnackBar(content: Text(failedMsg)));
    }
  }

  Future<_DeleteAction?> _askDeleteAction() async {
    final ctx = context;
    final type = widget.chat.type;

    if (type == 'personal') {
      return _showDeleteDialog(
        ctx,
        title: _t('Удалить чат?', 'Delete chat?'),
        message: _t(
          'Сообщения будут удалены. Выберите, удалить ли чат и у собеседника.',
          'Messages will be deleted. Choose whether to also delete it for the other side.',
        ),
        forSelfLabel: _t('Удалить у меня', 'Delete for me'),
        forEveryoneLabel: _t('Удалить у всех', 'Delete for everyone'),
        canDeleteForEveryone: true,
      );
    }

    if (_isOwner) {
      // Owner: может удалить группу/канал целиком, либо просто выйти.
      final isChannel = type == 'channel';
      return _showDeleteDialog(
        ctx,
        title: isChannel
            ? _t('Удалить канал?', 'Delete channel?')
            : _t('Удалить группу?', 'Delete group?'),
        message: isChannel
            ? _t(
                'Удалить канал у всех подписчиков или просто выйти и передать владение?',
                'Delete the channel for all subscribers, or just leave and transfer ownership?',
              )
            : _t(
                'Удалить группу у всех или просто выйти и передать владение?',
                'Delete the group for everyone, or just leave and transfer ownership?',
              ),
        forSelfLabel: _t('Только выйти', 'Just leave'),
        forEveryoneLabel: isChannel
            ? _t('Удалить у всех', 'Delete for everyone')
            : _t('Удалить у всех', 'Delete for everyone'),
        canDeleteForEveryone: true,
      );
    }

    // Обычный участник / админ — просто выйти.
    final isChannel = type == 'channel';
    final confirmed = await showDialog<bool>(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isChannel
              ? _t('Отписаться от канала?', 'Leave channel?')
              : _t('Покинуть группу?', 'Leave group?'),
        ),
        content: Text(
          isChannel
              ? _t(
                  'Канал исчезнет из вашего списка чатов.',
                  'The channel will be removed from your chat list.',
                )
              : _t(
                  'Вы перестанете получать сообщения этой группы.',
                  'You will stop receiving messages from this group.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text(_t('Отмена', 'Cancel')),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text(
              isChannel ? _t('Отписаться', 'Leave') : _t('Выйти', 'Leave'),
            ),
          ),
        ],
      ),
    );
    return confirmed == true ? _DeleteAction.forSelf : null;
  }

  Future<_DeleteAction?> _showDeleteDialog(
    BuildContext ctx, {
    required String title,
    required String message,
    required String forSelfLabel,
    required String forEveryoneLabel,
    required bool canDeleteForEveryone,
  }) async {
    return showDialog<_DeleteAction>(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(title),
        content: Text(message),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, null),
            child: Text(_t('Отмена', 'Cancel')),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.pop(dCtx, _DeleteAction.forSelf),
            child: Text(forSelfLabel),
          ),
          if (canDeleteForEveryone)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(dCtx, _DeleteAction.forEveryone),
              child: Text(forEveryoneLabel),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surface = isDark ? const Color(0xFF1B1B27) : Colors.white;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);

    final chat = widget.chat;
    final isPersonal = chat.type == 'personal';
    final isGroup = chat.type == 'group';
    final isChannel = chat.type == 'channel';

    final actions = <Widget>[];

    if (isPersonal && widget.onProfile != null) {
      actions.add(
        _ActionTile(
          icon: Icons.person_outline_rounded,
          iconColor: Colors.blue,
          label: _t('Профиль', 'Profile'),
          onTap: () {
            Navigator.pop(context);
            widget.onProfile!();
          },
        ),
      );
    }

    if ((isGroup || isChannel) && widget.onInfo != null) {
      actions.add(
        _ActionTile(
          icon: Icons.info_outline_rounded,
          iconColor: Colors.blue,
          label: isChannel
              ? _t('Информация о канале', 'Channel info')
              : _t('Информация о группе', 'Group info'),
          onTap: () {
            Navigator.pop(context);
            widget.onInfo!();
          },
        ),
      );
    }

    if (_isAdmin && widget.onManage != null) {
      actions.add(
        _ActionTile(
          icon: Icons.admin_panel_settings_outlined,
          iconColor: Colors.indigo,
          label: isChannel
              ? _t('Управление каналом', 'Manage channel')
              : _t('Управление группой', 'Manage group'),
          onTap: () {
            Navigator.pop(context);
            widget.onManage!();
          },
        ),
      );
    }

    if (isChannel && widget.onShare != null) {
      actions.add(
        _ActionTile(
          icon: Icons.share_outlined,
          iconColor: Colors.teal,
          label: _t('Поделиться', 'Share'),
          onTap: () {
            Navigator.pop(context);
            widget.onShare!();
          },
        ),
      );
    }

    // Mute / unmute — toggle
    actions.add(
      _ActionTile(
        icon: _isMuted
            ? Icons.notifications_off_outlined
            : Icons.notifications_outlined,
        iconColor: Colors.orange,
        label: _isMuted
            ? _t('Включить уведомления', 'Unmute')
            : _t('Без звука', 'Mute'),
        trailing: Switch.adaptive(
          value: _isMuted,
          onChanged: _muteBusy ? null : (_) => _toggleMute(),
        ),
        onTap: _muteBusy ? null : _toggleMute,
      ),
    );

    if (widget.showArchive && widget.onArchive != null) {
      actions.add(
        _ActionTile(
          icon: Icons.archive_outlined,
          iconColor: Colors.amber,
          label: _t('В архив', 'Archive'),
          onTap: () {
            Navigator.pop(context);
            widget.onArchive!();
          },
        ),
      );
    }

    if (widget.onClearHistory != null && (isPersonal || _isAdmin)) {
      actions.add(
        _ActionTile(
          icon: Icons.delete_sweep_outlined,
          iconColor: Colors.redAccent,
          label: _t('Очистить историю', 'Clear history'),
          destructive: true,
          onTap: () {
            Navigator.pop(context);
            widget.onClearHistory!();
          },
        ),
      );
    }

    actions.add(
      _ActionTile(
        icon: Icons.delete_outline_rounded,
        iconColor: Colors.red,
        label: _deleteLabel(),
        destructive: true,
        onTap: _onDeletePressed,
      ),
    );

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.6 : 0.18),
                blurRadius: 24,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Drag handle
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.18)
                          : Colors.black.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                _Header(
                  chat: chat,
                  isDark: isDark,
                  isRussian: widget.isRussian,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Divider(height: 1, color: dividerColor),
                ),
                ...actions,
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _deleteLabel() {
    final type = widget.chat.type;
    if (type == 'personal') return _t('Удалить чат', 'Delete chat');
    if (type == 'channel') {
      return _isOwner
          ? _t('Удалить канал', 'Delete channel')
          : _t('Отписаться', 'Leave channel');
    }
    return _isOwner
        ? _t('Удалить группу', 'Delete group')
        : _t('Покинуть группу', 'Leave group');
  }
}

enum _DeleteAction { forSelf, forEveryone }

class _Header extends StatelessWidget {
  final Chat chat;
  final bool isDark;
  final bool isRussian;
  const _Header({
    required this.chat,
    required this.isDark,
    required this.isRussian,
  });

  @override
  Widget build(BuildContext context) {
    final subtitle = _subtitle();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      child: Row(
        children: [
          Avatar(url: chat.avatarUrl, name: chat.name, radius: 26),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        chat.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    if (chat.isMuted) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.notifications_off_outlined,
                        size: 16,
                        color: isDark ? Colors.white54 : Colors.black45,
                      ),
                    ],
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String? _subtitle() {
    if (chat.type == 'channel') {
      final n = chat.participantIds.length;
      return n > 0 ? (isRussian ? '$n подписчиков' : '$n subscribers') : null;
    }
    if (chat.type == 'group') {
      final n = chat.participantIds.length;
      return n > 0 ? (isRussian ? '$n участников' : '$n members') : null;
    }
    if (chat.isOnline) return isRussian ? 'в сети' : 'online';
    return null;
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  const _ActionTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    this.trailing,
    this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = destructive
        ? Colors.red.shade400
        : (isDark ? Colors.white : Colors.black87);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
