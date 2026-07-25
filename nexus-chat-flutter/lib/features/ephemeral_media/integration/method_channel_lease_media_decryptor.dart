import 'dart:async';

import '../application/ephemeral_media_coordinator.dart';
import '../data/ephemeral_media_services.dart';
import '../data/ephemeral_media_storage.dart';
import '../domain/ephemeral_media_models.dart';

/// Opaque reference to a content key installed into the same native secure
/// key store used by [MethodChannelEphemeralMediaStore].
final class InstalledEphemeralContentKey {
  InstalledEphemeralContentKey(this.keyId) {
    if (keyId.trim().isEmpty || keyId.contains('\u0000')) {
      throw ArgumentError.value(keyId, 'keyId');
    }
  }

  final String keyId;

  @override
  String toString() => 'InstalledEphemeralContentKey(<redacted>)';
}

/// Account/session key-agreement boundary. Implementations unwrap inside a
/// native secure enclave/Keychain-capable component and return only an opaque
/// installed key id. Raw content keys must never be returned to this layer.
abstract interface class EphemeralLeaseKeyUnwrapPort {
  Future<InstalledEphemeralContentKey> unwrapAndInstall({
    required String messageId,
    required String leaseId,
    required String wrappedKey,
    required int leaseVersion,
  });
}

/// Safe default while the account key-agreement bridge is unavailable.
final class FailClosedEphemeralLeaseKeyUnwrapPort
    implements EphemeralLeaseKeyUnwrapPort {
  const FailClosedEphemeralLeaseKeyUnwrapPort();

  @override
  Future<InstalledEphemeralContentKey> unwrapAndInstall({
    required String messageId,
    required String leaseId,
    required String wrappedKey,
    required int leaseVersion,
  }) => Future<InstalledEphemeralContentKey>.error(
    const EphemeralDecryptException('key_unwrap_unavailable'),
  );
}

/// Plaintext resource whose public surface contains only an opaque id and
/// media type. The backing protected file is deleted exactly once on dispose.
final class OpaqueProtectedLocalMediaResource
    implements ProtectedMediaResource {
  OpaqueProtectedLocalMediaResource({
    required EphemeralProtectedFile file,
    required this.mediaType,
    required Future<void> Function(EphemeralProtectedFile file) delete,
  }) : _file = file,
       _delete = delete;

  EphemeralProtectedFile? _file;
  final Future<void> Function(EphemeralProtectedFile file) _delete;
  Future<void>? _disposeFuture;

  @override
  final EphemeralMediaType mediaType;

  @override
  String get opaqueId => _file?.opaqueId ?? 'disposed';

  bool get isDisposed => _file == null;

  @override
  Future<void> disposeSecurely() {
    final existing = _disposeFuture;
    if (existing != null) return existing;
    final future = _performDispose();
    _disposeFuture = future;
    return future;
  }

  Future<void> _performDispose() async {
    final file = _file;
    _file = null;
    if (file != null) await _delete(file);
  }

  @override
  String toString() =>
      'OpaqueProtectedLocalMediaResource(type: ${mediaType.wireName}, '
      'state: ${isDisposed ? 'disposed' : 'available'})';
}

/// Composes lease-key installation with the native protected-file store. It
/// never falls back to dummy crypto or a server-provided raw base64 key.
final class MethodChannelEphemeralLeaseMediaDecryptor
    implements EphemeralLeaseMediaDecryptor {
  MethodChannelEphemeralLeaseMediaDecryptor({
    required MethodChannelEphemeralMediaStore store,
    EphemeralLeaseKeyUnwrapPort keyUnwrapper =
        const FailClosedEphemeralLeaseKeyUnwrapPort(),
  }) : _store = store,
       _keyUnwrapper = keyUnwrapper;

  final MethodChannelEphemeralMediaStore _store;
  final EphemeralLeaseKeyUnwrapPort _keyUnwrapper;
  final Map<String, InstalledEphemeralContentKey> _installedKeys =
      <String, InstalledEphemeralContentKey>{};

  @override
  Future<ProtectedMediaResource> decrypt({
    required String messageId,
    required EphemeralMediaType mediaType,
    required EphemeralOpenLease lease,
    required EphemeralProtectedFile encryptedFile,
  }) async {
    final identity = _identity(messageId, lease.leaseId);
    if (_installedKeys.containsKey(identity)) {
      throw const EphemeralDecryptException('decrypt_already_started');
    }

    InstalledEphemeralContentKey? installedKey;
    EphemeralProtectedFile? destination;
    try {
      installedKey = await _keyUnwrapper.unwrapAndInstall(
        messageId: messageId,
        leaseId: lease.leaseId,
        wrappedKey: lease.wrappedKey,
        leaseVersion: lease.version,
      );
      _installedKeys[identity] = installedKey;
      destination = await _store.createDestination(
        messageId: messageId,
        extension: mediaType == EphemeralMediaType.photo ? 'jpg' : 'mp4',
      );
      await _store.decryptToProtectedFile(
        encryptedFile: encryptedFile,
        destination: destination,
        keyId: installedKey.keyId,
      );
      return OpaqueProtectedLocalMediaResource(
        file: destination,
        mediaType: mediaType,
        delete: _store.secureDelete,
      );
    } on EphemeralDecryptException {
      await _cleanupFailedDecrypt(identity, installedKey, destination);
      rethrow;
    } on Object {
      await _cleanupFailedDecrypt(identity, installedKey, destination);
      throw const EphemeralDecryptException('decrypt_failed');
    }
  }

  @override
  Future<void> destroyKeyMaterial({
    required String messageId,
    required EphemeralOpenLease lease,
  }) async {
    final key = _installedKeys.remove(_identity(messageId, lease.leaseId));
    if (key == null) return;
    try {
      await _store.deleteKey(key.keyId);
    } on Object {
      throw const EphemeralDecryptException('key_delete_failed');
    }
  }

  Future<void> _cleanupFailedDecrypt(
    String identity,
    InstalledEphemeralContentKey? key,
    EphemeralProtectedFile? destination,
  ) async {
    _installedKeys.remove(identity);
    if (destination != null) {
      try {
        await _store.secureDelete(destination);
      } on Object {
        // Native orphan cleanup remains the fallback.
      }
    }
    if (key != null) {
      try {
        await _store.deleteKey(key.keyId);
      } on Object {
        // Keychain cleanup will be retried by account/logout maintenance.
      }
    }
  }

  String _identity(String messageId, String leaseId) {
    if (messageId.trim().isEmpty || leaseId.trim().isEmpty) {
      throw ArgumentError('Message and lease identifiers are required');
    }
    return '$messageId\u0000$leaseId';
  }
}

final class EphemeralDecryptException implements Exception {
  const EphemeralDecryptException(this.code);

  final String code;

  @override
  String toString() => 'EphemeralDecryptException: $code';
}
