import 'dart:async';
import 'dart:typed_data';

import '../data/ephemeral_media_storage.dart';

abstract interface class EphemeralProtectedDownloadSink {
  EphemeralProtectedFile get destination;

  Future<void> add(Uint8List bytes);
  Future<void> commit();
  Future<void> rollback();
}

/// Native streaming boundary. Implementations must write directly to the
/// opaque destination and must not expose its filesystem path to Dart logs or
/// route bytes through the ordinary image/video cache.
abstract interface class EphemeralProtectedDownloadSinkFactory {
  Future<EphemeralProtectedDownloadSink> open(
    EphemeralProtectedFile destination,
  );
}

/// Production ciphertext sink for [MethodChannelEphemeralMediaStore].
///
/// Dart owns only an opaque write token. The native bridge owns the file
/// handle, protected path, byte limit, fsync, resource-registry registration
/// and rollback. Each platform-channel payload is bounded even if an HTTP
/// adapter yields a very large chunk.
final class MethodChannelEphemeralProtectedDownloadSinkFactory
    implements EphemeralProtectedDownloadSinkFactory {
  MethodChannelEphemeralProtectedDownloadSinkFactory({
    required MethodChannelEphemeralMediaStore store,
    this.maxEncryptedBytes = 512 * 1024 * 1024,
    this.maxAppendBytes = 256 * 1024,
  }) : _store = store {
    if (maxEncryptedBytes <= 0 ||
        maxEncryptedBytes > maximumNativeEncryptedBytes) {
      throw ArgumentError.value(maxEncryptedBytes, 'maxEncryptedBytes');
    }
    if (maxAppendBytes <= 0 || maxAppendBytes > maximumNativeAppendBytes) {
      throw ArgumentError.value(maxAppendBytes, 'maxAppendBytes');
    }
  }

  static const int maximumNativeEncryptedBytes = 1024 * 1024 * 1024;
  static const int maximumNativeAppendBytes = 1024 * 1024;

  final MethodChannelEphemeralMediaStore _store;
  final int maxEncryptedBytes;
  final int maxAppendBytes;

  @override
  Future<EphemeralProtectedDownloadSink> open(
    EphemeralProtectedFile destination,
  ) async {
    final writeId = await _store.beginEncryptedDownloadWrite(
      destination: destination,
      maxEncryptedBytes: maxEncryptedBytes,
      maxAppendBytes: maxAppendBytes,
    );
    return _MethodChannelEphemeralProtectedDownloadSink(
      store: _store,
      destination: destination,
      writeId: writeId,
      maxAppendBytes: maxAppendBytes,
    );
  }
}

enum _ProtectedSinkState { open, committed, rolledBack }

final class _MethodChannelEphemeralProtectedDownloadSink
    implements EphemeralProtectedDownloadSink {
  _MethodChannelEphemeralProtectedDownloadSink({
    required MethodChannelEphemeralMediaStore store,
    required this.destination,
    required String writeId,
    required int maxAppendBytes,
  }) : _store = store,
       _writeId = writeId,
       _maxAppendBytes = maxAppendBytes;

  final MethodChannelEphemeralMediaStore _store;
  final String _writeId;
  final int _maxAppendBytes;

  @override
  final EphemeralProtectedFile destination;

  _ProtectedSinkState _state = _ProtectedSinkState.open;
  Future<void> _operationTail = Future<void>.value();

  @override
  Future<void> add(Uint8List bytes) {
    if (bytes.isEmpty) return Future<void>.value();
    return _serialize(() async {
      if (_state != _ProtectedSinkState.open) {
        throw const EphemeralStorageException('protected_write_not_open');
      }
      var offset = 0;
      while (offset < bytes.length) {
        final end = (offset + _maxAppendBytes).clamp(0, bytes.length);
        await _store.appendEncryptedDownloadWrite(
          writeId: _writeId,
          encryptedBytes: Uint8List.sublistView(bytes, offset, end),
        );
        offset = end;
      }
    });
  }

  @override
  Future<void> commit() => _serialize(() async {
    if (_state == _ProtectedSinkState.committed) return;
    if (_state == _ProtectedSinkState.rolledBack) {
      throw const EphemeralStorageException('protected_write_rolled_back');
    }
    await _store.commitEncryptedDownloadWrite(_writeId);
    _state = _ProtectedSinkState.committed;
  });

  @override
  Future<void> rollback() => _serialize(() async {
    if (_state == _ProtectedSinkState.rolledBack) return;
    // Rollback after a successful commit is intentionally supported: it
    // unregisters and unlinks the encrypted asset if a later transaction step
    // fails before ownership is handed to the decryptor.
    await _store.rollbackEncryptedDownloadWrite(_writeId);
    _state = _ProtectedSinkState.rolledBack;
  });

  Future<void> _serialize(Future<void> Function() operation) {
    final completer = Completer<void>();
    _operationTail = _operationTail
        .catchError((Object _) {
          // A failed append/commit must not prevent a later native rollback.
        })
        .then((_) async {
          try {
            await operation();
            completer.complete();
          } on Object catch (error, stackTrace) {
            completer.completeError(error, stackTrace);
          }
        });
    return completer.future;
  }
}
