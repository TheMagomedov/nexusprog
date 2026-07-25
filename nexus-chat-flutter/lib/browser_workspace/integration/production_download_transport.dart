import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../features/downloads/application/nexus_download_manager.dart';
import '../../features/downloads/domain/nexus_download_models.dart';
import 'document_cache.dart';
import 'document_source_runtime.dart';

/// Creates a data-plane client with no ApiClient auth, cookie or logging
/// interceptors. Signed external storage URLs must use this client only.
Dio createDedicatedBrowserDownloadDio({BaseOptions? options}) {
  final dio = Dio(
    options ??
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(minutes: 5),
          sendTimeout: const Duration(seconds: 20),
        ),
  );
  dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
  return dio;
}

abstract interface class EncryptedDocumentMaterializer {
  /// Decrypts [ciphertext] into [plaintextDestination] without exposing keys to
  /// logs or placing plaintext in a general browser/media cache.
  Future<File> materialize({
    required File ciphertext,
    required File plaintextDestination,
    required ImmutableDocumentRemoteReference reference,
  });
}

/// Fail-closed production default. E2EE deployments inject their native
/// protected-file implementation into the session registry.
class RejectingEncryptedDocumentMaterializer
    implements EncryptedDocumentMaterializer {
  const RejectingEncryptedDocumentMaterializer();

  @override
  Future<File> materialize({
    required File ciphertext,
    required File plaintextDestination,
    required ImmutableDocumentRemoteReference reference,
  }) => throw const BrowserDocumentDownloadException(
    'e2ee_materializer_required',
    retryable: false,
  );
}

class BrowserDocumentDownloadException implements Exception {
  const BrowserDocumentDownloadException(this.code, {this.retryable = true});

  final String code;
  final bool retryable;

  @override
  String toString() => 'BrowserDocumentDownloadException($code)';
}

/// Central manager data-plane transport.
///
/// It resolves a fresh signed URL from an immutable asset revision, downloads
/// with an interceptor-free Dio, resumes through a deterministic partial file,
/// verifies SHA-256, and atomically moves the result into the Nexus-owned
/// BrowserWorkspace cache. No signed URL, auth header or provider path is
/// persisted by this class.
class DioBrowserDocumentDownloadTransport implements NexusDownloadTransport {
  DioBrowserDocumentDownloadTransport({
    required Dio downloadDio,
    required DocumentSignedUrlProvider signedUrls,
    required NexusBrowserDocumentCache cache,
    required String accountId,
    EncryptedDocumentMaterializer encryptedMaterializer =
        const RejectingEncryptedDocumentMaterializer(),
    this.maximumDownloadBytes = 1024 * 1024 * 1024,
  }) : _dio = downloadDio,
       _signedUrls = signedUrls,
       _cache = cache,
       _accountId = accountId,
       _encryptedMaterializer = encryptedMaterializer {
    if (maximumDownloadBytes <= 0) {
      throw ArgumentError.value(maximumDownloadBytes, 'maximumDownloadBytes');
    }
    if (_dio.interceptors.isNotEmpty) {
      throw ArgumentError(
        'downloadDio must not inherit authentication/logging interceptors',
      );
    }
  }

  final Dio _dio;
  final DocumentSignedUrlProvider _signedUrls;
  final NexusBrowserDocumentCache _cache;
  final String _accountId;
  final EncryptedDocumentMaterializer _encryptedMaterializer;
  final int maximumDownloadBytes;
  final Map<String, _DownloadOperation> _operations =
      <String, _DownloadOperation>{};
  bool _disposed = false;

  @override
  Future<void> start(
    NexusDownloadDescriptor descriptor, {
    required void Function(DownloadingState) onProgress,
    required void Function(String localFileId) onCompleted,
    required void Function(NexusDownloadFailure error) onFailed,
  }) async {
    if (_disposed) {
      onFailed(
        const NexusDownloadFailureCode(
          'download_transport_disposed',
          retryableValue: false,
        ),
      );
      return;
    }
    final reference = ImmutableDocumentRemoteReference.tryDecode(
      descriptor.remoteAssetReference,
    );
    if (descriptor.accountId != _accountId ||
        descriptor.contentKind != NexusDownloadContentKind.document ||
        reference == null ||
        reference.asset.cacheKey != descriptor.transferKey ||
        descriptor.expectedChecksum?.toLowerCase() !=
            reference.asset.checksum.toLowerCase()) {
      onFailed(
        const NexusDownloadFailureCode(
          'invalid_document_download_descriptor',
          retryableValue: false,
        ),
      );
      return;
    }
    final finalFile = _cache.completedFile(
      asset: reference.asset,
      fileName: descriptor.displayName,
    );
    final partialFile = _cache.partialFile(
      asset: reference.asset,
      fileName: descriptor.displayName,
    );
    final operation = _DownloadOperation(
      cancelToken: CancelToken(),
      partialFile: partialFile,
      finalFile: finalFile,
      ephemeral: reference.cachePolicy == DocumentCachePolicy.ephemeral,
    );
    final previous = _operations[descriptor.id];
    previous?.cancelToken.cancel('superseded');
    _operations[descriptor.id] = operation;
    try {
      if (!operation.ephemeral && !reference.encrypted) {
        final reusable = await _cache.reusableFile(
          asset: reference.asset,
          fileName: descriptor.displayName,
        );
        if (reusable != null) {
          if (!operation.cancelToken.isCancelled) onCompleted(reusable.path);
          return;
        }
      }
      final signed = await _signedUrls.resolve(reference.asset);
      if (!reference.encrypted && !signed.serverMalwareScanComplete) {
        throw const BrowserDocumentDownloadException(
          'malware_scan_required',
          retryable: false,
        );
      }
      await partialFile.parent.create(recursive: true);
      if (!await partialFile.exists()) {
        await partialFile.create(recursive: true);
      }
      final now = DateTime.now().toUtc();
      await _cache.writeMetadata(
        partialFile,
        DocumentCacheMetadata(
          assetCacheKey: reference.asset.cacheKey,
          serverMalwareScanComplete:
              reference.encrypted || signed.serverMalwareScanComplete,
          e2ee: reference.encrypted,
          ephemeral: operation.ephemeral || reference.encrypted,
          createdAt: now,
          lastAccessedAt: now,
        ),
      );
      await _cache.enforceBudget(preservingPath: partialFile.path);
      var checksumValid = await _cache.hasExpectedChecksum(
        partialFile,
        reference.asset.checksum,
      );
      if (!checksumValid) {
        await _download(
          descriptor: descriptor,
          reference: reference,
          initialSigned: signed,
          operation: operation,
          onProgress: onProgress,
        );
        if (operation.cancelToken.isCancelled) return;
        checksumValid = await _cache.hasExpectedChecksum(
          partialFile,
          reference.asset.checksum,
        );
      }
      if (!checksumValid) {
        try {
          await partialFile.delete();
        } on FileSystemException {
          // Best effort after integrity failure.
        }
        // A stale/corrupted resume segment is retried once from byte zero.
        await _download(
          descriptor: descriptor,
          reference: reference,
          initialSigned: signed,
          operation: operation,
          onProgress: onProgress,
        );
        if (operation.cancelToken.isCancelled) return;
        if (!await _cache.hasExpectedChecksum(
          partialFile,
          reference.asset.checksum,
        )) {
          await _cache.remove(partialFile);
          throw const BrowserDocumentDownloadException(
            'document_checksum_mismatch',
            retryable: false,
          );
        }
      }
      File materialized;
      if (reference.encrypted) {
        if (await finalFile.exists()) await finalFile.delete();
        materialized = await _encryptedMaterializer.materialize(
          ciphertext: partialFile,
          plaintextDestination: finalFile,
          reference: reference,
        );
        try {
          if (await partialFile.exists()) await partialFile.delete();
        } on FileSystemException {
          // Ciphertext cleanup is retried by cache eviction.
        }
      } else {
        if (await finalFile.exists()) await finalFile.delete();
        materialized = await partialFile.rename(finalFile.path);
      }
      await _cache.remove(partialFile);
      final controlled = await _cache.resolveControlledFile(materialized.path);
      final expectedControlled = await _cache.resolveControlledFile(
        finalFile.path,
      );
      final sameFile =
          controlled != null &&
          expectedControlled != null &&
          await FileSystemEntity.identical(
            controlled.path,
            expectedControlled.path,
          );
      if (!sameFile) {
        throw const BrowserDocumentDownloadException(
          'materializer_path_rejected',
          retryable: false,
        );
      }
      await _cache.writeMetadata(
        controlled,
        DocumentCacheMetadata(
          assetCacheKey: reference.asset.cacheKey,
          serverMalwareScanComplete:
              reference.encrypted || signed.serverMalwareScanComplete,
          e2ee: reference.encrypted,
          ephemeral: operation.ephemeral || reference.encrypted,
          createdAt: DateTime.now().toUtc(),
          lastAccessedAt: DateTime.now().toUtc(),
        ),
      );
      await _cache.enforceBudget(preservingPath: controlled.path);
      if (!operation.cancelToken.isCancelled) onCompleted(controlled.path);
    } on BrowserDocumentDownloadException catch (error) {
      if (!operation.cancelToken.isCancelled) {
        onFailed(
          NexusDownloadFailureCode(error.code, retryableValue: error.retryable),
        );
      }
    } on DocumentSignedUrlException catch (error) {
      if (!operation.cancelToken.isCancelled) {
        onFailed(
          NexusDownloadFailureCode(error.code, retryableValue: error.retryable),
        );
      }
    } on DioException catch (error) {
      if (!CancelToken.isCancel(error) && !operation.cancelToken.isCancelled) {
        onFailed(const NexusDownloadFailureCode('document_download_failed'));
      }
    } on FileSystemException {
      if (!operation.cancelToken.isCancelled) {
        onFailed(const NexusDownloadFailureCode('document_storage_failed'));
      }
    } on Object {
      if (!operation.cancelToken.isCancelled) {
        onFailed(const NexusDownloadFailureCode('document_download_failed'));
      }
    } finally {
      if (identical(_operations[descriptor.id], operation)) {
        _operations.remove(descriptor.id);
      }
    }
  }

  Future<void> _download({
    required NexusDownloadDescriptor descriptor,
    required ImmutableDocumentRemoteReference reference,
    required SignedDocumentDownload initialSigned,
    required _DownloadOperation operation,
    required void Function(DownloadingState) onProgress,
  }) async {
    var signed = initialSigned;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (operation.cancelToken.isCancelled) return;
      var existing = await operation.partialFile.exists()
          ? await operation.partialFile.length()
          : 0;
      final expected = descriptor.expectedSize;
      if (!reference.encrypted &&
          existing > 0 &&
          expected != null &&
          existing >= expected) {
        await operation.partialFile.delete();
        existing = 0;
      }
      final response = await _dio.get<ResponseBody>(
        signed.url.toString(),
        cancelToken: operation.cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          receiveDataWhenStatusError: false,
          validateStatus: (status) =>
              status == 200 || status == 206 || status == 401 || status == 403,
          headers: <String, Object?>{
            Headers.acceptHeader: 'application/octet-stream',
            'Cache-Control': 'no-store',
            'Pragma': 'no-cache',
            if (existing > 0) 'Range': 'bytes=$existing-',
          },
          extra: const <String, Object?>{
            'nexus_sensitive_url': true,
            'nexus_disable_logging': true,
            'nexus_skip_auth': true,
          },
        ),
      );
      if (response.statusCode == 401 || response.statusCode == 403) {
        await response.data?.stream.drain<void>();
        _signedUrls.invalidate(reference.asset);
        if (attempt == 0) {
          signed = await _signedUrls.resolve(
            reference.asset,
            forceRefresh: true,
          );
          continue;
        }
        throw const BrowserDocumentDownloadException('signed_url_expired');
      }
      final body = response.data;
      if (body == null) {
        throw const BrowserDocumentDownloadException('empty_download');
      }
      final append = response.statusCode == 206 && existing > 0;
      final initialBytes = append ? existing : 0;
      final total = _totalBytes(
        response: response,
        body: body,
        initialBytes: initialBytes,
      );
      if (total != null && (total <= 0 || total > maximumDownloadBytes)) {
        throw const BrowserDocumentDownloadException(
          'document_too_large',
          retryable: false,
        );
      }
      final sink = operation.partialFile.openWrite(
        mode: append ? FileMode.append : FileMode.write,
      );
      var received = initialBytes;
      try {
        onProgress(
          DownloadingState(receivedBytes: received, totalBytes: total),
        );
        await for (final chunk in body.stream) {
          if (operation.cancelToken.isCancelled) return;
          if (chunk.isEmpty) continue;
          received += chunk.length;
          if (received > maximumDownloadBytes ||
              (total != null && received > total)) {
            throw const BrowserDocumentDownloadException(
              'document_too_large',
              retryable: false,
            );
          }
          sink.add(chunk);
          onProgress(
            DownloadingState(receivedBytes: received, totalBytes: total),
          );
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received <= 0 || (total != null && received != total)) {
        throw const BrowserDocumentDownloadException('truncated_document');
      }
      if (!reference.encrypted &&
          expected != null &&
          expected > 0 &&
          received != expected) {
        throw const BrowserDocumentDownloadException('document_size_mismatch');
      }
      return;
    }
  }

  int? _totalBytes({
    required Response<ResponseBody> response,
    required ResponseBody body,
    required int initialBytes,
  }) {
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = range == null
        ? null
        : RegExp(r'^bytes\s+\d+-\d+/(\d+)$').firstMatch(range.trim());
    final rangedTotal = int.tryParse(match?.group(1) ?? '');
    if (rangedTotal != null) return rangedTotal;
    final contentLength = body.contentLength;
    if (contentLength < 0) return null;
    return initialBytes + contentLength;
  }

  @override
  Future<void> pause(String downloadId) async {
    _operations[downloadId]?.cancelToken.cancel('paused');
  }

  @override
  Future<void> cancel(String downloadId) async {
    final operation = _operations[downloadId];
    operation?.cancelToken.cancel('cancelled');
    if (operation != null) {
      try {
        if (await operation.partialFile.exists()) {
          await operation.partialFile.delete();
        }
      } on FileSystemException {
        // Best effort.
      }
      if (operation.ephemeral) await _cache.remove(operation.finalFile);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final operations = _operations.values.toList(growable: false);
    for (final operation in operations) {
      operation.cancelToken.cancel('session_disposed');
    }
    _operations.clear();
    for (final operation in operations.where((value) => value.ephemeral)) {
      await _cache.remove(operation.partialFile);
      await _cache.remove(operation.finalFile);
    }
    await _cache.deleteEphemeralFiles();
    _dio.close(force: true);
  }
}

class _DownloadOperation {
  const _DownloadOperation({
    required this.cancelToken,
    required this.partialFile,
    required this.finalFile,
    required this.ephemeral,
  });

  final CancelToken cancelToken;
  final File partialFile;
  final File finalFile;
  final bool ephemeral;
}
