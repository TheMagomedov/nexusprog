import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

/// The backend creates authorization URLs and refreshes Twitch credentials.
/// Neither a Twitch client secret nor a refresh token is accepted here.
abstract interface class TwitchOAuthService {
  Future<TwitchOAuthChallenge> begin({required String accountId});

  Future<TwitchOAuthGrant> complete({
    required String accountId,
    required Uri callback,
    required String expectedState,
  });

  Future<void> revoke({required String accountId});
}

final class TwitchOAuthChallenge {
  const TwitchOAuthChallenge({
    required this.authorizationUrl,
    required this.state,
  });

  final Uri authorizationUrl;
  final String state;
}

final class TwitchOAuthGrant {
  const TwitchOAuthGrant({required this.accessToken, required this.expiresAt});

  final String accessToken;
  final DateTime expiresAt;
}

abstract interface class TwitchTokenVault {
  Future<void> save(String accountId, TwitchOAuthGrant grant);

  Future<String?> readAccessToken(String accountId);

  Future<void> clear(String accountId);
}

final class KeychainTwitchTokenVault implements TwitchTokenVault {
  const KeychainTwitchTokenVault({
    FlutterSecureStorage storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
    ),
  }) : _storage = storage;

  final FlutterSecureStorage _storage;

  String _tokenKey(String accountId) => 'twitch.oauth.$accountId.access';
  String _expiryKey(String accountId) => 'twitch.oauth.$accountId.expiry';

  @override
  Future<void> save(String accountId, TwitchOAuthGrant grant) async {
    final normalized = _account(accountId);
    await _storage.write(key: _tokenKey(normalized), value: grant.accessToken);
    await _storage.write(
      key: _expiryKey(normalized),
      value: grant.expiresAt.toUtc().toIso8601String(),
    );
  }

  @override
  Future<String?> readAccessToken(String accountId) async {
    final normalized = _account(accountId);
    final expiry = DateTime.tryParse(
      await _storage.read(key: _expiryKey(normalized)) ?? '',
    );
    if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) {
      await clear(normalized);
      return null;
    }
    return _storage.read(key: _tokenKey(normalized));
  }

  @override
  Future<void> clear(String accountId) async {
    final normalized = _account(accountId);
    await _storage.delete(key: _tokenKey(normalized));
    await _storage.delete(key: _expiryKey(normalized));
  }

  String _account(String accountId) {
    final value = accountId.trim();
    if (value.isEmpty || value.length > 128) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    return value;
  }
}

/// Uses the system browser. Credentials are never collected by the player
/// WKWebView and the client secret remains exclusively on the backend.
final class TwitchOAuthCoordinator {
  TwitchOAuthCoordinator({
    required TwitchOAuthService service,
    TwitchTokenVault vault = const KeychainTwitchTokenVault(),
  }) : _service = service,
       _vault = vault;

  final TwitchOAuthService _service;
  final TwitchTokenVault _vault;
  final Map<String, String> _pendingStates = <String, String>{};

  Future<bool> begin(String accountId) async {
    final challenge = await _service.begin(accountId: accountId);
    if (!_isOfficialAuthorizationUrl(challenge.authorizationUrl) ||
        challenge.state.trim().length < 16) {
      throw const TwitchOAuthException('invalid_oauth_challenge');
    }
    _pendingStates[accountId] = challenge.state;
    return launchUrl(
      challenge.authorizationUrl,
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> complete(String accountId, Uri callback) async {
    final state = _pendingStates.remove(accountId);
    if (state == null || callback.scheme != 'nexus') {
      throw const TwitchOAuthException('oauth_state_missing');
    }
    final grant = await _service.complete(
      accountId: accountId,
      callback: callback,
      expectedState: state,
    );
    if (grant.accessToken.trim().isEmpty ||
        !grant.expiresAt.isAfter(DateTime.now().toUtc())) {
      throw const TwitchOAuthException('invalid_oauth_grant');
    }
    await _vault.save(accountId, grant);
  }

  Future<void> logout(String accountId) async {
    await _service.revoke(accountId: accountId);
    await _vault.clear(accountId);
    _pendingStates.remove(accountId);
  }

  bool _isOfficialAuthorizationUrl(Uri url) =>
      url.scheme == 'https' &&
      url.userInfo.isEmpty &&
      (url.host == 'id.twitch.tv' || url.host == 'passport.twitch.tv');
}

final class TwitchOAuthException implements Exception {
  const TwitchOAuthException(this.code);

  final String code;
}
