import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user.dart';
import 'account_scope.dart';
import 'api_client.dart';
import 'api_config.dart';
import 'media_compressor.dart';
import 'secure_storage_service.dart';
import 'websocket_service.dart';

class AuthService extends ChangeNotifier {
  static const Duration _authRequestTimeout = Duration(seconds: 20);

  User? _currentUserField;
  bool _isLoading = true;
  String? _accessToken;
  String? _tempToken;

  /// Последняя ошибка автоматического входа — показывается на AuthScreen
  /// баннером, чтобы пользователь знал почему его «выкинуло» обратно.
  String? _lastLoginError;

  // setter с stacktrace — каждый вызов логируется, чтобы найти,
  // кто сбрасывает _currentUser в null после успешного входа.
  set _currentUser(User? v) {
    if (_currentUserField?.id != v?.id) {
      debugPrint('👤 _currentUser: ${_currentUserField?.id} → ${v?.id}');
      debugPrint(
        '   stack:\n${StackTrace.current.toString().split('\n').take(8).join('\n')}',
      );
    }
    _currentUserField = v;
  }

  User? get _currentUser => _currentUserField;

  User? get currentUser => _currentUserField;
  bool get isLoading => _isLoading;
  String? get accessToken => _accessToken;
  String? get lastLoginError => _lastLoginError;

  Future<bool> ensureUserLoaded() async {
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
      return false;
    }
  }

  void clearLastLoginError() {
    if (_lastLoginError != null) {
      _lastLoginError = null;
      notifyListeners();
    }
  }

  AuthService() {
    _loadUser();
  }

  Future<void> _loadUser() async {
    try {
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
      debugPrint('📡 sendCode [${response.statusCode}]: ${response.body}');
      switch (response.statusCode) {
        case 200:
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
    } on SocketException {
      throw Exception('Нет подключения к интернету');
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
            body: jsonEncode({'email': cleanEmail, 'code': cleanCode}),
          )
          .timeout(_authRequestTimeout);
      debugPrint('📡 verifyCode [${response.statusCode}]: ${response.body}');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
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
            await WebSocketService.reconnect();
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
    } on SocketException {
      throw Exception('Нет подключения к интернету');
    } on TimeoutException {
      throw Exception('Сервер не ответил вовремя');
    } on http.ClientException {
      throw Exception('Ошибка соединения с сервером');
    }
  }

  void setTempToken(String token) => _tempToken = token;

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
        await WebSocketService.reconnect();
      } catch (e) {
        debugPrint('⚠️ WS reconnect after setProfile failed: $e');
      }
    } on SocketException {
      throw Exception('Нет подключения к интернету');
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
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('user_id', _currentUser!.id);
        await prefs.setString('email', _currentUser!.email);
        await prefs.setString('username', _currentUser!.username);
        await prefs.setString('display_name', _currentUser!.displayName);
        if (_currentUser!.avatarUrl != null) {
          await prefs.setString('avatar_url', _currentUser!.avatarUrl!);
        } else {
          // Сервер не вернул аватарку — используем кешированную (локальный fallback)
          final cached = prefs.getString('avatar_url');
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('display_name', user.displayName);
    if (user.avatarUrl != null) {
      await prefs.setString('avatar_url', user.avatarUrl!);
    }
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
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('display_name', updated.displayName);
      if (updated.username.isNotEmpty) {
        await prefs.setString('username', updated.username);
      }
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
  Future<String?> uploadAvatar(File imageFile) async {
    if (_accessToken == null || _currentUser == null) return null;
    try {
      // Аватарки сжимаем агрессивно — сервер всё равно генерит
      // 256/64/32-px превью, держать в S3 8-мегапиксельную фотку незачем.
      final compressed = await MediaCompressor.compressImage(imageFile);
      final ext = compressed.path.split('.').last.toLowerCase();
      final mimeType = switch (ext) {
        'png' => MediaType('image', 'png'),
        'webp' => MediaType('image', 'webp'),
        _ => MediaType('image', 'jpeg'),
      };
      final filename = compressed.path.split('/').last;
      final form = FormData.fromMap({
        'file': await MultipartFile.fromFile(
          compressed.path,
          filename: filename,
          contentType: mimeType,
        ),
      });
      final response = await ApiClient.I.dio.post<dynamic>(
        '/files/avatar',
        data: form,
      );
      debugPrint('📤 uploadAvatar [${response.statusCode}]: ${response.data}');

      if ((response.statusCode == 200 || response.statusCode == 201) &&
          response.data is Map) {
        final data = (response.data as Map).cast<String, dynamic>();
        final rawAvatarUrl =
            data['avatar_url']?.toString() ?? data['url']?.toString();
        var newAvatarUrl = ApiConfig.absoluteUrl(rawAvatarUrl);
        if (newAvatarUrl != null && newAvatarUrl.isNotEmpty) {
          // Cache-busting: если сервер вернул тот же путь, у CachedNetworkImage
          // ключ совпадёт со старым → покажется устаревшая аватарка.
          final sep = newAvatarUrl.contains('?') ? '&' : '?';
          newAvatarUrl =
              '$newAvatarUrl${sep}v=${DateTime.now().millisecondsSinceEpoch}';
          _currentUser = _currentUser!.copyWith(avatarUrl: newAvatarUrl);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('avatar_url', newAvatarUrl);
          await _persistCurrentAccount();
          notifyListeners();
          return newAvatarUrl;
        }
      } else {
        debugPrint('⚠️ uploadAvatar: сервер вернул ${response.statusCode}');
      }
    } on DioException catch (e) {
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
  Future<String?> saveAvatarLocally(File imageFile) async {
    if (_currentUser == null) return null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final version = DateTime.now().millisecondsSinceEpoch;
      final newPath = '${dir.path}/avatar_${_currentUser!.id}_$version.jpg';
      final newFile = await imageFile.copy(newPath);
      _currentUser = _currentUser!.copyWith(avatarUrl: newFile.path);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('avatar_url', newFile.path);
      await _persistCurrentAccount();
      notifyListeners();
      return newFile.path;
    } catch (e) {
      debugPrint('❌ saveAvatarLocally: $e');
      return null;
    }
  }

  Future<String?> saveAvatar(File imageFile) => uploadAvatar(imageFile);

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
    _isLoading = false;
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
    );
    if (notify) notifyListeners();
  }

  bool _isAuthInvalidError(Object e) {
    final msg = e.toString();
    return msg.contains('401') ||
        msg.contains('403') ||
        msg.contains('Сессия недействительна');
  }

  Future<void> logout() async {
    WebSocketService.disconnect();
    final me = _currentUser;
    if (me != null) {
      // Удаляем текущего пользователя из списка сохранённых аккаунтов;
      // если есть другие — сразу переключаемся на первый из них вместо
      // полного logout (как в Telegram при выходе из аккаунта).
      final next = await SecureStorageService.removeAccount(me.id);
      if (next != null) {
        await switchAccount(next.userId, persistPrevious: false);
        return;
      }
    }
    // Иначе — настоящий logout (был последний аккаунт).
    await SecureStorageService.clearTokens();
    final prefs = await SharedPreferences.getInstance();
    for (final key in const [
      'user_id',
      'email',
      'username',
      'display_name',
      'avatar_url',
    ]) {
      await prefs.remove(key);
    }
    _accessToken = null;
    _currentUser = null;
    _tempToken = null;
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

    final previousId = _currentUser?.id;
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
    final account = await SecureStorageService.findAccount(userId);
    if (account == null) return false;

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

  String? _parseError(String body) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      return json['detail']?.toString();
    } catch (_) {
      return body;
    }
  }
}
