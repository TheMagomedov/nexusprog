import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/downloads/application/nexus_download_manager.dart'
    as central;
import '../../services/api_client.dart';
import '../documents/document_tab_coordinator.dart';
import '../documents/download_manager.dart';
import '../documents/security_validator.dart';
import '../quick_view/extraction_pipeline.dart';
import '../quick_view/sanitizer.dart';
import '../resource_budget.dart';
import '../security/browser_security_coordinator.dart';
import '../storage/browser_tab_store.dart';
import '../storage/quick_view_offline_store.dart';
import '../ui/native_browser_web_view.dart';
import '../workspace_coordinator.dart';
import '../workspace_event_processor.dart';
import 'dio_quick_view_service.dart';
import 'document_cache.dart';
import 'document_source_runtime.dart';
import 'production_download_transport.dart';

typedef BrowserWorkspacePreferencesLoader =
    Future<SharedPreferences> Function();
typedef BrowserWorkspaceCacheRootLoader = Future<Directory> Function();
typedef BrowserWorkspaceSessionFactory =
    Future<NexusBrowserWorkspaceSession> Function(String accountId);

/// Fully assembled, account-isolated production workspace.
class NexusBrowserWorkspaceSession {
  NexusBrowserWorkspaceSession._({
    required this.accountId,
    required this.workspace,
    required this.documents,
    required this.eventProcessor,
    required DocumentDownloadManager documentDownloads,
    required central.NexusDownloadManager downloadManager,
    required DioBrowserDocumentDownloadTransport downloadTransport,
  }) : _documentDownloads = documentDownloads,
       _downloadManager = downloadManager,
       _downloadTransport = downloadTransport;

  final String accountId;
  final NexusBrowserWorkspaceCoordinator workspace;
  final DocumentTabCoordinator documents;
  final BrowserWorkspaceEventProcessor eventProcessor;
  final DocumentDownloadManager _documentDownloads;
  final central.NexusDownloadManager _downloadManager;
  final DioBrowserDocumentDownloadTransport _downloadTransport;
  bool _disposed = false;

  NexusBrowserWorkspaceCoordinator get coordinator => workspace;
  DocumentTabCoordinator get documentCoordinator => documents;
  bool get isDisposed => _disposed;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    documents.dispose();
    await _downloadManager.pauseAll(accountId);
    await _documentDownloads.dispose();
    await _downloadTransport.dispose();
    await workspace.prepareForAccountSwitch();
    workspace.dispose();
    await _downloadManager.dispose();
  }
}

/// Production composition root. Construction is lazy so creating a global
/// registry does not call platform plugins before Flutter initialization.
class ProductionBrowserWorkspaceSessionFactory {
  ProductionBrowserWorkspaceSessionFactory({
    Dio? apiDio,
    Dio Function()? downloadDioFactory,
    BrowserWorkspacePreferencesLoader? preferencesLoader,
    BrowserWorkspaceCacheRootLoader? cacheRootLoader,
    SafeBrowsingService? safeBrowsing,
    this.budget = const WorkspaceResourceBudget(),
    this.lowPowerMode = false,
    this.quickViewRoutes = const QuickViewApiRoutes(),
    this.documentRoutes = const DocumentAssetApiRoutes(),
    this.encryptedDocumentMaterializer =
        const RejectingEncryptedDocumentMaterializer(),
  }) : _apiDio = apiDio ?? ApiClient.I.dio,
       _downloadDioFactory =
           downloadDioFactory ?? createDedicatedBrowserDownloadDio,
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _cacheRootLoader = cacheRootLoader ?? getApplicationCacheDirectory,
       _safeBrowsing = safeBrowsing;

  final Dio _apiDio;
  final Dio Function() _downloadDioFactory;
  final BrowserWorkspacePreferencesLoader _preferencesLoader;
  final BrowserWorkspaceCacheRootLoader _cacheRootLoader;
  final SafeBrowsingService? _safeBrowsing;
  final WorkspaceResourceBudget budget;
  final bool lowPowerMode;
  final QuickViewApiRoutes quickViewRoutes;
  final DocumentAssetApiRoutes documentRoutes;
  final EncryptedDocumentMaterializer encryptedDocumentMaterializer;

  Future<NexusBrowserWorkspaceSession> create(String accountId) async {
    final normalizedAccount = accountId.trim();
    if (normalizedAccount.isEmpty || normalizedAccount.contains('\u0000')) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    final resolvedBudget = budget.resolve(lowPowerMode: lowPowerMode);
    final preferences = await _preferencesLoader();
    final backend = SharedPreferencesWorkspaceBackend(preferences);
    final tabStore = BrowserTabStore(
      backend: backend,
      accountId: normalizedAccount,
    );
    final baseCache = await _cacheRootLoader();
    final cacheRoot = Directory(
      _joinAll(<String>[
        baseCache.path,
        'Nexus',
        'BrowserWorkspace',
        tabStore.scopeIdentifier,
      ]),
    );
    final documentCache = NexusBrowserDocumentCache(
      root: cacheRoot,
      maximumBytes: resolvedBudget.maxCachedDocumentBytes,
    );
    await documentCache.initialize();

    final security = BrowserSecurityCoordinator(safeBrowsing: _safeBrowsing);
    final runtime = IosBrowserWorkspaceRuntimeDelegate(
      workspaceScope: tabStore.scopeIdentifier,
    );
    final offlineStore = QuickViewOfflineStore(
      backend: backend,
      security: security,
      maximumBytes: resolvedBudget.maxQuickViewBytes,
      scope: tabStore.scopeIdentifier,
    );
    final quickViewService = DioQuickViewService(
      dio: _apiDio,
      security: security,
      routes: quickViewRoutes,
    );
    final workspace = NexusBrowserWorkspaceCoordinator(
      tabStore: tabStore,
      security: security,
      extractionClient: QuickViewExtractionClient(
        service: quickViewService,
        localExtractor: runtime,
        sanitizer: QuickViewSanitizer(security: security),
        security: security,
      ),
      offlineStore: offlineStore,
      budget: resolvedBudget,
      runtime: runtime,
    );

    DioBrowserDocumentDownloadTransport? transport;
    central.NexusDownloadManager? centralDownloads;
    DocumentDownloadManager? documentDownloads;
    try {
      await workspace.initialize();
      final signedUrls = DioDocumentSignedUrlProvider(
        authenticatedDio: _apiDio,
        routes: documentRoutes,
      );
      transport = DioBrowserDocumentDownloadTransport(
        downloadDio: _downloadDioFactory(),
        signedUrls: signedUrls,
        cache: documentCache,
        accountId: normalizedAccount,
        encryptedMaterializer: encryptedDocumentMaterializer,
        maximumDownloadBytes: resolvedBudget.maxCachedDocumentBytes.clamp(
          1,
          1024 * 1024 * 1024,
        ),
      );
      centralDownloads = central.NexusDownloadManager(
        transport: transport,
        maxConcurrent: 3,
      );
      await centralDownloads.restore(normalizedAccount);
      documentDownloads = DocumentDownloadManager(manager: centralDownloads);
      final documents = DocumentTabCoordinator(
        workspace: workspace,
        accountId: normalizedAccount,
        downloads: documentDownloads,
        sourceResolver: ProductionDocumentSourceResolver(
          cache: documentCache,
          signedUrls: signedUrls,
        ),
        inspectionSource: ControlledDocumentInspectionSource(
          cache: documentCache,
        ),
        securityValidator: DocumentSecurityValidator(
          maximumBytes: resolvedBudget.maxCachedDocumentBytes.clamp(
            1,
            1024 * 1024 * 1024,
          ),
        ),
        renderers: productionDocumentRendererRegistry(cache: documentCache),
      );
      return NexusBrowserWorkspaceSession._(
        accountId: normalizedAccount,
        workspace: workspace,
        documents: documents,
        eventProcessor: BrowserWorkspaceEventProcessor(workspace),
        documentDownloads: documentDownloads,
        downloadManager: centralDownloads,
        downloadTransport: transport,
      );
    } on Object {
      await documentDownloads?.dispose();
      await centralDownloads?.dispose();
      await transport?.dispose();
      await workspace.prepareForAccountSwitch();
      workspace.dispose();
      rethrow;
    }
  }
}

/// Idempotent ref-counted lease. A workspace is disposed only after the last
/// surface using that account releases its lease.
class NexusBrowserWorkspaceLease {
  NexusBrowserWorkspaceLease._({
    required this.session,
    required Future<void> Function() release,
  }) : _release = release;

  final NexusBrowserWorkspaceSession session;
  final Future<void> Function() _release;
  Future<void>? _releaseFuture;

  bool get isReleased => _releaseFuture != null;

  Future<void> release() => _releaseFuture ??= _release();
}

class NexusBrowserWorkspaceSessionRegistry {
  NexusBrowserWorkspaceSessionRegistry({
    required BrowserWorkspaceSessionFactory sessionFactory,
  }) : _sessionFactory = sessionFactory;

  factory NexusBrowserWorkspaceSessionRegistry.production({
    Dio? apiDio,
    Dio Function()? downloadDioFactory,
    BrowserWorkspacePreferencesLoader? preferencesLoader,
    BrowserWorkspaceCacheRootLoader? cacheRootLoader,
    SafeBrowsingService? safeBrowsing,
    WorkspaceResourceBudget budget = const WorkspaceResourceBudget(),
    bool lowPowerMode = false,
    QuickViewApiRoutes quickViewRoutes = const QuickViewApiRoutes(),
    DocumentAssetApiRoutes documentRoutes = const DocumentAssetApiRoutes(),
    EncryptedDocumentMaterializer encryptedDocumentMaterializer =
        const RejectingEncryptedDocumentMaterializer(),
  }) {
    final factory = ProductionBrowserWorkspaceSessionFactory(
      apiDio: apiDio,
      downloadDioFactory: downloadDioFactory,
      preferencesLoader: preferencesLoader,
      cacheRootLoader: cacheRootLoader,
      safeBrowsing: safeBrowsing,
      budget: budget,
      lowPowerMode: lowPowerMode,
      quickViewRoutes: quickViewRoutes,
      documentRoutes: documentRoutes,
      encryptedDocumentMaterializer: encryptedDocumentMaterializer,
    );
    return NexusBrowserWorkspaceSessionRegistry(sessionFactory: factory.create);
  }

  final BrowserWorkspaceSessionFactory _sessionFactory;
  final Map<String, _SessionEntry> _entries = <String, _SessionEntry>{};
  bool _disposed = false;

  Future<NexusBrowserWorkspaceLease> acquire(String accountId) async {
    if (_disposed) throw StateError('Browser workspace registry is disposed.');
    final normalized = accountId.trim();
    if (normalized.isEmpty || normalized.contains('\u0000')) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    var entry = _entries[normalized];
    if (entry == null) {
      entry = _SessionEntry(_sessionFactory(normalized));
      _entries[normalized] = entry;
    }
    entry.references++;
    late final NexusBrowserWorkspaceSession session;
    try {
      session = await entry.session;
    } on Object {
      entry.references--;
      if (entry.references == 0 && identical(_entries[normalized], entry)) {
        _entries.remove(normalized);
      }
      rethrow;
    }
    if (_disposed || !identical(_entries[normalized], entry)) {
      await _release(normalized, entry);
      throw StateError('Browser workspace acquisition superseded.');
    }
    return NexusBrowserWorkspaceLease._(
      session: session,
      release: () => _release(normalized, entry!),
    );
  }

  Future<void> _release(String accountId, _SessionEntry entry) async {
    if (entry.references <= 0) return;
    entry.references--;
    if (entry.references != 0 || !identical(_entries[accountId], entry)) return;
    _entries.remove(accountId);
    try {
      final session = await entry.session;
      await session.dispose();
    } on Object {
      // A failed construction has no live session left to release.
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final entries = _entries.values.toList(growable: false);
    _entries.clear();
    await Future.wait<void>(
      entries.map((entry) async {
        entry.references = 0;
        try {
          final session = await entry.session;
          await session.dispose();
        } on Object {
          // Construction failures are already self-cleaning.
        }
      }),
    );
  }
}

class _SessionEntry {
  _SessionEntry(this.session);

  final Future<NexusBrowserWorkspaceSession> session;
  int references = 0;
}

String _joinAll(List<String> components) {
  final separator = Platform.pathSeparator;
  return components
      .where((component) => component.isNotEmpty)
      .map(
        (component) => component
            .replaceAll(RegExp(r'[/\\]+$'), '')
            .replaceAll(RegExp(r'^[/\\]+'), ''),
      )
      .fold<String>('', (path, component) {
        if (path.isEmpty && components.first.startsWith(separator)) {
          return '$separator$component';
        }
        return path.isEmpty ? component : '$path$separator$component';
      });
}
