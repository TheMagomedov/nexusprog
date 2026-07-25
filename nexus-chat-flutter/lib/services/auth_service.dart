import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import '../features/one_time_recorded_notes/integration/one_time_recorded_note_host.dart';
import 'account_scope.dart';
import 'api_client.dart';
import 'api_config.dart';
import 'push_service.dart';
import 'secure_storage_service.dart';
import 'voip_push_service.dart';
import 'web_auth_storage_cleanup.dart';
import 'websocket_service.dart';

class AuthService extends ChangeNotifier {
  static const Duration _authRequestTimeout = Duration(seconds: 20);
  static const String _explicitLogoutGuardKey = 'auth_explicit_logout_v1';
  static const List<String> _legacyProfilePrefKeys = [
    'user_id',
    'email',
    'username',
    'display_name',
    'avatar_url',
  ];

  User? _currentUser;
  bool _isLoading = true;
  String? _accessToken;
  String? _tempToken;
  PendingAuthChallenge? _pendingAuthChallenge;

  /// Последняя ошибка автоматического входа — показывается на AuthScreen
  /// баннером, чтобы пользователь знал почему его «выкинуло» обратно.
  String? _lastLoginError;

  User? get currentUser => _currentUser;
  bool get isLoading => _isLoading;
  String? get accessToken => _accessToken;
  String? get lastLoginError => _lastLoginError;
  PendingAuthChallenge? get pendingAuthChallenge => _pendingAuthChallenge;

  Future<bool> ensureUserLoaded() async {
    if (await _consumeExplicitLogoutGuard()) return false;

    await _loadPendingAuthChallenge();
    if (_pendingAuthChallenge != null) return false;
    if (_currentUser != null) return true;

    StoredAccount? activeAccount;
    try {
      _accessToken ??= await SecureStorageService.getAccessToken();
      final activeAccountId = await SecureStorageService.getActiveAccountId();
      activeAccount = activeAccountId == null
          ? null
          : await SecureStorageService.findAccount(activeAccountId);

      if ((_accessToken == null || _accessToken!.isEmpty) &&
          activeAccount != null) {
        await _activateStoredAccount(activeAccount);
      }

      if (_accessToken == null || _accessToken!.isEmpty) return false;

      await loadUserProfile();
      return _currentUser != null;
    } catch (e) {
      debugPrint('⚠️ ensureUserLoaded: $e');
      if (_isAuthInvalidError(e)) {
        await logout();
        return false;
      }
      if (activeAccount != null) {
        await _activateStoredAccount(activeAccount);
        return _currentUser != null;
      }
      if (await _restoreLegacyProfileSnapshot()) {
        return true;
      }
      return false;
    }
  }

  void clearLastLoginError() {
    if (_lastLoginError != null) {
      _lastLoginError = null;
      notifyListeners();
    }
  }

  Future<void> clearPendingAuthChallenge() async {
    _pendingAuthChallenge = null;
    await SecureStorageService.clearPendingAuthChallenge();
    notifyListeners();
  }

  Future<bool> _consumeExplicitLogoutGuard() async {
    final prefs = await SharedPreferences.getInstance();
    final prefsGuard = prefs.getBool(_explicitLogoutGuardKey) == true;
    final webGuard = kIsWeb ? await consumeWebExplicitLogoutGuard() : false;
    if (!prefsGuard && !webGuard) return false;

    if (kIsWeb) {
      await _forceClearWebAuthState();
    } else {
      await SecureStorageService.clearTokens();
      await SecureStorageService.clearActiveAccountId();
      await SecureStorageService.clearPendingAuthChallenge();
    }
    for (final key in _legacyProfilePrefKeys) {
      await prefs.remove(key);
    }
    await prefs.remove(_explicitLogoutGuardKey);

    _accessToken = null;
    _currentUser = null;
    _tempToken = null;
    _pendingAuthChallenge = null;
    AccountScope.I.clear();
    return true;
  }

  Future<void> _markExplicitLogoutGuard() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_explicitLogoutGuardKey, true);
    if (kIsWeb) {
      await markWebExplicitLogoutGuard();
    }
  }

  Future<void> _clearExplicitLogoutGuard() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_explicitLogoutGuardKey);
    if (kIsWeb) {
      await clearWebExplicitLogoutGuard();
    }
  }

  Future<void> _forceClearWebAuthState() async {
    await clearWebAuthStorageArtifacts();
    await SecureStorageService.clearAuthState();
    await clearWebAuthStorageArtifacts();
    final access = await SecureStorageService.getAccessToken();
    final refresh = await SecureStorageService.getRefreshToken();
    final activeAccountId = await SecureStorageService.getActiveAccountId();
    final accounts = await SecureStorageService.getAccounts();
    final stillHasAuthState =
        (access?.isNotEmpty ?? false) ||
        (refresh?.isNotEmpty ?? false) ||
        (activeAccountId?.isNotEmpty ?? false) ||
        accounts.isNotEmpty;
    if (stillHasAuthState) {
      debugPrint('⚠️ web logout storage still had auth state; clearing again');
      await SecureStorageService.clearAuthState();
    }
  }

  Future<void> _loadPendingAuthChallenge() async {
    _pendingAuthChallenge =
        await SecureStorageService.getPendingAuthChallenge();
  }

  String _userScopedKey(String userId, String key) => '${key}_$userId';

  Future<void> _writeProfilePrefs(User user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_id', user.id);
    await prefs.setString('email', user.email);
    await prefs.setString('username', user.username);
    await prefs.setString('display_name', user.displayName);
    final avatar = user.avatarUrl;
    if (avatar != null && avatar.isNotEmpty) {
      await prefs.setString('avatar_url', avatar);
      await prefs.setString(_userScopedKey(user.id, 'avatar_url'), avatar);
    } else {
      await prefs.remove('avatar_url');
    }
  }

  Future<void> _writeAvatarPrefs(String avatarUrl) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('avatar_url', avatarUrl);
    final user = _currentUser;
    if (user != null) {
      await prefs.setString(_userScopedKey(user.id, 'avatar_url'), avatarUrl);
    }
  }

  AuthService() {
    _loadUser();
  }

  void _restoreStoredAccountSnapshot(StoredAccount account) {
    _accessToken = account.accessToken;
    _tempToken = null;
    _pendingAuthChallenge = null;
    _isLoading = false;
    AccountScope.I.setCurrentUser(account.userId);
    _currentUser = User(
      id: account.userId,
      username: account.username ?? '',
      displayName: account.displayName ?? '',
      avatarUrl: account.avatarUrl,
      email: account.email ?? '',
      bio: account.bio,
      status: account.status,
    );
  }

  Future<bool> _restoreLegacyProfileSnapshot() async {
    try {
      final token = _accessToken ?? await SecureStorageService.getAccessToken();
      if (token == null || token.isEmpty) return false;

      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('user_id')?.trim() ?? '';
      if (userId.isEmpty) return false;
      final username = prefs.getString('username')?.trim() ?? '';
      final displayName = prefs.getString('display_name')?.trim() ?? '';
      final avatarUrl = prefs.getString('avatar_url')?.trim();

      _accessToken = token;
      _tempToken = null;
      _pendingAuthChallenge = null;
      _isLoading = false;
      AccountScope.I.setCurrentUser(userId);
      _currentUser = User(
        id: userId,
        email: prefs.getString('email')?.trim() ?? '',
        username: username,
        displayName: displayName.isNotEmpty ? displayName : username,
        avatarUrl: avatarUrl == null || avatarUrl.isEmpty ? null : avatarUrl,
      );
      await _persistCurrentAccount();
      return true;
    } catch (e) {
      debugPrint('⚠️ legacy profile restore failed: $e');
      return false;
    }
  }

  Future<void> _refreshStoredAccountProfile({
    required String? activeAccountId,
    required StoredAccount? fallbackAccount,
  }) async {
    if (_accessToken == null || _accessToken!.isEmpty) return;
    try {
      await loadUserProfile();
      await _persistCurrentAccount();
    } catch (e) {
      debugPrint('⚠️ background profile refresh failed: $e');
      if (_isAuthInvalidError(e)) {
        StoredAccount? next;
        if (activeAccountId != null && activeAccountId.isNotEmpty) {
          next = await SecureStorageService.removeAccount(activeAccountId);
        }
        if (next != null) {
          await switchAccount(next.userId, persistPrevious: false);
        } else {
          await logout();
        }
        return;
      }
      if (_currentUser == null && fallbackAccount != null) {
        _restoreStoredAccountSnapshot(fallbackAccount);
        notifyListeners();
      }
    }
  }

  Future<void> _loadUser() async {
    try {
      if (await _consumeExplicitLogoutGuard()) return;

      await _loadPendingAuthChallenge();
      if (_pendingAuthChallenge != null) {
        _accessToken = null;
        _currentUser = null;
        return;
      }

      _accessToken = await SecureStorageService.getAccessToken();
      final activeAccountId = await SecureStorageService.getActiveAccountId();
      final activeAccount = activeAccountId == null
          ? null
          : await SecureStorageService.findAccount(activeAccountId);

      if ((_accessToken == null || _accessToken!.isEmpty) &&
          activeAccount != null) {
        _accessToken = activeAccount.accessToken;
        await SecureStorageService.saveTokens(
          activeAccount.accessToken,
          activeAccount.refreshToken,
        );
      }

      if (_accessToken != null &&
          _accessToken!.isNotEmpty &&
          activeAccount != null) {
        _restoreStoredAccountSnapshot(activeAccount);
        unawaited(
          _refreshStoredAccountProfile(
            activeAccountId: activeAccountId,
            fallbackAccount: activeAccount,
          ),
        );
        return;
      }

      // Older installations may have a valid token and profile snapshot but
      // no multi-account record yet. Restore that snapshot before touching the
      // network, then refresh `/users/me` in the background. This keeps the
      // profile and offline chats usable on a force-quit launch in airplane
      // mode and migrates the snapshot to StoredAccount at the same time.
      if (_accessToken != null &&
          _accessToken!.isNotEmpty &&
          activeAccount == null &&
          await _restoreLegacyProfileSnapshot()) {
        final restoredId = _currentUser?.id;
        final restoredAccount = restoredId == null
            ? null
            : await SecureStorageService.findAccount(restoredId);
        unawaited(
          _refreshStoredAccountProfile(
            activeAccountId: restoredId,
            fallbackAccount: restoredAccount,
          ),
        );
        return;
      }

      if (_accessToken != null) {
        try {
          await loadUserProfile();
        } catch (e) {
          debugPrint('⚠️ Ошибка загрузки профиля: $e');
          // Чистим токен ТОЛЬКО если сервер явно сказал что он невалиден (401/403).
          // Сетевые / временные ошибки — оставляем токен, при следующем запуске
          // попробуем ещё раз. Иначе один недоступный сервер = разлогин.
          final msg = e.toString();
          final tokenInvalid = msg.contains('401') || msg.contains('403');
          if (tokenInvalid) {
            StoredAccount? next;
            if (activeAccountId != null && activeAccountId.isNotEmpty) {
              next = await SecureStorageService.removeAccount(activeAccountId);
            }
            if (next != null) {
              await switchAccount(next.userId, persistPrevious: false);
            } else {
              await logout();
            }
          } else {
            // Сетевые ошибки не должны разлогинивать. Если аккаунт сохранён,
            // показываем его cached-профиль и дадим сети восстановиться позже.
            if (activeAccount != null) {
              await _activateStoredAccount(activeAccount, notify: false);
            } else if (await _restoreLegacyProfileSnapshot()) {
              // Restored enough local state to keep chats/messages available
              // until the network profile refresh succeeds.
            } else {
              _currentUser = null;
            }
          }
        }
      }
    } catch (e, st) {
      debugPrint('⚠️ _loadUser failed: $e\n$st');
      _currentUser = null;
      _accessToken = null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ─────────────────────────────────────────
  // Утилита: показать SnackBar с ошибкой
  // ─────────────────────────────────────────
  static void showError(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message, style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
        backgroundColor: const Color(0xFFD32F2F),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  // ─────────────────────────────────────────
  // Отправка кода подтверждения
  // ─────────────────────────────────────────
  Future<void> sendCode(String email, {bool isLogin = false}) async {
    final cleanEmail = email.trim().toLowerCase();
    try {
      final response = await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/send-code'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'email': cleanEmail, 'is_login': isLogin}),
          )
          .timeout(_authRequestTimeout);
      debugPrint('📡 sendCode [${response.statusCode}]');
      switch (response.statusCode) {
        case 200:
          var ttlSeconds = 300;
          try {
            final data = jsonDecode(response.body);
            final rawTtl = data is Map ? data['ttl'] : null;
            if (rawTtl is num) ttlSeconds = rawTtl.toInt();
          } catch (_) {}
          final ttl = Duration(seconds: ttlSeconds.clamp(30, 3600).toInt());
          _pendingAuthChallenge = PendingAuthChallenge(
            email: cleanEmail,
            isLogin: isLogin,
            expiresAt: DateTime.now().add(ttl),
          );
          try {
            await SecureStorageService.savePendingAuthChallenge(
              cleanEmail,
              isLogin: isLogin,
              ttl: ttl,
            );
            await _loadPendingAuthChallenge();
          } catch (e) {
            debugPrint('⚠️ pending auth storage skipped: $e');
          }
          notifyListeners();
          return;
        case 404:
          throw Exception('Пользователь с таким email не найден');
        case 403:
          throw Exception('Аккаунт заблокирован');
        case 409:
          throw Exception('Email уже зарегистрирован');
        default:
          final body = _parseError(response.body);
          throw Exception(
            body ?? 'Ошибка отправки кода (${response.statusCode})',
          );
      }
    } on TimeoutException {
      throw Exception('Сервер не ответил вовремя');
    } on http.ClientException {
      throw Exception('Ошибка соединения с сервером');
    }
  }

  // ─────────────────────────────────────────
  // Проверка кода
  // ─────────────────────────────────────────
  Future<Map<String, dynamic>> verifyCode(String email, String code) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanCode = code.trim().replaceAll(RegExp(r'[\u0000-\u001F]'), '');
    try {
      final response = await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/verify-code'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': cleanEmail,
              'code': cleanCode,
              'device_name': await PushService.instance.deviceName(),
              'device_type': PushService.instance.deviceType,
            }),
          )
          .timeout(_authRequestTimeout);
      debugPrint('📡 verifyCode [${response.statusCode}]');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        _pendingAuthChallenge = null;
        await SecureStorageService.clearPendingAuthChallenge();
        final isNew = (data['is_new'] as bool?) ?? true;
        // ВАЖНО: для существующего пользователя берём именно access_token.
        // Сервер дублирует его в temp_token для обратной совместимости,
        // но логически у access и temp разные роли.
        final token = isNew
            ? (data['temp_token'] as String? ?? data['access_token'] as String?)
            : (data['access_token'] as String? ??
                  data['temp_token'] as String?);
        if (token == null) throw Exception('Сервер не вернул токен');
        if (!isNew) {
          _accessToken = token;
          final refreshToken = data['refresh_token'] as String? ?? '';
          await _clearExplicitLogoutGuard();
          await SecureStorageService.saveTokens(_accessToken!, refreshToken);
          _tempToken = null;
          // ── Robust load profile с retry ───────────────────────
          // Свежий токен иногда не успевает «прижиться» в blacklist-Redis,
          // первый запрос /users/me может вернуть 401. Дадим ему второй
          // шанс через 800 мс — обычно этого хватает.
          Object? loadErr;
          for (var attempt = 1; attempt <= 2; attempt++) {
            try {
              await loadUserProfile();
              loadErr = null;
              break;
            } catch (e) {
              loadErr = e;
              debugPrint('⚠️ loadUserProfile попытка $attempt: $e');
              if (attempt < 2) {
                await Future<void>.delayed(const Duration(milliseconds: 800));
              }
            }
          }
          if (loadErr != null) {
            _accessToken = null;
            await SecureStorageService.clearTokens();
            _lastLoginError = loadErr.toString().replaceFirst(
              'Exception: ',
              '',
            );
            notifyListeners();
            throw loadErr;
          }
          // Удалось войти — чистим прошлую ошибку, если была.
          _lastLoginError = null;
          // Сохраняем аккаунт в multi-account списке (для переключения).
          try {
            await _persistCurrentAccount();
          } catch (e) {
            debugPrint('⚠️ _persistCurrentAccount: $e');
          }
          // WS-реконнект — не критическая операция.
          try {
            unawaited(WebSocketService.reconnect());
          } catch (e) {
            debugPrint('⚠️ WS reconnect after login failed: $e');
          }
        } else {
          _tempToken = token;
        }
        return {
          'temp_token': token,
          'user_id': data['user_id'],
          'is_new': isNew,
        };
      } else if (response.statusCode == 400) {
        throw Exception('Неверный или истекший код подтверждения');
      } else {
        final body = _parseError(response.body);
        throw Exception(
          body ?? 'Ошибка проверки кода (${response.statusCode})',
        );
      }
    } on TimeoutException {
      throw Exception('Сервер не ответил вовремя');
    } on http.ClientException {
      throw Exception('Ошибка соединения с сервером');
    }
  }

  void setTempToken(String token) => _tempToken = token;

  Future<void> completeTokenLogin({
    required String accessToken,
    required String refreshToken,
  }) async {
    final access = accessToken.trim();
    final refresh = refreshToken.trim();
    if (access.isEmpty || refresh.isEmpty) {
      throw Exception('Invalid login token');
    }

    _accessToken = access;
    _tempToken = null;
    _pendingAuthChallenge = null;
    _isLoading = false;
    await SecureStorageService.clearPendingAuthChallenge();
    await _clearExplicitLogoutGuard();
    await SecureStorageService.saveTokens(access, refresh);

    try {
      await loadUserProfile();
      _lastLoginError = null;
      await _persistCurrentAccount();
      unawaited(WebSocketService.reconnect());
      notifyListeners();
    } catch (e) {
      _accessToken = null;
      _currentUser = null;
      await SecureStorageService.clearTokens();
      notifyListeners();
      rethrow;
    }
  }

  // ─────────────────────────────────────────
  // Установка профиля (регистрация)
  // ─────────────────────────────────────────
  Future<void> setProfile(String username, String displayName) async {
    if (_tempToken == null) throw Exception('Отсутствует temp_token');
    try {
      final response = await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/set-profile'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $_tempToken',
            },
            body: jsonEncode({
              'temp_token': _tempToken,
              'username': username.trim().toLowerCase(),
              'display_name': displayName.trim(),
              'device_name': await PushService.instance.deviceName(),
              'device_type': PushService.instance.deviceType,
            }),
          )
          .timeout(_authRequestTimeout);
      if (response.statusCode == 409) {
        throw Exception('Этот username уже занят');
      } else if (response.statusCode != 200) {
        final body = _parseError(response.body);
        throw Exception(
          body ?? 'Ошибка сохранения профиля (${response.statusCode})',
        );
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final token =
          data['access_token'] as String? ?? data['temp_token'] as String?;
      if (token == null) throw Exception('Сервер не вернул токен');
      _accessToken = token;
      final refreshToken = data['refresh_token'] as String? ?? '';
      await _clearExplicitLogoutGuard();
      await SecureStorageService.saveTokens(_accessToken!, refreshToken);
      _tempToken = null;
      try {
        await loadUserProfile();
      } catch (e) {
        // Откатываем токен — иначе будет «полу-залогиненное» состояние:
        // _accessToken есть, но _currentUser == null, и при возврате
        // назад экран показывает AuthScreen без объяснений.
        _accessToken = null;
        await SecureStorageService.clearTokens();
        rethrow;
      }
      try {
        await _persistCurrentAccount();
      } catch (e) {
        debugPrint('⚠️ _persistCurrentAccount: $e');
      }
      try {
        unawaited(WebSocketService.reconnect());
      } catch (e) {
        debugPrint('⚠️ WS reconnect after setProfile failed: $e');
      }
    } on TimeoutException {
      throw Exception('Сервер не ответил вовремя');
    } on http.ClientException {
      throw Exception('Ошибка соединения с сервером');
    }
  }

  // ─────────────────────────────────────────
  // Загрузка профиля
  // ─────────────────────────────────────────
  Future<void> loadUserProfile() async {
    if (_accessToken == null) return;
    try {
      final response = await ApiClient.I.dio.get<dynamic>('/users/me');
      debugPrint('👤 GET /users/me [${response.statusCode}]');
      if (response.statusCode == 200 && response.data is Map) {
        final userData = (response.data as Map).cast<String, dynamic>();
        _currentUser = User.fromJson(userData);
        AccountScope.I.setCurrentUser(_currentUser!.id);
        await _writeProfilePrefs(_currentUser!);
        final prefs = await SharedPreferences.getInstance();
        if (_currentUser!.avatarUrl != null) {
          await prefs.setString('avatar_url', _currentUser!.avatarUrl!);
        } else {
          // Сервер не вернул аватарку — используем кешированную (локальный fallback)
          final cached = prefs.getString('__disabled_avatar_cache__');
          if (cached != null && cached.isNotEmpty) {
            _currentUser = _currentUser!.copyWith(avatarUrl: cached);
          }
        }
        notifyListeners();
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        // НЕ делаем тихий logout — иначе после успешной верификации кода
        // пользователя «выкидывает» на экран входа без объяснений.
        // Бросаем понятную ошибку, чтобы вызывающий код мог её показать.
        throw Exception('Сессия недействительна (${response.statusCode})');
      } else {
        throw Exception('Ошибка загрузки профиля (${response.statusCode})');
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionError) {
        throw Exception('Нет подключения к интернету');
      }
      throw Exception('Ошибка соединения с сервером');
    }
  }

  // ─────────────────────────────────────────
  // Обновление пользователя локально
  // ─────────────────────────────────────────
  Future<void> updateUser(User user) async {
    _currentUser = user;
    await _writeProfilePrefs(user);
    await _persistCurrentAccount();
    notifyListeners();
  }

  // ─────────────────────────────────────────
  // Обновление профиля (bio, status, etc.)
  // ─────────────────────────────────────────
  Future<void> patchMe(Map<String, dynamic> data) async {
    if (_accessToken == null) throw Exception('Не авторизован');
    try {
      final response = await ApiClient.I.dio.patch<dynamic>(
        '/users/me',
        data: data,
        options: Options(contentType: Headers.jsonContentType),
      );
      if (response.statusCode != 200 || response.data is! Map) {
        throw Exception('Ошибка обновления профиля: ${response.data}');
      }
      final updated = User.fromJson(
        (response.data as Map).cast<String, dynamic>(),
      );
      _currentUser = updated;
      await _writeProfilePrefs(updated);
      await _persistCurrentAccount();
      notifyListeners();
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionError) {
        throw Exception('Нет подключения к интернету');
      }
      throw Exception('Ошибка соединения с сервером');
    }
  }

  // ─────────────────────────────────────────
  // Обновление username
  // ─────────────────────────────────────────
  Future<void> updateUsername(String newUsername) async {
    if (_accessToken == null) throw Exception('Не авторизован');
    final clean = newUsername.trim().toLowerCase();
    try {
      final response = await ApiClient.I.dio.patch<dynamic>(
        '/users/me',
        data: {'username': clean},
        options: Options(contentType: Headers.jsonContentType),
      );
      if (response.statusCode == 409) {
        throw Exception('Username уже занят');
      } else if (response.statusCode != 200) {
        throw Exception('Ошибка обновления username: ${response.data}');
      }
      _currentUser = _currentUser!.copyWith(username: clean);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('username', clean);
      await _persistCurrentAccount();
      notifyListeners();
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionError) {
        throw Exception('Нет подключения к интернету');
      }
      throw Exception('Ошибка соединения с сервером');
    }
  }

  // ─────────────────────────────────────────
  // Загрузка аватарки на сервер (multipart)
  // ─────────────────────────────────────────
  Future<String?> uploadAvatar(dynamic imageFile) async {
    if (_accessToken == null || _currentUser == null) return null;
    try {
      // Аватарки сжимаем агрессивно — сервер всё равно генерит
      // 256/64/32-px превью, держать в S3 8-мегапиксельную фотку незачем.
      final ext = imageFile.path.split('.').last.toLowerCase();
      final mimeType = switch (ext) {
        'png' => MediaType('image', 'png'),
        'webp' => MediaType('image', 'webp'),
        'gif' => MediaType('image', 'gif'),
        _ => MediaType('image', 'jpeg'),
      };
      final filename = imageFile.path.split('/').last;
      final form = FormData.fromMap({
        'file': await MultipartFile.fromFile(
          imageFile.path,
          filename: filename,
          contentType: mimeType,
        ),
      });
      final response = await ApiClient.I.dio.post<dynamic>(
        '/files/avatar',
        data: form,
        options: Options(
          sendTimeout: const Duration(seconds: 45),
          receiveTimeout: const Duration(seconds: 45),
        ),
      );
      debugPrint('📤 uploadAvatar [${response.statusCode}]: ${response.data}');

      if ((response.statusCode == 200 || response.statusCode == 201) &&
          response.data is Map) {
        final data = (response.data as Map).cast<String, dynamic>();
        final rawPhoto = data['photo'];
        final photo = rawPhoto is Map ? rawPhoto.cast<String, dynamic>() : null;
        final rawAvatarUrl =
            data['avatar_url']?.toString() ??
            data['avatarUrl']?.toString() ??
            data['url']?.toString() ??
            photo?['avatar_url']?.toString() ??
            photo?['avatarUrl']?.toString() ??
            photo?['url']?.toString();
        var newAvatarUrl = ApiConfig.absoluteUrl(rawAvatarUrl);
        if (newAvatarUrl != null && newAvatarUrl.isNotEmpty) {
          // Cache-busting: если сервер вернул тот же путь, у CachedNetworkImage
          // ключ совпадёт со старым → покажется устаревшая аватарка.
          final sep = newAvatarUrl.contains('?') ? '&' : '?';
          newAvatarUrl =
              '$newAvatarUrl${sep}v=${DateTime.now().millisecondsSinceEpoch}';
          _currentUser = _currentUser!.copyWith(avatarUrl: newAvatarUrl);
          await _writeAvatarPrefs(newAvatarUrl);
          await _persistCurrentAccount();
          notifyListeners();
          return newAvatarUrl;
        }
      } else {
        debugPrint('⚠️ uploadAvatar: сервер вернул ${response.statusCode}');
      }
    } on DioException catch (e) {
      final data = e.response?.data;
      final map = data is Map ? data.cast<String, dynamic>() : null;
      if (e.response?.statusCode == 403 &&
          map?['code']?.toString() == 'subscription_required' &&
          map?['feature']?.toString() == 'animated_avatar') {
        throw Exception('Анимированный аватар доступен в Nexus Plus');
      }
      if (e.type == DioExceptionType.connectionError) {
        throw Exception('Нет подключения к интернету');
      }
      debugPrint('⚠️ uploadAvatar error: $e — fallback to local');
    } catch (e) {
      debugPrint('⚠️ uploadAvatar error: $e — fallback to local');
    }
    return await saveAvatarLocally(imageFile);
  }

  // ─────────────────────────────────────────
  // Сохранение аватарки локально (fallback)
  // ─────────────────────────────────────────
  Future<String?> saveAvatarLocally(dynamic imageFile) async {
    if (_currentUser == null) return null;
    if (kIsWeb) return null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final version = DateTime.now().millisecondsSinceEpoch;
      final newPath = '${dir.path}/avatar_${_currentUser!.id}_$version.jpg';
      final newFile = await imageFile.copy(newPath);
      _currentUser = _currentUser!.copyWith(avatarUrl: newFile.path);
      await _writeAvatarPrefs(newFile.path);
      await _persistCurrentAccount();
      notifyListeners();
      return newFile.path;
    } catch (e) {
      debugPrint('❌ saveAvatarLocally: $e');
      return null;
    }
  }

  Future<String?> saveAvatar(dynamic imageFile) => uploadAvatar(imageFile);

  // ─────────────────────────────────────────
  // Выход
  // ─────────────────────────────────────────
  // ─────────────────────────────────────────
  // Обновление access-токена по refresh-токену
  //
  // Делегирует в [ApiClient.ensureRefresh] — там реализован single-flight:
  // если несколько запросов одновременно поймали 401, refresh запустится
  // ровно один раз, а остальные подождут общий [Future]. Раньше каждый
  // вызов делал свой POST /refresh-token, и в гонке прод иногда получал
  // несогласованные пары токенов.
  // ─────────────────────────────────────────
  Future<bool> refreshAccessToken() async {
    final ok = await ApiClient.I.ensureRefresh();
    if (ok) {
      _accessToken = await SecureStorageService.getAccessToken();
      await _persistCurrentAccount();
      notifyListeners();
    }
    return ok;
  }

  Future<void> _activateStoredAccount(
    StoredAccount account, {
    bool notify = true,
  }) async {
    _accessToken = account.accessToken;
    _tempToken = null;
    _pendingAuthChallenge = null;
    _isLoading = false;
    await SecureStorageService.clearPendingAuthChallenge();
    await SecureStorageService.saveTokens(
      account.accessToken,
      account.refreshToken,
    );
    await SecureStorageService.setActiveAccountId(account.userId);
    AccountScope.I.setCurrentUser(account.userId);
    _currentUser = User(
      id: account.userId,
      username: account.username ?? '',
      displayName: account.displayName ?? '',
      avatarUrl: account.avatarUrl,
      email: account.email ?? '',
      bio: account.bio,
      status: account.status,
    );
    await _writeProfilePrefs(_currentUser!);
    if (notify) notifyListeners();
  }

  bool _isAuthInvalidError(Object e) {
    final msg = e.toString();
    return msg.contains('401') ||
        msg.contains('403') ||
        msg.contains('Сессия недействительна');
  }

  Future<void> _revokeServerSession(String? accessToken) async {
    final token = accessToken?.trim() ?? '';
    if (token.isEmpty) return;
    try {
      await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/users/logout'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(_authRequestTimeout);
    } catch (e) {
      debugPrint('logout revoke failed: $e');
    }
  }

  Future<void> _revokeServerSessionQuickly(String? accessToken) async {
    try {
      await _revokeServerSession(
        accessToken,
      ).timeout(const Duration(seconds: 5));
    } on TimeoutException {
      debugPrint('logout revoke timed out');
    }
  }

  Future<void> logout({bool? switchToNext}) async {
    final shouldSwitchToNext = switchToNext ?? !kIsWeb;
    if (!shouldSwitchToNext) {
      await _markExplicitLogoutGuard();
    }
    WebSocketService.disconnect();
    final me = _currentUser;
    if (me != null) {
      await _cleanupOneTimeRecordedNoteRuntime(me.id);
    }
    final revokeAccessToken =
        _accessToken ?? await SecureStorageService.getAccessToken();
    final fullWebLogout = kIsWeb && !shouldSwitchToNext;

    if (!shouldSwitchToNext) {
      if (fullWebLogout) {
        await _forceClearWebAuthState();
      } else if (me != null) {
        await SecureStorageService.removeAccount(me.id);
        await SecureStorageService.clearActiveAccountId();
      } else {
        await SecureStorageService.clearActiveAccountId();
      }
      if (!fullWebLogout) {
        await SecureStorageService.clearTokens();
      }
      final prefs = await SharedPreferences.getInstance();
      for (final key in _legacyProfilePrefKeys) {
        await prefs.remove(key);
      }
      _accessToken = null;
      _currentUser = null;
      _tempToken = null;
      _pendingAuthChallenge = null;
      await SecureStorageService.clearPendingAuthChallenge();
      _isLoading = false;
      AccountScope.I.clear();
      notifyListeners();
      if (fullWebLogout) {
        await _revokeServerSessionQuickly(revokeAccessToken);
      } else {
        unawaited(_revokeServerSession(revokeAccessToken));
      }
      return;
    }

    if (me != null) {
      await VoipPushService.instance.unregisterForCurrentUser();
      await PushService.instance.unregisterForCurrentUser();
      await _revokeServerSession(revokeAccessToken);
    }
    if (me != null && shouldSwitchToNext) {
      // Удаляем текущего пользователя из списка сохранённых аккаунтов;
      // если есть другие — сразу переключаемся на первый из них вместо
      // полного logout (как в Telegram при выходе из аккаунта).
      final next = await SecureStorageService.removeAccount(me.id);
      if (next != null) {
        await switchAccount(next.userId, persistPrevious: false);
        return;
      }
    } else if (fullWebLogout) {
      await SecureStorageService.clearAccounts();
    } else if (me != null) {
      await SecureStorageService.removeAccount(me.id);
      await SecureStorageService.clearActiveAccountId();
    } else if (!shouldSwitchToNext) {
      await SecureStorageService.clearActiveAccountId();
    }
    // Иначе — настоящий logout (был последний аккаунт).
    await SecureStorageService.clearTokens();
    final prefs = await SharedPreferences.getInstance();
    for (final key in _legacyProfilePrefKeys) {
      await prefs.remove(key);
    }
    _accessToken = null;
    _currentUser = null;
    _tempToken = null;
    _pendingAuthChallenge = null;
    await SecureStorageService.clearPendingAuthChallenge();
    _isLoading = false;
    AccountScope.I.clear();
    notifyListeners();
  }

  // ─────────────────────────────────────────
  // Multi-account
  // ─────────────────────────────────────────

  /// Список сохранённых аккаунтов (включая текущий).
  Future<List<StoredAccount>> getStoredAccounts() =>
      SecureStorageService.getAccounts();

  /// Сколько аккаунтов уже сохранено.
  Future<int> storedAccountCount() async =>
      (await SecureStorageService.getAccounts()).length;

  /// Можно ли добавить ещё один аккаунт.
  Future<bool> canAddAccount() async =>
      (await storedAccountCount()) < SecureStorageService.kMaxAccounts;

  /// Сохранить (или обновить) текущий вошедший аккаунт в multi-account
  /// списке. Вызывается изнутри после успешного login.
  Future<void> _persistCurrentAccount() async {
    final user = _currentUser;
    final access = _accessToken;
    if (user == null || access == null || access.isEmpty) return;
    final refresh = await SecureStorageService.getRefreshToken() ?? '';
    final account = StoredAccount(
      userId: user.id,
      accessToken: access,
      refreshToken: refresh,
      username: user.username,
      displayName: user.displayName,
      avatarUrl: user.avatarUrl,
      email: user.email,
      bio: user.bio,
      status: user.status,
    );
    await SecureStorageService.upsertAccount(account);
    await SecureStorageService.setActiveAccountId(user.id);
  }

  /// Переключиться на другой сохранённый аккаунт.
  /// Возвращает [true] при успехе, [false] если аккаунт не найден или
  /// не удалось загрузить профиль.
  ///
  /// Оптимизация: моментально показываем профиль из кэша
  /// (StoredAccount: имя, юзернейм, аватар) — без ожидания /users/me.
  /// Сетевая загрузка идёт фоном и обновляет данные когда придёт.
  /// WebSocket реконнектим параллельно с загрузкой профиля.
  Future<bool> switchAccount(
    String userId, {
    bool persistPrevious = true,
  }) async {
    if (_currentUser?.id == userId) return true;
    final account = await SecureStorageService.findAccount(userId);
    if (account == null) return false;

    final previousId = _currentUser?.id;
    if (previousId != null) {
      await _cleanupOneTimeRecordedNoteRuntime(previousId);
      await VoipPushService.instance.unregisterForCurrentUser();
      await PushService.instance.unregisterForCurrentUser();
    }
    if (persistPrevious && previousId != null) {
      try {
        await _persistCurrentAccount();
      } catch (e) {
        debugPrint('⚠️ switchAccount: persist previous failed: $e');
      }
    }
    final previous = previousId == null
        ? null
        : await SecureStorageService.findAccount(previousId);

    WebSocketService.disconnect();
    await _activateStoredAccount(account);

    // ── Сеть: профиль и WS — параллельно. Не ждём оба, чтобы UI
    //    откликался максимально быстро.
    var authInvalid = false;
    final profileFuture = loadUserProfile()
        .then((_) {
          // Пере-сохраняем StoredAccount свежими данными.
          return _persistCurrentAccount();
        })
        .catchError((Object e) {
          debugPrint('⚠️ switchAccount: loadUserProfile failed: $e');
          authInvalid = _isAuthInvalidError(e);
        });
    unawaited(
      WebSocketService.reconnect().catchError((Object e) {
        debugPrint('⚠️ switchAccount: WS reconnect failed: $e');
      }),
    );

    await profileFuture;
    if (authInvalid) {
      await SecureStorageService.removeAccount(userId);
      if (previous != null) {
        await _activateStoredAccount(previous);
        unawaited(
          WebSocketService.reconnect().catchError((Object e) {
            debugPrint('⚠️ switchAccount rollback: WS reconnect failed: $e');
          }),
        );
      } else {
        await SecureStorageService.clearTokens();
        _accessToken = null;
        _currentUser = null;
        _tempToken = null;
        _isLoading = false;
        AccountScope.I.clear();
        notifyListeners();
      }
      return false;
    }
    return _currentUser?.id == userId;
  }

  /// Удалить сохранённый аккаунт (без активного выхода).
  /// Если удаляют текущий — переключаемся на следующий или logout.
  Future<void> removeStoredAccount(String userId) async {
    final isCurrent = _currentUser?.id == userId;
    if (!isCurrent) await _cleanupOneTimeRecordedNoteRuntime(userId);
    final next = await SecureStorageService.removeAccount(userId);
    if (!isCurrent) {
      notifyListeners();
      return;
    }
    if (next != null) {
      await switchAccount(next.userId, persistPrevious: false);
    } else {
      await logout();
    }
  }

  Future<void> _cleanupOneTimeRecordedNoteRuntime(String accountId) async {
    try {
      await OneTimeRecordedNoteHost.instance.remove(accountId: accountId);
    } on Object catch (error) {
      // Logout/account switching must remain available. The native bridge also
      // performs process-start cryptographic erase, so a failed platform
      // cleanup is retried fail-closed before the feature can be reinstalled.
      debugPrint('One-time secure logout cleanup failed: $error');
    }
  }

  String? _parseError(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;

    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return detail.trim();
        }
        if (detail is List && detail.isNotEmpty) {
          return detail
              .map((item) {
                if (item is Map && item['msg'] != null) {
                  return item['msg'].toString();
                }
                return item.toString();
              })
              .where((item) => item.trim().isNotEmpty)
              .join('\n');
        }

        final message = decoded['message'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      }
      return trimmed;
    } catch (_) {
      return trimmed;
    }
  }
}
