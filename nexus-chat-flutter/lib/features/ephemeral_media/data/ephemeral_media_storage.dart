import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/ephemeral_media_models.dart';

/// Opaque handle to a file owned by a protected store. Feature code must not
/// derive a path from this value or place it in an ordinary media cache.
abstract interface class EphemeralProtectedFile {
  String get opaqueId;
}

abstract interface class ProtectedMediaResource {
  String get opaqueId;
  EphemeralMediaType get mediaType;

  /// Releases decoded frames, player items and any plaintext backing file.
  Future<void> disposeSecurely();
}

@immutable
final class EphemeralPreparedUpload {
  const EphemeralPreparedUpload({
    required this.encryptedFile,
    required this.keyId,
    required this.wrappedKey,
    required this.ephemeralPublicKey,
    required this.algorithm,
    required this.formatVersion,
    required this.keyWrapAlgorithm,
  });

  final EphemeralProtectedFile encryptedFile;
  final String keyId;
  final String? wrappedKey;
  final String? ephemeralPublicKey;

  /// Algorithm used for the encrypted media container itself.
  final String algorithm;
  final int? formatVersion;

  /// Algorithm used only to wrap the content key for the recipient. It must
  /// never be confused with [algorithm].
  final String? keyWrapAlgorithm;
}

/// Crypto is deliberately injectable. There is no plaintext or hash-only
/// fallback: if a platform implementation is unavailable, sending must fail
/// closed rather than pretending media is encrypted.
abstract interface class EphemeralMediaCryptoStore {
  Future<EphemeralPreparedUpload> encryptForUpload({
    required String sourcePath,
    required String messageId,
    String? recipientPublicKey,
    bool deleteSource = true,
  });

  Future<void> decryptToProtectedFile({
    required EphemeralProtectedFile encryptedFile,
    required EphemeralProtectedFile destination,
    String? keyId,
    String? contentKeyBase64,
  });

  Future<void> deleteKey(String keyId);
}

/// Process/account lifecycle maintenance for native ephemeral key material.
/// This is intentionally separate from normal crypto operations so a host
/// cannot accidentally treat a missing implementation as successful cleanup.
abstract interface class EphemeralMediaKeyMaintenanceStore {
  Future<void> deleteAllEphemeralKeys();
}

abstract interface class EphemeralMediaTemporaryFileStore {
  Future<EphemeralProtectedFile> createDestination({
    required String messageId,
    required String extension,
  });

  Future<void> secureDelete(EphemeralProtectedFile file);

  Future<int> cleanupOrphans({required DateTime olderThan});
}

/// Exact adapter for the native bridge owned by the host app. The bridge is
/// expected to apply iOS file protection and backup exclusion to its directory.
final class MethodChannelEphemeralMediaStore
    implements
        EphemeralMediaCryptoStore,
        EphemeralMediaTemporaryFileStore,
        EphemeralMediaKeyMaintenanceStore {
  MethodChannelEphemeralMediaStore({
    MethodChannel channel = const MethodChannel('com.nexus/ephemeral_media'),
    Random? secureRandom,
  }) : _channel = channel,
       _random = secureRandom ?? Random.secure();

  final MethodChannel _channel;
  final Random _random;
  String? _protectedDirectory;

  @override
  Future<EphemeralPreparedUpload> encryptForUpload({
    required String sourcePath,
    required String messageId,
    String? recipientPublicKey,
    bool deleteSource = true,
  }) async {
    _validatePath(sourcePath, 'sourcePath');
    _validateOpaque(messageId, 'messageId');
    final resourceId = _randomOpaqueId();
    final arguments = <String, Object?>{
      'sourcePath': sourcePath,
      'messageId': messageId,
      // Native code owns the opaque-id -> protected URL mapping. The id is
      // safe to pass to upload/rendering APIs; the URL never is.
      'resourceId': resourceId,
      'deleteSource': deleteSource,
    };
    if (recipientPublicKey != null) {
      arguments['recipientPublicKey'] = recipientPublicKey;
    }
    final raw = await _invoke<Object?>('encryptFile', arguments);
    final result = _strictStringMap(raw, 'encryptFile result');
    final encryptedPath = _requiredString(result, 'encryptedPath');
    final keyId = _requiredString(result, 'keyId');
    final algorithm = _requiredString(result, 'algorithm');
    if (!_allowedAlgorithms.contains(algorithm)) {
      throw const EphemeralStorageException('Unsupported crypto algorithm');
    }
    final format = _optionalString(result, 'format');
    if (format != null && format != algorithm) {
      throw const EphemeralStorageException('Inconsistent crypto format');
    }
    final formatVersion = _optionalPositiveInt(result, 'formatVersion');
    final wrappedKey = _optionalString(result, 'wrappedKey');
    final ephemeralPublicKey = _optionalString(result, 'ephemeralPublicKey');
    final keyWrapAlgorithm = _optionalString(result, 'keyWrapAlgorithm');
    final hasAnyKeyWrapMetadata =
        wrappedKey != null ||
        ephemeralPublicKey != null ||
        keyWrapAlgorithm != null;
    if (hasAnyKeyWrapMetadata &&
        (wrappedKey == null ||
            ephemeralPublicKey == null ||
            keyWrapAlgorithm == null ||
            !_allowedKeyWrapAlgorithms.contains(keyWrapAlgorithm))) {
      throw const EphemeralStorageException('Invalid key-wrap metadata');
    }
    if (recipientPublicKey != null && !hasAnyKeyWrapMetadata) {
      throw const EphemeralStorageException('Missing key-wrap metadata');
    }
    return EphemeralPreparedUpload(
      encryptedFile: _MethodChannelProtectedFile(
        path: encryptedPath,
        opaqueId: resourceId,
      ),
      keyId: keyId,
      wrappedKey: wrappedKey,
      ephemeralPublicKey: ephemeralPublicKey,
      algorithm: algorithm,
      formatVersion: formatVersion,
      keyWrapAlgorithm: keyWrapAlgorithm,
    );
  }

  @override
  Future<void> decryptToProtectedFile({
    required EphemeralProtectedFile encryptedFile,
    required EphemeralProtectedFile destination,
    String? keyId,
    String? contentKeyBase64,
  }) async {
    if ((keyId == null) == (contentKeyBase64 == null)) {
      throw ArgumentError(
        'Exactly one of keyId or contentKeyBase64 must be supplied',
      );
    }
    final source = _requireNativeFile(encryptedFile);
    final target = _requireNativeFile(destination);
    final arguments = <String, Object?>{
      'encryptedPath': source.path,
      'destinationPath': target.path,
      'resourceId': target.opaqueId,
    };
    if (keyId != null) arguments['keyId'] = keyId;
    if (contentKeyBase64 != null) {
      arguments['contentKeyBase64'] = contentKeyBase64;
    }
    await _invoke<void>('decryptFile', arguments);
  }

  @override
  Future<void> deleteKey(String keyId) async {
    _validateOpaque(keyId, 'keyId');
    await _invoke<void>('deleteKey', <String, Object?>{'keyId': keyId});
  }

  @override
  Future<void> deleteAllEphemeralKeys() => _invoke<void>('deleteAllKeys');

  @override
  Future<EphemeralProtectedFile> createDestination({
    required String messageId,
    required String extension,
  }) async {
    _validateOpaque(messageId, 'messageId');
    final safeExtension = extension.toLowerCase().replaceFirst('.', '');
    if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(safeExtension)) {
      throw ArgumentError.value(extension, 'extension');
    }
    final directory = await _prepareProtectedDirectory();
    final separator = directory.endsWith('/') ? '' : '/';
    final path = '$directory$separator${_randomOpaqueId()}.$safeExtension';
    return _MethodChannelProtectedFile(path: path, opaqueId: _randomOpaqueId());
  }

  /// Opens a native-owned, bounded ciphertext write. The returned id is an
  /// opaque capability; no destination path is returned to feature code.
  Future<String> beginEncryptedDownloadWrite({
    required EphemeralProtectedFile destination,
    required int maxEncryptedBytes,
    required int maxAppendBytes,
  }) async {
    if (maxEncryptedBytes <= 0 || maxAppendBytes <= 0) {
      throw ArgumentError('Protected write limits must be positive');
    }
    final nativeFile = _requireNativeFile(destination);
    final raw =
        await _invoke<Object?>('beginEncryptedDownloadWrite', <String, Object?>{
          'destinationPath': nativeFile.path,
          'resourceId': nativeFile.opaqueId,
          'maxEncryptedBytes': maxEncryptedBytes,
          'maxAppendBytes': maxAppendBytes,
        });
    final result = _strictStringMap(raw, 'protected write result');
    final writeId = _requiredString(result, 'writeId');
    _validateOpaque(writeId, 'writeId');
    return writeId;
  }

  Future<void> appendEncryptedDownloadWrite({
    required String writeId,
    required Uint8List encryptedBytes,
  }) async {
    _validateOpaque(writeId, 'writeId');
    if (encryptedBytes.isEmpty) return;
    await _invoke<void>('appendEncryptedDownloadWrite', <String, Object?>{
      'writeId': writeId,
      'bytes': encryptedBytes,
    });
  }

  Future<void> commitEncryptedDownloadWrite(String writeId) async {
    _validateOpaque(writeId, 'writeId');
    await _invoke<void>('commitEncryptedDownloadWrite', <String, Object?>{
      'writeId': writeId,
    });
  }

  Future<void> rollbackEncryptedDownloadWrite(String writeId) async {
    _validateOpaque(writeId, 'writeId');
    await _invoke<void>('rollbackEncryptedDownloadWrite', <String, Object?>{
      'writeId': writeId,
    });
  }

  @override
  Future<void> secureDelete(EphemeralProtectedFile file) async {
    final nativeFile = _requireNativeFile(file);
    await _invoke<void>('secureDeleteFile', <String, Object?>{
      'path': nativeFile.path,
      'resourceId': nativeFile.opaqueId,
    });
  }

  @override
  Future<int> cleanupOrphans({required DateTime olderThan}) async {
    final raw = await _invoke<Object?>('cleanupOrphans', <String, Object?>{
      'olderThanEpochSeconds': olderThan.toUtc().millisecondsSinceEpoch ~/ 1000,
    });
    if (raw == null) return 0;
    if (raw is int && raw >= 0) return raw;
    if (raw is Map) {
      final result = _strictStringMap(raw, 'cleanupOrphans result');
      final deletedCount = result['deletedCount'];
      if (deletedCount is int && deletedCount >= 0) return deletedCount;
    }
    throw const EphemeralStorageException('Invalid cleanup result');
  }

  Future<String> _prepareProtectedDirectory() async {
    final existing = _protectedDirectory;
    if (existing != null) return existing;
    final raw = await _invoke<Object?>('prepareProtectedDirectory');
    final path = switch (raw) {
      String value => value,
      Map value => _requiredString(
        _strictStringMap(value, 'protected directory result'),
        'path',
      ),
      _ => throw const EphemeralStorageException(
        'Invalid protected directory result',
      ),
    };
    _validatePath(path, 'protectedDirectory');
    _protectedDirectory = path;
    return path;
  }

  _MethodChannelProtectedFile _requireNativeFile(EphemeralProtectedFile file) {
    if (file is! _MethodChannelProtectedFile) {
      throw ArgumentError(
        'File handle belongs to another protected-store implementation',
      );
    }
    return file;
  }

  String _randomOpaqueId() {
    final bytes = List<int>.generate(18, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const EphemeralStorageException('native_bridge_unavailable');
    } on PlatformException {
      final code = switch (method) {
        'prepareProtectedDirectory' => 'protected_directory_failed',
        'encryptFile' => 'native_encrypt_failed',
        'decryptFile' => 'native_decrypt_failed',
        'deleteKey' => 'native_key_delete_failed',
        'deleteAllKeys' => 'native_key_cleanup_failed',
        'secureDeleteFile' => 'native_file_delete_failed',
        'cleanupOrphans' => 'native_cleanup_failed',
        'beginEncryptedDownloadWrite' => 'protected_write_open_failed',
        'appendEncryptedDownloadWrite' => 'protected_write_append_failed',
        'commitEncryptedDownloadWrite' => 'protected_write_commit_failed',
        'rollbackEncryptedDownloadWrite' => 'protected_write_rollback_failed',
        _ => 'native_operation_failed',
      };
      throw EphemeralStorageException(code);
    }
  }

  static const Set<String> _allowedAlgorithms = <String>{
    'AES-256-GCM',
    'CHACHA20-POLY1305',
    'nexus-chunked-aes-gcm',
  };

  static const Set<String> _allowedKeyWrapAlgorithms = <String>{
    'P256-HKDF-SHA256+A256GCM',
  };
}

final class _MethodChannelProtectedFile implements EphemeralProtectedFile {
  const _MethodChannelProtectedFile({
    required this.path,
    required this.opaqueId,
  });

  final String path;

  @override
  final String opaqueId;
}

final class EphemeralStorageException implements Exception {
  const EphemeralStorageException(this.code);

  /// Sanitized machine-readable code. Native error details are intentionally
  /// not retained because they can include filesystem paths or key metadata.
  final String code;

  @override
  String toString() => 'EphemeralStorageException: $code';
}

Map<String, Object?> _strictStringMap(Object? value, String name) {
  if (value is! Map) throw EphemeralStorageException('Invalid $name');
  final output = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw EphemeralStorageException('Invalid $name');
    }
    output[entry.key as String] = entry.value;
  }
  return output;
}

String _requiredString(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result is! String || result.trim().isEmpty) {
    throw EphemeralStorageException('Missing $key');
  }
  return result;
}

String? _optionalString(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! String || result.trim().isEmpty) {
    throw EphemeralStorageException('Invalid $key');
  }
  return result;
}

int? _optionalPositiveInt(Map<String, Object?> value, String key) {
  final result = value[key];
  if (result == null) return null;
  if (result is! int || result <= 0) {
    throw EphemeralStorageException('Invalid $key');
  }
  return result;
}

void _validateOpaque(String value, String name) {
  if (value.trim().isEmpty || value.length > 512) {
    throw ArgumentError.value(value, name);
  }
}

void _validatePath(String value, String name) {
  if (value.trim().isEmpty || value.contains('\u0000')) {
    throw ArgumentError.value(value, name);
  }
}
