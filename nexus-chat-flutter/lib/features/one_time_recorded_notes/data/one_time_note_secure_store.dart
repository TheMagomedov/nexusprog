import 'dart:convert';

import '../../../features/ephemeral_media/application/ephemeral_media_coordinator.dart';
import '../../../features/ephemeral_media/data/ephemeral_media_services.dart';
import '../../../features/ephemeral_media/data/ephemeral_media_storage.dart';
import '../../../features/ephemeral_media/domain/ephemeral_media_models.dart';
import '../../../features/ephemeral_media/integration/method_channel_lease_media_decryptor.dart';
import '../../../services/recording/unified_recorder_models.dart';
import '../domain/one_time_recorded_note_models.dart';

/// Opaque handle. The protected native path never crosses this API.
final class OneTimeNoteFileHandle {
  const OneTimeNoteFileHandle(this.protectedFile);

  final EphemeralProtectedFile protectedFile;
  String get opaqueId => protectedFile.opaqueId;

  @override
  String toString() => 'OneTimeNoteFileHandle(<opaque>)';
}

/// Keeps one-time files in the pre-existing protected, no-backup store and
/// never in the ordinary media cache.
final class OneTimeNoteFileStore {
  const OneTimeNoteFileStore(this._store);

  final EphemeralMediaTemporaryFileStore _store;

  Future<OneTimeNoteFileHandle> createEncryptedDestination({
    required String messageId,
  }) async => OneTimeNoteFileHandle(
    await _store.createDestination(messageId: messageId, extension: 'nxenc'),
  );

  Future<OneTimeNoteFileHandle> createPlaintextDestination({
    required String messageId,
    required RecordedNoteKind kind,
  }) async => OneTimeNoteFileHandle(
    await _store.createDestination(
      messageId: messageId,
      extension: kind == RecordedNoteKind.voice ? 'm4a' : 'mp4',
    ),
  );

  Future<void> secureDelete(OneTimeNoteFileHandle file) =>
      _store.secureDelete(file.protectedFile);

  Future<int> cleanupAfterCrash({
    Duration maximumAge = const Duration(hours: 1),
    DateTime? now,
  }) => _store.cleanupOrphans(
    olderThan: (now ?? DateTime.now().toUtc()).subtract(maximumAge),
  );

  Future<int> cleanupOnLogout() =>
      _store.cleanupOrphans(olderThan: DateTime.utc(9999, 12, 31));
}

abstract interface class OneTimeProtectedMediaResource {
  String get opaqueId;
  RecordedNoteKind get kind;
  Future<void> disposeSecurely();
}

final class OpaqueOneTimeProtectedMediaResource
    implements OneTimeProtectedMediaResource {
  OpaqueOneTimeProtectedMediaResource({
    required OneTimeNoteFileHandle file,
    required this.kind,
    required Future<void> Function(OneTimeNoteFileHandle file) delete,
  }) : _file = file,
       _delete = delete;

  OneTimeNoteFileHandle? _file;
  final Future<void> Function(OneTimeNoteFileHandle file) _delete;
  Future<void>? _disposeFuture;

  @override
  final RecordedNoteKind kind;

  @override
  String get opaqueId => _file?.opaqueId ?? 'disposed';

  bool get isDisposed => _file == null;

  @override
  Future<void> disposeSecurely() => _disposeFuture ??= _performSecureDispose();

  Future<void> _performSecureDispose() async {
    final file = _file;
    _file = null;
    if (file != null) await _delete(file);
  }

  @override
  String toString() =>
      'OpaqueOneTimeProtectedMediaResource(kind: ${kind.name}, '
      'state: ${isDisposed ? 'disposed' : 'available'})';
}

final class OneTimePreparedEncryptedUpload {
  const OneTimePreparedEncryptedUpload({
    required this.encryptedFile,
    required this.senderKeyId,
    required this.algorithm,
    required this.formatVersion,
    required this.wrappedContentKey,
    required this.ephemeralPublicKey,
    required this.keyWrapAlgorithm,
  });

  final OneTimeNoteFileHandle encryptedFile;
  final String senderKeyId;
  final String algorithm;
  final int formatVersion;
  final String wrappedContentKey;
  final String ephemeralPublicKey;
  final String keyWrapAlgorithm;

  EncryptedAssetReference assetReference({
    required String assetId,
    required int byteCount,
    String? ciphertextSha256,
  }) => EncryptedAssetReference(
    assetId: assetId,
    algorithm: algorithm,
    formatVersion: formatVersion,
    byteCount: byteCount,
    ciphertextSha256: ciphertextSha256,
    wrappedContentKey: wrappedContentKey,
    ephemeralPublicKey: ephemeralPublicKey,
    keyWrapAlgorithm: keyWrapAlgorithm,
  );

  @override
  String toString() =>
      'OneTimePreparedEncryptedUpload(file: <opaque>, key: <redacted>)';
}

/// Adapter over the native ephemeral crypto store. Incoming keys are unwrapped
/// and installed by a native/account key-agreement port. No raw-key fallback
/// exists in this implementation.
final class OneTimeNoteCryptoStore {
  OneTimeNoteCryptoStore({
    required EphemeralMediaCryptoStore cryptoStore,
    required OneTimeNoteFileStore fileStore,
    required EphemeralLeaseKeyUnwrapPort keyUnwrapper,
  }) : _cryptoStore = cryptoStore,
       _fileStore = fileStore,
       _keyUnwrapper = keyUnwrapper;

  final EphemeralMediaCryptoStore _cryptoStore;
  final OneTimeNoteFileStore _fileStore;
  final EphemeralLeaseKeyUnwrapPort _keyUnwrapper;
  final Map<String, InstalledEphemeralContentKey> _installedKeys =
      <String, InstalledEphemeralContentKey>{};

  Future<OneTimePreparedEncryptedUpload> prepareUpload({
    required String sourcePath,
    required String messageId,
    required String recipientPublicKey,
    bool deleteSource = true,
  }) async {
    if (recipientPublicKey.trim().isEmpty) {
      throw ArgumentError.value(recipientPublicKey, 'recipientPublicKey');
    }
    final prepared = await _cryptoStore.encryptForUpload(
      sourcePath: sourcePath,
      messageId: messageId,
      recipientPublicKey: recipientPublicKey,
      deleteSource: deleteSource,
    );
    final wrappedKey = prepared.wrappedKey;
    final ephemeralKey = prepared.ephemeralPublicKey;
    final wrapAlgorithm = prepared.keyWrapAlgorithm;
    final formatVersion = prepared.formatVersion;
    if (wrappedKey == null ||
        ephemeralKey == null ||
        wrapAlgorithm == null ||
        formatVersion == null) {
      try {
        await _cryptoStore.deleteKey(prepared.keyId);
      } on Object {
        // Native account/logout cleanup remains the final fallback.
      }
      try {
        await _fileStore.secureDelete(
          OneTimeNoteFileHandle(prepared.encryptedFile),
        );
      } on Object {
        // Protected orphan cleanup remains the final fallback.
      }
      throw const OneTimeNoteError('missing_secure_key_wrap');
    }
    return OneTimePreparedEncryptedUpload(
      encryptedFile: OneTimeNoteFileHandle(prepared.encryptedFile),
      senderKeyId: prepared.keyId,
      algorithm: prepared.algorithm,
      formatVersion: formatVersion,
      wrappedContentKey: wrappedKey,
      ephemeralPublicKey: ephemeralKey,
      keyWrapAlgorithm: wrapAlgorithm,
    );
  }

  Future<OneTimeProtectedMediaResource> decryptLease({
    required OneTimeNoteLease lease,
    required RecordedNoteKind kind,
    required OneTimeNoteFileHandle encryptedFile,
  }) async {
    final identity = _identity(lease.messageId, lease.leaseId);
    if (_installedKeys.containsKey(identity)) {
      throw const OneTimeNoteError('decrypt_already_started');
    }

    InstalledEphemeralContentKey? installedKey;
    OneTimeNoteFileHandle? destination;
    try {
      installedKey = await _keyUnwrapper.unwrapAndInstall(
        messageId: lease.messageId,
        leaseId: lease.leaseId,
        wrappedKey: base64Encode(lease.wrappedContentKey),
        leaseVersion: lease.version,
      );
      _installedKeys[identity] = installedKey;
      destination = await _fileStore.createPlaintextDestination(
        messageId: lease.messageId,
        kind: kind,
      );
      await _cryptoStore.decryptToProtectedFile(
        encryptedFile: encryptedFile.protectedFile,
        destination: destination.protectedFile,
        keyId: installedKey.keyId,
      );
      return OpaqueOneTimeProtectedMediaResource(
        file: destination,
        kind: kind,
        delete: _fileStore.secureDelete,
      );
    } on Object catch (error) {
      _installedKeys.remove(identity);
      if (destination != null) {
        try {
          await _fileStore.secureDelete(destination);
        } on Object {
          // Orphan cleanup is intentionally the fallback.
        }
      }
      if (installedKey != null) {
        try {
          await _cryptoStore.deleteKey(installedKey.keyId);
        } on Object {
          // Keychain maintenance retries this on logout.
        }
      }
      if (error is OneTimeNoteError) rethrow;
      throw const OneTimeNoteError('decrypt_failed');
    }
  }

  Future<void> destroyLeaseKey(OneTimeNoteLease lease) async {
    final identity = _identity(lease.messageId, lease.leaseId);
    final key = _installedKeys[identity];
    if (key == null) return;
    await _cryptoStore.deleteKey(key.keyId);
    _installedKeys.remove(identity);
  }

  Future<void> destroyAllInstalledKeys() async {
    var failed = false;
    for (final entry in _installedKeys.entries.toList(growable: false)) {
      try {
        await _cryptoStore.deleteKey(entry.value.keyId);
        _installedKeys.remove(entry.key);
      } on Object {
        failed = true;
      }
    }
    if (failed) throw const OneTimeNoteError('key_cleanup_incomplete');
  }

  /// Cryptographically erases persisted sender/receiver keys that survived a
  /// process crash. A production runtime must provide the native maintenance
  /// boundary; silently succeeding would leave ciphertext replayable.
  Future<void> destroyAllPersistedKeys() async {
    final store = _cryptoStore;
    if (store is! EphemeralMediaKeyMaintenanceStore) {
      throw const OneTimeNoteError('key_maintenance_unavailable');
    }
    await (store as EphemeralMediaKeyMaintenanceStore).deleteAllEphemeralKeys();
    _installedKeys.clear();
  }

  Future<void> revokeSenderKey(String keyId) => _cryptoStore.deleteKey(keyId);

  String _identity(String messageId, String leaseId) =>
      '$messageId\u0000$leaseId';
}

typedef OneTimeDownloadProgress = void Function(double progress);

abstract interface class OneTimeNoteEncryptedLoader {
  Future<OneTimeNoteFileHandle> download({
    required OneTimeNoteLease lease,
    required OneTimeDownloadProgress onProgress,
  });
}

/// Reuses the dedicated no-log encrypted downloader from ephemeral media.
final class EphemeralOneTimeNoteEncryptedLoader
    implements OneTimeNoteEncryptedLoader {
  const EphemeralOneTimeNoteEncryptedLoader(this._loader);

  final EphemeralEncryptedMediaLoader _loader;

  @override
  Future<OneTimeNoteFileHandle> download({
    required OneTimeNoteLease lease,
    required OneTimeDownloadProgress onProgress,
  }) async {
    final ephemeralLease = EphemeralOpenLease(
      leaseId: lease.leaseId,
      encryptedUrl: lease.encryptedUrl,
      wrappedKey: base64Encode(lease.wrappedContentKey),
      policy: const ViewOnceEphemeralPolicy(),
      leaseExpiresAt: lease.expiresAt,
      version: lease.version,
      contractRevision: 2,
    );
    final file = await _loader.download(
      messageId: lease.messageId,
      lease: ephemeralLease,
      onProgress: onProgress,
    );
    return OneTimeNoteFileHandle(file);
  }
}
