// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:html' as html;

const Set<String> _authStorageFragments = {
  'access_token',
  'refresh_token',
  'accesstoken',
  'refreshtoken',
  'access',
  'refresh',
  'token',
  'accounts_v1',
  'active_account_id_v1',
  'pending_auth_challenge_v1',
  'pending_auth',
  'user_id',
  'email',
  'username',
  'display_name',
  'avatar_url',
  'current_user',
  'currentuser',
};

const Set<String> _legacyMobileAppLockFragments = {
  'app_lock_enabled_',
  'app_lock_pin_',
  'app_lock_pin_length_',
  'app_lock_server_migrated_',
};

const String _webExplicitLogoutGuardKey = 'nexus_web_explicit_logout_guard_v2';

Future<void> clearWebAuthStorageArtifacts() async {
  _clearStorage(html.window.localStorage);
  _clearStorage(html.window.sessionStorage);
}

Future<void> clearLegacyWebMobileAppLockArtifacts() async {
  _clearStorage(html.window.localStorage, predicate: _isLegacyMobileAppLockKey);
  _clearStorage(
    html.window.sessionStorage,
    predicate: _isLegacyMobileAppLockKey,
  );
}

bool hasLegacyWebMobileAppLockArtifacts() {
  return html.window.localStorage.keys.any(_isLegacyMobileAppLockKey) ||
      html.window.sessionStorage.keys.any(_isLegacyMobileAppLockKey);
}

Future<void> markWebExplicitLogoutGuard() async {
  final value = DateTime.now().millisecondsSinceEpoch.toString();
  try {
    html.window.localStorage[_webExplicitLogoutGuardKey] = value;
  } catch (_) {}
  try {
    html.window.sessionStorage[_webExplicitLogoutGuardKey] = value;
  } catch (_) {}
}

Future<bool> consumeWebExplicitLogoutGuard() async {
  final hasGuard =
      html.window.localStorage.containsKey(_webExplicitLogoutGuardKey) ||
      html.window.sessionStorage.containsKey(_webExplicitLogoutGuardKey);
  await clearWebExplicitLogoutGuard();
  return hasGuard;
}

Future<void> clearWebExplicitLogoutGuard() async {
  try {
    html.window.localStorage.remove(_webExplicitLogoutGuardKey);
  } catch (_) {}
  try {
    html.window.sessionStorage.remove(_webExplicitLogoutGuardKey);
  } catch (_) {}
}

void _clearStorage(
  html.Storage storage, {
  bool Function(String key) predicate = _isAuthStorageKey,
}) {
  final keys = storage.keys.where(predicate).toList(growable: false);
  for (final key in keys) {
    storage.remove(key);
  }
}

bool _isAuthStorageKey(String key) {
  final lower = key.toLowerCase();
  final normalized = lower.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  if (lower.startsWith('flutter_secure_storage') ||
      lower.startsWith('flutter.secure_storage') ||
      lower.contains('flutter_secure_storage.') ||
      lower.contains('flutter_secure_storage_')) {
    return true;
  }
  for (final fragment in _authStorageFragments) {
    if (lower == fragment ||
        normalized == fragment ||
        lower.endsWith('.$fragment') ||
        lower.endsWith(':$fragment') ||
        lower.endsWith('/$fragment') ||
        lower.endsWith('_$fragment') ||
        lower.contains('flutter.$fragment') ||
        lower.contains('flutter_$fragment') ||
        normalized.endsWith('_$fragment')) {
      return true;
    }
  }
  return false;
}

bool _isLegacyMobileAppLockKey(String key) {
  final lower = key.toLowerCase();
  if (lower.contains('app_lock_') || lower.contains('app-lock')) {
    return true;
  }
  for (final fragment in _legacyMobileAppLockFragments) {
    if (lower == fragment ||
        lower.startsWith(fragment) ||
        lower.contains('.$fragment') ||
        lower.contains(':$fragment') ||
        lower.contains('/$fragment') ||
        lower.contains('flutter.$fragment')) {
      return true;
    }
  }
  return false;
}
