import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AppLockService {
  AppLockService._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static String _enabledKey(String userId) => 'app_lock_enabled_$userId';
  static String _pinKey(String userId) => 'app_lock_pin_$userId';

  static Future<bool> isEnabled(String userId) async {
    if (userId.isEmpty) return false;
    try {
      return await _storage.read(key: _enabledKey(userId)) == 'true';
    } catch (_) {
      return false;
    }
  }

  static Future<void> setPin(String userId, String pin) async {
    if (userId.isEmpty || pin.length < 4) return;
    try {
      await _storage.write(key: _pinKey(userId), value: pin);
      await _storage.write(key: _enabledKey(userId), value: 'true');
    } catch (_) {}
  }

  static Future<void> disable(String userId) async {
    if (userId.isEmpty) return;
    try {
      await _storage.delete(key: _pinKey(userId));
      await _storage.write(key: _enabledKey(userId), value: 'false');
    } catch (_) {}
  }

  static Future<bool> verifyPin(String userId, String pin) async {
    if (userId.isEmpty || pin.isEmpty) return false;
    try {
      final saved = await _storage.read(key: _pinKey(userId));
      return saved != null && saved == pin;
    } catch (_) {
      return false;
    }
  }
}
