import 'package:flutter_riverpod/flutter_riverpod.dart' as rp;

import '../services/auth_service.dart';

/// Адаптер: тот же AuthService (ChangeNotifier) — но видимый из Riverpod-кода.
///
/// Зачем: переход с Provider на Riverpod делается не «всё за раз», а
/// по экранам. Новые экраны/виджеты пишут на Riverpod, существующие
/// продолжают работать через `ChangeNotifierProvider` в main.dart.
///
/// Шаблон миграции:
///   final auth = ref.watch(authServiceProvider);
///   final me   = auth.currentUser;
///
/// `instance` пробрасывается из main.dart через override-init scope:
/// `ProviderScope(overrides: [authServiceProvider.overrideWithValue(...)])`.
/// До тех пор, пока override не выставлен, провайдер бросает —
/// это намеренно, чтобы случайно не создать второй AuthService.
final authServiceProvider = rp.Provider<AuthService>(
  (ref) => throw UnimplementedError(
    'authServiceProvider должен быть переопределён через ProviderScope.overrides',
  ),
);
