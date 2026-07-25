import 'package:flutter/material.dart';

import '../generated/l10n.dart';
import '../services/account_scope.dart';
import '../services/user_scoped_prefs.dart';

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
  final String title;
  final String description;
  final List<PrivacyVisibility> options;
  final PrivacyVisibility defaultValue;

  const _PrivacyCategory({
    required this.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.description,
    required this.options,
    required this.defaultValue,
  });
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
    icon: Icons.access_time_rounded,
    color: Colors.blue,
    title: 'Время посещения',
    description: 'Кто видит, когда вы были в сети',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'profile_photo',
    icon: Icons.account_circle_outlined,
    color: Colors.purple,
    title: 'Фото профиля',
    description: 'Кто видит ваш аватар',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'bio',
    icon: Icons.info_outline_rounded,
    color: Colors.teal,
    title: 'О себе',
    description: 'Кто видит описание профиля',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'status',
    icon: Icons.emoji_emotions_outlined,
    color: Colors.orange,
    title: 'Статус',
    description: 'Кто видит ваш статус',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'calls',
    icon: Icons.call_rounded,
    color: Colors.green,
    title: 'Звонки',
    description: 'Кто может вам звонить',
    options: _allOptions,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'groups',
    icon: Icons.group_outlined,
    color: Colors.indigo,
    title: 'Группы и чаты',
    description: 'Кто может добавлять вас в группы',
    options: _everyoneOrContacts,
    defaultValue: PrivacyVisibility.everyone,
  ),
  _PrivacyCategory(
    key: 'read_receipts',
    icon: Icons.done_all_rounded,
    color: Colors.cyan,
    title: 'Отчёты о прочтении',
    description: 'Показывать ли двойные галочки прочтения',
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
    final prefs = await UserScopedPrefs.instance();
    for (final cat in _categories) {
      final raw = prefs.getString(PrivacyScreen.prefKey(cat.key));
      _values[cat.key] = raw != null
          ? PrivacyVisibility.fromKey(raw)
          : cat.defaultValue;
    }
    _blockUnknown = prefs.getBool('privacy_block_unknown') ?? false;
    _hideMyOnline = prefs.getBool('privacy_hide_my_online') ?? false;
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _setValue(_PrivacyCategory cat, PrivacyVisibility v) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(PrivacyScreen.prefKey(cat.key), v.prefKey);
    if (mounted) setState(() => _values[cat.key] = v);
  }

  Future<void> _setSwitch(String key, bool value) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool('privacy_$key', value);
    if (mounted) {
      setState(() {
        if (key == 'block_unknown') _blockUnknown = value;
        if (key == 'hide_my_online') _hideMyOnline = value;
      });
    }
  }

  void _showPicker(_PrivacyCategory cat) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = S.of(context);
    final current = _values[cat.key] ?? cat.defaultValue;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.withAlpha(100),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    cat.title,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    cat.description,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),
              ),
              for (final opt in cat.options)
                ListTile(
                  leading: Icon(
                    _iconFor(opt),
                    color: opt == current
                        ? cat.color
                        : (isDark ? Colors.white54 : Colors.black54),
                  ),
                  title: Text(
                    opt.label(s),
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black87,
                      fontWeight: opt == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                  trailing: opt == current
                      ? Icon(Icons.check_rounded, color: cat.color)
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    _setValue(cat, opt);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconFor(PrivacyVisibility v) => switch (v) {
    PrivacyVisibility.everyone => Icons.public_rounded,
    PrivacyVisibility.contacts => Icons.contacts_rounded,
    PrivacyVisibility.nobody => Icons.lock_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = S.of(context);
    final bg = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);
    final cardBg = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Text(
          s.privacy,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                  child: Text(
                    'Управляйте, кто видит ваши данные и как с вами связываются.',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),

                _sectionLabel('ВИДИМОСТЬ ПРОФИЛЯ', isDark),
                _card(cardBg, isDark, [
                  for (final cat in _categories.take(4))
                    _categoryRow(cat, isDark, s),
                ]),
                const SizedBox(height: 18),

                _sectionLabel('ОБЩЕНИЕ', isDark),
                _card(cardBg, isDark, [
                  for (final cat in _categories.skip(4).take(2))
                    _categoryRow(cat, isDark, s),
                ]),
                const SizedBox(height: 18),

                _sectionLabel('СООБЩЕНИЯ', isDark),
                _card(cardBg, isDark, [
                  _categoryRow(_categories.last, isDark, s),
                  _divider(isDark),
                  _switchRow(
                    isDark: isDark,
                    icon: Icons.visibility_off_rounded,
                    color: Colors.deepPurple,
                    title: 'Скрывать мой статус «в сети»',
                    subtitle: 'Никто не увидит, что вы сейчас в сети',
                    value: _hideMyOnline,
                    onChanged: (v) => _setSwitch('hide_my_online', v),
                  ),
                ]),
                const SizedBox(height: 18),

                _sectionLabel('БЕЗОПАСНОСТЬ', isDark),
                _card(cardBg, isDark, [
                  _switchRow(
                    isDark: isDark,
                    icon: Icons.shield_rounded,
                    color: Colors.red,
                    title: 'Блокировать неизвестных',
                    subtitle: 'Сообщения от незнакомцев попадают в архив',
                    value: _blockUnknown,
                    onChanged: (v) => _setSwitch('block_unknown', v),
                  ),
                  _divider(isDark),
                  _actionRow(
                    isDark: isDark,
                    icon: Icons.block_rounded,
                    color: Colors.red,
                    title: 'Чёрный список',
                    subtitle: 'Управление заблокированными пользователями',
                    onTap: () => _showSnack('Раздел в разработке'),
                  ),
                  _divider(isDark),
                  _actionRow(
                    isDark: isDark,
                    icon: Icons.refresh_rounded,
                    color: Colors.grey,
                    title: 'Сбросить настройки',
                    subtitle: 'Вернуть значения по умолчанию',
                    onTap: _confirmReset,
                  ),
                ]),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(
                    'Изменения применяются локально на этом устройстве и синхронизируются после поддержки на сервере.',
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1C1C1E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Сбросить?'),
        content: const Text(
          'Все настройки конфиденциальности вернутся к значениям по умолчанию.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сбросить'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final prefs = await UserScopedPrefs.instance();
    for (final cat in _categories) {
      await prefs.remove(PrivacyScreen.prefKey(cat.key));
    }
    await prefs.remove('privacy_block_unknown');
    await prefs.remove('privacy_hide_my_online');
    await _load();
    if (mounted) _showSnack('Настройки сброшены');
  }

  // ── helpers ───────────────────────────────────────────────

  Widget _sectionLabel(String label, bool isDark) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.2,
        color: isDark ? Colors.white38 : Colors.black38,
      ),
    ),
  );

  Widget _card(Color bg, bool isDark, List<Widget> children) => Container(
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: isDark ? Colors.black26 : Colors.black.withAlpha(10),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          children[i],
          if (i < children.length - 1 && children[i + 1] is! Divider)
            _divider(isDark),
        ],
      ],
    ),
  );

  Widget _divider(bool isDark) => Divider(
    height: 0,
    thickness: 0.5,
    indent: 58,
    color: isDark ? Colors.white.withAlpha(12) : Colors.black.withAlpha(12),
  );

  Widget _categoryRow(_PrivacyCategory cat, bool isDark, S s) {
    final v = _values[cat.key] ?? cat.defaultValue;
    final value = v.label(s);
    // Для значения "Все" текст всегда чёрный (в тёмной теме — белый),
    // остальные значения — в цвете категории.
    final valueColor = v == PrivacyVisibility.everyone
        ? (isDark ? Colors.white : Colors.black87)
        : cat.color;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _showPicker(cat),
        borderRadius: BorderRadius.circular(16),
        splashColor: cat.color.withAlpha(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: cat.color.withAlpha(25),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(cat.icon, color: cat.color, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cat.title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      cat.description,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white38 : Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 8, right: 4),
                child: Text(
                  value,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                  ),
                ),
              ),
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

  Widget _switchRow({
    required bool isDark,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withAlpha(25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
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
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.white38 : Colors.black45,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: color,
            activeTrackColor: color.withAlpha(80),
            inactiveThumbColor: Colors.white,
          ),
        ],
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        splashColor: color.withAlpha(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: color.withAlpha(25),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 20),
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
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white38 : Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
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
