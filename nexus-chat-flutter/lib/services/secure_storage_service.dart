import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Один сохранённый аккаунт.
class StoredAccount {
  final String userId;
  final String accessToken;
  final String refreshToken;
  final String? username;
  final String? displayName;
  final String? avatarUrl;
  final String? email;
  final String? bio;
  final String? status;
  final DateTime addedAt;

  StoredAccount({
    required this.userId,
    required this.accessToken,
    required this.refreshToken,
    this.username,
    this.displayName,
    this.avatarUrl,
    this.email,
    this.bio,
    this.status,
    DateTime? addedAt,
  }) : addedAt = addedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    if (username != null) 'username': username,
    if (displayName != null) 'displayName': displayName,
    if (avatarUrl != null) 'avatarUrl': avatarUrl,
    if (email != null) 'email': email,
    if (bio != null) 'bio': bio,
    if (status != null) 'status': status,
    'addedAt': addedAt.toIso8601String(),
  };

  factory StoredAccount.fromJson(Map<String, dynamic> j) => StoredAccount(
    userId: j['userId']?.toString() ?? '',
    accessToken: j['accessToken']?.toString() ?? '',
    refreshToken: j['refreshToken']?.toString() ?? '',
    username: j['username']?.toString(),
    displayName: j['displayName']?.toString(),
    avatarUrl: j['avatarUrl']?.toString(),
    email: j['email']?.toString(),
    bio: j['bio']?.toString(),
    status: j['status']?.toString(),
    addedAt:
        DateTime.tryParse(j['addedAt']?.toString() ?? '') ?? DateTime.now(),
  );

  StoredAccount copyWith({
    String? accessToken,
    String? refreshToken,
    String? username,
    String? displayName,
    String? avatarUrl,
    String? email,
    String? bio,
    String? status,
  }) {
    return StoredAccount(
      userId: userId,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      username: username ?? this.username,
      displayName: displayName ?? this.displayName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      email: email ?? this.email,
      bio: bio ?? this.bio,
      status: status ?? this.status,
      addedAt: addedAt,
    );
  }
}

class PendingAuthChallenge {
  final String email;
  final bool isLogin;
  final DateTime expiresAt;

  PendingAuthChallenge({
    required this.email,
    required this.isLogin,
    required this.expiresAt,
  });

  bool get isExpired => !expiresAt.isAfter(DateTime.now());

  Map<String, dynamic> toJson() => {
    'email': email,
    'isLogin': isLogin,
    'expiresAt': expiresAt.toIso8601String(),
  };

  factory PendingAuthChallenge.fromJson(Map<String, dynamic> j) {
    return PendingAuthChallenge(
      email: j['email']?.toString() ?? '',
      isLogin: j['isLogin'] == true,
      expiresAt:
          DateTime.tryParse(j['expiresAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

class _ResilientSecureStorage {
  const _ResilientSecureStorage(this._primary);
  final FlutterSecureStorage _primary;
  static final Map<String, String> _developmentFallback = <String, String>{};

  bool _isMissingEntitlement(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('-34018') ||
        (text.contains('security result') && text.contains('entitlement'));
  }

  Future<void> write({required String key, required String value}) async {
    try {
      await _primary.write(key: key, value: value);
    } catch (error) {
      if (!_isMissingEntitlement(error)) rethrow;
      _developmentFallback[key] = value;
    }
  }

  Future<String?> read({required String key}) async {
    try {
      return await _primary.read(key: key);
    } catch (error) {
      if (!_isMissingEntitlement(error)) rethrow;
      return _developmentFallback[key];
    }
  }

  Future<void> delete({required String key}) async {
    try {
      await _primary.delete(key: key);
    } catch (error) {
      if (!_isMissingEntitlement(error)) rethrow;
    }
    _developmentFallback.remove(key);
  }
}

class SecureStorageService {
  static const _storage = _ResilientSecureStorage(
    FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
    ),
  );

  // Старые ключи — оставлены ради «активного» аккаунта и обратной
  // совместимости со старыми частями кода, которые читают токены
  // напрямую (Dio interceptor, WebSocket и т.п.).
  static const _keyAccessToken = 'access_token';
  static const _keyRefreshToken = 'refresh_token';

  // Новые ключи для multi-account.
  static const _keyAccounts = 'accounts_v1';
  static const _keyActiveAccountId = 'active_account_id_v1';
  static const _keyPendingAuth = 'pending_auth_challenge_v1';

  /// Лимит одновременно сохранённых аккаунтов.
  static const int kMaxAccounts = 3;

  // ────────────────────────────────────────────
  // Активный (по сути «текущий») access/refresh
  // ────────────────────────────────────────────

  /// Сохранить токены активного аккаунта (используется существующим
  /// кодом). НЕ добавляет аккаунт в список — для multi-account
  /// используйте [upsertAccount] и [setActiveAccount].
  static Future<void> saveTokens(
    String accessToken,
    String refreshToken,
  ) async {
    await _storage.write(key: _keyAccessToken, value: accessToken);
    await _storage.write(key: _keyRefreshToken, value: refreshToken);
  }

  static Future<String?> getAccessToken() =>
      _storage.read(key: _keyAccessToken);

  static Future<String?> getRefreshToken() =>
      _storage.read(key: _keyRefreshToken);

  /// Очистить токены активного аккаунта (НЕ трогает список аккаунтов).
  static Future<void> clearTokens() async {
    await _storage.delete(key: _keyAccessToken);
    await _storage.delete(key: _keyRefreshToken);
  }

  /// Clear all authentication state that can restore a logged-in session.
  ///
  /// This is stronger than [clearTokens]: it also removes the saved
  /// multi-account list, the active account pointer and any pending auth flow.
  static Future<void> clearAuthState() async {
    await clearTokens();
    await clearAccounts();
    await clearPendingAuthChallenge();
  }

  /// Полностью очистить список сохранённых аккаунтов.
  ///
  /// Используется для web-logout: в браузере refresh не должен иметь
  /// возможности восстановить пользователя из multi-account списка после
  /// явного выхода.
  static Future<void> clearAccounts() async {
    await _storage.delete(key: _keyAccounts);
    await _storage.delete(key: _keyActiveAccountId);
  }

  static Future<void> savePendingAuthChallenge(
    String email, {
    required bool isLogin,
    required Duration ttl,
  }) async {
    final challenge = PendingAuthChallenge(
      email: email.trim().toLowerCase(),
      isLogin: isLogin,
      expiresAt: DateTime.now().add(ttl),
    );
    await _storage.write(
      key: _keyPendingAuth,
      value: jsonEncode(challenge.toJson()),
    );
  }

  static Future<PendingAuthChallenge?> getPendingAuthChallenge() async {
    final raw = await _storage.read(key: _keyPendingAuth);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final challenge = PendingAuthChallenge.fromJson(decoded);
      if (challenge.email.isEmpty) {
        await clearPendingAuthChallenge();
        return null;
      }
      return challenge;
    } catch (_) {
      await clearPendingAuthChallenge();
      return null;
    }
  }

  static Future<void> clearPendingAuthChallenge() =>
      _storage.delete(key: _keyPendingAuth);

  // ────────────────────────────────────────────
  // Multi-account
  // ────────────────────────────────────────────

  /// Получить список сохранённых аккаунтов (актуальный порядок).
  static Future<List<StoredAccount>> getAccounts() async {
    final raw = await _storage.read(key: _keyAccounts);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(StoredAccount.fromJson)
          .where((a) => a.userId.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _writeAccounts(List<StoredAccount> accounts) async {
    final raw = jsonEncode(accounts.map((a) => a.toJson()).toList());
    await _storage.write(key: _keyAccounts, value: raw);
  }

  /// Добавить или обновить аккаунт в списке. Если уже есть с тем же
  /// userId — обновляются токены и метаданные.
  ///
  /// Возвращает `false`, если попытка добавить **новый** аккаунт
  /// при превышении лимита [kMaxAccounts].
  static Future<bool> upsertAccount(StoredAccount account) async {
    final accounts = (await getAccounts()).toList();
    final idx = accounts.indexWhere((a) => a.userId == account.userId);
    if (idx == -1) {
      if (accounts.length >= kMaxAccounts) return false;
      accounts.add(account);
    } else {
      accounts[idx] = account;
    }
    await _writeAccounts(accounts);
    return true;
  }

  /// Удалить аккаунт из списка. Если он был активным — активным
  /// становится первый из оставшихся (или ничего если список пуст).
  static Future<StoredAccount?> removeAccount(String userId) async {
    final accounts = (await getAccounts()).toList();
    accounts.removeWhere((a) => a.userId == userId);
    await _writeAccounts(accounts);
    final active = await getActiveAccountId();
    if (active == userId) {
      if (accounts.isEmpty) {
        await _storage.delete(key: _keyActiveAccountId);
        return null;
      }
      await setActiveAccountId(accounts.first.userId);
      return accounts.first;
    }
    return null;
  }

  static Future<String?> getActiveAccountId() =>
      _storage.read(key: _keyActiveAccountId);

  static Future<void> setActiveAccountId(String userId) =>
      _storage.write(key: _keyActiveAccountId, value: userId);

  static Future<void> clearActiveAccountId() =>
      _storage.delete(key: _keyActiveAccountId);

  /// Обновить токены сохранённого активного аккаунта после refresh.
  ///
  /// Старые экраны читают текущие токены из legacy-ключей, а список
  /// аккаунтов хранит собственные копии токенов. Если не синхронизировать
  /// их после `/refresh-token`, переключение обратно на аккаунт берёт
  /// протухшую пару токенов.
  static Future<void> updateActiveAccountTokens(
    String accessToken,
    String refreshToken,
  ) async {
    final activeId = await getActiveAccountId();
    if (activeId == null || activeId.isEmpty) return;

    final accounts = (await getAccounts()).toList();
    final idx = accounts.indexWhere((a) => a.userId == activeId);
    if (idx == -1) return;

    accounts[idx] = accounts[idx].copyWith(
      accessToken: accessToken,
      refreshToken: refreshToken,
    );
    await _writeAccounts(accounts);
  }

  /// Найти конкретный аккаунт по userId.
  static Future<StoredAccount?> findAccount(String userId) async {
    final accounts = await getAccounts();
    for (final a in accounts) {
      if (a.userId == userId) return a;
    }
    return null;
  }
}
