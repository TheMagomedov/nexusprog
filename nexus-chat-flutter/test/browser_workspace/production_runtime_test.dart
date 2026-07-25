import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/browser_workspace/browser_workspace.dart';
import 'package:nexus_chat/features/downloads/domain/nexus_download_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _AdapterHandler = Future<ResponseBody> Function(RequestOptions options);

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final _AdapterHandler handler;
  final List<RequestOptions> requests = <RequestOptions>[];
  bool closed = false;

  @override
  void close({bool force = false}) => closed = true;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }
}

final class _SignedProvider implements DocumentSignedUrlProvider {
  _SignedProvider({required this.download});

  final SignedDocumentDownload download;
  int calls = 0;
  int invalidations = 0;

  @override
  void invalidate(DocumentAssetVersion asset) => invalidations++;

  @override
  Future<SignedDocumentDownload> resolve(
    DocumentAssetVersion asset, {
    bool forceRefresh = false,
  }) async {
    calls++;
    return download;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DioQuickViewService', () {
    test(
      'normalizes server article and marks URL requests sensitive',
      () async {
        final adapter = _RecordingAdapter((options) async {
          if (options.path.endsWith('/eligibility')) {
            return _json(<String, Object?>{
              'status': 'confirmed',
              'template_id': 'news-v2',
            });
          }
          return _json(<String, Object?>{
            'article': <String, Object?>{
              'canonical_url': 'https://news.example/story',
              'source_url': 'https://news.example/story',
              'site_name': 'Example News',
              'title': 'Production reader',
              'blocks': <Object?>[
                <String, Object?>{
                  'kind': 'paragraph',
                  'text': 'Safe semantic text',
                },
              ],
              'content_hash': 'hash-1',
              'parser_version': 'server-3',
              'fetched_at': '2026-07-14T10:00:00Z',
            },
          });
        });
        final dio = Dio(BaseOptions(baseUrl: 'https://api.example'))
          ..httpClientAdapter = adapter;
        final service = DioQuickViewService(
          dio: dio,
          security: BrowserSecurityCoordinator(),
          routes: const QuickViewApiRoutes(
            eligibility: '/eligibility',
            article: '/article',
          ),
        );

        final eligibility = await service.eligibility(
          Uri.parse('https://news.example/story?reader=1'),
        );
        final result = await service.fetchArticle(
          Uri.parse('https://news.example/story?reader=1'),
        );

        expect(eligibility.status, QuickViewEligibilityStatus.confirmed);
        expect(eligibility.templateId, 'news-v2');
        expect(result.article?.title, 'Production reader');
        expect(result.article?.blocks.single.text?.text, 'Safe semantic text');
        for (final request in adapter.requests) {
          expect(request.extra['nexus_sensitive_url'], isTrue);
          expect(request.extra['nexus_disable_logging'], isTrue);
        }
      },
    );

    test('never sends private URL to backend', () async {
      final adapter = _RecordingAdapter(
        (_) async => _json(<String, Object?>{}),
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://api.example'))
        ..httpClientAdapter = adapter;
      final service = DioQuickViewService(
        dio: dio,
        security: BrowserSecurityCoordinator(),
      );

      await expectLater(
        service.fetchArticle(Uri.parse('http://127.0.0.1/private')),
        throwsA(
          isA<QuickViewServiceException>().having(
            (error) => error.code,
            'code',
            'private_url_rejected',
          ),
        ),
      );
      expect(adapter.requests, isEmpty);

      await expectLater(
        service.eligibility(Uri.parse('https://[::1]/private')),
        throwsA(isA<QuickViewServiceException>()),
      );
      expect(adapter.requests, isEmpty);
    });
  });

  group('controlled document runtime', () {
    late Directory temporary;
    late NexusBrowserDocumentCache cache;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('nexus-browser-test-');
      cache = NexusBrowserDocumentCache(
        root: Directory('${temporary.path}/Nexus/BrowserWorkspace/scope'),
        maximumBytes: 8 * 1024 * 1024,
      );
      await cache.initialize();
    });

    tearDown(() async {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    test('resolver reuses only checksum-bound controlled path', () async {
      final bytes = utf8.encode('%PDF-1.7\ncontrolled');
      final asset = _assetFor(bytes);
      final file = cache.completedFile(asset: asset, fileName: 'Report.pdf');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      await cache.writeMetadata(
        file,
        DocumentCacheMetadata(
          assetCacheKey: asset.cacheKey,
          serverMalwareScanComplete: true,
          e2ee: false,
          ephemeral: false,
          createdAt: DateTime.utc(2026, 7, 14),
          lastAccessedAt: DateTime.utc(2026, 7, 14),
        ),
      );
      final provider = _SignedProvider(download: _signedDownload());
      final resolver = ProductionDocumentSourceResolver(
        cache: cache,
        signedUrls: provider,
      );

      final resolved = await resolver.resolve(_payload(asset, file.path));

      expect(resolved.localIdentifier, file.path);
      expect(resolved.remoteAssetReference, isNull);
      expect(provider.calls, 0);
    });

    test('outside local path is rejected and URL stays opaque', () async {
      final bytes = utf8.encode('%PDF-1.7\nremote');
      final outside = File('${temporary.path}/provider-file.pdf');
      await outside.writeAsBytes(bytes);
      final asset = _assetFor(bytes);
      final provider = _SignedProvider(download: _signedDownload());
      final resolver = ProductionDocumentSourceResolver(
        cache: cache,
        signedUrls: provider,
      );

      final resolved = await resolver.resolve(_payload(asset, outside.path));

      expect(resolved.localIdentifier, isNull);
      expect(resolved.remoteUrl, isNull);
      expect(resolved.remoteAssetReference, startsWith('nexus-document-v1:'));
      expect(resolved.remoteAssetReference, isNot(contains('cdn.example')));
      expect(provider.calls, 1);
    });

    test('isolated transport verifies checksum and never sends auth', () async {
      final bytes = Uint8List.fromList(utf8.encode('%PDF-1.7\ndownload body'));
      final asset = _assetFor(bytes);
      final adapter = _RecordingAdapter((options) async {
        return ResponseBody.fromBytes(
          bytes,
          200,
          headers: <String, List<String>>{
            Headers.contentLengthHeader: <String>['${bytes.length}'],
            Headers.contentTypeHeader: <String>['application/pdf'],
          },
        );
      });
      final downloadDio = createDedicatedBrowserDownloadDio()
        ..httpClientAdapter = adapter;
      final provider = _SignedProvider(download: _signedDownload());
      final transport = DioBrowserDocumentDownloadTransport(
        downloadDio: downloadDio,
        signedUrls: provider,
        cache: cache,
        accountId: 'account-1',
      );
      final reference = ImmutableDocumentRemoteReference(
        asset: asset,
        cachePolicy: DocumentCachePolicy.reusable,
        encrypted: false,
      );
      String? completed;
      NexusDownloadFailure? failure;

      await transport.start(
        NexusDownloadDescriptor(
          id: 'download-1',
          transferKey: asset.cacheKey,
          accountId: 'account-1',
          contentKind: NexusDownloadContentKind.document,
          displayName: 'Report.pdf',
          remoteAssetReference: reference.encode(),
          origin: const NexusDownloadOrigin(accountId: 'account-1'),
          createdAt: DateTime.utc(2026, 7, 14),
          expectedSize: bytes.length,
          expectedChecksum: asset.checksum,
        ),
        onProgress: (_) {},
        onCompleted: (value) => completed = value,
        onFailed: (value) => failure = value,
      );

      expect(failure, isNull);
      expect(completed, isNotNull);
      expect(await cache.resolveControlledFile(completed), isNotNull);
      expect(await File(completed!).readAsBytes(), bytes);
      final request = adapter.requests.single;
      expect(
        request.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        request.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(request.extra['nexus_skip_auth'], isTrue);
      await transport.dispose();
    });

    test('checksum mismatch retries once and never exposes a file', () async {
      final expectedBytes = Uint8List.fromList(
        utf8.encode('%PDF-1.7\nexpected body'),
      );
      final corruptedBytes = Uint8List.fromList(
        utf8.encode('%PDF-1.7\ncorrupt! body'),
      );
      expect(corruptedBytes.length, expectedBytes.length);
      final asset = _assetFor(expectedBytes);
      final adapter = _RecordingAdapter(
        (_) async => ResponseBody.fromBytes(
          corruptedBytes,
          200,
          headers: <String, List<String>>{
            Headers.contentLengthHeader: <String>['${corruptedBytes.length}'],
          },
        ),
      );
      final transport = DioBrowserDocumentDownloadTransport(
        downloadDio: createDedicatedBrowserDownloadDio()
          ..httpClientAdapter = adapter,
        signedUrls: _SignedProvider(download: _signedDownload()),
        cache: cache,
        accountId: 'account-1',
      );
      final reference = ImmutableDocumentRemoteReference(
        asset: asset,
        cachePolicy: DocumentCachePolicy.reusable,
        encrypted: false,
      );
      String? completed;
      NexusDownloadFailure? failure;

      await transport.start(
        NexusDownloadDescriptor(
          id: 'download-corrupt',
          transferKey: asset.cacheKey,
          accountId: 'account-1',
          contentKind: NexusDownloadContentKind.document,
          displayName: 'Report.pdf',
          remoteAssetReference: reference.encode(),
          origin: const NexusDownloadOrigin(accountId: 'account-1'),
          createdAt: DateTime.utc(2026, 7, 14),
          expectedSize: expectedBytes.length,
          expectedChecksum: asset.checksum,
        ),
        onProgress: (_) {},
        onCompleted: (value) => completed = value,
        onFailed: (value) => failure = value,
      );

      expect(completed, isNull);
      expect(failure?.code, 'document_checksum_mismatch');
      expect(adapter.requests, hasLength(2));
      expect(
        await cache.resolveControlledFile(
          cache.completedFile(asset: asset, fileName: 'Report.pdf').path,
        ),
        isNull,
      );
      await transport.dispose();
    });
  });

  test(
    'production registry single-flights and releases on last lease',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final temporary = await Directory.systemTemp.createTemp(
        'nexus-browser-registry-',
      );
      final registry = NexusBrowserWorkspaceSessionRegistry.production(
        apiDio: Dio(BaseOptions(baseUrl: 'https://api.example')),
        preferencesLoader: SharedPreferences.getInstance,
        cacheRootLoader: () async => temporary,
        downloadDioFactory: createDedicatedBrowserDownloadDio,
      );

      final leases = await Future.wait(<Future<NexusBrowserWorkspaceLease>>[
        registry.acquire('account-1'),
        registry.acquire('account-1'),
      ]);
      final session = leases.first.session;

      expect(identical(session, leases.last.session), isTrue);
      expect(session.workspace.snapshot.tabs, isEmpty);
      expect(session.documents, same(session.documentCoordinator));
      expect(session.eventProcessor, isA<BrowserWorkspaceEventProcessor>());
      await leases.first.release();
      expect(session.isDisposed, isFalse);
      await leases.last.release();
      expect(session.isDisposed, isTrue);
      await leases.last.release();
      await registry.dispose();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    },
  );
}

ResponseBody _json(Object value) => ResponseBody.fromString(
  jsonEncode(value),
  200,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);

DocumentAssetVersion _assetFor(List<int> bytes) => DocumentAssetVersion(
  assetId: 'asset-production',
  revision: 4,
  checksum: sha256.convert(bytes).toString(),
  createdAt: DateTime.utc(2026, 7, 14),
);

SignedDocumentDownload _signedDownload() => SignedDocumentDownload(
  url: Uri.parse('https://cdn.example/document.pdf?X-Amz-Signature=top-secret'),
  expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 10)),
  serverMalwareScanComplete: true,
);

DocumentTabPayload _payload(DocumentAssetVersion asset, String localPath) =>
    DocumentTabPayload(
      localFileIdentifier: localPath,
      fileName: 'Report.pdf',
      mimeType: 'application/pdf',
      assetVersion: asset,
    );
