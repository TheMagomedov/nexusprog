import 'dart:async';

import 'package:flutter/foundation.dart';

import 'domain/document_models.dart';
import 'domain/quick_view_models.dart';
import 'domain/workspace_models.dart';
import 'quick_view/extraction_pipeline.dart';
import 'resource_budget.dart';
import 'security/browser_security_coordinator.dart';
import 'storage/browser_tab_store.dart';
import 'storage/quick_view_offline_store.dart';

abstract interface class WorkspaceRuntimeDelegate {
  Future<void> suspendTab(String tabId);
  Future<void> resumeTab(String tabId);
  Future<void> releaseTab(String tabId);
  Future<void> releaseSnapshot(String tabId);
}

class NoopWorkspaceRuntimeDelegate implements WorkspaceRuntimeDelegate {
  const NoopWorkspaceRuntimeDelegate();
  @override
  Future<void> releaseSnapshot(String tabId) async {}
  @override
  Future<void> releaseTab(String tabId) async {}
  @override
  Future<void> resumeTab(String tabId) async {}
  @override
  Future<void> suspendTab(String tabId) async {}
}

class NexusBrowserWorkspaceCoordinator extends ChangeNotifier {
  NexusBrowserWorkspaceCoordinator({
    required this.tabStore,
    required this.security,
    required this.extractionClient,
    required this.offlineStore,
    WorkspaceResourceBudget budget = const WorkspaceResourceBudget(),
    WorkspaceRuntimeDelegate? runtime,
    DateTime Function()? clock,
  }) : budget = budget,
       resourceLedger = WorkspaceResourceLedger(budget),
       runtime = runtime ?? const NoopWorkspaceRuntimeDelegate(),
       _clock = clock ?? DateTime.now;

  final BrowserTabStore tabStore;
  final BrowserSecurityCoordinator security;
  final QuickViewExtractionClient extractionClient;
  final QuickViewOfflineStore offlineStore;
  final WorkspaceResourceBudget budget;
  final WorkspaceResourceLedger resourceLedger;
  final WorkspaceRuntimeDelegate runtime;
  final DateTime Function() _clock;
  final Map<String, QuickViewArticle> _articles = <String, QuickViewArticle>{};
  final Map<String, Future<QuickViewArticle>> _quickViewLoads =
      <String, Future<QuickViewArticle>>{};
  final Map<String, int> _quickViewLoadTokens = <String, int>{};
  final Map<String, int> _quickViewTabTokens = <String, int>{};
  final Map<String, int> _webNavigationTokens = <String, int>{};
  int _workspaceGeneration = 0;

  BrowserWorkspaceSnapshot _snapshot = const BrowserWorkspaceSnapshot();
  Future<void> _lastPersistence = Future<void>.value();
  bool _initialized = false;
  bool _disposed = false;

  BrowserWorkspaceSnapshot get snapshot => _snapshot;
  String get workspaceScope => tabStore.scopeIdentifier;
  QuickViewArticle? articleForTab(String tabId) => _articles[tabId];

  Future<void> initialize() async {
    if (_initialized) return;
    final restored = await tabStore.load();
    final restoredTabs = <BrowserWorkspaceTab>[];
    for (final tab in restored.tabs.take(budget.maxTabs)) {
      var next = tab.copyWith(phase: WorkspaceTabPhase.suspended);
      if (tab.kind == WorkspaceTabKind.quickView && tab.web != null) {
        final cached = await offlineStore.read(
          tab.web!.canonicalUrl ?? tab.web!.url,
        );
        if (cached != null) {
          _articles[tab.id] = cached.article;
        } else {
          next = tab.copyWith(
            kind: WorkspaceTabKind.web,
            phase: WorkspaceTabPhase.suspended,
            quickViewState: const QuickViewPresentationState(
              phase: QuickViewPhase.detecting,
            ),
          );
        }
      }
      restoredTabs.add(next);
    }
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: restoredTabs,
      activeTabId: restored.activeTabId,
      fullscreenVisible: false,
    );
    _initialized = true;
    notifyListeners();
  }

  Future<String> openWeb({
    required Uri url,
    String? title,
    bool privateBrowsing = false,
    WorkspaceOriginReference? origin,
    BrowserDirectVideoPolicy? directVideoPolicy,
  }) async {
    _ensureReady();
    final verdict = await security.evaluateNavigation(url);
    if (verdict.decision == BrowserNavigationDecision.block) {
      throw StateError('unsafe_navigation:${verdict.reason.name}');
    }
    final now = _clock().toUtc();
    final tab = BrowserWorkspaceTab(
      id: generateWorkspaceTabId(),
      kind: WorkspaceTabKind.web,
      title: title?.trim().isNotEmpty == true ? title!.trim() : url.host,
      originalUrl: url,
      displayUrl: url,
      phase: WorkspaceTabPhase.loading,
      web: WebTabPayload(
        url: url,
        privateBrowsing: privateBrowsing,
        directVideoPolicy: directVideoPolicy,
      ),
      quickViewState: const QuickViewPresentationState(
        phase: QuickViewPhase.detecting,
      ),
      createdAt: now,
      lastActivatedAt: now,
      originReference: origin,
    );
    await _insertAndActivate(tab);
    return tab.id;
  }

  Future<String> openDocument({
    required DocumentTabPayload payload,
    WorkspaceOriginReference? origin,
  }) async {
    _ensureReady();
    if (payload.viewOnce && payload.localFileIdentifier != null) {
      throw ArgumentError(
        'View-once documents may not reuse a persisted path.',
      );
    }
    final now = _clock().toUtc();
    final source =
        payload.remoteUrl ??
        Uri.parse('nexus-asset://${payload.assetVersion.assetId}');
    final tab = BrowserWorkspaceTab(
      id: generateWorkspaceTabId(),
      kind: WorkspaceTabKind.document,
      title: payload.fileName,
      originalUrl: source,
      displayUrl: source,
      phase: WorkspaceTabPhase.loading,
      document: payload,
      createdAt: now,
      lastActivatedAt: now,
      originReference: origin,
    );
    await _insertAndActivate(tab);
    return tab.id;
  }

  /// Thin route-facing API used by chat bubbles. A signed [remoteUrl] is held
  /// in memory only; restoration resolves it again by immutable [assetId].
  Future<String> openDocumentAsset({
    required String assetId,
    required int assetRevision,
    required String checksum,
    required String fileName,
    required String chatId,
    required String messageId,
    required String senderId,
    Uri? remoteUrl,
    String? localFileIdentifier,
    String? mimeType,
    int? size,
    bool protectedContent = false,
    bool encrypted = false,
    bool viewOnce = false,
  }) {
    return openDocument(
      payload: DocumentTabPayload(
        messageReference: DocumentMessageReference(
          chatId: chatId,
          messageId: messageId,
          senderId: senderId,
        ),
        remoteUrl: remoteUrl,
        localFileIdentifier: localFileIdentifier,
        fileName: fileName,
        fileExtension: fileName.contains('.') ? fileName.split('.').last : null,
        mimeType: mimeType,
        size: size,
        assetVersion: DocumentAssetVersion(
          assetId: assetId,
          revision: assetRevision,
          checksum: checksum,
          createdAt: _clock().toUtc(),
        ),
        protectedContent: protectedContent,
        encrypted: encrypted,
        viewOnce: viewOnce,
      ),
      origin: WorkspaceOriginReference(chatId: chatId, messageId: messageId),
    );
  }

  Future<void> _insertAndActivate(BrowserWorkspaceTab tab) async {
    var tabs = List<BrowserWorkspaceTab>.from(_snapshot.tabs)..add(tab);
    if (tabs.length > budget.maxTabs) {
      final candidates =
          tabs
              .where(
                (value) =>
                    value.id != _snapshot.activeTabId && value.id != tab.id,
              )
              .toList()
            ..sort((a, b) => a.lastActivatedAt.compareTo(b.lastActivatedAt));
      if (candidates.isNotEmpty) {
        final evicted = candidates.first;
        tabs.removeWhere((value) => value.id == evicted.id);
        await runtime.releaseTab(evicted.id);
        resourceLedger.releaseTab(evicted.id);
        _articles.remove(evicted.id);
      }
    }
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: tabs,
      activeTabId: tab.id,
      fullscreenVisible: true,
    );
    notifyListeners();
    await _activateRuntime(tab.id);
    _persist();
  }

  Future<void> activate(String tabId) async {
    _ensureReady();
    if (_snapshot.activeTabId == tabId) return;
    if (!_snapshot.tabs.any((tab) => tab.id == tabId)) {
      throw ArgumentError.value(tabId, 'tabId', 'Unknown workspace tab');
    }
    final previous = _snapshot.activeTabId;
    final now = _clock().toUtc();
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: _snapshot.tabs
          .map(
            (tab) => tab.id == tabId ? tab.copyWith(lastActivatedAt: now) : tab,
          )
          .toList(growable: false),
      activeTabId: tabId,
      fullscreenVisible: true,
      tabSwitcherVisible: false,
    );
    notifyListeners();
    if (previous != null) await runtime.suspendTab(previous);
    await _activateRuntime(tabId);
    _persist();
  }

  Future<void> _activateRuntime(String tabId) async {
    final tab = _find(tabId);
    final kind = tab.kind == WorkspaceTabKind.document
        ? WorkspaceResourceKind.documentRenderer
        : WorkspaceResourceKind.webView;
    final evicted = resourceLedger.claim(kind, tabId);
    for (final id in evicted) {
      await runtime.suspendTab(id);
      _replace(
        _find(id).copyWith(phase: WorkspaceTabPhase.suspended),
        notify: false,
      );
    }
    await runtime.resumeTab(tabId);
  }

  Future<QuickViewArticle> presentQuickView({
    required String tabId,
    bool authenticatedPage = false,
    bool paywallDetected = false,
  }) async {
    final tab = _find(tabId);
    if (tab.web == null) throw StateError('Quick View requires a web tab.');
    _replace(
      tab.copyWith(
        quickViewState: const QuickViewPresentationState(
          phase: QuickViewPhase.preparing,
        ),
      ),
    );
    try {
      final article =
          _articles[tabId] ??
          await _loadQuickView(
            tabId: tabId,
            authenticatedPage: authenticatedPage,
            paywallDetected: paywallDetected,
          );
      if (!_containsTab(tabId)) {
        throw StateError('quick_view_tab_closed');
      }
      _articles[tabId] = article;
      _replace(
        _find(tabId).copyWith(
          kind: WorkspaceTabKind.quickView,
          title: article.title,
          displayUrl: article.canonicalUrl,
          phase: WorkspaceTabPhase.ready,
          web: tab.web!.copyWith(
            canonicalUrl: article.canonicalUrl,
            quickViewArticleId: article.contentHash,
          ),
          quickViewState: QuickViewPresentationState(
            phase: QuickViewPhase.ready,
            progress: 1,
            articleId: article.contentHash,
          ),
          clearError: true,
        ),
      );
      return article;
    } on Object catch (error) {
      if (_containsTab(tabId)) {
        _replace(
          _find(tabId).copyWith(
            phase: WorkspaceTabPhase.failed,
            errorCode: 'quick_view_failed',
            quickViewState: const QuickViewPresentationState(
              phase: QuickViewPhase.failed,
              errorCode: 'quick_view_failed',
            ),
          ),
        );
      }
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }

  /// Called after WKWebView commits navigation. A second security check keeps
  /// renderer/controller state from accepting an unsafe redirect.
  Future<void> commitWebNavigation({
    required String tabId,
    required Uri url,
    required String title,
    BrowserNavigationState? navigationState,
    Uri? faviconUrl,
  }) async {
    final initial = _find(tabId);
    if (initial.web == null) throw StateError('Not a web tab.');
    final token = (_webNavigationTokens[tabId] ?? 0) + 1;
    final workspaceGeneration = _workspaceGeneration;
    _webNavigationTokens[tabId] = token;
    final verdict = await security.evaluateNavigation(url);
    if (_disposed ||
        workspaceGeneration != _workspaceGeneration ||
        _webNavigationTokens[tabId] != token ||
        !_containsTab(tabId)) {
      throw StateError('web_navigation_superseded');
    }
    if (verdict.decision == BrowserNavigationDecision.block) {
      throw StateError('unsafe_redirect:${verdict.reason.name}');
    }
    final tab = _find(tabId);
    if (tab.web == null) throw StateError('Not a web tab.');
    final changedUrl = tab.web!.url != url;
    if (changedUrl) {
      _articles.remove(tabId);
      _invalidateQuickView(tabId);
    }
    _replace(
      tab.copyWith(
        kind: WorkspaceTabKind.web,
        title: title.trim().isEmpty ? url.host : title.trim(),
        displayUrl: url,
        faviconUrl: faviconUrl,
        phase: WorkspaceTabPhase.ready,
        navigationState: navigationState,
        web: tab.web!.copyWith(
          url: url,
          clearQuickViewArticle: changedUrl,
          clearDirectVideoPolicy: changedUrl,
        ),
        quickViewState: changedUrl
            ? const QuickViewPresentationState(phase: QuickViewPhase.detecting)
            : tab.quickViewState,
        clearError: true,
      ),
    );
  }

  void updateNavigationState(
    String tabId,
    BrowserNavigationState navigationState,
  ) {
    final tab = _find(tabId);
    _replace(tab.copyWith(navigationState: navigationState));
  }

  void setQuickViewEligibility(String tabId, QuickViewEligibility eligibility) {
    final tab = _find(tabId);
    if (tab.web == null || tab.kind == WorkspaceTabKind.document) return;
    final phase = eligibility.isAvailable
        ? QuickViewPhase.available
        : QuickViewPhase.unavailable;
    _replace(
      tab.copyWith(
        quickViewState: QuickViewPresentationState(
          phase: phase,
          errorCode: eligibility.reason?.name,
        ),
      ),
    );
  }

  /// Prepares a native article without changing the visible WKWebView mode.
  Future<QuickViewArticle> preloadQuickView({
    required String tabId,
    bool authenticatedPage = false,
    bool paywallDetected = false,
  }) async {
    final article = await _loadQuickView(
      tabId: tabId,
      authenticatedPage: authenticatedPage,
      paywallDetected: paywallDetected,
    );
    if (!_containsTab(tabId)) throw StateError('quick_view_tab_closed');
    final tab = _find(tabId);
    if (tab.kind == WorkspaceTabKind.web) {
      _replace(
        tab.copyWith(
          web: tab.web?.copyWith(
            canonicalUrl: article.canonicalUrl,
            quickViewArticleId: article.contentHash,
          ),
          quickViewState: QuickViewPresentationState(
            phase: QuickViewPhase.available,
            articleId: article.contentHash,
          ),
        ),
      );
    }
    return article;
  }

  Future<QuickViewArticle> _loadQuickView({
    required String tabId,
    required bool authenticatedPage,
    required bool paywallDetected,
  }) {
    final token = _quickViewTabTokens[tabId] ?? 0;
    final workspaceGeneration = _workspaceGeneration;
    final existing = _quickViewLoads[tabId];
    if (existing != null && _quickViewLoadTokens[tabId] == token) {
      return existing;
    }
    final future = _performQuickViewLoad(
      tabId: tabId,
      authenticatedPage: authenticatedPage,
      paywallDetected: paywallDetected,
      token: token,
      workspaceGeneration: workspaceGeneration,
    );
    _quickViewLoads[tabId] = future;
    _quickViewLoadTokens[tabId] = token;
    unawaited(
      future.then<void>(
        (_) => _releaseQuickViewLoad(tabId, future),
        onError: (Object _, StackTrace _) {
          _releaseQuickViewLoad(tabId, future);
        },
      ),
    );
    return future;
  }

  Future<QuickViewArticle> _performQuickViewLoad({
    required String tabId,
    required bool authenticatedPage,
    required bool paywallDetected,
    required int token,
    required int workspaceGeneration,
  }) async {
    if (!_isQuickViewLoadCurrent(tabId, token, workspaceGeneration)) {
      throw StateError('quick_view_load_cancelled');
    }
    final tab = _find(tabId);
    final web = tab.web;
    if (web == null) throw StateError('Quick View requires a web tab.');
    final cached = await offlineStore.read(web.canonicalUrl ?? web.url);
    if (!_isQuickViewLoadCurrent(tabId, token, workspaceGeneration)) {
      throw StateError('quick_view_load_cancelled');
    }
    final article =
        cached?.article ??
        await extractionClient.extract(
          tabId: tabId,
          url: web.url,
          privateBrowsing: web.privateBrowsing,
          authenticatedPage: authenticatedPage,
          paywallDetected: paywallDetected,
          knownContentHash: cached?.article.contentHash,
        );
    if (!_isQuickViewLoadCurrent(tabId, token, workspaceGeneration)) {
      throw StateError('quick_view_load_cancelled');
    }
    _articles[tabId] = article;
    return article;
  }

  void _releaseQuickViewLoad(String tabId, Future<QuickViewArticle> completed) {
    if (!identical(_quickViewLoads[tabId], completed)) return;
    _quickViewLoads.remove(tabId);
    _quickViewLoadTokens.remove(tabId);
  }

  bool _isQuickViewLoadCurrent(
    String tabId,
    int token,
    int workspaceGeneration,
  ) {
    return !_disposed &&
        workspaceGeneration == _workspaceGeneration &&
        (_quickViewTabTokens[tabId] ?? 0) == token &&
        _containsTab(tabId);
  }

  void _invalidateQuickView(String tabId) {
    _quickViewTabTokens[tabId] = (_quickViewTabTokens[tabId] ?? 0) + 1;
    _quickViewLoads.remove(tabId);
    _quickViewLoadTokens.remove(tabId);
  }

  void returnToWeb(String tabId) {
    final tab = _find(tabId);
    if (tab.web == null) return;
    _replace(
      tab.copyWith(
        kind: WorkspaceTabKind.web,
        title: tab.web!.url.host,
        displayUrl: tab.web!.url,
        phase: WorkspaceTabPhase.ready,
        quickViewState: tab.quickViewState?.copyWith(
          phase: QuickViewPhase.returningToWeb,
          progress: 1,
        ),
      ),
    );
  }

  void updateTab(BrowserWorkspaceTab tab) {
    _find(tab.id);
    _replace(tab);
  }

  Future<void> close(String tabId) async {
    _ensureReady();
    final index = _snapshot.tabs.indexWhere((tab) => tab.id == tabId);
    if (index < 0) return;
    _invalidateQuickView(tabId);
    _webNavigationTokens[tabId] = (_webNavigationTokens[tabId] ?? 0) + 1;
    final tabs = List<BrowserWorkspaceTab>.from(_snapshot.tabs)
      ..removeAt(index);
    String? next = _snapshot.activeTabId;
    if (next == tabId) {
      if (tabs.isEmpty) {
        next = null;
      } else {
        next = tabs[(index - 1).clamp(0, tabs.length - 1)].id;
      }
    }
    await runtime.releaseTab(tabId);
    resourceLedger.releaseTab(tabId);
    _articles.remove(tabId);
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: tabs,
      activeTabId: next,
      fullscreenVisible: next != null,
      tabSwitcherVisible: false,
    );
    notifyListeners();
    if (next != null) await _activateRuntime(next);
    _persist();
  }

  Future<void> closeAll() async {
    _workspaceGeneration++;
    final ids = _snapshot.tabs.map((tab) => tab.id).toList(growable: false);
    for (final id in ids) {
      await runtime.releaseTab(id);
      resourceLedger.releaseTab(id);
    }
    _articles.clear();
    _quickViewLoads.clear();
    _quickViewLoadTokens.clear();
    _quickViewTabTokens.clear();
    _webNavigationTokens.clear();
    _snapshot = const BrowserWorkspaceSnapshot();
    notifyListeners();
    _persist();
  }

  void setTabSwitcherVisible(bool visible) {
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: _snapshot.tabs,
      activeTabId: _snapshot.activeTabId,
      fullscreenVisible: _snapshot.fullscreenVisible,
      tabSwitcherVisible: visible,
    );
    notifyListeners();
  }

  void hideWorkspace() {
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: _snapshot.tabs,
      activeTabId: _snapshot.activeTabId,
      fullscreenVisible: false,
    );
    notifyListeners();
    final active = _snapshot.activeTabId;
    if (active != null) unawaited(runtime.suspendTab(active));
    _persist();
  }

  /// Re-activates an existing tab without creating a duplicate workspace.
  /// Used by system PiP restore after the original route was dismissed.
  Future<void> showExistingTab(String tabId) async {
    _ensureReady();
    if (!_containsTab(tabId)) {
      throw ArgumentError.value(tabId, 'tabId', 'Unknown workspace tab');
    }
    if (_snapshot.activeTabId != tabId) {
      await activate(tabId);
      return;
    }
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: _snapshot.tabs,
      activeTabId: tabId,
      fullscreenVisible: true,
      tabSwitcherVisible: false,
    );
    notifyListeners();
    await _activateRuntime(tabId);
    _persist();
  }

  Future<void> handleMemoryPressure() async {
    final released = resourceLedger.handleMemoryPressure(
      activeTabId: _snapshot.activeTabId,
    );
    for (final id in released) {
      await runtime.suspendTab(id);
      await runtime.releaseSnapshot(id);
    }
  }

  Future<void> prepareForAccountSwitch() async {
    if (_disposed) return;
    _workspaceGeneration++;
    final ids = _snapshot.tabs.map((tab) => tab.id).toList(growable: false);
    for (final id in ids) {
      await runtime.releaseTab(id);
      resourceLedger.releaseTab(id);
    }
    _articles.clear();
    _quickViewLoads.clear();
    _quickViewLoadTokens.clear();
    _quickViewTabTokens.clear();
    _webNavigationTokens.clear();
    final retained = _snapshot.tabs
        .where((tab) => tab.canPersist)
        .map((tab) => tab.copyWith(phase: WorkspaceTabPhase.suspended))
        .toList(growable: false);
    final previousActive = _snapshot.activeTabId;
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: retained,
      activeTabId: retained.any((tab) => tab.id == previousActive)
          ? previousActive
          : (retained.isEmpty ? null : retained.last.id),
      fullscreenVisible: false,
    );
    notifyListeners();
    _persist();
    await flushPersistence();
  }

  void _replace(BrowserWorkspaceTab updated, {bool notify = true}) {
    _snapshot = BrowserWorkspaceSnapshot(
      tabs: _snapshot.tabs
          .map((tab) => tab.id == updated.id ? updated : tab)
          .toList(growable: false),
      activeTabId: _snapshot.activeTabId,
      fullscreenVisible: _snapshot.fullscreenVisible,
      tabSwitcherVisible: _snapshot.tabSwitcherVisible,
    );
    if (notify) notifyListeners();
    _persist();
  }

  BrowserWorkspaceTab _find(String tabId) => _snapshot.tabs.firstWhere(
    (tab) => tab.id == tabId,
    orElse: () => throw ArgumentError.value(tabId, 'tabId'),
  );

  bool _containsTab(String tabId) =>
      _snapshot.tabs.any((tab) => tab.id == tabId);

  void _persist() {
    _lastPersistence = _lastPersistence
        .catchError((Object _) {})
        .then((_) => tabStore.save(_snapshot));
  }

  Future<void> flushPersistence() => _lastPersistence;

  void _ensureReady() {
    if (_disposed) throw StateError('Workspace coordinator is disposed.');
    if (!_initialized) throw StateError('Call initialize() first.');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _workspaceGeneration++;
    _articles.clear();
    _quickViewLoads.clear();
    _quickViewLoadTokens.clear();
    _quickViewTabTokens.clear();
    _webNavigationTokens.clear();
    super.dispose();
  }
}
