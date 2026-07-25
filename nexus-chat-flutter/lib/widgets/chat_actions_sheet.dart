import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/chat.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_coordinator.dart';
import '../notifications/chat_notification_policy_ui.dart';
import '../services/auth_service.dart';
import '../services/chat_cache_service.dart';
import '../services/chat_service.dart';
import '../services/entitlements_service.dart';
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
    VoidCallback? onPin,
    VoidCallback? onArchive,
    VoidCallback? onChatRemoved,
    ValueChanged<bool>? onMuteChanged,
    ValueChanged<bool>? onDeleteRequested,
    ValueChanged<bool>? onHiddenChanged,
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
        onPin: onPin,
        onArchive: onArchive,
        onChatRemoved: onChatRemoved,
        onMuteChanged: onMuteChanged,
        onDeleteRequested: onDeleteRequested,
        onHiddenChanged: onHiddenChanged,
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
  final VoidCallback? onPin;
  final VoidCallback? onArchive;
  final VoidCallback? onChatRemoved;
  final ValueChanged<bool>? onMuteChanged;
  final ValueChanged<bool>? onDeleteRequested;
  final ValueChanged<bool>? onHiddenChanged;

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
    this.onPin,
    this.onArchive,
    this.onChatRemoved,
    this.onMuteChanged,
    this.onDeleteRequested,
    this.onHiddenChanged,
  });

  @override
  State<_ChatActionsSheetContent> createState() =>
      _ChatActionsSheetContentState();
}

class _ChatActionsSheetContentState extends State<_ChatActionsSheetContent> {
  late bool _isMuted = widget.chat.isMuted;
  bool _muteBusy = false;
  bool _hideBusy = false;

  bool get _isAdmin =>
      widget.chat.myRole == 'owner' || widget.chat.myRole == 'admin';
  bool get _isOwner => widget.chat.myRole == 'owner';

  String _t(String ru, String en) => widget.isRussian ? ru : en;

  Future<void> _toggleMute() async {
    if (_muteBusy) return;
    final coordinator = ChatNotificationPolicyCoordinator.instance;
    await coordinator.configureAccount(widget.currentUserId);
    final current = await coordinator.ensurePolicy(
      widget.chat.id,
      fallbackMuted: _isMuted,
      refresh: false,
    );
    if (!mounted) return;

    Future<ChatNotificationPolicy> Function()? operation;
    if (current.isMutedAt(coordinator.serverNow)) {
      operation = () => coordinator.unmute(widget.chat.id);
    } else {
      coordinator.reportMenuPresented(widget.chat.id);
      final result = await ChatMuteMenu.show(
        context,
        policy: current,
        serverNow: coordinator.serverNow,
        isRussian: widget.isRussian,
      );
      if (result == null || !mounted) return;
      if (result.action == ChatMuteMenuAction.settings) {
        final navigator = Navigator.of(context);
        Navigator.pop(context);
        await navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => ChatNotificationSettingsScreen(
              coordinator: coordinator,
              chatId: widget.chat.id,
              chatType: widget.chat.type,
              isRussian: widget.isRussian,
            ),
          ),
        );
        return;
      }
      if (result.action == ChatMuteMenuAction.unmute) {
        operation = () => coordinator.unmute(widget.chat.id);
      } else if (result.action == ChatMuteMenuAction.custom) {
        final until = await ChatMuteDurationSheet.show(
          context,
          serverNow: coordinator.serverNow,
          isRussian: widget.isRussian,
        );
        if (until == null || !mounted) return;
        operation = () => coordinator.applyPreset(
          widget.chat.id,
          MuteDurationPreset.custom,
          customUntil: until,
        );
      } else if (result.preset != null) {
        operation = () =>
            coordinator.applyPreset(widget.chat.id, result.preset!);
      }
    }
    if (operation == null) return;

    setState(() => _muteBusy = true);
    unawaited(HapticFeedback.lightImpact());
    try {
      final policy = await operation();
      if (!mounted) return;
      final next = policy.isMutedAt(coordinator.serverNow);
      setState(() => _isMuted = next);
      widget.onMuteChanged?.call(next);
      ChatMuteToast.show(
        context,
        policy: policy,
        serverNow: coordinator.serverNow,
        isRussian: widget.isRussian,
        onUndo: () => unawaited(coordinator.undoLast(widget.chat.id)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_t('Не удалось обновить', 'Failed to update')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _muteBusy = false);
    }
  }

  Future<void> _toggleHidden() async {
    if (_hideBusy) return;
    final next = !widget.chat.isHidden;
    final entitlements = EntitlementsService.instance;
    var current = entitlements.current;
    if (!current.canUseHiddenChats) current = await entitlements.refresh();
    if (!mounted) return;
    if (!current.canUseHiddenChats) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              'Нужен Nexus Plus или Business/Creator',
              'Nexus Plus or Business/Creator is required',
            ),
          ),
        ),
      );
      return;
    }

    setState(() => _hideBusy = true);
    HapticFeedback.selectionClick();
    final auth = Provider.of<AuthService>(context, listen: false);
    final svc = ChatService(authService: auth);
    try {
      final updated = await svc.setChatHidden(widget.chat.id, next);
      try {
        final cached = await ChatCacheService.loadCachedChats();
        await ChatCacheService.saveChats(
          [
            ...cached.where((chat) => chat.id != widget.chat.id),
            updated ?? widget.chat.copyWith(isHidden: next),
          ],
          replaceTypes: {widget.chat.type},
        );
      } catch (_) {}
      widget.onHiddenChanged?.call(next);
      if (mounted) Navigator.pop(context);
    } on ChatActionRejected catch (e) {
      final message = e.requiresSubscription
          ? _t(
              'Нужен Nexus Plus или Business/Creator',
              'Nexus Plus or Business/Creator is required',
            )
          : e.temporarilyUnavailable
          ? _t(
              'Защищенные чаты пока недоступны',
              'Secret chats are temporarily unavailable',
            )
          : e.message;
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _hideBusy = false);
    }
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
          replaceTypes: <String>{widget.chat.type},
          preserveOnEmpty: false,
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
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (dCtx) => _DeleteChatDialog(
        title: title,
        message: message,
        cancelLabel: _t('Отмена', 'Cancel'),
        forSelfLabel: forSelfLabel,
        forEveryoneLabel: forEveryoneLabel,
        canDeleteForEveryone: canDeleteForEveryone,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surface = isDark ? const Color(0xB8161821) : const Color(0xC9F7F8FB);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : Colors.black.withValues(alpha: 0.07);
    final sheetBorder = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.84);

    final chat = widget.chat;
    final isPersonal = chat.type == 'personal';
    final isGroup = chat.type == 'group';
    final isChannel = chat.type == 'channel';

    final actions = <Widget>[];

    if (isPersonal && widget.onProfile != null) {
      actions.add(
        _ActionTile(
          icon: CupertinoIcons.person_crop_circle,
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
          icon: CupertinoIcons.info_circle,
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
          icon: CupertinoIcons.shield,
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
          icon: CupertinoIcons.share,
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
    if (widget.onPin != null && !widget.chat.isSavedMessages) {
      actions.add(
        _ActionTile(
          icon: widget.chat.isPinned
              ? CupertinoIcons.pin_slash
              : CupertinoIcons.pin,
          iconColor: Colors.blue,
          label: widget.chat.isPinned
              ? _t('Открепить чат', 'Unpin chat')
              : _t('Закрепить чат', 'Pin chat'),
          onTap: () {
            Navigator.pop(context);
            widget.onPin!();
          },
        ),
      );
    }

    actions.add(
      _ActionTile(
        icon: _isMuted ? CupertinoIcons.bell_slash : CupertinoIcons.bell,
        iconColor: Colors.orange,
        label: _isMuted
            ? _t('Включить уведомления', 'Unmute')
            : _t('Без звука', 'Mute'),
        trailing: Transform.scale(
          scale: 0.82,
          child: CupertinoSwitch(
            value: _isMuted,
            activeTrackColor: const Color(0xFF0A84FF),
            inactiveTrackColor: isDark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.black.withValues(alpha: 0.10),
            onChanged: _muteBusy ? null : (_) => _toggleMute(),
          ),
        ),
        onTap: _muteBusy ? null : _toggleMute,
      ),
    );

    if (widget.showArchive && widget.onArchive != null) {
      actions.add(
        _ActionTile(
          icon: CupertinoIcons.archivebox,
          iconColor: Colors.amber,
          label: _t('В архив', 'Archive'),
          onTap: () {
            Navigator.pop(context);
            widget.onArchive!();
          },
        ),
      );
    }

    if (chat.isPersonalOrSecret && !chat.isSavedMessages) {
      actions.add(
        _ActionTile(
          icon: chat.isHidden ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
          iconColor: Colors.purpleAccent,
          label: chat.isHidden
              ? _t('Показать чат', 'Show chat')
              : _t('Скрыть чат', 'Hide chat'),
          onTap: _hideBusy ? null : _toggleHidden,
        ),
      );
    }

    if (widget.onClearHistory != null && (isPersonal || _isAdmin)) {
      actions.add(
        _ActionTile(
          icon: CupertinoIcons.rectangle_stack_badge_minus,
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
        icon: CupertinoIcons.trash,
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
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.16),
                blurRadius: 34,
                spreadRadius: -8,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.88,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(32),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(color: sheetBorder, width: 0.8),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(alpha: isDark ? 0.10 : 0.44),
                        surface,
                        surface,
                      ],
                      stops: const [0, 0.20, 1],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 8),
                            child: Container(
                              width: 38,
                              height: 4,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.24)
                                    : Colors.black.withValues(alpha: 0.16),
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
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: Divider(height: 1, color: dividerColor),
                          ),
                          const SizedBox(height: 6),
                          ...actions,
                          const SizedBox(height: 10),
                        ],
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

class _DeleteChatDialog extends StatelessWidget {
  final String title;
  final String message;
  final String cancelLabel;
  final String forSelfLabel;
  final String forEveryoneLabel;
  final bool canDeleteForEveryone;

  const _DeleteChatDialog({
    required this.title,
    required this.message,
    required this.cancelLabel,
    required this.forSelfLabel,
    required this.forEveryoneLabel,
    required this.canDeleteForEveryone,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surface = isDark ? const Color(0xD9191A21) : const Color(0xE8F8F9FB);
    final textColor = isDark
        ? const Color(0xFFF7F7FA)
        : const Color(0xFF17181D);
    final secondaryText = textColor.withValues(alpha: isDark ? 0.66 : 0.62);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.13)
        : Colors.white.withValues(alpha: 0.92);

    return Dialog(
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: Colors.transparent,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.975, end: 1),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        builder: (context, scale, child) {
          return Transform.scale(scale: scale, child: child);
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 340),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: borderColor, width: 0.8),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: isDark ? 0.10 : 0.42),
                    surface,
                    surface,
                  ],
                  stops: const [0, 0.24, 1],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.13),
                    blurRadius: 24,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 17, 18, 15),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(
                              alpha: isDark ? 0.065 : 0.52,
                            ),
                            border: Border.all(
                              color: Colors.white.withValues(
                                alpha: isDark ? 0.10 : 0.74,
                              ),
                            ),
                          ),
                          child: const Icon(
                            CupertinoIcons.trash,
                            color: Color(0xFFFF453A),
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: textColor,
                              fontSize: 20,
                              height: 1.12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 13),
                    Text(
                      message,
                      style: TextStyle(
                        color: secondaryText,
                        fontSize: 14.5,
                        height: 1.34,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 17),
                    if (canDeleteForEveryone) ...[
                      _DeleteDialogButton(
                        label: forEveryoneLabel,
                        icon: CupertinoIcons.trash_fill,
                        filled: true,
                        onPressed: () {
                          HapticFeedback.mediumImpact();
                          Navigator.pop(context, _DeleteAction.forEveryone);
                        },
                      ),
                      const SizedBox(height: 7),
                    ],
                    _DeleteDialogButton(
                      label: forSelfLabel,
                      icon: CupertinoIcons.person_crop_circle_badge_minus,
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.pop(context, _DeleteAction.forSelf);
                      },
                    ),
                    const SizedBox(height: 7),
                    _DeleteDialogButton(
                      label: cancelLabel,
                      icon: CupertinoIcons.xmark,
                      neutral: true,
                      onPressed: () => Navigator.pop(context, null),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeleteDialogButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool filled;
  final bool neutral;
  final VoidCallback onPressed;

  const _DeleteDialogButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.neutral = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const red = Color(0xFFFF453A);
    final neutralColor = (isDark ? Colors.white : const Color(0xFF24252B))
        .withValues(alpha: 0.80);
    final foreground = neutral ? neutralColor : red;
    final fill = neutral
        ? Colors.white.withValues(alpha: isDark ? 0.055 : 0.48)
        : red.withValues(alpha: filled ? 0.065 : 0.035);
    final border = neutral
        ? Colors.white.withValues(alpha: isDark ? 0.075 : 0.68)
        : red.withValues(alpha: filled ? 0.14 : 0.09);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(15),
        child: Ink(
          height: 48,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: border, width: 0.8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 15,
                    fontWeight: filled ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.20 : 0.78),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.10),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Avatar(url: chat.avatarUrl, name: chat.name, radius: 25),
          ),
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
                          fontSize: 17.5,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.96)
                              : const Color(0xFF17191F),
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
                      fontWeight: FontWeight.w500,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.58)
                          : Colors.black.withValues(alpha: 0.52),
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
    final red = const Color(0xFFFF453A);
    final textColor = destructive
        ? red
        : (isDark ? Colors.white : const Color(0xFF191B21));
    final tileFill = destructive
        ? red.withValues(alpha: isDark ? 0.055 : 0.035)
        : Colors.white.withValues(alpha: isDark ? 0.035 : 0.32);
    final tileBorder = destructive
        ? red.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: isDark ? 0.055 : 0.40);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(17),
          child: Ink(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: tileFill,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: tileBorder, width: 0.7),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: iconColor.withValues(alpha: 0.16),
                      width: 0.7,
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white.withValues(alpha: isDark ? 0.10 : 0.58),
                        iconColor.withValues(alpha: isDark ? 0.15 : 0.11),
                      ],
                    ),
                  ),
                  child: Icon(icon, color: iconColor, size: 20),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
