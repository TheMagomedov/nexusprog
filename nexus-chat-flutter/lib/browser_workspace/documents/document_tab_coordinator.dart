import 'dart:async';

import 'package:flutter/widgets.dart';

import '../domain/document_models.dart';
import '../domain/workspace_models.dart';
import '../workspace_coordinator.dart';
import 'download_manager.dart';
import 'renderer_registry.dart';
import 'security_validator.dart';

@immutable
class ResolvedDocumentSource {
  const ResolvedDocumentSource({
    this.localIdentifier,
    this.remoteUrl,
    this.remoteAssetReference,
    this.etag,
  });

  final String? localIdentifier;
  final Uri? remoteUrl;
  final String? remoteAssetReference;
  final String? etag;
}

abstract interface class DocumentSourceResolver {
  /// Refreshes signed URLs by immutable asset revision. It must never log the
  /// returned URL with its query parameters.
  Future<ResolvedDocumentSource> resolve(DocumentTabPayload payload);
}

@immutable
class DocumentInspection {
  const DocumentInspection({
    required this.size,
    required this.prefix,
    required this.serverMalwareScanComplete,
    required this.e2ee,
  });

  final int size;
  final List<int> prefix;
  final bool serverMalwareScanComplete;
  final bool e2ee;
}

abstract interface class DocumentInspectionSource {
  Future<DocumentInspection> inspect(String localIdentifier);
}

class DocumentTabCoordinator extends ChangeNotifier {
  DocumentTabCoordinator({
    required this.workspace,
    required this.accountId,
    required this.downloads,
    required this.sourceResolver,
    required this.inspectionSource,
    required this.securityValidator,
    required this.renderers,
    this.autoPrepare = true,
  }) {
    workspace.addListener(_workspaceChanged);
    if (autoPrepare) _workspaceChanged();
  }

  final NexusBrowserWorkspaceCoordinator workspace;
  final String accountId;
  final DocumentDownloadManager downloads;
  final DocumentSourceResolver sourceResolver;
  final DocumentInspectionSource inspectionSource;
  final DocumentSecurityValidator securityValidator;
  final DocumentRendererRegistry renderers;
  final bool autoPrepare;

  String? _activeTabId;
  DocumentRendererController? _activeRenderer;
  String? _requestedTabId;
  String? _requestedAssetKey;
  int _generation = 0;
  final Set<int> _pendingGenerations = <int>{};
  Future<void> _rendererMutationTail = Future<void>.value();
  bool _disposed = false;

  bool get isReady =>
      _activeRenderer != null && _activeTabId == workspace.snapshot.activeTabId;
  String? get activeTabId => isReady ? _activeTabId : null;
  DocumentCapabilities? get activeCapabilities => _activeRenderer?.capabilities;

  Widget buildActiveView(BuildContext context) =>
      _activeRenderer?.buildView(context) ?? const SizedBox.shrink();

  InteractiveDocumentRendererController? get _interactiveRenderer {
    final renderer = _activeRenderer;
    return renderer is InteractiveDocumentRendererController
        ? renderer as InteractiveDocumentRendererController
        : null;
  }

  Future<DocumentSearchSnapshot?> search(String query) async {
    if (!isReady || activeCapabilities?.supportsSearch != true) return null;
    return _interactiveRenderer?.search(query);
  }

  Future<DocumentSearchSnapshot?> moveSearchResult(int delta) async {
    if (!isReady || activeCapabilities?.supportsSearch != true) return null;
    return _interactiveRenderer?.moveSearchResult(delta);
  }

  Future<List<DocumentOutlineEntry>> loadOutline() async {
    if (!isReady || activeCapabilities?.supportsOutline != true) {
      return const <DocumentOutlineEntry>[];
    }
    return await _interactiveRenderer?.loadOutline() ??
        const <DocumentOutlineEntry>[];
  }

  Future<void> openOutlineEntry(DocumentOutlineEntry entry) async {
    if (!isReady || activeCapabilities?.supportsOutline != true) return;
    await _interactiveRenderer?.openOutlineEntry(entry);
  }

  void _workspaceChanged() {
    if (_disposed || !autoPrepare) return;
    final tab = workspace.snapshot.activeTab;
    final documentTab = tab?.kind == WorkspaceTabKind.document ? tab : null;
    final desiredId = documentTab?.id;
    final desiredAssetKey = documentTab?.document?.assetVersion.cacheKey;
    final alreadyRequested =
        desiredId == _requestedTabId && desiredAssetKey == _requestedAssetKey;
    if (alreadyRequested && _pendingGenerations.contains(_generation)) return;
    if (alreadyRequested &&
        desiredId == _activeTabId &&
        _activeRenderer != null) {
      return;
    }
    if (documentTab?.phase == WorkspaceTabPhase.failed && alreadyRequested) {
      return;
    }
    unawaited(_schedule(desiredId, desiredAssetKey));
  }

  Future<void> prepare(String tabId) {
    if (_disposed) return Future<void>.value();
    final tab = workspace.snapshot.activeTab;
    if (tab?.id != tabId || tab?.document == null) {
      return Future<void>.value();
    }
    return _schedule(tabId, tab!.document!.assetVersion.cacheKey);
  }

  Future<void> _schedule(String? tabId, String? assetKey) {
    final generation = ++_generation;
    _requestedTabId = tabId;
    _requestedAssetKey = assetKey;
    _pendingGenerations.add(generation);
    final operation = tabId == null
        ? _suspendForGeneration(generation)
        : _prepare(tabId, assetKey!, generation);
    unawaited(
      operation.then<void>(
        (_) => _didFinishOperation(generation),
        onError: (Object _, StackTrace _) => _didFinishOperation(generation),
      ),
    );
    return operation;
  }

  Future<void> _suspendForGeneration(int generation) {
    return _mutateRenderer(() async {
      if (_disposed || generation != _generation) return;
      await _detachAndReleaseRenderer(updateTabState: true);
    });
  }

  void _didFinishOperation(int generation) {
    _pendingGenerations.remove(generation);
    if (_disposed) return;
    notifyListeners();
    // The active workspace tab may have changed while a resolver, download or
    // renderer was awaiting. Reconcile again instead of dropping that change.
    if (autoPrepare) _workspaceChanged();
  }

  Future<void> _prepare(
    String tabId,
    String expectedAssetKey,
    int generation,
  ) async {
    try {
      final tab = _tab(tabId);
      final payload = tab.document;
      if (payload == null) return;
      if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
      _setRuntimeIfCurrent(
        tabId,
        expectedAssetKey,
        generation,
        payload.copyWith(
          runtimeState: const DocumentTabRuntimeState(
            phase: DocumentTabPhase.resolvingSource,
          ),
        ),
      );
      final resolved = await sourceResolver.resolve(payload);
      if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
      var identifier = resolved.localIdentifier ?? payload.localFileIdentifier;
      if (identifier == null) {
        final remoteReference =
            resolved.remoteAssetReference ??
            'asset:${payload.assetVersion.assetId}:${payload.assetVersion.revision}';
        final origin = payload.messageReference;
        final handle = downloads.download(
          DocumentDownloadRequest(
            accountId: accountId,
            asset: payload.assetVersion,
            remoteAssetReference: remoteReference,
            fileName: payload.fileName,
            chatId: origin?.chatId ?? '',
            messageId: origin?.messageId ?? '',
            expectedSize: payload.size,
            mimeType: payload.mimeType,
            encrypted: payload.encrypted,
          ),
        );
        void updateProgress() {
          if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
          final state = handle.state.value;
          _setRuntimeIfCurrent(
            tabId,
            expectedAssetKey,
            generation,
            _tab(tabId).document!.copyWith(
              runtimeState: DocumentTabRuntimeState(
                phase: switch (state.phase) {
                  DocumentDownloadPhase.verifying => DocumentTabPhase.verifying,
                  DocumentDownloadPhase.failed => DocumentTabPhase.failed,
                  _ => DocumentTabPhase.downloading,
                },
                progress: state.progress,
                errorCode: state.errorCode,
              ),
            ),
          );
        }

        handle.state.addListener(updateProgress);
        try {
          identifier = await handle.completed;
        } finally {
          handle.state.removeListener(updateProgress);
        }
        if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
      }
      if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
      await _validateAndPrepare(
        tabId,
        payload,
        identifier,
        expectedAssetKey,
        generation,
      );
    } on Object {
      if (_isCurrent(generation, tabId, expectedAssetKey)) {
        final tab = _tab(tabId);
        workspace.updateTab(
          tab.copyWith(
            phase: WorkspaceTabPhase.failed,
            errorCode: 'document_prepare_failed',
            document: tab.document!.copyWith(
              runtimeState: const DocumentTabRuntimeState(
                phase: DocumentTabPhase.failed,
                errorCode: 'document_prepare_failed',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _validateAndPrepare(
    String tabId,
    DocumentTabPayload payload,
    String identifier,
    String expectedAssetKey,
    int generation,
  ) async {
    final inspection = await inspectionSource.inspect(identifier);
    if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
    final verdict = securityValidator.validateHeader(
      fileName: payload.fileName,
      mimeType: payload.mimeType,
      size: inspection.size,
      prefix: inspection.prefix,
      serverMalwareScanComplete: inspection.serverMalwareScanComplete,
      e2ee: inspection.e2ee,
    );
    if (!verdict.isSafe) {
      throw StateError('document_security_${verdict.failure!.name}');
    }
    final kind = renderers.resolve(
      fileName: payload.fileName,
      mimeType: payload.mimeType,
    );
    if (kind == DocumentRendererKind.unsupported) {
      throw UnsupportedError('document_renderer_unsupported');
    }
    final renderer = renderers.create(kind);
    try {
      await renderer.prepare(
        localIdentifier: identifier,
        restoredState: payload.viewingState,
      );
    } on Object {
      await renderer.release();
      rethrow;
    }
    if (!_isCurrent(generation, tabId, expectedAssetKey)) {
      await renderer.release();
      return;
    }
    var adopted = false;
    await _mutateRenderer(() async {
      if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
      await _detachAndReleaseRenderer(updateTabState: false);
      if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
      _activeRenderer = renderer;
      _activeTabId = tabId;
      adopted = true;
      final tab = _tab(tabId);
      final latestPayload = tab.document!;
      workspace.updateTab(
        tab.copyWith(
          phase: WorkspaceTabPhase.ready,
          clearError: true,
          document: latestPayload.copyWith(
            localFileIdentifier: latestPayload.viewOnce ? null : identifier,
            rendererKind: kind,
            runtimeState: const DocumentTabRuntimeState(
              phase: DocumentTabPhase.ready,
              progress: 1,
            ),
          ),
        ),
      );
    });
    if (!adopted) await renderer.release();
  }

  Future<void> suspendActive() => _schedule(null, null);

  Future<void> _mutateRenderer(Future<void> Function() mutation) {
    final operation = _rendererMutationTail
        .catchError((Object _) {})
        .then<void>((_) => mutation());
    _rendererMutationTail = operation;
    return operation;
  }

  Future<void> _detachAndReleaseRenderer({required bool updateTabState}) async {
    final id = _activeTabId;
    final renderer = _activeRenderer;
    if (id == null || renderer == null) {
      _activeTabId = null;
      _activeRenderer = null;
      return;
    }
    // Detach before the first await. A newer generation may prepare in
    // parallel, but only this serialized mutation owns the old renderer.
    _activeRenderer = null;
    _activeTabId = null;
    DocumentViewingState? state;
    try {
      state = await renderer.captureState();
    } on Object {
      // State capture is best-effort during resource eviction.
    }
    try {
      await renderer.suspend();
    } on Object {
      // Release must still happen if a native renderer cannot suspend.
    }
    if (updateTabState &&
        state != null &&
        !_disposed &&
        workspace.snapshot.tabs.any((tab) => tab.id == id)) {
      final tab = _tab(id);
      workspace.updateTab(
        tab.copyWith(
          phase: WorkspaceTabPhase.suspended,
          document: tab.document?.copyWith(
            viewingState: state,
            runtimeState: const DocumentTabRuntimeState(
              phase: DocumentTabPhase.suspended,
            ),
          ),
        ),
      );
    }
    try {
      await renderer.release();
    } on Object {
      // The coordinator has already detached the native view. There is no
      // safe state mutation left to retry here.
    }
    if (!_disposed) notifyListeners();
  }

  bool _isCurrent(int generation, String tabId, String expectedAssetKey) {
    if (_disposed || generation != _generation) return false;
    final tab = workspace.snapshot.activeTab;
    return tab?.id == tabId &&
        tab?.document?.assetVersion.cacheKey == expectedAssetKey;
  }

  void _setRuntimeIfCurrent(
    String tabId,
    String expectedAssetKey,
    int generation,
    DocumentTabPayload payload,
  ) {
    if (!_isCurrent(generation, tabId, expectedAssetKey)) return;
    final tab = _tab(tabId);
    workspace.updateTab(tab.copyWith(document: payload));
  }

  BrowserWorkspaceTab _tab(String tabId) =>
      workspace.snapshot.tabs.firstWhere((tab) => tab.id == tabId);

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _requestedTabId = null;
    _requestedAssetKey = null;
    workspace.removeListener(_workspaceChanged);
    unawaited(
      _mutateRenderer(() => _detachAndReleaseRenderer(updateTabState: false)),
    );
    super.dispose();
  }
}
