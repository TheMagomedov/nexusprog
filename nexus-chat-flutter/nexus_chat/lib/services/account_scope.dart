import 'package:flutter/foundation.dart';

/// Глобальный «контекст активного аккаунта». Singleton, который
/// держит текущий userId и нотифицирует подписчиков, когда он меняется.
///
/// Зачем: каждый провайдер/кеш должен сам решить, что делать на смену
/// аккаунта (перечитать настройки, очистить state, ...). Раньше это
/// разруливалось локально в `_AppEntry._onAuthChanged` — длинная цепочка
/// `setCurrentUser` через сервисы, легко забыть один. Тут всё в одной
/// точке: подписался — получил уведомление при смене.
class AccountScope extends ChangeNotifier {
  AccountScope._();
  static final AccountScope I = AccountScope._();

  String _userId = '';
  String get userId => _userId;
  bool get hasUser => _userId.isNotEmpty;

  /// Установить активного юзера. No-op если ничего не изменилось.
  /// Вызывайте ПЕРЕД операциями чтения per-user данных, чтобы listener'ы
  /// успели перенастроить кэши и UI получил консистентную картину.
  void setCurrentUser(String userId) {
    if (_userId == userId) return;
    debugPrint(
      '🪪 AccountScope: ${_userId.isEmpty ? "(none)" : _userId} → $userId',
    );
    _userId = userId;
    notifyListeners();
  }

  /// Сброс при logout-е последнего аккаунта. UI уйдёт на AuthScreen,
  /// но per-user префы должны очиститься от привязки в памяти —
  /// иначе следующий getter может неудачно прочитать чужой ключ.
  void clear() {
    if (_userId.isEmpty) return;
    debugPrint('🪪 AccountScope: cleared');
    _userId = '';
    notifyListeners();
  }
}
