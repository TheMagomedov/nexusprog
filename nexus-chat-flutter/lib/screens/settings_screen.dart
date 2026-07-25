import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../design_system/nexus_glass.dart';
import '../services/account_scope.dart';
import '../services/app_update_service.dart';
import '../services/auth_service.dart';
import '../services/chat_cache_service.dart';
import '../services/message_cache_service.dart';
import '../services/pending_message_service.dart';
import '../services/user_scoped_prefs.dart';
import '../services/app_lock_service.dart';
import '../services/notification_settings_service.dart';
import '../providers/chat_theme_provider.dart';
import '../providers/theme_provider.dart';
import 'chat_theme_screen.dart';
import '../providers/locale_provider.dart';
import '../generated/l10n.dart';
import '../models/user.dart';
import '../notifications/chat_notification_policy.dart';
import '../notifications/chat_notification_policy_coordinator.dart';
import '../utils/locale_utils.dart';
import '../widgets/pretty_text_dialog.dart';
import '../widgets/status_editor_sheet.dart';
import '../widgets/lifecycle_safe_modal.dart';
import 'auth_screen.dart';
import 'help_screen.dart';
import 'privacy_screen.dart';
import 'privacy_policy_screen.dart';
import 'app_lock_screen.dart';
import 'accounts_screen.dart';
import 'active_sessions_screen.dart';
import 'subscription_screen.dart';
import 'qr_profile_screen.dart';
import '../services/double_tap_reaction.dart';
import '../widgets/avatar.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/settings_material.dart';
import '../features/video_pip/video_pip_preferences.dart';

part 'settings_profile_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const double _floatingBottomBarHeight = 84.0;
  static const double _floatingBottomBarOuterBottomPadding = 12.0;
  static const double _settingsScrollBottomGap = 0.0;

  late TextEditingController _displayNameController;
  late TextEditingController _usernameController;
  late TextEditingController _bioController;

  bool _notificationsEnabled = true;
  bool _messageNotifications = true;
  bool _callNotifications = true;
  bool _channelNotifications = true;
  bool _mentionNotifications = true;
  bool _replyNotifications = true;
  bool _followedThreadNotifications = true;
  ChatSwipeDefaultAction _chatSwipeAction = ChatSwipeDefaultAction.mute;
  bool _autoDownloadMedia = true;
  bool _autoPictureInPicture = false;
  String _selectedLanguage = 'Русский';
  String _doubleTapEmoji = DoubleTapReaction.defaultEmoji;
  bool _isPickingAvatar = false;
  bool _recoveringProfile = false;
  bool _profileRecoverTried = false;
  bool _appLockEnabled = false;
  int _appLockPinLength = 4;
  bool _checkingUpdate = false;
  bool _checkingUpdateQuietly = false;
  AppUpdateInfo? _availableUpdate;

  bool get _supportsInAppUpdate => Platform.isAndroid;

  // Storage
  int _msgCacheBytes = 0;
  int _chatCacheBytes = 0;
  int _tempFileBytes = 0;
  int _docsFileBytes = 0;
  bool _isCalcStorage = false;

  @override
  void initState() {
    super.initState();
    _displayNameController = TextEditingController();
    _usernameController = TextEditingController();
    _bioController = TextEditingController();
    _loadPrefs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = Provider.of<AuthService>(context, listen: false);
      if (auth.currentUser != null) {
        unawaited(auth.loadUserProfile().catchError((_) {}));
      }
      if (_supportsInAppUpdate) unawaited(_checkUpdatesQuietly());
    });
    // На смену аккаунта — настройки перечитываются под нового юзера
    // (notifications/auto_download/double-tap emoji).
    AccountScope.I.addListener(_loadPrefs);
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_loadPrefs);
    _displayNameController.dispose();
    _usernameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final userId =
        Provider.of<AuthService>(context, listen: false).currentUser?.id ?? '';
    final prefs = await UserScopedPrefs.instance();
    if (!mounted) return;
    final emoji = await DoubleTapReaction.get();
    final appLockEnabled = await AppLockService.isEnabled(userId);
    final appLockPinLength = await AppLockService.pinLength(userId);
    final notificationSettings = await NotificationSettingsService.instance
        .load(sync: true);
    final autoPictureInPicture = await NexusPiPPreferences.instance
        .isAutoPiPEnabled();
    final notificationCoordinator = ChatNotificationPolicyCoordinator.instance;
    if (userId.isNotEmpty) {
      await notificationCoordinator.configureAccount(userId);
      await notificationCoordinator.store.hydrateSwipeAction(userId);
    }
    if (!mounted) return;
    setState(() {
      _messageNotifications = notificationSettings.messages;
      _callNotifications = notificationSettings.calls;
      _channelNotifications = notificationSettings.channels;
      _mentionNotifications = notificationSettings.mentions;
      _replyNotifications = notificationSettings.replies;
      _followedThreadNotifications = notificationSettings.followedThreads;
      _chatSwipeAction = notificationCoordinator.store.swipeActionFor(userId);
      _notificationsEnabled = notificationSettings.anyEnabled;
      _autoDownloadMedia = prefs.getBool('auto_download') ?? true;
      _autoPictureInPicture = autoPictureInPicture;
      _doubleTapEmoji = emoji;
      _appLockEnabled = appLockEnabled;
      _appLockPinLength = appLockPinLength;
    });
  }

  Future<void> _recoverCurrentUser(AuthService auth) async {
    if (_recoveringProfile || _profileRecoverTried) return;
    _profileRecoverTried = true;
    setState(() => _recoveringProfile = true);
    final ok = await auth.ensureUserLoaded();
    if (!mounted) return;
    setState(() => _recoveringProfile = false);
    if (!ok && auth.currentUser == null) {
      _showSnackBar(
        tr(
          context,
          'Не удалось загрузить профиль. Войдите заново.',
          'Could not load your profile. Sign in again.',
        ),
        icon: Icons.warning_amber_rounded,
        color: Colors.orange,
      );
    }
  }

  // ── Вспомогательные методы для данных и памяти ──────────────

  String _formatBytes(int bytes) {
    final ru = isRuLocale(context);
    if (bytes < 1024) return '$bytes ${ru ? 'Б' : 'B'}';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} ${ru ? 'КБ' : 'KB'}';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} ${ru ? 'МБ' : 'MB'}';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} ${ru ? 'ГБ' : 'GB'}';
  }

  Future<int> _getDirSize(Directory dir) async {
    var total = 0;
    try {
      if (!dir.existsSync()) return 0;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  Future<void> _calculateStorageSizes() async {
    if (_isCalcStorage) return;
    if (mounted) setState(() => _isCalcStorage = true);
    try {
      final msgBytes = await MessageCacheService.estimateSizeBytes();
      final chatBytes = await _calcChatCacheBytes();

      int tempBytes = 0;
      int docsBytes = 0;
      try {
        final tempDir = await getTemporaryDirectory();
        tempBytes = await _getDirSize(tempDir);
      } catch (_) {}
      try {
        final docsDir = await getApplicationDocumentsDirectory();
        docsBytes = await _getDirSize(docsDir);
      } catch (_) {}

      if (mounted) {
        setState(() {
          _msgCacheBytes = msgBytes;
          _chatCacheBytes = chatBytes;
          _tempFileBytes = tempBytes;
          _docsFileBytes = docsBytes;
          _isCalcStorage = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isCalcStorage = false);
    }
  }

  Future<int> _calcChatCacheBytes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var total = 0;
      for (final key in prefs.getKeys()) {
        if (key == 'cached_chats') {
          for (final s in prefs.getStringList(key) ?? []) {
            total += s.length as int;
          }
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _clearMessageCache() async {
    await MessageCacheService.clearAllMessages();
    await PendingMessagesQueue.clearAll();
    if (mounted) {
      setState(() {
        _msgCacheBytes = 0;
      });
      _showSnackBar(
        tr(context, 'Кэш сообщений очищен', 'Message cache cleared'),
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  Future<void> _clearChatCache() async {
    await ChatCacheService.clearCache();
    if (mounted) {
      setState(() {
        _chatCacheBytes = 0;
      });
      _showSnackBar(
        tr(context, 'Кэш чатов очищен', 'Chat cache cleared'),
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  Future<void> _clearTempFiles() async {
    try {
      final tempDir = await getTemporaryDirectory();
      await for (final entity in tempDir.list()) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _tempFileBytes = 0;
        });
        _showSnackBar(
          tr(context, 'Временные файлы удалены', 'Temporary files deleted'),
          icon: Icons.check_circle,
          color: Colors.green,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          '${tr(context, 'Ошибка очистки', 'Cleanup error')}: $e',
          icon: Icons.error,
          color: Colors.red,
        );
      }
    }
  }

  Future<void> _clearAllData() async {
    await _clearMessageCache();
    await _clearChatCache();
    await _clearTempFiles();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (mounted) {
      setState(() {
        _msgCacheBytes = 0;
        _chatCacheBytes = 0;
        _tempFileBytes = 0;
        _docsFileBytes = 0;
      });
      _showSnackBar(
        tr(context, 'Все данные очищены', 'All data cleared'),
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  void _showDataStorageSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    _calculateStorageSizes();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final total =
              _msgCacheBytes +
              _chatCacheBytes +
              _tempFileBytes +
              _docsFileBytes;

          void refresh() {
            _calculateStorageSizes().then((_) {
              if (ctx.mounted) setSheetState(() {});
            });
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: _profileEditSheetSurface(
                isDark: isDark,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _settingsSheetHandle(isDark),

                      Row(
                        children: [
                          Text(
                            tr(context, 'Данные и память', 'Data and storage'),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          const Spacer(),
                          if (_isCalcStorage)
                            const SizedBox.square(
                              dimension: 44,
                              child: Padding(
                                padding: EdgeInsets.all(13),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          else
                            NativeLiquidGlassIconButton(
                              symbol: 'arrow.clockwise',
                              fallbackIcon: CupertinoIcons.refresh,
                              onPressed: refresh,
                              tooltip: tr(context, 'Обновить', 'Refresh'),
                              size: 44,
                              tintColor: isDark ? Colors.white : Colors.black87,
                            ),
                        ],
                      ),

                      const SizedBox(height: 4),
                      Text(
                        '${tr(context, 'Всего занято', 'Total used')}: ${_formatBytes(total)}',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Строки по категориям
                      _storageRow(
                        icon: Icons.message_outlined,
                        color: Colors.blue,
                        label: tr(context, 'Кэш сообщений', 'Message cache'),
                        size: _formatBytes(_msgCacheBytes),
                        isDark: isDark,
                        onClear: () async {
                          await _clearMessageCache();
                          setSheetState(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      _storageRow(
                        icon: Icons.chat_bubble_outline_rounded,
                        color: Colors.teal,
                        label: tr(context, 'Кэш чатов', 'Chat cache'),
                        size: _formatBytes(_chatCacheBytes),
                        isDark: isDark,
                        onClear: () async {
                          await _clearChatCache();
                          setSheetState(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      _storageRow(
                        icon: Icons.folder_outlined,
                        color: Colors.orange,
                        label: tr(
                          context,
                          'Временные файлы',
                          'Temporary files',
                        ),
                        size: _formatBytes(_tempFileBytes),
                        isDark: isDark,
                        onClear: () async {
                          await _clearTempFiles();
                          setSheetState(() {});
                        },
                      ),
                      if (_docsFileBytes > 0) ...[
                        const SizedBox(height: 12),
                        _storageRow(
                          icon: Icons.description_outlined,
                          color: Colors.purple,
                          label: tr(
                            context,
                            'Документы и медиа',
                            'Documents and media',
                          ),
                          size: _formatBytes(_docsFileBytes),
                          isDark: isDark,
                          onClear: null,
                        ),
                      ],

                      const SizedBox(height: 24),
                      NativeLiquidGlassIconButton(
                        symbol: 'trash',
                        fallbackIcon: CupertinoIcons.trash,
                        tooltip: tr(context, 'Очистить всё', 'Clear all'),
                        label: tr(context, 'Очистить всё', 'Clear all'),
                        size: 52,
                        width: double.infinity,
                        prominent: true,
                        tintColor: Colors.redAccent,
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await _clearAllData();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _storageRow({
    required IconData icon,
    required Color color,
    required String label,
    required String size,
    required bool isDark,
    required VoidCallback? onClear,
  }) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: color.withAlpha(25),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              Text(
                size,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white38 : Colors.black45,
                ),
              ),
            ],
          ),
        ),
        if (onClear != null)
          NativeLiquidGlassIconButton(
            symbol: 'trash',
            fallbackIcon: CupertinoIcons.trash,
            tooltip: tr(context, 'Очистить', 'Clear'),
            label: tr(context, 'Очистить', 'Clear'),
            onPressed: onClear,
            size: 44,
            width: 108,
            tintColor: Colors.redAccent,
          ),
      ],
    );
  }

  Future<void> _toggleNotifications(bool value) async {
    final next = NotificationSettings(
      messages: value,
      calls: value,
      channels: value,
      mentions: value,
      replies: value,
      followedThreads: value,
    );
    setState(() {
      _notificationsEnabled = value;
      _messageNotifications = value;
      _callNotifications = value;
      _channelNotifications = value;
      _mentionNotifications = value;
      _replyNotifications = value;
      _followedThreadNotifications = value;
    });
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('notifications', value);
    final saved = await NotificationSettingsService.instance.save(next);
    if (!mounted) return;
    setState(() {
      _messageNotifications = saved.messages;
      _callNotifications = saved.calls;
      _channelNotifications = saved.channels;
      _mentionNotifications = saved.mentions;
      _replyNotifications = saved.replies;
      _followedThreadNotifications = saved.followedThreads;
      _notificationsEnabled = saved.anyEnabled;
    });
  }

  Future<void> _toggleNotificationCategory(String category, bool value) async {
    var next = NotificationSettings(
      messages: _messageNotifications,
      calls: _callNotifications,
      channels: _channelNotifications,
      mentions: _mentionNotifications,
      replies: _replyNotifications,
      followedThreads: _followedThreadNotifications,
    );
    switch (category) {
      case 'calls':
        next = next.copyWith(calls: value);
        break;
      case 'channels':
        next = next.copyWith(channels: value);
        break;
      case 'mentions':
        next = next.copyWith(mentions: value);
        break;
      case 'replies':
        next = next.copyWith(replies: value);
        break;
      case 'followed_threads':
        next = next.copyWith(followedThreads: value);
        break;
      case 'messages':
      default:
        next = next.copyWith(messages: value);
        break;
    }
    setState(() {
      _messageNotifications = next.messages;
      _callNotifications = next.calls;
      _channelNotifications = next.channels;
      _mentionNotifications = next.mentions;
      _replyNotifications = next.replies;
      _followedThreadNotifications = next.followedThreads;
      _notificationsEnabled = next.anyEnabled;
    });
    final saved = await NotificationSettingsService.instance.save(next);
    if (!mounted) return;
    setState(() {
      _messageNotifications = saved.messages;
      _callNotifications = saved.calls;
      _channelNotifications = saved.channels;
      _mentionNotifications = saved.mentions;
      _replyNotifications = saved.replies;
      _followedThreadNotifications = saved.followedThreads;
      _notificationsEnabled = saved.anyEnabled;
    });
  }

  Future<void> _toggleAutoDownload(bool value) async {
    setState(() => _autoDownloadMedia = value);
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('auto_download', value);
  }

  Future<void> _toggleAutoPictureInPicture(bool value) async {
    setState(() => _autoPictureInPicture = value);
    await NexusPiPPreferences.instance.setAutoPiPEnabled(value);
  }

  String _chatSwipeActionLabel(ChatSwipeDefaultAction action) =>
      switch (action) {
        ChatSwipeDefaultAction.mute => tr(context, 'Без звука', 'Mute'),
        ChatSwipeDefaultAction.archive => tr(
          context,
          'Архивировать',
          'Archive',
        ),
        ChatSwipeDefaultAction.readUnread => tr(
          context,
          'Прочитать / не прочитать',
          'Read / unread',
        ),
        ChatSwipeDefaultAction.pin => tr(context, 'Закрепить', 'Pin'),
        ChatSwipeDefaultAction.more => tr(context, 'Открыть More', 'Open More'),
        ChatSwipeDefaultAction.none => tr(context, 'Ничего', 'Nothing'),
      };

  Future<void> _showChatSwipeActionPicker() async {
    final selected = await showModalBottomSheet<ChatSwipeDefaultAction>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: NexusGlassSurface(
          borderRadius: BorderRadius.circular(28),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      tr(context, 'Свайп влево', 'Swipe left'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
                for (final action in ChatSwipeDefaultAction.values)
                  ListTile(
                    title: Text(_chatSwipeActionLabel(action)),
                    trailing: action == _chatSwipeAction
                        ? const Icon(CupertinoIcons.checkmark_alt)
                        : null,
                    onTap: () => Navigator.pop(sheetContext, action),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final accountId = auth.currentUser?.id ?? '';
    if (accountId.isEmpty) return;
    await ChatNotificationPolicyCoordinator.instance.configureAccount(
      accountId,
    );
    await ChatNotificationPolicyCoordinator.instance.setSwipeDefaultAction(
      selected,
    );
    if (mounted) setState(() => _chatSwipeAction = selected);
  }

  Future<void> _openAppLockSetup(AuthService auth) async {
    final userId = auth.currentUser?.id ?? '';
    if (userId.isEmpty) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      builder: (_) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _profileEditSheetSurface(
            isDark: isDark,
            child: AppLockSetupDialog(userId: userId, enabled: _appLockEnabled),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final appLockPinLength = result
        ? await AppLockService.pinLength(userId)
        : _appLockPinLength;
    if (!mounted) return;
    setState(() {
      _appLockEnabled = result;
      _appLockPinLength = appLockPinLength;
    });
    _showSnackBar(
      result
          ? tr(context, 'PIN-блокировка включена', 'PIN lock enabled')
          : tr(context, 'PIN-блокировка отключена', 'PIN lock disabled'),
      icon: result ? Icons.lock_rounded : Icons.lock_open_rounded,
      color: result ? Colors.green : Colors.blueGrey,
    );
  }

  String _appLockSubtitle(BuildContext context) {
    if (!_appLockEnabled) {
      return tr(
        context,
        'Защитить вход в приложение PIN-кодом',
        'Protect app access with a PIN',
      );
    }
    final ruDigits = _appLockPinLength == 4 ? 'цифры' : 'цифр';
    return tr(
      context,
      'PIN включён · $_appLockPinLength $ruDigits',
      'PIN enabled · $_appLockPinLength digits',
    );
  }

  Future<void> _showDoubleTapEmojiPicker() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _profileEditSheetSurface(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _settingsSheetHandle(isDark),
                  const SizedBox(height: 14),
                  Text(
                    tr(
                      context,
                      'Реакция по двойному тапу',
                      'Double-tap reaction',
                    ),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr(
                      context,
                      'Эмодзи будет ставиться при двойном тапе на сообщение.',
                      'This emoji will be added when you double-tap a message.',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: DoubleTapReaction.options.map((emoji) {
                      final isCurrent = emoji == _doubleTapEmoji;
                      return InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.pop(ctx, emoji);
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          width: 56,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? (isDark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : Colors.white.withValues(alpha: 0.78))
                                : (isDark
                                      ? const Color(0x99090A0F)
                                      : Colors.black.withValues(alpha: 0.04)),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isCurrent
                                  ? const Color(0xFF1E88E5)
                                  : Colors.transparent,
                              width: 1.5,
                            ),
                          ),
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 28),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      await DoubleTapReaction.set(selected);
      if (mounted) setState(() => _doubleTapEmoji = selected);
    }
  }

  Future<void> _pickAvatar(AuthService auth) async {
    if (_isPickingAvatar) return;
    try {
      final picker = ImagePicker();
      final pickedFile = await picker.pickImage(source: ImageSource.gallery);
      if (!mounted) return;
      if (pickedFile != null) {
        setState(() => _isPickingAvatar = true);
        final savedPath = await auth
            .saveAvatar(File(pickedFile.path))
            .timeout(const Duration(seconds: 45), onTimeout: () => null);
        if (!mounted) return;
        _showSnackBar(
          savedPath != null
              ? S.of(context).avatarSaved
              : tr(
                  context,
                  'Не удалось сохранить аватар',
                  'Could not save avatar',
                ),
          icon: savedPath != null ? Icons.check_circle : Icons.error,
          color: savedPath != null ? Colors.green : Colors.red,
        );
      }
    } on Exception catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (!msg.contains('already_active')) {
        _showSnackBar(
          '${tr(context, 'Ошибка', 'Error')}: $msg',
          icon: Icons.error,
          color: Colors.red,
        );
      }
    } finally {
      if (mounted) setState(() => _isPickingAvatar = false);
    }
  }

  void _showSnackBar(String msg, {IconData? icon, Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(msg, style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
        backgroundColor: color ?? Colors.blueGrey.shade700,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> _checkUpdatesManually() async {
    if (!_supportsInAppUpdate) return;
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      await AppUpdateService.instance.checkAndPrompt(context, manual: true);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
      unawaited(_checkUpdatesQuietly());
    }
  }

  Future<void> _checkUpdatesQuietly() async {
    if (!_supportsInAppUpdate) return;
    if (_checkingUpdateQuietly || _checkingUpdate) return;
    _checkingUpdateQuietly = true;
    try {
      final info = await AppUpdateService.instance.checkForUpdate();
      if (!mounted) return;
      setState(() => _availableUpdate = info);
    } catch (e) {
      debugPrint('Settings update status check failed: $e');
    } finally {
      _checkingUpdateQuietly = false;
    }
  }

  Future<void> _saveDisplayName(AuthService auth, User user) async {
    final newName = _displayNameController.text.trim();
    if (newName == user.displayName || newName.isEmpty) return;
    await auth.updateUser(user.copyWith(displayName: newName));
    if (mounted) {
      _showSnackBar(
        S.of(context).nameSaved,
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  Future<void> _saveUsername(AuthService auth, User user) async {
    final newUsername = _usernameController.text.trim();
    if (newUsername == user.username || newUsername.isEmpty) return;
    if (newUsername.length < 4 || newUsername.length > 20) {
      if (mounted) {
        _showSnackBar(
          tr(
            context,
            'Ник должен быть от 4 до 20 символов',
            'Username must be 4 to 20 characters long',
          ),
          icon: Icons.error,
          color: Colors.red,
        );
      }
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(newUsername)) {
      if (mounted) {
        _showSnackBar(
          tr(
            context,
            'Ник может содержать только латиницу, цифры и _',
            'Username can contain only Latin letters, numbers, and _',
          ),
          icon: Icons.error,
          color: Colors.red,
        );
      }
      return;
    }
    try {
      await auth.updateUsername(newUsername);
      if (mounted) {
        _showSnackBar(
          tr(context, 'Username обновлён', 'Username updated'),
          icon: Icons.check_circle,
          color: Colors.green,
        );
      }
    } catch (e) {
      if (!mounted) return;
      var message = e.toString().replaceFirst('Exception: ', '');
      if (message.contains('already taken') || message.contains('уже занят')) {
        message = tr(
          context,
          'Этот username уже занят. Выберите другой.',
          'This username is already taken. Choose another one.',
        );
      }
      _showSnackBar(message, icon: Icons.error, color: Colors.red);
    }
  }

  void _showLanguagePicker() {
    final localeProvider = Provider.of<LocaleProvider>(context, listen: false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _profileEditSheetSurface(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _settingsSheetHandle(isDark),
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFF0A84FF,
                          ).withValues(alpha: isDark ? 0.19 : 0.11),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          CupertinoIcons.globe,
                          color: Color(0xFF0A84FF),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          tr(context, 'Язык приложения', 'App language'),
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _sheetTile(ctx, '🇷🇺', 'Русский', 'ru', localeProvider),
                  const SizedBox(height: 8),
                  _sheetTile(ctx, '🇬🇧', 'English', 'en', localeProvider),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sheetTile(
    BuildContext ctx,
    String flag,
    String label,
    String code,
    LocaleProvider lp,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSelected = lp.locale.languageCode == code;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          lp.setLocale(Locale(code));
          setState(() => _selectedLanguage = label);
          Navigator.pop(ctx);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.white.withValues(alpha: 0.78))
                : (isDark
                      ? const Color(0x8A090A0F)
                      : Colors.white.withValues(alpha: 0.22)),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF0A84FF).withValues(alpha: 0.34)
                  : (isDark
                        ? Colors.white.withValues(alpha: 0.09)
                        : Colors.white.withValues(alpha: 0.52)),
            ),
          ),
          child: Row(
            children: [
              Text(flag, style: const TextStyle(fontSize: 25)),
              const SizedBox(width: 13),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              if (isSelected)
                const Icon(
                  CupertinoIcons.check_mark,
                  size: 18,
                  color: Color(0xFF0A84FF),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showEditDialog(
    String title,
    TextEditingController controller,
    Future<void> Function() onSave,
  ) async {
    // Все простые поля профиля используют единый стиль PrettyTextDialog.
    final isUsername = title.toLowerCase().contains('username');
    final result = await PrettyTextDialog.show(
      context,
      icon: isUsername ? Icons.alternate_email_rounded : Icons.person_rounded,
      iconColor: isUsername ? const Color(0xFF26A69A) : const Color(0xFF1E88E5),
      title: title,
      initial: controller.text,
      maxLength: isUsername ? 20 : 64,
      minLength: isUsername ? 4 : 0,
      labelText: title,
      validator: isUsername
          ? (v) {
              if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(v)) {
                return tr(
                  context,
                  'Только латиница, цифры и _',
                  'Only Latin letters, numbers, and _',
                );
              }
              return null;
            }
          : null,
    );
    if (result == null || !mounted) return;
    controller.text = result;
    await onSave();
  }

  Future<void> _showEditBioDialog(AuthService auth) async {
    final result = await PrettyTextDialog.show(
      context,
      icon: Icons.info_outline_rounded,
      iconColor: const Color(0xFF7C4DFF),
      title: tr(context, 'О себе', 'Bio'),
      description: tr(
        context,
        'Несколько слов о вас — это увидят те, кто открывает ваш профиль.',
        'A few words about you. People who open your profile will see this.',
      ),
      initial: _bioController.text,
      maxLength: 300,
      maxLines: 5,
      hint: tr(
        context,
        'Например: люблю горы и Flutter 🚀',
        'Example: I love mountains and Flutter',
      ),
      allowEmpty: true,
    );
    if (result == null || !mounted) return;
    _bioController.text = result;
    await auth.patchMe({'bio': result.trim()});
    if (mounted) {
      _showSnackBar(
        tr(context, 'О себе обновлено', 'Bio updated'),
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  Future<void> _showProfileEditSheet(AuthService auth, User user) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final name = user.displayName.trim().isNotEmpty
        ? user.displayName.trim()
        : (user.username.isNotEmpty
              ? user.username
              : tr(context, 'Профиль', 'Profile'));

    Future<void> Function()? pendingAction;
    void closeThen(Future<void> Function() action, BuildContext sheetContext) {
      pendingAction = action;
      Navigator.pop(sheetContext);
    }

    await showLifecycleSafeModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            0,
            12,
            12 + MediaQuery.of(sheetContext).viewInsets.bottom,
          ),
          child: _profileEditSheetSurface(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white30 : Colors.black26,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Avatar(url: user.avatarUrl, name: name, radius: 30),
                          Positioned(
                            right: -3,
                            bottom: -3,
                            child: SizedBox.square(
                              dimension: 26,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  const NativeLiquidGlassSurface(
                                    width: 26,
                                    height: 26,
                                  ),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: const Color(
                                        0xFF0A84FF,
                                      ).withValues(alpha: 0.58),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.34,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const Icon(
                                    CupertinoIcons.pencil,
                                    color: Colors.white,
                                    size: 13,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr(
                                context,
                                'Редактировать профиль',
                                'Edit profile',
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.05,
                                fontWeight: FontWeight.w800,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              user.username.isNotEmpty
                                  ? '@${user.username}'
                                  : name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      NativeLiquidGlassIconButton(
                        symbol: 'checkmark',
                        fallbackIcon: CupertinoIcons.check_mark,
                        tooltip: tr(context, 'Готово', 'Done'),
                        onPressed: () => Navigator.pop(sheetContext),
                        label: tr(context, 'Готово', 'Done'),
                        size: 44,
                        width: 92,
                        tintColor: isDark ? Colors.white : Colors.black87,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _profileEditActionTile(
                    icon: CupertinoIcons.camera_fill,
                    iconColor: const Color(0xFF2AABEE),
                    title: tr(context, 'Фото профиля', 'Profile photo'),
                    subtitle: tr(
                      context,
                      'Выбрать новый аватар',
                      'Choose a new avatar',
                    ),
                    onTap: () =>
                        closeThen(() => _pickAvatar(auth), sheetContext),
                  ),
                  _profileEditActionTile(
                    icon: CupertinoIcons.person_crop_circle,
                    iconColor: const Color(0xFF5E8CFF),
                    title: tr(context, 'Имя', 'Name'),
                    subtitle: user.displayName.isNotEmpty
                        ? user.displayName
                        : tr(context, 'Не указано', 'Not set'),
                    onTap: () => closeThen(
                      () => _showEditDialog(
                        S.of(context).displayName,
                        _displayNameController,
                        () => _saveDisplayName(auth, user),
                      ),
                      sheetContext,
                    ),
                  ),
                  _profileEditActionTile(
                    icon: CupertinoIcons.at,
                    iconColor: const Color(0xFF26A69A),
                    title: 'Username',
                    subtitle: user.username.isNotEmpty
                        ? '@${user.username}'
                        : tr(context, 'Не указан', 'Not set'),
                    onTap: () => closeThen(
                      () => _showEditDialog(
                        'Username',
                        _usernameController,
                        () => _saveUsername(auth, user),
                      ),
                      sheetContext,
                    ),
                  ),
                  _profileEditActionTile(
                    icon: CupertinoIcons.info_circle_fill,
                    iconColor: const Color(0xFF7C4DFF),
                    title: tr(context, 'О себе', 'Bio'),
                    subtitle: user.bio?.isNotEmpty == true
                        ? user.bio!
                        : tr(context, 'Добавить описание', 'Add a bio'),
                    onTap: () =>
                        closeThen(() => _showEditBioDialog(auth), sheetContext),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted && pendingAction != null) await pendingAction!();
  }

  Widget _profileEditSheetSurface({
    required bool isDark,
    required Widget child,
  }) {
    final radius = BorderRadius.circular(30);
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [Color(0xE012131A), Color(0xD408090E)]
                  : const [Color(0xE8FFFFFF), Color(0xD9E9EDF5)],
            ),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.11)
                  : Colors.white.withValues(alpha: 0.72),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
                blurRadius: 34,
                offset: const Offset(0, -10),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _settingsSheetHandle(bool isDark) => Center(
    child: Container(
      width: 38,
      height: 4,
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.28)
            : Colors.black.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(999),
      ),
    ),
  );

  Widget _profileEditActionTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: 66,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const NativeLiquidGlassSurface(
              height: 66,
              borderRadius: BorderRadius.all(Radius.circular(20)),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    (isDark ? const Color(0xFF13141B) : Colors.white)
                        .withValues(alpha: isDark ? 0.70 : 0.30),
                    (isDark ? const Color(0xFF08090D) : Colors.white)
                        .withValues(alpha: isDark ? 0.62 : 0.10),
                  ],
                ),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.white.withValues(alpha: 0.58),
                ),
              ),
            ),
            Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: iconColor.withValues(
                            alpha: isDark ? 0.20 : 0.12,
                          ),
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(
                            color: iconColor.withValues(alpha: 0.18),
                          ),
                        ),
                        child: Icon(icon, color: iconColor, size: 21),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        CupertinoIcons.chevron_forward,
                        size: 17,
                        color: isDark ? Colors.white38 : Colors.black26,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmLogout(AuthService auth) async {
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirm = await showLifecycleSafeDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: _profileEditSheetSurface(
          isDark: isDark,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 58,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const NativeLiquidGlassSurface(
                        width: 58,
                        height: 58,
                        borderRadius: BorderRadius.all(Radius.circular(19)),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(19),
                          border: Border.all(
                            color: Colors.red.withValues(alpha: 0.26),
                          ),
                        ),
                      ),
                      const Icon(
                        CupertinoIcons.square_arrow_right,
                        color: Colors.redAccent,
                        size: 27,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  s.logoutConfirmTitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.25,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.logoutConfirmContent,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: NativeLiquidGlassIconButton(
                        symbol: 'xmark',
                        fallbackIcon: CupertinoIcons.xmark,
                        tooltip: s.cancel,
                        label: s.cancel,
                        onPressed: () => Navigator.pop(ctx, false),
                        size: 48,
                        width: double.infinity,
                        tintColor: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: NativeLiquidGlassIconButton(
                        symbol: 'rectangle.portrait.and.arrow.right',
                        fallbackIcon: CupertinoIcons.square_arrow_right,
                        tooltip: s.exit,
                        label: s.exit,
                        onPressed: () => Navigator.pop(ctx, true),
                        size: 48,
                        width: double.infinity,
                        prominent: true,
                        tintColor: Colors.redAccent,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirm == true && mounted) {
      await auth.logout();
      if (mounted) {
        // Если сохранён ещё один аккаунт, logout уже переключил на него.
        // На AuthScreen уходим только когда аккаунтов больше нет.
        if (auth.currentUser == null) {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const AuthScreen()),
            (route) => false,
          );
        } else {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    }
  }

  void _showAboutDialog() {
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    unawaited(
      showLifecycleSafeDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.48),
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 26),
          child: _profileEditSheetSurface(
            isDark: isDark,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 72,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const NativeLiquidGlassSurface(
                          width: 72,
                          height: 72,
                          borderRadius: BorderRadius.all(Radius.circular(23)),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                const Color(0xFF1E88E5).withValues(alpha: 0.58),
                                const Color(0xFF7B1FA2).withValues(alpha: 0.42),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(23),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                          ),
                        ),
                        const Icon(
                          CupertinoIcons.chat_bubble_2_fill,
                          color: Colors.white,
                          size: 34,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Nexus Chat',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  FutureBuilder<PackageInfo>(
                    future: PackageInfo.fromPlatform(),
                    builder: (context, snapshot) {
                      final info = snapshot.data;
                      final version = info == null
                          ? s.version
                          : '${s.version} ${info.version} (${info.buildNumber})';
                      return Text(
                        version,
                        style: TextStyle(
                          color: isDark ? Colors.white54 : Colors.black45,
                          fontSize: 13,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    s.aboutText,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isDark ? Colors.white70 : Colors.black54,
                      fontSize: 14,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _aboutFeature(
                    CupertinoIcons.lock_shield_fill,
                    tr(
                      context,
                      'TLS-защита соединения',
                      'TLS protected connection',
                    ),
                    isDark,
                  ),
                  _aboutFeature(
                    CupertinoIcons.bolt_fill,
                    tr(context, 'Мгновенная доставка', 'Instant delivery'),
                    isDark,
                  ),
                  _aboutFeature(
                    CupertinoIcons.device_phone_portrait,
                    tr(context, 'Мультиплатформенность', 'Cross-platform'),
                    isDark,
                  ),
                  const SizedBox(height: 18),
                  NativeLiquidGlassIconButton(
                    symbol: 'checkmark',
                    fallbackIcon: CupertinoIcons.check_mark,
                    tooltip: s.close,
                    label: s.close,
                    onPressed: () => Navigator.pop(ctx),
                    size: 50,
                    width: double.infinity,
                    prominent: true,
                    tintColor: const Color(0xFF0A84FF),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _aboutFeature(IconData icon, String text, bool isDark) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Icon(icon, size: 16, color: Colors.blue.shade400),
        const SizedBox(width: 8),
        Text(
          text,
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
      ],
    ),
  );

  // ═══════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final user = auth.currentUser;
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (auth.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_recoverCurrentUser(auth));
      });
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_recoveringProfile) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(
                    tr(context, 'Загружаем профиль...', 'Loading profile...'),
                    style: TextStyle(
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ] else ...[
                  Icon(
                    Icons.person_off_outlined,
                    size: 46,
                    color: isDark ? Colors.white54 : Colors.black45,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr(context, 'Профиль не загружен', 'Profile not loaded'),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    tr(
                      context,
                      'Сессия могла устареть или сеть была недоступна.',
                      'The session may have expired or the network was unavailable.',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 20),
                  NativeLiquidGlassIconButton(
                    symbol: 'arrow.clockwise',
                    fallbackIcon: CupertinoIcons.refresh,
                    tooltip: tr(context, 'Повторить', 'Retry'),
                    label: tr(context, 'Повторить', 'Retry'),
                    onPressed: () {
                      _profileRecoverTried = false;
                      unawaited(_recoverCurrentUser(auth));
                    },
                    size: 52,
                    width: 220,
                    prominent: true,
                    tintColor: const Color(0xFF0A84FF),
                  ),
                  const SizedBox(height: 10),
                  NativeLiquidGlassIconButton(
                    symbol: 'person.crop.circle.badge.plus',
                    fallbackIcon: CupertinoIcons.person_add,
                    tooltip: tr(context, 'Войти заново', 'Sign in again'),
                    label: tr(context, 'Войти заново', 'Sign in again'),
                    onPressed: () {
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const AuthScreen()),
                        (route) => false,
                      );
                    },
                    size: 48,
                    width: 220,
                    tintColor: isDark ? Colors.white : Colors.black87,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (_displayNameController.text != user.displayName) {
      _displayNameController.text = user.displayName;
    }
    if (_usernameController.text != user.username) {
      _usernameController.text = user.username;
    }
    if (_bioController.text != (user.bio ?? '')) {
      _bioController.text = user.bio ?? '';
    }

    final locale = context.watch<LocaleProvider>().locale;
    final isRu = locale.languageCode == 'ru';
    final currentLang = isRu ? 'Русский' : 'English';
    if (_selectedLanguage != currentLang) _selectedLanguage = currentLang;

    final bg = isDark ? const Color(0xFF050506) : const Color(0xFFF2F3F7);
    final cardBg = isDark ? const Color(0xFF1C1C24) : Colors.white;

    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: bg,
      appBar: SettingsPageAppBar(
        title: s.settings,
        titleWidget: NexusGlassCapsule(
          height: 38,
          child: Text(
            s.settings,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
        showBack: canPop,
        backTooltip: tr(context, 'Назад', 'Back'),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = constraints.maxWidth >= 760 ? 24.0 : 16.0;
          final bottomPadding =
              MediaQuery.paddingOf(context).bottom +
              _floatingBottomBarHeight +
              _floatingBottomBarOuterBottomPadding +
              _settingsScrollBottomGap;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  horizontal,
                  8,
                  horizontal,
                  bottomPadding,
                ),
                children: [
                  // ── Профиль ─────────────────────────────────────────
                  _buildProfileCard(auth, user, isDark, cardBg),
                  const SizedBox(height: 24),

                  // ── Настройки ───────────────────────────────────────
                  _sectionLabel(tr(context, 'Настройки', 'Settings'), isDark),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.lock_outline_rounded,
                      iconColor: Colors.grey,
                      title: s.privacy,
                      subtitle: tr(
                        context,
                        'Видимость, звонки, чёрный список',
                        'Visibility, calls, blacklist',
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const PrivacyScreen(),
                        ),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.workspace_premium_rounded,
                      iconColor: const Color(0xFF1E88E5),
                      title: tr(
                        context,
                        'Подписки Nexus',
                        'Nexus subscriptions',
                      ),
                      subtitle: tr(
                        context,
                        'Plus и Business/Creator',
                        'Plus and Business/Creator',
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: isDark ? Colors.white30 : Colors.black26,
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SubscriptionScreen(),
                        ),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: _appLockEnabled
                          ? Icons.lock_rounded
                          : Icons.lock_open_rounded,
                      iconColor: const Color(0xFF1E88E5),
                      title: tr(context, 'Блокировка приложения', 'App lock'),
                      subtitle: _appLockSubtitle(context),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: isDark ? Colors.white30 : Colors.black26,
                      ),
                      onTap: () => _openAppLockSetup(auth),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.switch_account_rounded,
                      iconColor: const Color(0xFF7C4DFF),
                      title: tr(context, 'Аккаунты', 'Accounts'),
                      subtitle: tr(
                        context,
                        'Переключение между аккаунтами',
                        'Switch between accounts',
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AccountsScreen(),
                        ),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.devices_rounded,
                      iconColor: const Color(0xFF00ACC1),
                      title: tr(
                        context,
                        'Активные устройства',
                        'Active devices',
                      ),
                      subtitle: tr(
                        context,
                        'Кто вошёл в аккаунт и завершение сеансов',
                        'Signed-in devices and session control',
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: isDark ? Colors.white30 : Colors.black26,
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ActiveSessionsScreen(),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 20),

                  // ── Основные ────────────────────────────────────────
                  _sectionLabel(s.general, isDark),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.notifications_rounded,
                      iconColor: const Color(0xFFEF5350),
                      title: s.notifications,
                      trailing: _buildSwitch(
                        _notificationsEnabled,
                        _toggleNotifications,
                        Colors.red,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.chat_bubble_outline_rounded,
                      iconColor: Colors.blue,
                      title: tr(context, 'Сообщения', 'Messages'),
                      subtitle: tr(
                        context,
                        'Личные и групповые чаты',
                        'Private and group chats',
                      ),
                      trailing: _buildSwitch(
                        _messageNotifications,
                        (value) =>
                            _toggleNotificationCategory('messages', value),
                        Colors.blue,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.call_outlined,
                      iconColor: Colors.green,
                      title: tr(context, 'Звонки', 'Calls'),
                      subtitle: tr(
                        context,
                        'Входящие аудио и видео звонки',
                        'Incoming audio and video calls',
                      ),
                      trailing: _buildSwitch(
                        _callNotifications,
                        (value) => _toggleNotificationCategory('calls', value),
                        Colors.green,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.campaign_outlined,
                      iconColor: Colors.orange,
                      title: tr(context, 'Каналы', 'Channels'),
                      subtitle: tr(
                        context,
                        'Посты каналов отдельно от чатов',
                        'Channel posts separate from chats',
                      ),
                      trailing: _buildSwitch(
                        _channelNotifications,
                        (value) =>
                            _toggleNotificationCategory('channels', value),
                        Colors.orange,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.alternate_email_rounded,
                      iconColor: Colors.purple,
                      title: tr(context, 'Упоминания', 'Mentions'),
                      subtitle: tr(
                        context,
                        'Когда вас отметили через @username',
                        'When someone mentions your @username',
                      ),
                      trailing: _buildSwitch(
                        _mentionNotifications,
                        (value) =>
                            _toggleNotificationCategory('mentions', value),
                        Colors.purple,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.reply_rounded,
                      iconColor: const Color(0xFF0A84FF),
                      title: tr(context, 'Ответы', 'Replies'),
                      subtitle: tr(
                        context,
                        'Ответы на ваши сообщения, даже в чатах без звука',
                        'Replies to your messages, including muted chats',
                      ),
                      trailing: _buildSwitch(
                        _replyNotifications,
                        (value) =>
                            _toggleNotificationCategory('replies', value),
                        const Color(0xFF0A84FF),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.forum_outlined,
                      iconColor: const Color(0xFF30B0C7),
                      title: tr(
                        context,
                        'Отслеживаемые цепочки',
                        'Followed threads',
                      ),
                      subtitle: tr(
                        context,
                        'Новые ответы в цепочках, которые вы отслеживаете',
                        'New replies in threads you follow',
                      ),
                      trailing: _buildSwitch(
                        _followedThreadNotifications,
                        (value) => _toggleNotificationCategory(
                          'followed_threads',
                          value,
                        ),
                        const Color(0xFF30B0C7),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.swipe_left_alt_rounded,
                      iconColor: const Color(0xFF5E5CE6),
                      title: tr(context, 'Действие свайпа', 'Swipe action'),
                      subtitle: _chatSwipeActionLabel(_chatSwipeAction),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: isDark ? Colors.white30 : Colors.black26,
                      ),
                      onTap: _showChatSwipeActionPicker,
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.cloud_download_rounded,
                      iconColor: Colors.teal,
                      title: s.autoDownloadMedia,
                      trailing: _buildSwitch(
                        _autoDownloadMedia,
                        _toggleAutoDownload,
                        Colors.teal,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.picture_in_picture_alt_rounded,
                      iconColor: const Color(0xFF0A84FF),
                      title: tr(
                        context,
                        'Автоматически включать картинку в картинке',
                        'Automatically start Picture in Picture',
                      ),
                      subtitle: tr(
                        context,
                        'Только для уже воспроизводимого обычного видео',
                        'Only for regular video that is already playing',
                      ),
                      trailing: _buildSwitch(
                        _autoPictureInPicture,
                        _toggleAutoPictureInPicture,
                        const Color(0xFF0A84FF),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.thumb_up_alt_outlined,
                      iconColor: Colors.pinkAccent,
                      title: tr(
                        context,
                        'Реакция по двойному тапу',
                        'Double-tap reaction',
                      ),
                      subtitle: tr(
                        context,
                        'Эмодзи, который ставится при двойном тапе на сообщение',
                        'Emoji added when you double-tap a message',
                      ),
                      trailing: Text(
                        _doubleTapEmoji,
                        style: const TextStyle(fontSize: 22),
                      ),
                      onTap: _showDoubleTapEmojiPicker,
                    ),
                  ]),
                  const SizedBox(height: 20),

                  // ── Внешний вид ──────────────────────────────────────
                  _sectionLabel(s.appearance, isDark),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Provider.of<ThemeProvider>(context).isDark
                          ? Icons.dark_mode_rounded
                          : Icons.light_mode_rounded,
                      iconColor: const Color(0xFF7C4DFF),
                      title: s.appearance,
                      subtitle: Provider.of<ThemeProvider>(context).isDark
                          ? s.darkTheme
                          : s.lightTheme,
                      onTap: () => Provider.of<ThemeProvider>(
                        context,
                        listen: false,
                      ).toggleTheme(),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.palette_rounded,
                      iconColor: const Color(0xFF26A69A),
                      title: tr(context, 'Тема чата', 'Chat theme'),
                      subtitle:
                          '${context.watch<ChatThemeProvider>().theme.emoji} '
                          '${context.watch<ChatThemeProvider>().theme.name}',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ChatThemeScreen(),
                        ),
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.language_rounded,
                      iconColor: const Color(0xFF9C27B0),
                      title: s.language,
                      subtitle: _selectedLanguage,
                      onTap: _showLanguagePicker,
                    ),
                  ]),
                  const SizedBox(height: 20),

                  // ── Политика ────────────────────────────────────────
                  _sectionLabel(
                    tr(
                      context,
                      'Политика конфиденциальности',
                      'Privacy policy',
                    ),
                    isDark,
                  ),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.privacy_tip_outlined,
                      iconColor: Colors.blue,
                      title: tr(
                        context,
                        'Наша политика конфиденциальности',
                        'Our privacy policy',
                      ),
                      subtitle: tr(
                        context,
                        'Как Nexus Chat обрабатывает и защищает данные',
                        'How Nexus Chat processes and protects data',
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const PrivacyPolicyScreen(),
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 20),

                  // ── Прочее ──────────────────────────────────────────
                  _sectionLabel(s.other, isDark),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.storage_rounded,
                      iconColor: Colors.green,
                      title: s.dataAndStorage,
                      subtitle: _isCalcStorage
                          ? tr(context, 'Подсчёт...', 'Calculating...')
                          : (_msgCacheBytes +
                                        _chatCacheBytes +
                                        _tempFileBytes +
                                        _docsFileBytes >
                                    0
                                ? _formatBytes(
                                    _msgCacheBytes +
                                        _chatCacheBytes +
                                        _tempFileBytes +
                                        _docsFileBytes,
                                  )
                                : tr(
                                    context,
                                    'Нажмите для просмотра',
                                    'Tap to view',
                                  )),
                      onTap: _showDataStorageSheet,
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.help_outline_rounded,
                      iconColor: Colors.indigo,
                      title: s.help,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const HelpScreen()),
                      ),
                    ),
                    if (_supportsInAppUpdate) ...[
                      _divider(isDark),
                      _menuRow(
                        context: context,
                        isDark: isDark,
                        icon: Icons.system_update_alt_rounded,
                        iconColor: const Color(0xFF00ACC1),
                        title: tr(
                          context,
                          'Обновление приложения',
                          'App update',
                        ),
                        subtitle: _checkingUpdate || _checkingUpdateQuietly
                            ? tr(context, 'Проверка...', 'Checking...')
                            : (_availableUpdate != null
                                  ? tr(
                                      context,
                                      'Доступна версия ${_availableUpdate!.version}',
                                      'Version ${_availableUpdate!.version} is available',
                                    )
                                  : tr(
                                      context,
                                      'Обновлений нет',
                                      'No updates available',
                                    )),
                        trailing: _checkingUpdate
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : (_availableUpdate != null
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.green.withAlpha(35),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        tr(context, 'Есть', 'New'),
                                        style: const TextStyle(
                                          color: Colors.green,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    )
                                  : null),
                        onTap: _checkingUpdate ? null : _checkUpdatesManually,
                      ),
                    ],
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.info_outline_rounded,
                      iconColor: Colors.blueGrey,
                      title: s.about,
                      onTap: _showAboutDialog,
                    ),
                  ]),
                  const SizedBox(height: 20),

                  // ── Выход ───────────────────────────────────────────
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.logout_rounded,
                      iconColor: const Color(0xFFEF5350),
                      title: s.logout,
                      titleColor: const Color(0xFFEF5350),
                      onTap: () => _confirmLogout(auth),
                      showChevron: false,
                    ),
                  ]),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // PROFILE CARD
  // ═══════════════════════════════════════════════════════════
  Widget _buildProfileCard(
    AuthService auth,
    User user,
    bool isDark,
    Color cardBg,
  ) {
    const double bannerH = 80.0;
    const double avatarR = 46.0;
    final radius = BorderRadius.circular(24);
    final avatarRing = isDark ? const Color(0xFF0A0B0F) : cardBg;
    return DeepSettingsMaterial(
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(
            height: bannerH + avatarR,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: SizedBox(
                      height: bannerH,
                      width: double.infinity,
                      child: _ProfileBanner(
                        avatarUrl: user.avatarUrl,
                        name: user.displayName.trim().isNotEmpty
                            ? user.displayName
                            : (user.username.isNotEmpty ? user.username : '?'),
                        isDark: isDark,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: Semantics(
                    button: true,
                    label: tr(context, 'QR-код профиля', 'Profile QR code'),
                    child: ExcludeSemantics(
                      child: NativeLiquidGlassIconButton(
                        symbol: 'qrcode',
                        fallbackIcon: Icons.qr_code_2_rounded,
                        tooltip: tr(context, 'QR-код', 'QR code'),
                        label: 'QR',
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => QrProfileScreen(
                              userId: user.id,
                              displayName: user.displayName.trim().isNotEmpty
                                  ? user.displayName
                                  : user.username,
                              username: user.username,
                              avatarUrl: user.avatarUrl,
                            ),
                          ),
                        ),
                        size: 44,
                        width: 74,
                        tintColor: Colors.white,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: NativeLiquidGlassIconButton(
                    symbol: 'pencil',
                    fallbackIcon: CupertinoIcons.pencil,
                    tooltip: tr(context, 'Изменить', 'Edit'),
                    label: tr(context, 'Изменить', 'Edit'),
                    onPressed: () => _showProfileEditSheet(auth, user),
                    size: 44,
                    width: 98,
                    tintColor: Colors.white,
                  ),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: GestureDetector(
                      onTap: _isPickingAvatar ? null : () => _pickAvatar(auth),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: avatarRing, width: 4),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withAlpha(50),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                            child: Avatar(
                              url: user.avatarUrl,
                              name: user.displayName,
                              radius: avatarR,
                              onTap: () => Avatar.openFullscreen(
                                context,
                                user.avatarUrl,
                                user.displayName,
                              ),
                            ),
                          ),
                          if (_isPickingAvatar)
                            SizedBox(
                              width: avatarR * 2,
                              height: avatarR * 2,
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black45,
                                  shape: BoxShape.circle,
                                ),
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          Positioned(
                            bottom: 2,
                            right: 2,
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: Colors.blue,
                                shape: BoxShape.circle,
                                border: Border.all(color: avatarRing, width: 2),
                              ),
                              child: const Icon(
                                Icons.camera_alt_rounded,
                                color: Colors.white,
                                size: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            user.displayName,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          if (user.username.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '@${user.username}',
              style: const TextStyle(fontSize: 13, color: Colors.blue),
            ),
          ],
          const SizedBox(height: 2),
          Text(
            user.email,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ),
          const SizedBox(height: 12),
          _buildStatusChip(auth, user, isDark),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // STATUS (как в Telegram / WhatsApp)
  // ═══════════════════════════════════════════════════════════

  static const List<({String emoji, String ru, String en})> _statusPresets = [
    (emoji: '🟢', ru: 'Доступен', en: 'Available'),
    (emoji: '💬', ru: 'Готов общаться', en: 'Ready to chat'),
    (emoji: '💼', ru: 'На работе', en: 'At work'),
    (emoji: '📚', ru: 'Учусь', en: 'Studying'),
    (emoji: '🎓', ru: 'На лекции', en: 'In class'),
    (emoji: '🎮', ru: 'Играю', en: 'Gaming'),
    (emoji: '🎬', ru: 'Смотрю фильм', en: 'Watching a movie'),
    (emoji: '🎵', ru: 'Слушаю музыку', en: 'Listening to music'),
    (emoji: '🏃', ru: 'На тренировке', en: 'Working out'),
    (emoji: '🍽️', ru: 'Обедаю', en: 'Having lunch'),
    (emoji: '😴', ru: 'Сплю', en: 'Sleeping'),
    (emoji: '🏖️', ru: 'В отпуске', en: 'On vacation'),
    (emoji: '✈️', ru: 'В пути', en: 'Traveling'),
    (emoji: '🚗', ru: 'За рулём', en: 'Driving'),
    (emoji: '🤫', ru: 'Не беспокоить', en: 'Do not disturb'),
    (emoji: '🤒', ru: 'Болею', en: 'Sick'),
    (emoji: '📵', ru: 'Без связи', en: 'Offline'),
    (emoji: '🎉', ru: 'Праздную', en: 'Celebrating'),
  ];

  String _statusText(String? value) {
    var clean = User.cleanStatus(value);
    if (clean.isEmpty) return '';
    for (final preset in _statusPresets) {
      final prefix = '${preset.emoji} ';
      if (clean == preset.emoji) return '';
      if (clean.startsWith(prefix)) {
        clean = clean.substring(prefix.length).trim();
        break;
      }
    }
    return clean;
  }

  String _localizedStatusText(String value) {
    for (final preset in _statusPresets) {
      if (value == preset.ru || value == preset.en) {
        return tr(context, preset.ru, preset.en);
      }
    }
    return value;
  }

  Widget _buildStatusChip(AuthService auth, User user, bool isDark) {
    final status = _statusText(user.status);
    final hasStatus = status.isNotEmpty;
    final label = hasStatus
        ? _localizedStatusText(status)
        : tr(context, 'Установить статус', 'Set status');
    return NativeLiquidGlassIconButton(
      symbol: hasStatus ? 'face.smiling' : 'plus.bubble',
      fallbackIcon: hasStatus
          ? CupertinoIcons.smiley
          : CupertinoIcons.add_circled,
      tooltip: label,
      label: label,
      onPressed: () => _showStatusPicker(auth, user),
      size: 44,
      width: 214,
      tintColor: isDark ? Colors.white : Colors.black87,
    );
  }

  Future<void> _setStatus(AuthService auth, String? value) async {
    final clean = _statusText(value);
    try {
      await auth.patchMe({'status': clean});
      if (mounted) {
        _showSnackBar(
          clean.isEmpty
              ? tr(context, 'Статус очищен', 'Status cleared')
              : tr(context, 'Статус обновлён', 'Status updated'),
          icon: Icons.check_circle,
          color: Colors.green,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          '${tr(context, 'Не удалось сохранить', 'Could not save')}: $e',
          icon: Icons.error,
          color: Colors.red,
        );
      }
    }
  }

  Future<void> _showStatusPicker(AuthService auth, User user) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final current = _statusText(user.status);
    String? selectedStatus;
    var hasSelection = false;
    var editCustom = false;

    await showLifecycleSafeModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.72,
              child: _profileEditSheetSurface(
                isDark: isDark,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                  child: Column(
                    children: [
                      _settingsSheetHandle(isDark),
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(
                                alpha: isDark ? 0.19 : 0.11,
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              CupertinoIcons.smiley,
                              color: Colors.orange,
                              size: 23,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              tr(context, 'Установить статус', 'Set status'),
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                          ),
                          if (current.isNotEmpty)
                            NativeLiquidGlassIconButton(
                              symbol: 'trash',
                              fallbackIcon: CupertinoIcons.trash,
                              tooltip: tr(context, 'Очистить', 'Clear'),
                              label: tr(context, 'Очистить', 'Clear'),
                              onPressed: () {
                                hasSelection = true;
                                selectedStatus = '';
                                Navigator.pop(ctx);
                              },
                              size: 44,
                              width: 102,
                              tintColor: Colors.redAccent,
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ListView.builder(
                          padding: EdgeInsets.zero,
                          itemCount: _statusPresets.length,
                          itemBuilder: (_, i) {
                            final preset = _statusPresets[i];
                            final value = preset.ru;
                            final isSelected =
                                current == preset.ru || current == preset.en;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Material(
                                color: Colors.transparent,
                                borderRadius: BorderRadius.circular(16),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    hasSelection = true;
                                    selectedStatus = value;
                                    Navigator.pop(ctx);
                                  },
                                  child: Container(
                                    height: 50,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 13,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? (isDark
                                                ? Colors.white.withValues(
                                                    alpha: 0.12,
                                                  )
                                                : Colors.white.withValues(
                                                    alpha: 0.78,
                                                  ))
                                          : (isDark
                                                ? const Color(0x78090A0F)
                                                : Colors.white.withValues(
                                                    alpha: 0.16,
                                                  )),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                        color: isSelected
                                            ? const Color(
                                                0xFF0A84FF,
                                              ).withValues(alpha: 0.28)
                                            : Colors.transparent,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 34,
                                          child: Text(
                                            preset.emoji,
                                            style: const TextStyle(
                                              fontSize: 23,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            tr(context, preset.ru, preset.en),
                                            style: TextStyle(
                                              fontSize: 15.5,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black87,
                                              fontWeight: isSelected
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        if (isSelected)
                                          const Icon(
                                            CupertinoIcons.check_mark,
                                            size: 18,
                                            color: Color(0xFF0A84FF),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(18),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            editCustom = true;
                            Navigator.pop(ctx);
                          },
                          child: Container(
                            height: 54,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(
                                alpha: isDark ? 0.055 : 0.22,
                              ),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.09)
                                    : Colors.white.withValues(alpha: 0.52),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  CupertinoIcons.pencil,
                                  color: Color(0xFF0A84FF),
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    tr(
                                      context,
                                      'Свой статус…',
                                      'Custom status...',
                                    ),
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Icon(
                                  CupertinoIcons.chevron_forward,
                                  size: 17,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black26,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    if (editCustom) {
      await _showCustomStatusDialog(auth, current);
    } else if (hasSelection) {
      await _setStatus(auth, selectedStatus);
    }
  }

  Future<void> _showCustomStatusDialog(AuthService auth, String initial) async {
    final result = await StatusEditorSheet.show(
      context,
      title: tr(context, 'Свой статус', 'Custom status'),
      description: tr(
        context,
        'Появится рядом с вашим именем — например, «🌴 На пляже».',
        'It will appear next to your name, for example, "🌴 At the beach".',
      ),
      initial: initial,
      maxLength: 64,
      hint: tr(context, '🌴 На пляже', '🌴 At the beach'),
    );
    if (result == null || !mounted) return;
    await _setStatus(auth, result);
  }

  // ═══════════════════════════════════════════════════════════
  // HELPERS
  // ═══════════════════════════════════════════════════════════

  Widget _sectionLabel(String label, bool isDark) =>
      SettingsSectionLabel(label: label);

  Widget _buildCard(bool isDark, Color cardBg, List<Widget> children) {
    return SettingsSectionCard(children: children);
  }

  Widget _divider(bool isDark) => const SettingsRowDivider();

  Widget _buildSwitch(
    bool value,
    void Function(bool) onChanged,
    Color activeColor,
  ) => CupertinoSwitch(
    value: value,
    onChanged: onChanged,
    activeTrackColor: activeColor,
  );

  Widget _menuRow({
    required BuildContext context,
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String title,
    Color? titleColor,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    bool showChevron = true,
  }) {
    return SettingsMenuRow(
      icon: icon,
      iconColor: iconColor,
      title: title,
      titleColor: titleColor,
      subtitle: subtitle,
      trailing: trailing,
      onTap: onTap,
      showChevron: showChevron,
    );
  }
}
