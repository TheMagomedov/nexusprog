import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../application/ephemeral_media_coordinator.dart';
import '../data/ephemeral_media_services.dart';
import '../data/ephemeral_media_storage.dart';
import 'ephemeral_protected_download_sink.dart';

typedef EphemeralCiphertextDigestProvider =
    FutureOr<String?> Function(String messageId);

abstract interface class EphemeralSignedUrlValidator {
  bool isValid(Uri url);
}

/// Creates a client with no application interceptors. In particular, it does
/// not inherit the API client's URL/body logger or authentication interceptor.
Dio createDedicatedEphemeralDownloadDio({BaseOptions? options}) {
  final dio = Dio(options);
  dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
  return dio;
}

/// Conservative validator for common signed-CDN query formats. Projects with
/// a private signing format should inject an equally strict validator.
final class StandardEphemeralSignedUrlValidator
    implements EphemeralSignedUrlValidator {
  const StandardEphemeralSignedUrlValidator();

  static const Set<String> _signatureKeys = <String>{
    'signature',
    'sig',
    'token',
    'x-amz-signature',
    'x-goog-signature',
    'cloudfront-signature',
  };

  @override
  bool isValid(Uri url) {
    if (url.scheme != 'https' ||
        !url.hasAuthority ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.fragment.isNotEmpty) {
      return false;
    }
    return url.queryParameters.entries.any(
      (entry) =>
          _signatureKeys.contains(entry.key.toLowerCase()) &&
          entry.value.trim().isNotEmpty,
    );
  }
}

/// Dedicated streaming downloader for encrypted bytes. It deliberately uses
/// `ResponseType.stream`, rejects redirects, sets no-store headers and writes
/// only through [EphemeralProtectedDownloadSink].
final class DioEphemeralEncryptedMediaLoader
    implements EphemeralEncryptedMediaLoader {
  DioEphemeralEncryptedMediaLoader({
    required Dio dio,
    required EphemeralMediaTemporaryFileStore protectedFileStore,
    required EphemeralProtectedDownloadSinkFactory sinkFactory,
    EphemeralSignedUrlValidator signedUrlValidator =
        const StandardEphemeralSignedUrlValidator(),
    EphemeralCiphertextDigestProvider? expectedDigest,
    this.maxEncryptedBytes = 512 * 1024 * 1024,
  }) : _dio = dio,
       _protectedFileStore = protectedFileStore,
       _sinkFactory = sinkFactory,
       _signedUrlValidator = signedUrlValidator,
       _expectedDigest = expectedDigest {
    if (maxEncryptedBytes <= 0) {
      throw ArgumentError.value(maxEncryptedBytes, 'maxEncryptedBytes');
    }
  }

  /// This constructor makes the production ownership explicit: destinations
  /// always originate in [MethodChannelEphemeralMediaStore]. A native chunk
  /// sink is still required because the store intentionally hides paths.
  factory DioEphemeralEncryptedMediaLoader.forMethodChannelStore({
    required Dio dio,
    required MethodChannelEphemeralMediaStore store,
    EphemeralProtectedDownloadSinkFactory? sinkFactory,
    EphemeralSignedUrlValidator signedUrlValidator =
        const StandardEphemeralSignedUrlValidator(),
    EphemeralCiphertextDigestProvider? expectedDigest,
    int maxEncryptedBytes = 512 * 1024 * 1024,
  }) => DioEphemeralEncryptedMediaLoader(
    dio: dio,
    protectedFileStore: store,
    sinkFactory:
        sinkFactory ??
        MethodChannelEphemeralProtectedDownloadSinkFactory(
          store: store,
          maxEncryptedBytes: maxEncryptedBytes,
        ),
    signedUrlValidator: signedUrlValidator,
    expectedDigest: expectedDigest,
    maxEncryptedBytes: maxEncryptedBytes,
  );

  final Dio _dio;
  final EphemeralMediaTemporaryFileStore _protectedFileStore;
  final EphemeralProtectedDownloadSinkFactory _sinkFactory;
  final EphemeralSignedUrlValidator _signedUrlValidator;
  final EphemeralCiphertextDigestProvider? _expectedDigest;
  final int maxEncryptedBytes;

  @override
  Future<EphemeralProtectedFile> download({
    required String messageId,
    required EphemeralOpenLease lease,
    required EphemeralDownloadProgress onProgress,
  }) async {
    if (messageId.trim().isEmpty || messageId.contains('\u0000')) {
      throw ArgumentError.value(messageId, 'messageId');
    }
    if (!_signedUrlValidator.isValid(lease.encryptedUrl)) {
      throw const EphemeralDownloadException('invalid_signed_url');
    }
    if (_dio.interceptors.isNotEmpty) {
      // A dedicated Dio prevents generic logging/auth interceptors from
      // persisting the short-lived signed URL.
      throw const EphemeralDownloadException('dedicated_client_required');
    }

    EphemeralProtectedFile? destination;
    EphemeralProtectedDownloadSink? sink;
    try {
      destination = await _protectedFileStore.createDestination(
        messageId: messageId,
        extension: 'nxenc',
      );
      sink = await _sinkFactory.open(destination);
      if (!identical(sink.destination, destination) &&
          sink.destination.opaqueId != destination.opaqueId) {
        throw const EphemeralDownloadException('destination_mismatch');
      }

      final response = await _dio.get<ResponseBody>(
        lease.encryptedUrl.toString(),
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (status) => status == 200,
          receiveDataWhenStatusError: false,
          headers: const <String, Object?>{
            'Cache-Control': 'no-store',
            'Pragma': 'no-cache',
            Headers.acceptHeader: 'application/octet-stream',
          },
          extra: const <String, Object?>{
            'nexus_sensitive_url': true,
            'nexus_disable_logging': true,
          },
        ),
      );
      final body = response.data;
      if (response.statusCode != 200 || body == null) {
        throw const EphemeralDownloadException('download_rejected');
      }
      final declaredLength = body.contentLength;
      if (declaredLength == 0 || declaredLength > maxEncryptedBytes) {
        throw const EphemeralDownloadException('invalid_content_length');
      }

      final expected = (await _expectedDigest?.call(messageId))?.toLowerCase();
      if (expected != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(expected)) {
        throw const EphemeralDownloadException('invalid_expected_digest');
      }
      final digestResult = _SingleDigestSink();
      final digestSink = sha256.startChunkedConversion(digestResult);
      var received = 0;
      onProgress(0);
      await for (final chunk in body.stream) {
        if (chunk.isEmpty) continue;
        received += chunk.length;
        if (received > maxEncryptedBytes ||
            (declaredLength >= 0 && received > declaredLength)) {
          throw const EphemeralDownloadException('download_too_large');
        }
        digestSink.add(chunk);
        await sink.add(chunk);
        if (declaredLength > 0) {
          onProgress((received / declaredLength).clamp(0.0, 1.0));
        }
      }
      digestSink.close();
      if (received == 0 ||
          (declaredLength >= 0 && received != declaredLength)) {
        throw const EphemeralDownloadException('truncated_download');
      }
      if (expected != null && digestResult.value?.toString() != expected) {
        throw const EphemeralDownloadException('ciphertext_integrity_failed');
      }
      await sink.commit();
      onProgress(1);
      return destination;
    } on EphemeralDownloadException {
      await _rollback(sink, destination);
      rethrow;
    } on DioException catch (error) {
      await _rollback(sink, destination);
      final code = error.type == DioExceptionType.cancel
          ? 'download_cancelled'
          : 'download_failed';
      throw EphemeralDownloadException(code);
    } on Object {
      await _rollback(sink, destination);
      throw const EphemeralDownloadException('download_failed');
    }
  }

  Future<void> _rollback(
    EphemeralProtectedDownloadSink? sink,
    EphemeralProtectedFile? destination,
  ) async {
    if (sink != null) {
      try {
        await sink.rollback();
      } on Object {
        // Protected-store orphan cleanup is the final fallback.
      }
    }
    if (destination != null) {
      try {
        await _protectedFileStore.secureDelete(destination);
      } on Object {
        // Protected-store orphan cleanup is the final fallback.
      }
    }
  }
}

final class _SingleDigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

final class EphemeralDownloadException implements Exception {
  const EphemeralDownloadException(this.code);

  final String code;

  @override
  String toString() => 'EphemeralDownloadException: $code';
}
