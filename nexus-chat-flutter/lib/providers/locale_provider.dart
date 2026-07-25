import 'package:flutter/material.dart';

import '../services/account_scope.dart';
import '../services/user_scoped_prefs.dart';

class LocaleProvider extends ChangeNotifier {
  Locale _locale = const Locale('ru');

  Locale get locale => _locale;

  LocaleProvider() {
    _loadLocale();
    // Локаль — per-account: при переключении подтягиваем язык,
    // который выбрал именно этот пользователь.
    AccountScope.I.addListener(_loadLocale);
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_loadLocale);
    super.dispose();
  }

  Future<void> _loadLocale() async {
    final prefs = await UserScopedPrefs.instance();
    final saved = prefs.getString('language');
    final guest = AccountScope.I.hasUser
        ? prefs.raw.getString('language')
        : null;
    final langCode = saved ?? guest ?? 'ru';
    _locale = Locale(langCode);
    if (AccountScope.I.hasUser && saved == null && guest != null) {
      await prefs.setString('language', guest);
    }
    notifyListeners();
  }

  Future<void> setLocale(Locale newLocale) async {
    _locale = newLocale;
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString('language', newLocale.languageCode);
    notifyListeners();
  }
}
