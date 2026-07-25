import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';

class _RemoteAppLockState {
  final bool enabled;
  final int pinLength;

  const _RemoteAppLockState({required this.enabled, required this.pinLength});

  factory _RemoteAppLockState.fromMap(Map<dynamic, dynamic> data) {
    final rawLength = data['pin_length'] ?? data['pinLength'];
    final parsedLength = rawLength is int
        ? rawLength
        : int.tryParse(rawLength?.toString() ?? '');
    return _RemoteAppLockState(
      enabled: data['enabled'] == true,
      pinLength: parsedLength == 6 ? 6 : 4,
    );
  }
}

class AppLockService {
  AppLockService._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const MethodChannel _systemChannel = MethodChannel(
    'com.nexus.nexus_chat/system',
  );
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);
  static final ValueNotifier<bool> lockVisible = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> callUiVisible = ValueNotifier<bool>(false);
  static bool _secureScreenEnabled = false;
  static int _callUiVisibleDepth = 0;

  static String _enabledKey(String userId) => 'app_lock_enabled_$userId';
  static String _pinKey(String userId) => 'app_lock_pin_$userId';
  static String _pinLengthKey(String userId) => 'app_lock_pin_length_$userId';
  static String _serverMigratedKey(String userId) =>
      'app_lock_server_migrated_$userId';

  static bool _isValidPin(String pin) =>
      (pin.length == 4 || pin.length == 6) && RegExp(r'^\d+$').hasMatch(pin);

  static void _notifyChanged() {
    changes.value++;
  }

  static bool get isLockVisible => lockVisible.value;
  static bool get isCallUiVisible => callUiVisible.value;

  static void setLockVisible(bool visible) {
    if (lockVisible.value == visible) return;
    lockVisible.value = visible;
  }

  static void pushCallUiVisible() {
    _callUiVisibleDepth++;
    if (!callUiVisible.value) callUiVisible.value = true;
  }

  static void popCallUiVisible() {
    if (_callUiVisibleDepth > 0) {
      _callUiVisibleDepth--;
    }
    if (_callUiVisibleDepth == 0 && callUiVisible.value) {
      callUiVisible.value = false;
    }
  }

  static void clearCallUiVisible() {
    _callUiVisibleDepth = 0;
    if (callUiVisible.value) callUiVisible.value = false;
  }

  static Future<void> setSecureScreen(bool enabled) async {
    if (kIsWeb || _secureScreenEnabled == enabled) return;
    try {
      await _systemChannel.invokeMethod<bool>('setSecureScreen', {
        'enabled': enabled,
      });
      _secureScreenEnabled = enabled;
    } catch (_) {
      _secureScreenEnabled = false;
    }
  }

  static Future<void> _cacheState(
    String userId, {
    required bool enabled,
    int pinLength = 4,
    String? pin,
  }) async {
    await _storage.write(key: _enabledKey(userId), value: '$enabled');
    if (enabled) {
      await _storage.write(key: _pinLengthKey(userId), value: '$pinLength');
      if (pin != null && _isValidPin(pin)) {
        await _storage.write(key: _pinKey(userId), value: pin);
      }
    } else {
      await _storage.delete(key: _pinKey(userId));
      await _storage.delete(key: _pinLengthKey(userId));
    }
  }

  static Future<_RemoteAppLockState?> _fetchRemoteState(String userId) async {
    if (userId.isEmpty) return null;
    try {
      final response = await ApiClient.I.dio.get<dynamic>('/users/me/app-lock');
      if (response.statusCode == 200 && response.data is Map) {
        final state = _RemoteAppLockState.fromMap(response.data as Map);
        if (!state.enabled) {
          final migrated =
              await _storage.read(key: _serverMigratedKey(userId)) == 'true';
          final localEnabled =
              await _storage.read(key: _enabledKey(userId)) == 'true';
          final localPin = await _storage.read(key: _pinKey(userId));
          if (!migrated && localEnabled && _isValidPin(localPin ?? '')) {
            final saved = await _saveRemotePin(localPin!);
            if (!saved) return null;
            final migratedState = _RemoteAppLockState(
              enabled: true,
              pinLength: localPin.length,
            );
            try {
              await _storage.write(
                key: _serverMigratedKey(userId),
                value: 'true',
              );
              await _cacheState(
                userId,
                enabled: true,
                pinLength: localPin.length,
                pin: localPin,
              );
            } catch (_) {}
            return migratedState;
          }
        }
        try {
          await _storage.write(key: _serverMigratedKey(userId), value: 'true');
          await _cacheState(
            userId,
            enabled: state.enabled,
            pinLength: state.pinLength,
          );
        } catch (_) {}
        return state;
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> _saveRemotePin(String pin) async {
    try {
      final response = await ApiClient.I.dio.put<dynamic>(
        '/users/me/app-lock',
        data: {'pin': pin, 'pin_length': pin.length},
        options: Options(contentType: Headers.jsonContentType),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _disableRemotePin(String pin) async {
    try {
      final response = await ApiClient.I.dio.post<dynamic>(
        '/users/me/app-lock/disable',
        data: {'pin': pin},
        options: Options(contentType: Headers.jsonContentType),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool?> _verifyRemotePin(String userId, String pin) async {
    try {
      final response = await ApiClient.I.dio.post<dynamic>(
        '/users/me/app-lock/verify',
        data: {'pin': pin},
        options: Options(contentType: Headers.jsonContentType),
      );
      if (response.statusCode == 200 && response.data is Map) {
        final data = response.data as Map;
        final state = _RemoteAppLockState.fromMap(data);
        final valid = data['valid'] == true;
        try {
          await _cacheState(
            userId,
            enabled: state.enabled,
            pinLength: state.pinLength,
            pin: valid ? pin : null,
          );
        } catch (_) {}
        if (!valid) {
          try {
            await _storage.delete(key: _pinKey(userId));
          } catch (_) {}
        }
        return valid;
      }
      if (response.statusCode != null && response.statusCode! < 500) {
        return false;
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> isEnabled(String userId) async {
    if (userId.isEmpty) return false;
    final remote = await _fetchRemoteState(userId);
    if (remote != null) return remote.enabled;
    try {
      return await _storage.read(key: _enabledKey(userId)) == 'true';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setPin(String userId, String pin) async {
    if (userId.isEmpty || !_isValidPin(pin)) return false;
    final savedRemotely = await _saveRemotePin(pin);
    if (!savedRemotely) return false;
    try {
      await _cacheState(userId, enabled: true, pinLength: pin.length, pin: pin);
      _notifyChanged();
    } catch (_) {}
    return true;
  }

  static Future<bool> disable(String userId, {String? pin}) async {
    if (userId.isEmpty || pin == null || !_isValidPin(pin)) return false;
    final disabledRemotely = await _disableRemotePin(pin);
    if (!disabledRemotely) return false;
    try {
      await _cacheState(userId, enabled: false);
      _notifyChanged();
    } catch (_) {}
    return true;
  }

  static Future<int> pinLength(String userId) async {
    if (userId.isEmpty) return 4;
    final remote = await _fetchRemoteState(userId);
    if (remote != null) return remote.pinLength;
    try {
      final rawLength = await _storage.read(key: _pinLengthKey(userId));
      final parsed = int.tryParse(rawLength ?? '');
      if (parsed != null && (parsed == 4 || parsed == 6)) return parsed;

      final saved = await _storage.read(key: _pinKey(userId));
      if (saved?.length == 6) return 6;
      return 4;
    } catch (_) {
      return 4;
    }
  }

  static Future<bool> verifyPin(String userId, String pin) async {
    if (userId.isEmpty || pin.isEmpty) return false;
    final remoteResult = await _verifyRemotePin(userId, pin);
    if (remoteResult != null) return remoteResult;
    try {
      final saved = await _storage.read(key: _pinKey(userId));
      return saved != null && saved == pin;
    } catch (_) {
      return false;
    }
  }
}
