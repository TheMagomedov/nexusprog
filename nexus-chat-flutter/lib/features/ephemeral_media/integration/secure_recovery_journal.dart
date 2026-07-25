import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../application/ephemeral_crash_recovery.dart';

abstract interface class EphemeralSecureStringStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Keychain/Keystore-backed storage. Values never pass through
/// SharedPreferences in plaintext and Apple Keychain synchronisation is off.
final class FlutterSecureEphemeralStringStore
    implements EphemeralSecureStringStore {
  FlutterSecureEphemeralStringStore({FlutterSecureStorage? storage})
    : _storage = storage ?? _defaultStorage;

  static const FlutterSecureStorage _defaultStorage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accountName: 'com.nexus.ephemeral-recovery.v1',
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
    mOptions: MacOsOptions(
      accountName: 'com.nexus.ephemeral-recovery.v1',
      accessibility: KeychainAccessibility.unlocked_this_device,
      synchronizable: false,
    ),
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  final FlutterSecureStorage _storage;

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Adapter used by [JsonEphemeralCrashRecoveryJournal]. The extra namespace
/// keeps feature records separate from authentication and app-lock entries.
final class SecureStorageEphemeralRecoveryJournalStorage
    implements EphemeralRecoveryJournalStorage {
  SecureStorageEphemeralRecoveryJournalStorage({
    EphemeralSecureStringStore? secureStore,
  }) : _secureStore = secureStore ?? FlutterSecureEphemeralStringStore();

  static const String _namespace = 'nexus.ephemeral.recovery.';
  final EphemeralSecureStringStore _secureStore;

  @override
  Future<void> delete(String key) => _secureStore.delete(_namespaced(key));

  @override
  Future<String?> read(String key) => _secureStore.read(_namespaced(key));

  @override
  Future<void> write(String key, String value) =>
      _secureStore.write(_namespaced(key), value);

  String _namespaced(String key) {
    if (key.trim().isEmpty || key.contains('\u0000')) {
      throw ArgumentError.value(key, 'key');
    }
    return '$_namespace$key';
  }
}

/// Creates the account-isolated crash journal used by the runtime coordinator.
/// It stores only the minimal fields accepted by
/// [EphemeralRecoveryRecord.toJson].
EphemeralCrashRecoveryJournal createSecureEphemeralCrashRecoveryJournal({
  required String accountId,
  EphemeralSecureStringStore? secureStore,
}) => JsonEphemeralCrashRecoveryJournal(
  storage: SecureStorageEphemeralRecoveryJournalStorage(
    secureStore: secureStore,
  ),
  accountScope: accountId,
);
