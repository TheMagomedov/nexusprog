import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../documents/document_tab_coordinator.dart';
import '../documents/renderer_registry.dart';
import '../domain/document_models.dart';
import 'document_cache.dart';

class DocumentAssetApiRoutes {
  const DocumentAssetApiRoutes({this.assetPrefix = '/browser/document-assets'});

  final String assetPrefix;

  String signedDownload(DocumentAssetVersion asset) =>
      '$assetPrefix/${Uri.encodeComponent(asset.assetId)}/revisions/'
      '${asset.revision}/download';
}

class DocumentSignedUrlException implements Exception {
  const DocumentSignedUrlException(this.code, {this.retryable = false});

  final String code;
  final bool retryable;

  @override
  String toString() => 'DocumentSignedUrlException($code)';
}

class SignedDocumentDownload {
  const SignedDocumentDownload({
    required this.url,
    required this.expiresAt,
    required this.serverMalwareScanComplete,
  });

  final Uri url;
  final DateTime expiresAt;
  final bool serverMalwareScanComplete;

  bool isFresh(DateTime now) =>
      expiresAt.isAfter(now.toUtc().add(const Duration(seconds: 30)));
}

abstract interface class DocumentSignedUrlValidator {
  bool isValid(Uri value);
}

/// Rejects credentials, fragments, HTTP and unsigned arbitrary URLs.
class StandardDocumentSignedUrlValidator implements DocumentSignedUrlValidator {
  const StandardDocumentSignedUrlValidator();

  static const Set<String> _signatureKeys = <String>{
    'signature',
    'sig',
    'token',
    'x-amz-signature',
    'x-goog-signature',
    'cloudfront-signature',
  };

  @override
  bool isValid(Uri value) {
    final host = value.host.toLowerCase();
    if (value.scheme != 'https' ||
        value.host.isEmpty ||
        value.userInfo.isNotEmpty ||
        value.fragment.isNotEmpty ||
        _privateHost(host)) {
      return false;
    }
    return value.queryParameters.entries.any(
      (entry) =>
          _signatureKeys.contains(entry.key.toLowerCase()) &&
          entry.value.trim().isNotEmpty,
    );
  }

  bool _privateHost(String host) {
    if (host == 'localhost' ||
        host.endsWith('.local') ||
        host == '::' ||
        host == '::1' ||
        host.startsWith('fc') ||
        host.startsWith('fd') ||
        host.startsWith('fe8') ||
        host.startsWith('fe9') ||
        host.startsWith('fea') ||
        host.startsWith('feb')) {
      return true;
    }
    final parts = host.split('.').map(int.tryParse).toList(growable: false);
    if (parts.length != 4 || parts.any((part) => part == null)) return false;
    final first = parts[0]!;
    final second = parts[1]!;
    return first == 0 ||
        first == 10 ||
        first == 127 ||
        (first == 169 && second == 254) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
  }
}

abstract interface class DocumentSignedUrlProvider {
  Future<SignedDocumentDownload> resolve(
    DocumentAssetVersion asset, {
    bool forceRefresh = false,
  });

  void invalidate(DocumentAssetVersion asset);
}

/// Authenticated control-plane request. The returned CDN URL remains only in
/// memory and is never written into tab/download persistence.
class DioDocumentSignedUrlProvider implements DocumentSignedUrlProvider {
  DioDocumentSignedUrlProvider({
    required Dio authenticatedDio,
    this.routes = const DocumentAssetApiRoutes(),
    this.validator = const StandardDocumentSignedUrlValidator(),
    DateTime Function()? clock,
  }) : _dio = authenticatedDio,
       _clock = clock ?? DateTime.now;

  final Dio _dio;
  final DocumentAssetApiRoutes routes;
  final DocumentSignedUrlValidator validator;
  final DateTime Function() _clock;
  final Map<String, SignedDocumentDownload> _cache =
      <String, SignedDocumentDownload>{};
  final Map<String, Future<SignedDocumentDownload>> _inFlight =
      <String, Future<SignedDocumentDownload>>{};

  @override
  Future<SignedDocumentDownload> resolve(
    DocumentAssetVersion asset, {
    bool forceRefresh = false,
  }) {
    _requireAsset(asset);
    final key = asset.cacheKey;
    final current = _cache[key];
    if (!forceRefresh && current != null && current.isFresh(_clock())) {
      return Future<SignedDocumentDownload>.value(current);
    }
    if (!forceRefresh) {
      final pending = _inFlight[key];
      if (pending != null) return pending;
    }
    final request = _fetch(asset);
    _inFlight[key] = request;
    request
        .then<void>(
          (_) {
            if (identical(_inFlight[key], request)) _inFlight.remove(key);
          },
          onError: (Object _, StackTrace _) {
            if (identical(_inFlight[key], request)) _inFlight.remove(key);
          },
        )
        .ignore();
    return request;
  }

  Future<SignedDocumentDownload> _fetch(DocumentAssetVersion asset) async {
    final response = await _dio.get<Object?>(
      routes.signedDownload(asset),
      queryParameters: <String, Object?>{'checksum': asset.checksum},
      options: Options(
        extra: const <String, Object?>{
          'nexus_sensitive_response': true,
          'nexus_disable_logging': true,
        },
      ),
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw DocumentSignedUrlException(
        'signed_url_failed',
        retryable: status == 408 || status == 429 || status >= 500,
      );
    }
    final data = response.data;
    if (data is! Map<Object?, Object?>) {
      throw const DocumentSignedUrlException('invalid_signed_url_response');
    }
    final map = data.map((key, value) => MapEntry('$key', value));
    final nested = map['download'];
    final payload = nested is Map<Object?, Object?>
        ? nested.map((key, value) => MapEntry('$key', value))
        : map;
    final url = Uri.tryParse(
      (payload['url'] ?? payload['download_url'])?.toString() ?? '',
    );
    if (url == null || !validator.isValid(url)) {
      throw const DocumentSignedUrlException('unsafe_signed_url');
    }
    final responseAssetId = (payload['asset_id'] ?? payload['assetId'])
        ?.toString();
    final responseRevision =
        (payload['revision'] as num?)?.toInt() ??
        int.tryParse(payload['revision']?.toString() ?? '');
    final responseChecksum = (payload['checksum'] as String?)
        ?.trim()
        .toLowerCase();
    if ((responseAssetId != null && responseAssetId != asset.assetId) ||
        (responseRevision != null && responseRevision != asset.revision) ||
        (responseChecksum != null &&
            responseChecksum.isNotEmpty &&
            responseChecksum != asset.checksum.toLowerCase())) {
      throw const DocumentSignedUrlException('asset_revision_mismatch');
    }
    final expiry = DateTime.tryParse(
      (payload['expires_at'] ?? payload['expiresAt'])?.toString() ?? '',
    );
    if (expiry == null ||
        !expiry.toUtc().isAfter(
          _clock().toUtc().add(const Duration(seconds: 5)),
        )) {
      throw const DocumentSignedUrlException('expired_signed_url');
    }
    final result = SignedDocumentDownload(
      url: url,
      expiresAt: expiry.toUtc(),
      serverMalwareScanComplete:
          payload['malware_scan_complete'] as bool? ??
          payload['malwareScanComplete'] as bool? ??
          false,
    );
    _cache[asset.cacheKey] = result;
    return result;
  }

  @override
  void invalidate(DocumentAssetVersion asset) => _cache.remove(asset.cacheKey);

  static void _requireAsset(DocumentAssetVersion asset) {
    if (asset.assetId.trim().isEmpty ||
        asset.assetId.contains('\u0000') ||
        asset.revision < 0 ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(asset.checksum.trim())) {
      throw const DocumentSignedUrlException('invalid_asset_revision');
    }
  }
}

enum DocumentCachePolicy { reusable, ephemeral }

class ImmutableDocumentRemoteReference {
  const ImmutableDocumentRemoteReference({
    required this.asset,
    required this.cachePolicy,
    required this.encrypted,
  });

  final DocumentAssetVersion asset;
  final DocumentCachePolicy cachePolicy;
  final bool encrypted;

  String encode() {
    final payload = jsonEncode(<String, Object?>{
      'v': 1,
      'asset': asset.toJson(),
      'cachePolicy': cachePolicy.name,
      'encrypted': encrypted,
    });
    return 'nexus-document-v1:${base64Url.encode(utf8.encode(payload))}';
  }

  static ImmutableDocumentRemoteReference? tryDecode(String value) {
    const prefix = 'nexus-document-v1:';
    if (!value.startsWith(prefix)) return null;
    try {
      final decoded = utf8.decode(
        base64Url.decode(value.substring(prefix.length)),
      );
      final json = jsonDecode(decoded);
      if (json is! Map<Object?, Object?>) return null;
      final map = json.map((key, value) => MapEntry('$key', value));
      if (map['v'] != 1 || map['asset'] is! Map<Object?, Object?>) return null;
      final assetMap = (map['asset']! as Map<Object?, Object?>).map(
        (key, value) => MapEntry('$key', value),
      );
      final asset = DocumentAssetVersion.fromJson(assetMap);
      DioDocumentSignedUrlProvider._requireAsset(asset);
      final policy = DocumentCachePolicy.values.firstWhere(
        (candidate) => candidate.name == map['cachePolicy'],
        orElse: () => DocumentCachePolicy.ephemeral,
      );
      return ImmutableDocumentRemoteReference(
        asset: asset,
        cachePolicy: policy,
        encrypted: map['encrypted'] as bool? ?? false,
      );
    } on Object {
      return null;
    }
  }
}

class ProductionDocumentSourceResolver implements DocumentSourceResolver {
  const ProductionDocumentSourceResolver({
    required this.cache,
    required this.signedUrls,
  });

  final NexusBrowserDocumentCache cache;
  final DocumentSignedUrlProvider signedUrls;

  @override
  Future<ResolvedDocumentSource> resolve(DocumentTabPayload payload) async {
    final reference = ImmutableDocumentRemoteReference(
      asset: payload.assetVersion,
      cachePolicy:
          payload.protectedContent || payload.viewOnce || payload.encrypted
          ? DocumentCachePolicy.ephemeral
          : DocumentCachePolicy.reusable,
      encrypted: payload.encrypted,
    );
    // Decode performs strict immutable revision validation before any file or
    // network operation.
    if (ImmutableDocumentRemoteReference.tryDecode(reference.encode()) ==
        null) {
      throw const DocumentSignedUrlException('invalid_asset_revision');
    }
    if (reference.cachePolicy == DocumentCachePolicy.reusable) {
      final explicit = await cache.resolveControlledFile(
        payload.localFileIdentifier,
      );
      if (explicit != null && await _matches(explicit, payload.assetVersion)) {
        return ResolvedDocumentSource(localIdentifier: explicit.path);
      }
      final reusable = await cache.reusableFile(
        asset: payload.assetVersion,
        fileName: payload.fileName,
      );
      if (reusable != null) {
        return ResolvedDocumentSource(localIdentifier: reusable.path);
      }
    }
    // Prime the short-lived in-memory lease now. The transport refreshes it
    // again after expiry or an authorization failure.
    await signedUrls.resolve(payload.assetVersion);
    return ResolvedDocumentSource(remoteAssetReference: reference.encode());
  }

  Future<bool> _matches(File file, DocumentAssetVersion asset) async {
    final metadata = await cache.readMetadata(file);
    return metadata != null &&
        !metadata.ephemeral &&
        metadata.assetCacheKey == asset.cacheKey &&
        await cache.hasExpectedChecksum(file, asset.checksum);
  }
}

class ControlledDocumentInspectionSource implements DocumentInspectionSource {
  const ControlledDocumentInspectionSource({
    required this.cache,
    this.prefixBytes = 512,
  });

  final NexusBrowserDocumentCache cache;
  final int prefixBytes;

  @override
  Future<DocumentInspection> inspect(String localIdentifier) async {
    final file = await cache.resolveControlledFile(localIdentifier);
    if (file == null) throw StateError('document_path_outside_cache');
    final metadata = await cache.readMetadata(file);
    if (metadata == null) throw StateError('document_metadata_missing');
    final random = await file.open();
    try {
      final bytes = await random.read(prefixBytes.clamp(32, 4096));
      final size = await random.length();
      return DocumentInspection(
        size: size,
        prefix: List<int>.unmodifiable(bytes),
        serverMalwareScanComplete: metadata.serverMalwareScanComplete,
        e2ee: metadata.e2ee,
      );
    } finally {
      await random.close();
    }
  }
}

/// Streaming text source that remembers byte/character boundaries so UTF-8
/// multibyte content is not duplicated between renderer chunks.
class ControlledTextDocumentSource implements TextDocumentSource {
  ControlledTextDocumentSource({required this.cache});

  final NexusBrowserDocumentCache cache;
  final Map<String, Map<int, int>> _byteOffsets = <String, Map<int, int>>{};

  @override
  Future<String> readChunk(
    String localIdentifier, {
    required int characterOffset,
    required int maximumCharacters,
  }) async {
    final file = await cache.resolveControlledFile(localIdentifier);
    if (file == null) throw StateError('document_path_outside_cache');
    final offsets = _byteOffsets.putIfAbsent(file.path, () => <int, int>{0: 0});
    final byteOffset = offsets[characterOffset] ?? characterOffset;
    final random = await file.open();
    try {
      final length = await random.length();
      if (byteOffset >= length) return '';
      await random.setPosition(byteOffset);
      final maximumBytes = maximumCharacters.clamp(1, 1024 * 1024);
      final bytes = await random.read(maximumBytes);
      if (bytes.isEmpty) return '';
      final text = utf8.decode(bytes, allowMalformed: true);
      offsets[characterOffset + text.length] = byteOffset + bytes.length;
      return text;
    } finally {
      await random.close();
    }
  }
}

DocumentRendererRegistry productionDocumentRendererRegistry({
  required NexusBrowserDocumentCache cache,
}) {
  final textSource = ControlledTextDocumentSource(cache: cache);
  return DocumentRendererRegistry(
    factories: <DocumentRendererKind, DocumentRendererFactory>{
      DocumentRendererKind.pdfKit: pdfKitRenderer,
      DocumentRendererKind.quickLook: quickLookRenderer,
      DocumentRendererKind.text: () => TextDocumentRenderer(source: textSource),
      // Native Quick Look is the safe read-only fallback for image/media tabs.
      DocumentRendererKind.image: quickLookRenderer,
      DocumentRendererKind.media: quickLookRenderer,
    },
  );
}
