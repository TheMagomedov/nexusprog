import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// Обёртка над SharedPreferences, автоматически добавляющая суффикс
/// `_<userId>` к каждому ключу. Это позволяет хранить настройки и кеши
/// каждого аккаунта изолированно: при переключении ничего не утекает,
/// при возврате — старое состояние снова на месте.
///
/// Использование:
///   final prefs = await UserScopedPrefs.instance();
///   await prefs.setBool('notifications', true);   // → 'notifications_uid'
///
/// Если активного аккаунта нет (logout до первого логина), читаем/пишем
/// в неscoped ключ — это нужно для редких случаев типа `power_saving`,
/// который применяется ДО логина.
class UserScopedPrefs {
  UserScopedPrefs._(this._raw);
  final SharedPreferences _raw;

  static UserScopedPrefs? _cached;

  /// Lazy-getter. SharedPreferences.getInstance() сам кэширует,
  /// но хранить нашу обёртку отдельно дешевле, чем создавать новый
  /// объект на каждый вызов.
  static Future<UserScopedPrefs> instance() async {
    final cached = _cached;
    if (cached != null) return cached;
    final raw = await SharedPreferences.getInstance();
    final wrapper = UserScopedPrefs._(raw);
    _cached = wrapper;
    return wrapper;
  }

  String _key(String key) {
    final uid = AccountScope.I.userId;
    if (uid.isEmpty) return key; // pre-login / single-user fallback
    return '${key}_$uid';
  }

  // ── Read ───────────────────────────────────────────────────────────
  String? getString(String key) => _raw.getString(_key(key));
  bool? getBool(String key) => _raw.getBool(_key(key));
  int? getInt(String key) => _raw.getInt(_key(key));
  double? getDouble(String key) => _raw.getDouble(_key(key));
  List<String>? getStringList(String key) => _raw.getStringList(_key(key));

  // ── Write ──────────────────────────────────────────────────────────
  Future<bool> setString(String key, String value) =>
      _raw.setString(_key(key), value);
  Future<bool> setBool(String key, bool value) =>
      _raw.setBool(_key(key), value);
  Future<bool> setInt(String key, int value) => _raw.setInt(_key(key), value);
  Future<bool> setDouble(String key, double value) =>
      _raw.setDouble(_key(key), value);
  Future<bool> setStringList(String key, List<String> value) =>
      _raw.setStringList(_key(key), value);

  Future<bool> remove(String key) => _raw.remove(_key(key));

  /// Сырые SharedPreferences — для крайне редких случаев, когда нужны
  /// неscoped ключи (например устройство-wide флаги). Старайтесь
  /// предпочитать scoped-методы, иначе данные снова потекут между
  /// аккаунтами.
  SharedPreferences get raw => _raw;
}
