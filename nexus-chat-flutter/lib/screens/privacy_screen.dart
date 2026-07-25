import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../generated/l10n.dart';
import '../services/account_scope.dart';
import '../services/privacy_service.dart';
import '../services/user_scoped_prefs.dart';
import '../utils/locale_utils.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/settings_material.dart';

enum PrivacyVisibility {
  everyone,
  contacts,
  nobody;

  String get prefKey => switch (this) {
    PrivacyVisibility.everyone => 'everyone',
    PrivacyVisibility.contacts => 'contacts',
    PrivacyVisibility.nobody => 'nobody',
  };

  static PrivacyVisibility fromKey(String? key) => switch (key) {
    'contacts' => PrivacyVisibility.contacts,
    'nobody' => PrivacyVisibility.nobody,
    _ => PrivacyVisibility.everyone,
  };

  String label(S s) => switch (this) {
    PrivacyVisibility.everyone => s.everyone,
    PrivacyVisibility.contacts => s.myContacts,
    PrivacyVisibility.nobody => s.nobody,
  };
}

class _PrivacyCategory {
  final String key;
  final IconData icon;
  final Color color;
  final String titleRu;
  final String titleEn;
  final String descriptionRu;
  final String descriptionEn;
  final List<PrivacyVisibility> options;
  final PrivacyVisibility defaultValue;

  const _PrivacyCategory({
    required this.key,
    required this.icon,
    required this.color,
    required this.titleRu,
    required this.titleEn,
    required this.descriptionRu,
    required this.descriptionEn,
    required this.options,
    required this.defaultValue,
  });

  String title(BuildContext context) => tr(context, titleRu, titleEn);
  String description(BuildContext context) =>
      tr(context, descriptionRu, descriptionEn);
}

const List<PrivacyVisibility> _allOptions = [
  PrivacyVisibility.everyone,
  PrivacyVisibility.contacts,
  PrivacyVisibility.nobody,
];

const List<PrivacyVisibility> _everyoneOrContacts = [
  PrivacyVisibility.everyone,
  PrivacyVisibility.contacts,
];

const List<_PrivacyCategory> _categories = [
  _PrivacyCategory(
    key: 'last_seen',
    icon: CupertinoIcons.clock,
    color: Colors.blue,
    titleRu: 'Время посещения',
    titleEn: 'Last seen',
    descriptionRu: 'Кто видит, когда вы были в сети',
    descriptionEn: 'Who can see when you were online',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'profile_photo',
    icon: CupertinoIcons.person_crop_circle,
    color: Colors.purple,
    titleRu: 'Фото профиля',
    titleEn: 'Profile photo',
    descriptionRu: 'Кто видит ваш аватар',
    descriptionEn: 'Who can see your avatar',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'bio',
    icon: CupertinoIcons.info_circle,
    color: Colors.teal,
    titleRu: 'О себе',
    titleEn: 'Bio',
    descriptionRu: 'Кто видит описание профиля',
    descriptionEn: 'Who can see your profile bio',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'status',
    icon: CupertinoIcons.smiley,
    color: Colors.orange,
    titleRu: 'Статус',
    titleEn: 'Status',
    descriptionRu: 'Кто видит ваш статус',
    descriptionEn: 'Who can see your status',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'calls',
    icon: CupertinoIcons.phone,
    color: Colors.green,
    titleRu: 'Звонки',
    titleEn: 'Calls',
    descriptionRu: 'Кто может вам звонить',
    descriptionEn: 'Who can call you',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'groups',
    icon: CupertinoIcons.person_2,
    color: Colors.indigo,
    titleRu: 'Группы и чаты',
    titleEn: 'Groups and chats',
    descriptionRu: 'Кто может добавлять вас в группы',
    descriptionEn: 'Who can add you to groups',
    options: _everyoneOrContacts,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'read_receipts',
    icon: CupertinoIcons.check_mark_circled,
    color: Colors.cyan,
    titleRu: 'Отчёты о прочтении',
    titleEn: 'Read receipts',
    descriptionRu: 'Показывать ли двойные галочки прочтения',
    descriptionEn: 'Whether to show double read checkmarks',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
];

class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();

  static String prefKey(String category) => 'privacy_$category';

  static Future<PrivacyVisibility> read(String category) async {
    final prefs = await UserScopedPrefs.instance();
    return PrivacyVisibility.fromKey(prefs.getString(prefKey(category)));
  }
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  final PrivacyService _privacyService = PrivacyService();
  final Map<String, PrivacyVisibility> _values = {};
  bool _blockUnknown = false;
  bool _hideMyOnline = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    AccountScope.I.addListener(_load);
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final prefs = await UserScopedPrefs.instance();
    for (final cat in _categories) {
      final raw = prefs.getString(PrivacyScreen.prefKey(cat.key));
      _values[cat.key] = raw != null
          ? PrivacyVisibility.fromKey(raw)
          : cat.defaultValue;
    }
    _blockUnknown = prefs.getBool('privacy_block_unknown') ?? false;
    _hideMyOnline = prefs.getBool('privacy_hide_my_online') ?? false;

    try {
      final remote = await _privacyService.getSettings();
      if (remote.isNotEmpty) {
        for (final cat in _categories) {
          final value = PrivacyVisibility.fromKey(remote[cat.key]?.toString());
          _values[cat.key] = value;
          await prefs.setString(PrivacyScreen.prefKey(cat.key), value.prefKey);
        }
        _blockUnknown = remote['block_unknown'] == true;
        _hideMyOnline = remote['hide_my_online'] == true;
        await prefs.setBool('privacy_block_unknown', _blockUnknown);
        await prefs.setBool('privacy_hide_my_online', _hideMyOnline);
      }
    } catch (e) {
      debugPrint('privacy sync load failed: $e');
    }

    if (mounted) setState(() => _loading = false);
  }

  Future<void> _setValue(_PrivacyCategory cat, PrivacyVisibility v) async {
    final current = _values[cat.key] ?? cat.defaultValue;
    if (current == v) return;

    bool saved = false;
    try {
      saved = await _privacyService.updateSettings({cat.key: v.prefKey});
    } catch (e) {
      debugPrint('privacy sync value failed: $e');
    }
    if (!mounted) return;
    if (!saved) {
      _showSnack(
        tr(
          context,
          'Не удалось сохранить настройку. Проверьте соединение.',
          'Could not save setting. Check your connection.',
        ),
      );
      return;
    }

    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(PrivacyScreen.prefKey(cat.key), v.prefKey);
    if (!mounted) return;
    setState(() => _values[cat.key] = v);
    _showSnack(tr(context, 'Настройка сохранена', 'Setting saved'));
  }

  Future<void> _setSwitch(String key, bool value) async {
    final current = switch (key) {
      'block_unknown' => _blockUnknown,
      'hide_my_online' => _hideMyOnline,
      _ => value,
    };
    if (current == value) return;

    bool saved = false;
    try {
      saved = await _privacyService.updateSettings({key: value});
    } catch (e) {
      debugPrint('privacy sync switch failed: $e');
    }
    if (!mounted) return;
    if (!saved) {
      _showSnack(
        tr(
          context,
          'Не удалось сохранить настройку. Проверьте соединение.',
          'Could not save setting. Check your connection.',
        ),
      );
      return;
    }

    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('privacy_$key', value);
    if (!mounted) return;
    setState(() {
      if (key == 'block_unknown') _blockUnknown = value;
      if (key == 'hide_my_online') _hideMyOnline = value;
    });
    _showSnack(tr(context, 'Настройка сохранена', 'Setting saved'));
  }

  Future<void> _showPicker(_PrivacyCategory cat) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = S.of(context);
    final current = _values[cat.key] ?? cat.defaultValue;

    final selected = await showLifecycleSafeModalBottomSheet<PrivacyVisibility>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      elevation: 0,
      builder: (ctx) => SafeArea(
        top: false,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.48,
          maxChildSize: 0.92,
          snap: true,
          snapSizes: const [0.72, 0.92],
          builder: (sheetContext, scrollController) => Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: _privacyGlassPanel(
              isDark: isDark,
              radius: 32,
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 22),
                children: [
                  _glassHandle(isDark),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SettingsIconBadge(
                        icon: cat.icon,
                        color: cat.color,
                        size: 50,
                        iconSize: 25,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cat.title(context),
                                style: TextStyle(
                                  fontSize: 20,
                                  height: 1.12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.28,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                cat.description(context),
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.3,
                                  color: isDark
                                      ? Colors.white60
                                      : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      LiquidGlassCloseButton(
                        size: 48,
                        tooltip: tr(context, 'Закрыть', 'Close'),
                        onPressed: () => Navigator.pop(sheetContext),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _sectionLabel(
                    tr(context, 'КТО ВИДИТ', 'WHO CAN SEE'),
                    isDark,
                  ),
                  DeepSettingsMaterial(
                    borderRadius: BorderRadius.circular(22),
                    child: Column(
                      children: [
                        for (var i = 0; i < cat.options.length; i++) ...[
                          Builder(
                            builder: (_) {
                              final opt = cat.options[i];
                              final selected = opt == current;
                              return Semantics(
                                button: true,
                                selected: selected,
                                label: opt.label(s),
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      Navigator.pop(sheetContext, opt);
                                    },
                                    child: SizedBox(
                                      height: 60,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 15,
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              _iconFor(opt),
                                              size: 22,
                                              color: selected
                                                  ? cat.color
                                                  : (isDark
                                                        ? Colors.white54
                                                        : Colors.black45),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Text(
                                                opt.label(s),
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: selected
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.black87,
                                                ),
                                              ),
                                            ),
                                            if (selected)
                                              Icon(
                                                CupertinoIcons.check_mark,
                                                size: 20,
                                                color: cat.color,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          if (i < cat.options.length - 1)
                            Divider(
                              height: 0,
                              thickness: 0.5,
                              indent: 51,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.07),
                            ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  DeepSettingsMaterial(
                    borderRadius: BorderRadius.circular(20),
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          CupertinoIcons.info_circle,
                          size: 20,
                          color: cat.color,
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            tr(
                              context,
                              'Изменение применяется ко всем вашим устройствам. При ограничении видимости вместо точного времени или данных будет показано нейтральное состояние.',
                              'This choice applies to all your devices. When visibility is restricted, a neutral state is shown instead of exact activity or profile data.',
                            ),
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (selected != null && mounted) await _setValue(cat, selected);
  }

  IconData _iconFor(PrivacyVisibility v) => switch (v) {
    PrivacyVisibility.everyone => CupertinoIcons.globe,
    PrivacyVisibility.contacts => CupertinoIcons.person_2_fill,
    PrivacyVisibility.nobody => CupertinoIcons.lock_fill,
  };

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = S.of(context);
    final bg = isDark ? const Color(0xFF050506) : const Color(0xFFF2F3F7);

    return Scaffold(
      backgroundColor: bg,
      appBar: SettingsPageAppBar(
        title: s.privacy,
        backTooltip: tr(context, 'Назад', 'Back'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                  child: Text(
                    tr(
                      context,
                      'Управляйте, кто видит ваши данные и как с вами связываются.',
                      'Control who can see your data and how people can contact you.',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),

                _sectionLabel(
                  tr(context, 'ВИДИМОСТЬ ПРОФИЛЯ', 'PROFILE VISIBILITY'),
                  isDark,
                ),
                _card(isDark, [
                  for (final cat in _categories.take(4))
                    _categoryRow(cat, isDark, s),
                ]),
                const SizedBox(height: 18),

                _sectionLabel(tr(context, 'ОБЩЕНИЕ', 'COMMUNICATION'), isDark),
                _card(isDark, [
                  for (final cat in _categories.skip(4).take(2))
                    _categoryRow(cat, isDark, s),
                ]),
                const SizedBox(height: 18),

                _sectionLabel(tr(context, 'СООБЩЕНИЯ', 'MESSAGES'), isDark),
                _card(isDark, [
                  _categoryRow(_categories.last, isDark, s),
                  _divider(isDark),
                  _switchRow(
                    isDark: isDark,
                    icon: CupertinoIcons.eye_slash,
                    color: Colors.deepPurple,
                    title: tr(
                      context,
                      'Скрывать мой статус «в сети»',
                      'Hide my online status',
                    ),
                    subtitle: tr(
                      context,
                      'Никто не увидит, что вы сейчас в сети',
                      'Nobody will see that you are online now',
                    ),
                    value: _hideMyOnline,
                    onChanged: (v) => _setSwitch('hide_my_online', v),
                  ),
                ]),
                const SizedBox(height: 18),

                _sectionLabel(tr(context, 'БЕЗОПАСНОСТЬ', 'SECURITY'), isDark),
                _card(isDark, [
                  _switchRow(
                    isDark: isDark,
                    icon: CupertinoIcons.shield_fill,
                    color: Colors.red,
                    title: tr(
                      context,
                      'Блокировать неизвестных',
                      'Block unknown users',
                    ),
                    subtitle: tr(
                      context,
                      'Сообщения от незнакомцев попадают в архив',
                      'Messages from strangers go to the archive',
                    ),
                    value: _blockUnknown,
                    onChanged: (v) => _setSwitch('block_unknown', v),
                  ),
                  _divider(isDark),
                  _actionRow(
                    isDark: isDark,
                    icon: CupertinoIcons.person_crop_circle_badge_xmark,
                    color: Colors.red,
                    title: tr(context, 'Чёрный список', 'Blacklist'),
                    subtitle: tr(
                      context,
                      'Управление заблокированными пользователями',
                      'Manage blocked users',
                    ),
                    onTap: _showBlockedUsersSheet,
                  ),
                  _divider(isDark),
                  _actionRow(
                    isDark: isDark,
                    icon: CupertinoIcons.arrow_counterclockwise,
                    color: Colors.grey,
                    title: tr(context, 'Сбросить настройки', 'Reset settings'),
                    subtitle: tr(
                      context,
                      'Вернуть значения по умолчанию',
                      'Restore default values',
                    ),
                    onTap: _confirmReset,
                  ),
                ]),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(
                    tr(
                      context,
                      'Настройки применяются на сервере и действуют для всех устройств.',
                      'Settings are applied on the server and used on all devices.',
                    ),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark ? Colors.white38 : Colors.black45,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Future<void> _showBlockedUsersSheet() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final blocked = await _privacyService.getBlockedUsers();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      elevation: 0,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _privacyGlassPanel(
            isDark: isDark,
            radius: 30,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _glassHandle(isDark),
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(
                            alpha: isDark ? 0.18 : 0.10,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          CupertinoIcons.person_crop_circle_badge_xmark,
                          color: Colors.redAccent,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          tr(context, 'Чёрный список', 'Blacklist'),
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
                  const SizedBox(height: 12),
                  if (blocked.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          Icon(
                            CupertinoIcons.person_2,
                            size: 34,
                            color: isDark ? Colors.white30 : Colors.black26,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            tr(
                              context,
                              'Заблокированных пользователей нет',
                              'No blocked users',
                            ),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: blocked.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          indent: 56,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.09)
                              : Colors.black.withValues(alpha: 0.07),
                        ),
                        itemBuilder: (_, index) {
                          final user = blocked[index];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              backgroundImage:
                                  user.avatarUrl != null &&
                                      user.avatarUrl!.isNotEmpty
                                  ? NetworkImage(user.avatarUrl!)
                                  : null,
                              child:
                                  user.avatarUrl == null ||
                                      user.avatarUrl!.isEmpty
                                  ? Text(
                                      (user.displayName.isNotEmpty
                                              ? user.displayName
                                              : user.username)
                                          .characters
                                          .take(1)
                                          .toString()
                                          .toUpperCase(),
                                    )
                                  : null,
                            ),
                            title: Text(
                              user.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: user.username.isNotEmpty
                                ? Text('@${user.username}')
                                : null,
                            trailing: NativeLiquidGlassIconButton(
                              symbol: 'person.crop.circle.badge.minus',
                              fallbackIcon: CupertinoIcons.person_badge_minus,
                              tooltip: tr(context, 'Разблокировать', 'Unblock'),
                              label: tr(context, 'Разблокировать', 'Unblock'),
                              size: 44,
                              width: 148,
                              tintColor: Colors.redAccent,
                              onPressed: () async {
                                final ok = await _privacyService.unblockUser(
                                  user.id,
                                );
                                if (!mounted || !ctx.mounted) return;
                                Navigator.pop(ctx);
                                _showSnack(
                                  ok
                                      ? tr(
                                          context,
                                          'Пользователь разблокирован',
                                          'User unblocked',
                                        )
                                      : tr(
                                          context,
                                          'Не удалось разблокировать',
                                          'Could not unblock user',
                                        ),
                                );
                              },
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.blueGrey.shade700,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Future<void> _confirmReset() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ok = await showLifecycleSafeDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: _privacyGlassPanel(
          isDark: isDark,
          radius: 28,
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
                          color: Colors.red.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(19),
                          border: Border.all(
                            color: Colors.red.withValues(alpha: 0.28),
                          ),
                        ),
                      ),
                      const Icon(
                        CupertinoIcons.arrow_counterclockwise,
                        color: Colors.redAccent,
                        size: 26,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  tr(context, 'Сбросить настройки?', 'Reset settings?'),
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
                  tr(
                    context,
                    'Все настройки конфиденциальности вернутся к значениям по умолчанию.',
                    'All privacy settings will be restored to their default values.',
                  ),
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
                        tooltip: tr(context, 'Отмена', 'Cancel'),
                        label: tr(context, 'Отмена', 'Cancel'),
                        onPressed: () => Navigator.pop(ctx, false),
                        size: 48,
                        width: double.infinity,
                        tintColor: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: NativeLiquidGlassIconButton(
                        symbol: 'arrow.counterclockwise',
                        fallbackIcon: CupertinoIcons.arrow_counterclockwise,
                        tooltip: tr(context, 'Сбросить', 'Reset'),
                        label: tr(context, 'Сбросить', 'Reset'),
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
    if (ok != true || !mounted) return;
    bool saved = false;
    try {
      saved = await _privacyService.updateSettings({
        for (final cat in _categories) cat.key: cat.defaultValue.prefKey,
        'block_unknown': false,
        'hide_my_online': false,
      });
    } catch (e) {
      debugPrint('privacy reset sync failed: $e');
    }
    if (!mounted) return;
    if (!saved) {
      _showSnack(
        tr(
          context,
          'Не удалось сбросить настройки. Проверьте соединение.',
          'Could not reset settings. Check your connection.',
        ),
      );
      return;
    }

    final prefs = await UserScopedPrefs.instance();
    for (final cat in _categories) {
      await prefs.remove(PrivacyScreen.prefKey(cat.key));
    }
    await prefs.remove('privacy_block_unknown');
    await prefs.remove('privacy_hide_my_online');
    await _load();
    if (mounted) {
      _showSnack(tr(context, 'Настройки сброшены', 'Settings reset'));
    }
  }

  // ── helpers ───────────────────────────────────────────────

  Widget _sectionLabel(String label, bool isDark) =>
      SettingsSectionLabel(label: label);

  Widget _card(bool isDark, List<Widget> children) => SettingsSectionCard(
    children: [
      for (var i = 0; i < children.length; i++) ...[
        children[i],
        if (i < children.length - 1 && children[i + 1] is! Divider)
          _divider(isDark),
      ],
    ],
  );

  Widget _privacyGlassPanel({
    required bool isDark,
    required double radius,
    required Widget child,
  }) => TransientGlassPanel(
    borderRadius: BorderRadius.circular(radius),
    child: child,
  );

  Widget _glassHandle(bool isDark) => Center(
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

  Widget _divider(bool isDark) => const SettingsRowDivider();

  Widget _categoryRow(_PrivacyCategory cat, bool isDark, S s) {
    final v = _values[cat.key] ?? cat.defaultValue;
    final value = v.label(s);
    // Для значения "Все" текст всегда чёрный (в тёмной теме — белый),
    // остальные значения — в цвете категории.
    final valueColor = v == PrivacyVisibility.everyone
        ? (isDark ? Colors.white : Colors.black87)
        : cat.color;
    return SettingsMenuRow(
      icon: cat.icon,
      iconColor: cat.color,
      title: cat.title(context),
      subtitle: cat.description(context),
      onTap: () => _showPicker(cat),
      showChevron: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: valueColor,
            ),
          ),
          const SizedBox(width: 5),
          Icon(
            CupertinoIcons.chevron_forward,
            size: 17,
            color: isDark ? Colors.white38 : Colors.black38,
          ),
        ],
      ),
    );
  }

  Widget _switchRow({
    required bool isDark,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SettingsMenuRow(
      icon: icon,
      iconColor: color,
      title: title,
      subtitle: subtitle,
      showChevron: false,
      trailing: CupertinoSwitch(
        value: value,
        onChanged: onChanged,
        activeTrackColor: color,
      ),
    );
  }

  Widget _actionRow({
    required bool isDark,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return SettingsMenuRow(
      icon: icon,
      iconColor: color,
      title: title,
      subtitle: subtitle,
      onTap: onTap,
    );
  }
}
