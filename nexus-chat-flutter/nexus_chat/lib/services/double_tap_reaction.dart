import 'user_scoped_prefs.dart';

/// Какую реакцию ставить по двойному тапу на сообщение.
/// Per-account: каждый юзер выбирает свою.
class DoubleTapReaction {
  static const _key = 'double_tap_reaction_emoji';
  static const String defaultEmoji = '❤️';

  /// Список доступных эмодзи (Telegram-аналогично).
  static const List<String> options = [
    '❤️',
    '👍',
    '🔥',
    '😂',
    '😮',
    '😢',
    '🙏',
    '👎',
  ];

  static Future<String> get() async {
    final prefs = await UserScopedPrefs.instance();
    final v = prefs.getString(_key);
    if (v != null && v.isNotEmpty) return v;
    return defaultEmoji;
  }

  static Future<void> set(String emoji) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(_key, emoji);
  }
}
