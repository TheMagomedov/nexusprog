import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' as scheduler;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/account_scope.dart';
import '../services/auth_service.dart';
import '../services/chat_cache_service.dart';
import '../services/message_cache_service.dart';
import '../services/pending_message_service.dart';
import '../services/user_scoped_prefs.dart';
import '../services/app_lock_service.dart';
import '../providers/chat_theme_provider.dart';
import '../providers/theme_provider.dart';
import 'chat_theme_screen.dart';
import '../providers/locale_provider.dart';
import '../generated/l10n.dart';
import '../models/user.dart';
import '../widgets/pretty_text_dialog.dart';
import 'auth_screen.dart';
import 'privacy_screen.dart';
import 'privacy_policy_screen.dart';
import 'app_lock_screen.dart';
import 'accounts_screen.dart';
import '../services/double_tap_reaction.dart';
import '../widgets/avatar.dart';

part 'settings_profile_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  static const _systemChannel = MethodChannel('com.nexus.nexus_chat/system');

  late TextEditingController _displayNameController;
  late TextEditingController _usernameController;
  late TextEditingController _bioController;

  bool _notificationsEnabled = true;
  bool _powerSavingEnabled = false;
  bool _systemPowerSaving = false;
  bool _autoDownloadMedia = true;
  String _selectedLanguage = 'Русский';
  String _doubleTapEmoji = DoubleTapReaction.defaultEmoji;
  bool _isPickingAvatar = false;
  bool _awaitingSystemPowerSaver = false;
  bool _recoveringProfile = false;
  bool _profileRecoverTried = false;
  bool _appLockEnabled = false;

  // Storage
  int _msgCacheBytes = 0;
  int _chatCacheBytes = 0;
  int _tempFileBytes = 0;
  int _docsFileBytes = 0;
  bool _isCalcStorage = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _displayNameController = TextEditingController();
    _usernameController = TextEditingController();
    _bioController = TextEditingController();
    _loadPrefs();
    // На смену аккаунта — настройки перечитываются под нового юзера
    // (notifications/auto_download/power_saving/double-tap emoji).
    AccountScope.I.addListener(_loadPrefs);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _systemChannel
          .invokeMethod<bool>('isPowerSaveMode')
          .then((val) {
            if (!mounted || val == null) return;
            final wasOff = !_systemPowerSaving;
            setState(() => _systemPowerSaving = val);
            if (_awaitingSystemPowerSaver) {
              _awaitingSystemPowerSaver = false;
              if (val && wasOff) {
                _showSnackBar(
                  'Системный режим энергосбережения включён',
                  icon: Icons.check_circle,
                  color: Colors.green,
                );
              } else if (!val) {
                _showSnackBar(
                  'Системный режим не включён. Можно сделать это из настроек батареи.',
                  icon: Icons.info_outline_rounded,
                  color: Colors.blueGrey,
                );
              }
            }
          })
          .catchError((_) {});
    }
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_loadPrefs);
    WidgetsBinding.instance.removeObserver(this);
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
    if (!mounted) return;
    setState(() {
      _powerSavingEnabled = prefs.getBool('power_saving') ?? false;
      _notificationsEnabled = prefs.getBool('notifications') ?? true;
      _autoDownloadMedia = prefs.getBool('auto_download') ?? true;
      _doubleTapEmoji = emoji;
      _appLockEnabled = appLockEnabled;
    });
    _applyPowerSaving(_powerSavingEnabled);
    // Читаем реальный режим энергосбережения устройства
    try {
      final sys =
          await _systemChannel.invokeMethod<bool>('isPowerSaveMode') ?? false;
      if (mounted) setState(() => _systemPowerSaving = sys);
    } catch (_) {}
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
        'Не удалось загрузить профиль. Войдите заново.',
        icon: Icons.warning_amber_rounded,
        color: Colors.orange,
      );
    }
  }

  void _applyPowerSaving(bool enabled) {
    // Анимации сжимаем в 10 раз — меньше кадров рендерится, меньше нагрузка на GPU
    scheduler.timeDilation = enabled ? 0.1 : 1.0;
  }

  Future<void> _togglePowerSaving(bool value) async {
    setState(() => _powerSavingEnabled = value);
    _applyPowerSaving(value);
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('power_saving', value);
    if (value && _autoDownloadMedia) {
      await _toggleAutoDownload(false);
    }
    if (mounted) {
      _showSnackBar(
        value
            ? 'В приложении включено: анимации и автозагрузка отключены'
            : 'Энергосбережение отключено',
        icon: value ? Icons.battery_saver : Icons.battery_full_rounded,
        color: value ? Colors.orange : Colors.green,
      );
    }

    if (value && !_systemPowerSaving) {
      await _ensureSystemPowerSaver(turnOn: true);
    } else if (!value && _systemPowerSaving) {
      // Когда выключаем в приложении — пробуем выключить и системный, если можем напрямую.
      await _trySetSystemPowerSaver(false, silent: true);
    }
  }

  /// Пробует напрямую переключить системный режим (через WRITE_SECURE_SETTINGS).
  /// На большинстве устройств без ADB-выдачи разрешения вернёт false.
  Future<bool> _trySetSystemPowerSaver(
    bool enabled, {
    bool silent = false,
  }) async {
    try {
      final ok =
          await _systemChannel.invokeMethod<bool>('setSystemPowerSaver', {
            'enabled': enabled,
          }) ??
          false;
      if (ok && mounted) {
        setState(() => _systemPowerSaving = enabled);
        if (!silent) {
          _showSnackBar(
            enabled
                ? 'Системный режим энергосбережения включён'
                : 'Системный режим энергосбережения выключен',
            icon: Icons.check_circle,
            color: Colors.green,
          );
        }
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureSystemPowerSaver({required bool turnOn}) async {
    // Сначала пробуем включить напрямую — сработает, если у приложения
    // есть WRITE_SECURE_SETTINGS (выдаётся через ADB).
    final direct = await _trySetSystemPowerSaver(turnOn);
    if (direct) return;

    if (!mounted) return;
    final agreed = await _confirmOpenBatterySettings();
    if (!agreed || !mounted) return;

    _awaitingSystemPowerSaver = true;
    try {
      await _systemChannel.invokeMethod('openBatterySaverSettings');
    } catch (_) {
      _awaitingSystemPowerSaver = false;
      if (mounted) {
        _showSnackBar(
          'Не удалось открыть настройки батареи',
          icon: Icons.error,
          color: Colors.red,
        );
      }
    }
  }

  Future<bool> _confirmOpenBatterySettings() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Системный режим'),
        content: const Text(
          'Android не позволяет приложениям самостоятельно включать режим '
          'энергосбережения. Открыть настройки батареи, чтобы включить его?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Не сейчас'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Открыть'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  // ── Вспомогательные методы для данных и памяти ──────────────

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} ГБ';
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
        'Кэш сообщений очищен',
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
        'Кэш чатов очищен',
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
          'Временные файлы удалены',
          icon: Icons.check_circle,
          color: Colors.green,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          'Ошибка очистки: $e',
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
        'Все данные очищены',
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  void _showDataStorageSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    _calculateStorageSizes();

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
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

          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Handle
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: Colors.grey.withAlpha(100),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                Row(
                  children: [
                    Text(
                      'Данные и память',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const Spacer(),
                    if (_isCalcStorage)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: refresh,
                        tooltip: 'Обновить',
                      ),
                  ],
                ),

                const SizedBox(height: 4),
                Text(
                  'Всего занято: ${_formatBytes(total)}',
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
                  label: 'Кэш сообщений',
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
                  label: 'Кэш чатов',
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
                  label: 'Временные файлы',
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
                    label: 'Документы и медиа',
                    size: _formatBytes(_docsFileBytes),
                    isDark: isDark,
                    onClear: null,
                  ),
                ],

                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.delete_sweep_rounded),
                    label: const Text('Очистить всё'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade600,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _clearAllData();
                    },
                  ),
                ),
              ],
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
          TextButton(
            onPressed: onClear,
            style: TextButton.styleFrom(
              foregroundColor: Colors.red.shade400,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            ),
            child: const Text('Очистить'),
          ),
      ],
    );
  }

  Future<void> _toggleNotifications(bool value) async {
    setState(() => _notificationsEnabled = value);
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('notifications', value);
  }

  Future<void> _toggleAutoDownload(bool value) async {
    setState(() => _autoDownloadMedia = value);
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('auto_download', value);
  }

  Future<void> _openAppLockSetup(AuthService auth) async {
    final userId = auth.currentUser?.id ?? '';
    if (userId.isEmpty) return;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1C1C24)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) =>
          AppLockSetupDialog(userId: userId, enabled: _appLockEnabled),
    );
    if (result == null || !mounted) return;
    setState(() => _appLockEnabled = result);
    _showSnackBar(
      result ? 'PIN-блокировка включена' : 'PIN-блокировка отключена',
      icon: result ? Icons.lock_rounded : Icons.lock_open_rounded,
      color: result ? Colors.green : Colors.blueGrey,
    );
  }

  Future<void> _showDoubleTapEmojiPicker() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1B1B27) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black26,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Реакция по двойному тапу',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Эмодзи будет ставиться при двойном тапе на сообщение.',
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
                    onTap: () => Navigator.pop(ctx, emoji),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 56,
                      height: 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? const Color(0xFF1E88E5).withValues(alpha: 0.15)
                            : (isDark
                                  ? Colors.white.withValues(alpha: 0.05)
                                  : Colors.black.withValues(alpha: 0.04)),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isCurrent
                              ? const Color(0xFF1E88E5)
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Text(emoji, style: const TextStyle(fontSize: 28)),
                    ),
                  );
                }).toList(),
              ),
            ],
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
    setState(() => _isPickingAvatar = true);
    try {
      final picker = ImagePicker();
      final pickedFile = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );
      if (!mounted) return;
      if (pickedFile != null) {
        final savedPath = await auth.saveAvatar(File(pickedFile.path));
        if (!mounted) return;
        _showSnackBar(
          savedPath != null
              ? S.of(context).avatarSaved
              : 'Не удалось сохранить аватар',
          icon: savedPath != null ? Icons.check_circle : Icons.error,
          color: savedPath != null ? Colors.green : Colors.red,
        );
      }
    } on Exception catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (!msg.contains('already_active')) {
        _showSnackBar('Ошибка: $msg', icon: Icons.error, color: Colors.red);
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
          'Ник должен быть от 4 до 20 символов',
          icon: Icons.error,
          color: Colors.red,
        );
      }
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(newUsername)) {
      if (mounted) {
        _showSnackBar(
          'Ник может содержать только латиницу, цифры и _',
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
          'Username обновлён',
          icon: Icons.check_circle,
          color: Colors.green,
        );
      }
    } catch (e) {
      var message = e.toString().replaceFirst('Exception: ', '');
      if (message.contains('already taken') || message.contains('уже занят')) {
        message = 'Этот username уже занят. Выберите другой.';
      }
      if (mounted) _showSnackBar(message, icon: Icons.error, color: Colors.red);
    }
  }

  void _showLanguagePicker() {
    final localeProvider = Provider.of<LocaleProvider>(context, listen: false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(100),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            _sheetTile(ctx, '🇷🇺', 'Русский', 'ru', localeProvider),
            _sheetTile(ctx, '🇬🇧', 'English', 'en', localeProvider),
            const SizedBox(height: 8),
          ],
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
    return ListTile(
      leading: Text(flag, style: const TextStyle(fontSize: 28)),
      title: Text(
        label,
        style: TextStyle(color: isDark ? Colors.white : Colors.black87),
      ),
      trailing: isSelected
          ? const Icon(Icons.check_rounded, color: Colors.blue)
          : null,
      onTap: () {
        lp.setLocale(Locale(code));
        setState(() => _selectedLanguage = label);
        Navigator.pop(ctx);
      },
    );
  }

  Future<void> _showEditDialog(
    String title,
    TextEditingController controller,
    Future<void> Function() onSave,
  ) async {
    // Все простые поля профиля используют единый стиль PrettyTextDialog.
    final isUsername = title.toLowerCase().contains('username');
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: isUsername ? Icons.alternate_email_rounded : Icons.person_rounded,
        iconColor: isUsername
            ? const Color(0xFF26A69A)
            : const Color(0xFF1E88E5),
        title: title,
        initial: controller.text,
        maxLength: isUsername ? 20 : 64,
        minLength: isUsername ? 4 : 0,
        labelText: title,
        validator: isUsername
            ? (v) {
                if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(v)) {
                  return 'Только латиница, цифры и _';
                }
                return null;
              }
            : null,
      ),
    );
    if (result == null || !mounted) return;
    controller.text = result;
    await onSave();
  }

  Future<void> _showEditBioDialog(AuthService auth) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.info_outline_rounded,
        iconColor: const Color(0xFF7C4DFF),
        title: 'О себе',
        description:
            'Несколько слов о вас — это увидят те, кто открывает ваш профиль.',
        initial: _bioController.text,
        maxLength: 300,
        maxLines: 5,
        hint: 'Например: люблю горы и Flutter 🚀',
        allowEmpty: true,
      ),
    );
    if (result == null || !mounted) return;
    _bioController.text = result;
    await auth.patchMe({'bio': result.trim()});
    if (mounted) {
      _showSnackBar(
        'О себе обновлено',
        icon: Icons.check_circle,
        color: Colors.green,
      );
    }
  }

  Future<void> _showProfileEditSheet(AuthService auth, User user) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF1C1C24) : Colors.white;
    final name = user.displayName.trim().isNotEmpty
        ? user.displayName.trim()
        : (user.username.isNotEmpty ? user.username : 'Профиль');

    void closeThen(Future<void> Function() action, BuildContext sheetContext) {
      Navigator.pop(sheetContext);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(action());
      });
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            0,
            12,
            12 + MediaQuery.of(sheetContext).viewInsets.bottom,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: sheetBg,
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(isDark ? 110 : 35),
                  blurRadius: 26,
                  offset: const Offset(0, -8),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.black12,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Avatar(url: user.avatarUrl, name: name, radius: 32),
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2AABEE),
                                shape: BoxShape.circle,
                                border: Border.all(color: sheetBg, width: 2),
                              ),
                              child: const Icon(
                                Icons.edit_rounded,
                                color: Colors.white,
                                size: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Редактировать профиль',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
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
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        style: TextButton.styleFrom(
                          foregroundColor: isDark
                              ? Colors.white
                              : const Color(0xFF1A1A2E),
                          backgroundColor: isDark
                              ? Colors.white.withAlpha(14)
                              : const Color(0xFFF0F2F7),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: const Text('Готово'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _profileEditActionTile(
                    icon: Icons.camera_alt_rounded,
                    iconColor: const Color(0xFF2AABEE),
                    title: 'Фото профиля',
                    subtitle: 'Выбрать новый аватар',
                    onTap: () =>
                        closeThen(() => _pickAvatar(auth), sheetContext),
                  ),
                  _profileEditActionTile(
                    icon: Icons.person_outline_rounded,
                    iconColor: const Color(0xFF5E8CFF),
                    title: 'Имя',
                    subtitle: user.displayName.isNotEmpty
                        ? user.displayName
                        : 'Не указано',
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
                    icon: Icons.alternate_email_rounded,
                    iconColor: const Color(0xFF26A69A),
                    title: 'Username',
                    subtitle: user.username.isNotEmpty
                        ? '@${user.username}'
                        : 'Не указан',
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
                    icon: Icons.info_outline_rounded,
                    iconColor: const Color(0xFF7C4DFF),
                    title: 'О себе',
                    subtitle: user.bio?.isNotEmpty == true
                        ? user.bio!
                        : 'Добавить описание',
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
  }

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
      child: Material(
        color: isDark ? Colors.white.withAlpha(12) : const Color(0xFFF4F6FA),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconColor.withAlpha(isDark ? 46 : 28),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(icon, color: iconColor, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 2),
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
                  Icons.chevron_right_rounded,
                  color: isDark ? Colors.white38 : Colors.black26,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmLogout(AuthService auth) async {
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          s.logoutConfirmTitle,
          style: TextStyle(color: isDark ? Colors.white : Colors.black87),
        ),
        content: Text(
          s.logoutConfirmContent,
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black54),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.exit),
          ),
        ],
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
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: null,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Логотип
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF1E88E5), Color(0xFF7B1FA2)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.chat_rounded,
                color: Colors.white,
                size: 38,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Nexus Chat',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              '${s.version} 1.0.0',
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black45,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              s.aboutText,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white70 : Colors.black54,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            // Фичи
            _aboutFeature(Icons.lock_rounded, 'Шифрование E2EE', isDark),
            _aboutFeature(Icons.bolt_rounded, 'Мгновенная доставка', isDark),
            _aboutFeature(
              Icons.devices_rounded,
              'Мультиплатформенность',
              isDark,
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.close),
          ),
        ],
        actionsAlignment: MainAxisAlignment.center,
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
                    'Загружаем профиль...',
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
                    'Профиль не загружен',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Сессия могла устареть или сеть была недоступна.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () {
                      _profileRecoverTried = false;
                      unawaited(_recoverCurrentUser(auth));
                    },
                    child: const Text('Повторить'),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const AuthScreen()),
                        (route) => false,
                      );
                    },
                    child: const Text('Войти заново'),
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
    final currentLang = locale.languageCode == 'ru' ? 'Русский' : 'English';
    if (_selectedLanguage != currentLang) _selectedLanguage = currentLang;

    final bg = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);
    final cardBg = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Text(
          s.settings,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
        elevation: 0,
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = constraints.maxWidth >= 760 ? 24.0 : 16.0;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 32),
                children: [
                  // ── Профиль ─────────────────────────────────────────
                  _buildProfileCard(auth, user, isDark, cardBg),
                  const SizedBox(height: 24),

                  // ── Настройки ───────────────────────────────────────
                  _sectionLabel('Настройки', isDark),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.lock_outline_rounded,
                      iconColor: Colors.grey,
                      title: s.privacy,
                      subtitle: 'Видимость, звонки, чёрный список',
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
                      icon: _appLockEnabled
                          ? Icons.lock_rounded
                          : Icons.lock_open_rounded,
                      iconColor: const Color(0xFF1E88E5),
                      title: 'Блокировка приложения',
                      subtitle: _appLockEnabled
                          ? 'PIN включён'
                          : 'Защитить вход в приложение PIN-кодом',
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
                      title: 'Аккаунты',
                      subtitle: 'Переключение между аккаунтами',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AccountsScreen(),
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
                      icon: Icons.battery_saver_rounded,
                      iconColor: Colors.orange,
                      title: s.powerSaving,
                      subtitle: _powerSavingEnabled
                          ? (_systemPowerSaving
                                ? 'Включено (системный режим активен)'
                                : 'Включено в приложении')
                          : (_systemPowerSaving
                                ? 'Системный режим активен на устройстве'
                                : null),
                      trailing: _buildSwitch(
                        _powerSavingEnabled,
                        _togglePowerSaving,
                        Colors.orange,
                      ),
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.thumb_up_alt_outlined,
                      iconColor: Colors.pinkAccent,
                      title: 'Реакция по двойному тапу',
                      subtitle:
                          'Эмодзи, который ставится при двойном тапе на сообщение',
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
                      title: 'Тема чата',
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
                  _sectionLabel('Политика конфиденциальности', isDark),
                  _buildCard(isDark, cardBg, [
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.privacy_tip_outlined,
                      iconColor: Colors.blue,
                      title: 'Наша политика конфиденциальности',
                      subtitle: 'Как Nexus Chat обрабатывает и защищает данные',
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
                          ? 'Подсчёт...'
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
                                : 'Нажмите для просмотра'),
                      onTap: _showDataStorageSheet,
                    ),
                    _divider(isDark),
                    _menuRow(
                      context: context,
                      isDark: isDark,
                      icon: Icons.help_outline_rounded,
                      iconColor: Colors.indigo,
                      title: s.help,
                      onTap: () =>
                          _showSnackBar(s.faq, icon: Icons.help_outline),
                    ),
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
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black38 : Colors.black12,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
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
                      top: Radius.circular(20),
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
                  right: 12,
                  child: Material(
                    color: Colors.black.withAlpha(isDark ? 105 : 72),
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => _showProfileEditSheet(auth, user),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.edit_rounded,
                              size: 15,
                              color: Colors.white,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Изменить',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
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
                              border: Border.all(color: cardBg, width: 4),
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
                                border: Border.all(color: cardBg, width: 2),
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

  static const List<({String emoji, String label})> _statusPresets = [
    (emoji: '🟢', label: 'Доступен'),
    (emoji: '💬', label: 'Готов общаться'),
    (emoji: '💼', label: 'На работе'),
    (emoji: '📚', label: 'Учусь'),
    (emoji: '🎓', label: 'На лекции'),
    (emoji: '🎮', label: 'Играю'),
    (emoji: '🎬', label: 'Смотрю фильм'),
    (emoji: '🎵', label: 'Слушаю музыку'),
    (emoji: '🏃', label: 'На тренировке'),
    (emoji: '🍽️', label: 'Обедаю'),
    (emoji: '😴', label: 'Сплю'),
    (emoji: '🏖️', label: 'В отпуске'),
    (emoji: '✈️', label: 'В пути'),
    (emoji: '🚗', label: 'За рулём'),
    (emoji: '🤫', label: 'Не беспокоить'),
    (emoji: '🤒', label: 'Болею'),
    (emoji: '📵', label: 'Без связи'),
    (emoji: '🎉', label: 'Праздную'),
  ];

  Widget _buildStatusChip(AuthService auth, User user, bool isDark) {
    final hasStatus = user.status?.trim().isNotEmpty == true;
    final bg = isDark ? Colors.white.withAlpha(18) : Colors.black.withAlpha(10);
    final fg = isDark ? Colors.white : Colors.black87;
    final hint = isDark ? Colors.white60 : Colors.black54;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _showStatusPicker(auth, user),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                hasStatus
                    ? Icons.emoji_emotions_rounded
                    : Icons.add_reaction_outlined,
                size: 16,
                color: hasStatus ? Colors.orange : hint,
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  hasStatus ? user.status! : 'Установить статус',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: hasStatus ? fg : hint,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setStatus(AuthService auth, String? value) async {
    final clean = value?.trim() ?? '';
    try {
      await auth.patchMe({'status': clean});
      if (mounted) {
        _showSnackBar(
          clean.isEmpty ? 'Статус очищен' : 'Статус обновлён',
          icon: Icons.check_circle,
          color: Colors.green,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          'Не удалось сохранить: $e',
          icon: Icons.error,
          color: Colors.red,
        );
      }
    }
  }

  void _showStatusPicker(AuthService auth, User user) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final current = user.status?.trim() ?? '';

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.grey.withAlpha(100),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Text(
                        'Установить статус',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const Spacer(),
                      if (current.isNotEmpty)
                        TextButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _setStatus(auth, '');
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red.shade400,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: const Text('Очистить'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _statusPresets.length,
                    itemBuilder: (_, i) {
                      final preset = _statusPresets[i];
                      final value = '${preset.emoji} ${preset.label}';
                      final isSelected = current == value;
                      return ListTile(
                        leading: Text(
                          preset.emoji,
                          style: const TextStyle(fontSize: 24),
                        ),
                        title: Text(
                          preset.label,
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                        trailing: isSelected
                            ? const Icon(
                                Icons.check_rounded,
                                color: Colors.blue,
                              )
                            : null,
                        onTap: () {
                          Navigator.pop(ctx);
                          _setStatus(auth, value);
                        },
                      );
                    },
                  ),
                ),
                Divider(
                  height: 1,
                  color: isDark ? Colors.white12 : Colors.black12,
                ),
                ListTile(
                  leading: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Colors.blue.withAlpha(30),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.edit_rounded,
                      color: Colors.blue,
                      size: 18,
                    ),
                  ),
                  title: Text(
                    'Свой статус…',
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showCustomStatusDialog(auth, current);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showCustomStatusDialog(AuthService auth, String initial) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.emoji_emotions_rounded,
        iconColor: Colors.orange,
        title: 'Свой статус',
        description: 'Появится рядом с вашим именем — например, «🌴 На пляже».',
        initial: initial,
        maxLength: 64,
        hint: '🌴 На пляже',
        allowEmpty: true,
      ),
    );
    if (result == null || !mounted) return;
    await _setStatus(auth, result);
  }

  // ═══════════════════════════════════════════════════════════
  // HELPERS
  // ═══════════════════════════════════════════════════════════

  Widget _sectionLabel(String label, bool isDark) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      label.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.2,
        color: isDark ? Colors.white38 : Colors.black38,
      ),
    ),
  );

  Widget _buildCard(bool isDark, Color cardBg, List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withAlpha(12)
              : Colors.black.withAlpha(8),
        ),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black26 : Colors.black.withAlpha(8),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }

  Widget _divider(bool isDark) => Divider(
    height: 0,
    thickness: 0.5,
    indent: 58,
    color: isDark ? Colors.white.withAlpha(12) : Colors.black.withAlpha(12),
  );

  Switch _buildSwitch(
    bool value,
    void Function(bool) onChanged,
    Color activeColor,
  ) => Switch(
    value: value,
    onChanged: onChanged,
    activeThumbColor: activeColor,
    activeTrackColor: activeColor.withAlpha(80),
    inactiveThumbColor: Colors.white,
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
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        splashColor: iconColor.withAlpha(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: iconColor.withAlpha(25),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color:
                            titleColor ??
                            (isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white38 : Colors.black45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null)
                trailing
              else if (showChevron)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: isDark ? Colors.white30 : Colors.black26,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
