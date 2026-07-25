import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/tokens.dart';
import '../documents/document_tab_coordinator.dart';
import '../documents/renderer_registry.dart';
import '../domain/document_models.dart';
import '../domain/quick_view_models.dart';
import '../domain/workspace_models.dart';
import '../quick_view/article_view.dart';
import '../quick_view/quick_view_controls.dart';
import '../quick_view/search_index.dart';
import '../workspace_coordinator.dart';
import 'native_browser_web_view.dart';

typedef BrowserWebContentBuilder =
    Widget Function(BuildContext context, BrowserWorkspaceTab tab);
typedef BrowserTabPredicate = bool Function(BrowserWorkspaceTab tab);
typedef BrowserTabAsyncAction = Future<void> Function(BrowserWorkspaceTab tab);

class NexusBrowserWorkspaceScreen extends StatefulWidget {
  const NexusBrowserWorkspaceScreen({
    super.key,
    required this.coordinator,
    this.documentCoordinator,
    this.webContentBuilder,
    this.quickViewImageBuilder,
    this.onOpenLink,
    this.onReturnToOrigin,
    this.onGoBack,
    this.onGoForward,
    this.onShare,
    this.onNewTab,
    this.onDocumentUpdate,
    this.canOpenRegularVideo,
    this.onOpenRegularVideo,
  });

  final NexusBrowserWorkspaceCoordinator coordinator;
  final DocumentTabCoordinator? documentCoordinator;
  final BrowserWebContentBuilder? webContentBuilder;
  final QuickViewImageBuilder? quickViewImageBuilder;
  final ValueChanged<Uri>? onOpenLink;
  final ValueChanged<WorkspaceOriginReference>? onReturnToOrigin;
  final ValueChanged<BrowserWorkspaceTab>? onGoBack;
  final ValueChanged<BrowserWorkspaceTab>? onGoForward;
  final ValueChanged<BrowserWorkspaceTab>? onShare;
  final VoidCallback? onNewTab;
  final ValueChanged<BrowserWorkspaceTab>? onDocumentUpdate;
  final BrowserTabPredicate? canOpenRegularVideo;
  final BrowserTabAsyncAction? onOpenRegularVideo;

  static Route<void> route({
    required NexusBrowserWorkspaceCoordinator coordinator,
    DocumentTabCoordinator? documentCoordinator,
    BrowserWebContentBuilder? webContentBuilder,
    QuickViewImageBuilder? quickViewImageBuilder,
    ValueChanged<Uri>? onOpenLink,
    ValueChanged<WorkspaceOriginReference>? onReturnToOrigin,
    ValueChanged<BrowserWorkspaceTab>? onGoBack,
    ValueChanged<BrowserWorkspaceTab>? onGoForward,
    ValueChanged<BrowserWorkspaceTab>? onShare,
    VoidCallback? onNewTab,
    ValueChanged<BrowserWorkspaceTab>? onDocumentUpdate,
    BrowserTabPredicate? canOpenRegularVideo,
    BrowserTabAsyncAction? onOpenRegularVideo,
  }) {
    return PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: NexusMotionTokens.hero,
      reverseTransitionDuration: NexusMotionTokens.reflow,
      pageBuilder: (context, animation, secondaryAnimation) =>
          NexusBrowserWorkspaceScreen(
            coordinator: coordinator,
            documentCoordinator: documentCoordinator,
            webContentBuilder: webContentBuilder,
            quickViewImageBuilder: quickViewImageBuilder,
            onOpenLink: onOpenLink,
            onReturnToOrigin: onReturnToOrigin,
            onGoBack: onGoBack,
            onGoForward: onGoForward,
            onShare: onShare,
            onNewTab: onNewTab,
            onDocumentUpdate: onDocumentUpdate,
            canOpenRegularVideo: canOpenRegularVideo,
            onOpenRegularVideo: onOpenRegularVideo,
          ),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
        return FadeTransition(
          opacity: animation,
          child: reduceMotion
              ? child
              : ScaleTransition(
                  scale: Tween<double>(begin: 0.985, end: 1).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: NexusMotionTokens.standard,
                    ),
                  ),
                  child: child,
                ),
        );
      },
    );
  }

  @override
  State<NexusBrowserWorkspaceScreen> createState() =>
      _NexusBrowserWorkspaceScreenState();
}

class _NexusBrowserWorkspaceScreenState
    extends State<NexusBrowserWorkspaceScreen> {
  static QuickViewAppearance _sessionAppearance = const QuickViewAppearance();

  late final IosBrowserWorkspaceRuntimeDelegate _nativeRuntime;
  final Map<String, Uint8List> _tabSnapshots = <String, Uint8List>{};
  final Map<String, QuickViewSearchController> _searchControllers =
      <String, QuickViewSearchController>{};
  final Map<String, String> _searchContentHashes = <String, String>{};
  final Map<String, QuickViewArticleController> _articleControllers =
      <String, QuickViewArticleController>{};
  final Map<String, TextEditingController> _searchTextControllers =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _documentSearchTextControllers =
      <String, TextEditingController>{};
  final Map<String, DocumentSearchSnapshot> _documentSearchSnapshots =
      <String, DocumentSearchSnapshot>{};
  String? _searchingTabId;
  String? _searchingDocumentTabId;
  Timer? _documentSearchDebounce;
  Uint8List? _transitionSnapshot;
  bool _transitionSnapshotVisible = false;
  bool _transitionInFlight = false;

  @override
  void initState() {
    super.initState();
    _nativeRuntime = IosBrowserWorkspaceRuntimeDelegate(
      workspaceScope: widget.coordinator.workspaceScope,
    );
    widget.documentCoordinator?.addListener(_documentChanged);
  }

  void _documentChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(NexusBrowserWorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.documentCoordinator != widget.documentCoordinator) {
      oldWidget.documentCoordinator?.removeListener(_documentChanged);
      widget.documentCoordinator?.addListener(_documentChanged);
    }
  }

  @override
  void dispose() {
    widget.documentCoordinator?.removeListener(_documentChanged);
    for (final controller in _searchControllers.values) {
      controller.dispose();
    }
    for (final controller in _articleControllers.values) {
      controller.dispose();
    }
    for (final controller in _searchTextControllers.values) {
      controller.dispose();
    }
    for (final controller in _documentSearchTextControllers.values) {
      controller.dispose();
    }
    _documentSearchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _close() async {
    widget.coordinator.hideWorkspace();
    if (mounted) Navigator.maybePop(context);
  }

  QuickViewArticleController _articleController(String tabId) =>
      _articleControllers.putIfAbsent(tabId, QuickViewArticleController.new);

  QuickViewSearchController _searchController(
    String tabId,
    QuickViewArticle article,
  ) {
    final existing = _searchControllers[tabId];
    if (existing != null &&
        _searchContentHashes[tabId] == article.contentHash) {
      return existing;
    }
    existing?.dispose();
    final controller = QuickViewSearchController(QuickViewSearchIndex(article));
    controller.addListener(() {
      final match = controller.current;
      if (match == null) {
        _articleController(tabId).clearHighlight();
      } else {
        _articleController(tabId).revealBlock(match.blockIndex, match: match);
      }
      if (mounted && _searchingTabId == tabId) setState(() {});
    });
    _searchControllers[tabId] = controller;
    _searchContentHashes[tabId] = article.contentHash;
    return controller;
  }

  TextEditingController _searchTextController(String tabId) =>
      _searchTextControllers.putIfAbsent(tabId, TextEditingController.new);

  Future<Uint8List?> _captureWebSnapshot(BrowserWorkspaceTab tab) async {
    if (tab.web == null || tab.kind == WorkspaceTabKind.document) return null;
    try {
      return await _nativeRuntime.captureSnapshot(tab.id);
    } on Object {
      return null;
    }
  }

  void _storeTabSnapshot(String tabId, Uint8List bytes) {
    _tabSnapshots
      ..remove(tabId)
      ..[tabId] = bytes;
    final maximum = widget.coordinator.budget.maxTabSnapshots;
    while (_tabSnapshots.length > maximum && _tabSnapshots.isNotEmpty) {
      _tabSnapshots.remove(_tabSnapshots.keys.first);
    }
  }

  Future<void> _presentQuickView(BrowserWorkspaceTab tab) async {
    if (_transitionInFlight) return;
    _transitionInFlight = true;
    final environment = NexusGlassEnvironment.of(context);
    final snapshot = environment.reduceMotion
        ? null
        : await _captureWebSnapshot(tab);
    if (!mounted) return;
    if (snapshot != null) {
      setState(() {
        _transitionSnapshot = snapshot;
        _transitionSnapshotVisible = true;
      });
    }
    try {
      await widget.coordinator.presentQuickView(tabId: tab.id);
      if (!mounted) return;
      setState(() => _transitionSnapshotVisible = false);
      if (snapshot != null) {
        await Future<void>.delayed(
          NexusMotionTokens.resolved(
            NexusMotionTokens.reflow,
            reduceMotion: environment.reduceMotion,
          ),
        );
      }
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Быстрый просмотр недоступен')),
        );
      }
    } finally {
      _transitionInFlight = false;
      if (mounted) {
        setState(() {
          _transitionSnapshot = null;
          _transitionSnapshotVisible = false;
        });
      }
    }
  }

  void _returnToWeb(BrowserWorkspaceTab tab) {
    _searchingTabId = null;
    widget.coordinator.returnToWeb(tab.id);
  }

  Future<void> _openTabSwitcher(BrowserWorkspaceTab tab) async {
    final snapshot = await _captureWebSnapshot(tab);
    if (!mounted) return;
    if (snapshot != null) _storeTabSnapshot(tab.id, snapshot);
    widget.coordinator.setTabSwitcherVisible(true);
  }

  Future<void> _activateTab(BrowserWorkspaceTab tab) async {
    final current = widget.coordinator.snapshot.activeTab;
    if (current != null && current.id != tab.id) {
      final snapshot = await _captureWebSnapshot(current);
      if (snapshot != null) _storeTabSnapshot(current.id, snapshot);
    }
    await widget.coordinator.activate(tab.id);
  }

  Future<void> _closeTab(BrowserWorkspaceTab tab) async {
    _tabSnapshots.remove(tab.id);
    try {
      await widget.coordinator.close(tab.id);
    } finally {
      _searchControllers.remove(tab.id)?.dispose();
      _searchContentHashes.remove(tab.id);
      _articleControllers.remove(tab.id)?.dispose();
      _searchTextControllers.remove(tab.id)?.dispose();
      _documentSearchTextControllers.remove(tab.id)?.dispose();
      _documentSearchSnapshots.remove(tab.id);
    }
  }

  void _openQuickViewSearch(BrowserWorkspaceTab tab, QuickViewArticle article) {
    _searchController(tab.id, article);
    _searchTextController(tab.id);
    setState(() => _searchingTabId = tab.id);
  }

  void _closeQuickViewSearch(String tabId) {
    _searchTextController(tabId).clear();
    unawaited(
      _searchController(
        tabId,
        widget.coordinator.articleForTab(tabId)!,
      ).updateQuery(''),
    );
    _articleController(tabId).clearHighlight();
    setState(() => _searchingTabId = null);
  }

  TextEditingController _documentSearchTextController(String tabId) =>
      _documentSearchTextControllers.putIfAbsent(
        tabId,
        TextEditingController.new,
      );

  void _openDocumentSearch(BrowserWorkspaceTab tab) {
    _documentSearchTextController(tab.id);
    setState(() => _searchingDocumentTabId = tab.id);
  }

  void _updateDocumentSearch(BrowserWorkspaceTab tab, String query) {
    _documentSearchDebounce?.cancel();
    _documentSearchDebounce = Timer(
      const Duration(milliseconds: 190),
      () async {
        final result = await widget.documentCoordinator?.search(query);
        if (!mounted ||
            result == null ||
            _searchingDocumentTabId != tab.id ||
            widget.coordinator.snapshot.activeTabId != tab.id) {
          return;
        }
        setState(() => _documentSearchSnapshots[tab.id] = result);
      },
    );
  }

  Future<void> _moveDocumentSearch(BrowserWorkspaceTab tab, int delta) async {
    final result = await widget.documentCoordinator?.moveSearchResult(delta);
    if (!mounted || result == null || _searchingDocumentTabId != tab.id) return;
    setState(() => _documentSearchSnapshots[tab.id] = result);
  }

  void _closeDocumentSearch(BrowserWorkspaceTab tab) {
    _documentSearchDebounce?.cancel();
    _documentSearchTextController(tab.id).clear();
    unawaited(widget.documentCoordinator?.search(''));
    setState(() {
      _searchingDocumentTabId = null;
      _documentSearchSnapshots.remove(tab.id);
    });
  }

  Future<void> _showDocumentOutline(BrowserWorkspaceTab tab) async {
    final entries =
        await widget.documentCoordinator?.loadOutline() ??
        const <DocumentOutlineEntry>[];
    if (!mounted) return;
    if (entries.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('В документе нет оглавления')),
      );
      return;
    }
    final selected = await showModalBottomSheet<DocumentOutlineEntry>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      isScrollControlled: true,
      builder: (context) => _DocumentOutlineSheet(entries: entries),
    );
    if (selected != null) {
      await widget.documentCoordinator?.openOutlineEntry(selected);
    }
  }

  Future<void> _showOutline(
    BrowserWorkspaceTab tab,
    QuickViewArticle article,
  ) async {
    final items = QuickViewSearchIndex(article).outline;
    if (items.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('В статье нет разделов')));
      return;
    }
    final selected = await showModalBottomSheet<QuickViewOutlineItem>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      isScrollControlled: true,
      builder: (context) => QuickViewOutlineSheet(
        items: items,
        activeBlockIndex: _articleController(tab.id).targetBlockIndex,
        onSelected: (item) => Navigator.pop(context, item),
      ),
    );
    if (selected != null) {
      _articleController(tab.id).revealBlock(selected.blockIndex);
    }
  }

  Future<void> _showAppearance() async {
    var draft = _sessionAppearance;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => QuickViewAppearanceSheet(
          value: draft,
          onChanged: (value) {
            draft = value;
            _sessionAppearance = value;
            setSheetState(() {});
            if (mounted) setState(() {});
          },
        ),
      ),
    );
  }

  Future<void> _copyLink(BrowserWorkspaceTab tab) async {
    await Clipboard.setData(ClipboardData(text: tab.originalUrl.toString()));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('Ссылка скопирована')));
  }

  String? _workspaceSubtitle(BrowserWorkspaceTab tab) {
    final host = tab.displayUrl.host;
    if (host.isEmpty) {
      return tab.kind == WorkspaceTabKind.document ? 'Документ Nexus' : null;
    }
    if (tab.kind == WorkspaceTabKind.quickView) return host;
    return tab.displayUrl.scheme == 'https' ? 'Защищено · $host' : host;
  }

  Future<void> _showMoreMenu(BrowserWorkspaceTab tab) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.3),
      useSafeArea: true,
      builder: (sheetContext) => _WorkspaceMoreSheet(
        tab: tab,
        quickViewAvailable:
            tab.kind == WorkspaceTabKind.quickView ||
            tab.quickViewState?.phase == QuickViewPhase.available,
        onQuickView: tab.web == null
            ? null
            : () {
                Navigator.pop(sheetContext);
                if (tab.kind == WorkspaceTabKind.quickView) {
                  _returnToWeb(tab);
                } else {
                  unawaited(_presentQuickView(tab));
                }
              },
        onReload: tab.web == null
            ? null
            : () {
                Navigator.pop(sheetContext);
                unawaited(
                  _nativeRuntime.command(tab.id, NativeBrowserCommand.reload),
                );
              },
        onShare: widget.onShare == null
            ? null
            : () {
                Navigator.pop(sheetContext);
                widget.onShare!(tab);
              },
        onCopyLink: tab.web == null
            ? null
            : () {
                Navigator.pop(sheetContext);
                unawaited(_copyLink(tab));
              },
        onReturnToOrigin:
            tab.originReference == null ||
                !tab.originAvailable ||
                widget.onReturnToOrigin == null
            ? null
            : () {
                Navigator.pop(sheetContext);
                widget.onReturnToOrigin!(tab.originReference!);
              },
        onOpenTabs: () {
          Navigator.pop(sheetContext);
          unawaited(_openTabSwitcher(tab));
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.coordinator,
      builder: (context, _) {
        final snapshot = widget.coordinator.snapshot;
        final tab = snapshot.activeTab;
        final article = tab == null
            ? null
            : widget.coordinator.articleForTab(tab.id);
        final environment = NexusGlassEnvironment.of(context);
        return PopScope(
          canPop: true,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) widget.coordinator.hideWorkspace();
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: BlockSemantics(
              child: tab == null
                  ? _EmptyWorkspace(onDone: _close)
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        RepaintBoundary(
                          child: AnimatedSwitcher(
                            duration: NexusMotionTokens.resolved(
                              NexusMotionTokens.reflow,
                              reduceMotion: environment.reduceMotion,
                            ),
                            reverseDuration: NexusMotionTokens.resolved(
                              NexusMotionTokens.control,
                              reduceMotion: environment.reduceMotion,
                            ),
                            switchInCurve: NexusMotionTokens.emphasized,
                            switchOutCurve: Curves.easeOutCubic,
                            layoutBuilder: (current, previous) => Stack(
                              fit: StackFit.expand,
                              children: [...previous, ?current],
                            ),
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: environment.reduceMotion
                                      ? child
                                      : ScaleTransition(
                                          scale: Tween<double>(
                                            begin: 0.985,
                                            end: 1,
                                          ).animate(animation),
                                          child: child,
                                        ),
                                ),
                            child: KeyedSubtree(
                              key: ValueKey<String>(
                                '${tab.id}:${tab.kind.name}:'
                                '${tab.document?.assetVersion.cacheKey ?? ''}',
                              ),
                              child: _activeContent(context, tab),
                            ),
                          ),
                        ),
                        if (_transitionSnapshot != null)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                opacity: _transitionSnapshotVisible ? 1 : 0,
                                duration: NexusMotionTokens.resolved(
                                  NexusMotionTokens.reflow,
                                  reduceMotion: environment.reduceMotion,
                                ),
                                curve: Curves.easeOutCubic,
                                child: AnimatedScale(
                                  scale:
                                      _transitionSnapshotVisible ||
                                          environment.reduceMotion
                                      ? 1
                                      : 0.985,
                                  duration: NexusMotionTokens.reflow,
                                  curve: NexusMotionTokens.standard,
                                  child: Image.memory(
                                    _transitionSnapshot!,
                                    fit: BoxFit.cover,
                                    filterQuality: FilterQuality.medium,
                                    gaplessPlayback: true,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Align(
                          alignment: Alignment.topCenter,
                          child: NexusGlassNavigationHeader(
                            title: tab.kind == WorkspaceTabKind.quickView
                                ? 'Быстрый просмотр'
                                : tab.title,
                            subtitle: _workspaceSubtitle(tab),
                            leading: NexusGlassIconButton(
                              icon: CupertinoIcons.xmark,
                              onPressed: _close,
                              tooltip: 'Закрыть',
                            ),
                            trailing: [
                              if (widget.onOpenRegularVideo != null &&
                                  (widget.canOpenRegularVideo?.call(tab) ??
                                      false))
                                NexusGlassIconButton(
                                  icon: CupertinoIcons.play_rectangle,
                                  onPressed: () => unawaited(
                                    widget.onOpenRegularVideo!(tab),
                                  ),
                                  tooltip: 'Открыть видео',
                                ),
                              NexusGlassIconButton(
                                icon: CupertinoIcons.square_stack_3d_up,
                                onPressed: () =>
                                    unawaited(_openTabSwitcher(tab)),
                                tooltip: 'Открыть список вкладок',
                              ),
                              NexusGlassIconButton(
                                icon: CupertinoIcons.ellipsis,
                                onPressed: () => _showMoreMenu(tab),
                                tooltip: 'Другие действия',
                              ),
                            ],
                          ),
                        ),
                        if (tab.web != null &&
                            tab.navigationState.estimatedProgress > 0 &&
                            tab.navigationState.estimatedProgress < 1)
                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 63,
                            left: 14,
                            right: 14,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: tab.navigationState.estimatedProgress,
                                minHeight: 2,
                                color: NexusGlassTokens.accent,
                                backgroundColor: Colors.transparent,
                              ),
                            ),
                          ),
                        if (_searchingTabId == tab.id && article != null)
                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 68,
                            left: 12,
                            right: 12,
                            child: QuickViewSearchBar(
                              controller: _searchController(tab.id, article),
                              textController: _searchTextController(tab.id),
                              onClose: () => _closeQuickViewSearch(tab.id),
                            ),
                          ),
                        if (_searchingDocumentTabId == tab.id)
                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 68,
                            left: 12,
                            right: 12,
                            child: _DocumentSearchBar(
                              controller: _documentSearchTextController(tab.id),
                              snapshot: _documentSearchSnapshots[tab.id],
                              onChanged: (query) =>
                                  _updateDocumentSearch(tab, query),
                              onPrevious: () => _moveDocumentSearch(tab, -1),
                              onNext: () => _moveDocumentSearch(tab, 1),
                              onClose: () => _closeDocumentSearch(tab),
                            ),
                          ),
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: _WorkspaceBottomControls(
                            tab: tab,
                            count: snapshot.tabs.length,
                            onReturnToOrigin: widget.onReturnToOrigin,
                            onGoBack: widget.onGoBack,
                            onGoForward: widget.onGoForward,
                            onShare: widget.onShare,
                            nativeRuntime: _nativeRuntime,
                            onPresentQuickView: () => _presentQuickView(tab),
                            onReturnToWeb: () => _returnToWeb(tab),
                            onSearch: article == null
                                ? null
                                : () => _openQuickViewSearch(tab, article),
                            onOutline: article == null
                                ? null
                                : () => _showOutline(tab, article),
                            onAppearance: article == null
                                ? null
                                : _showAppearance,
                            onDocumentSearch:
                                tab.kind == WorkspaceTabKind.document &&
                                    widget
                                            .documentCoordinator
                                            ?.activeCapabilities
                                            ?.supportsSearch ==
                                        true
                                ? () => _openDocumentSearch(tab)
                                : null,
                            onDocumentOutline:
                                tab.kind == WorkspaceTabKind.document &&
                                    widget
                                            .documentCoordinator
                                            ?.activeCapabilities
                                            ?.supportsOutline ==
                                        true
                                ? () => _showDocumentOutline(tab)
                                : null,
                            onOpenTabs: () => _openTabSwitcher(tab),
                          ),
                        ),
                        if (tab.document?.hasUpdate == true)
                          Positioned(
                            top:
                                MediaQuery.paddingOf(context).top +
                                (_searchingTabId == tab.id ||
                                        _searchingDocumentTabId == tab.id
                                    ? 124
                                    : 70),
                            left: 12,
                            right: 12,
                            child: NexusGlassBanner(
                              icon: CupertinoIcons.arrow_clockwise,
                              title: 'Документ в сообщении был обновлён',
                              subtitle: 'Текущая версия останется открытой',
                              onTap: widget.onDocumentUpdate == null
                                  ? null
                                  : () => widget.onDocumentUpdate!(tab),
                            ),
                          ),
                        if (snapshot.tabSwitcherVisible)
                          Positioned.fill(
                            child: BrowserTabSwitcher(
                              coordinator: widget.coordinator,
                              onNewTab: widget.onNewTab,
                              snapshots: _tabSnapshots,
                              onActivate: _activateTab,
                              onClose: _closeTab,
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _activeContent(BuildContext context, BrowserWorkspaceTab tab) {
    switch (tab.kind) {
      case WorkspaceTabKind.web:
        return widget.webContentBuilder?.call(context, tab) ??
            NexusIosBrowserWebView(tab: tab, coordinator: widget.coordinator);
      case WorkspaceTabKind.quickView:
        final article = widget.coordinator.articleForTab(tab.id);
        if (article == null) {
          return const _WorkspaceLoading(label: 'Подготовка статьи');
        }
        return QuickViewArticleView(
          article: article,
          appearance: _sessionAppearance,
          imageBuilder: widget.quickViewImageBuilder,
          onOpenLink: widget.onOpenLink,
          onLoadExternalEmbed: widget.onOpenLink,
          articleController: _articleController(tab.id),
        );
      case WorkspaceTabKind.document:
        final document = tab.document!;
        if (document.runtimeState.phase == DocumentTabPhase.failed) {
          return DocumentErrorView(
            fileName: document.fileName,
            errorCode: document.runtimeState.errorCode ?? 'document_failed',
            onRetry: () => widget.documentCoordinator?.prepare(tab.id),
          );
        }
        if (widget.documentCoordinator?.isReady == true) {
          return widget.documentCoordinator!.buildActiveView(context);
        }
        return _WorkspaceLoading(
          label: document.runtimeState.phase == DocumentTabPhase.downloading
              ? 'Загрузка ${document.fileName}'
              : 'Подготовка ${document.fileName}',
          progress: document.runtimeState.progress,
        );
    }
  }
}

class _WorkspaceBottomControls extends StatelessWidget {
  const _WorkspaceBottomControls({
    required this.tab,
    required this.count,
    required this.onReturnToOrigin,
    required this.onGoBack,
    required this.onGoForward,
    required this.onShare,
    required this.nativeRuntime,
    required this.onPresentQuickView,
    required this.onReturnToWeb,
    required this.onSearch,
    required this.onOutline,
    required this.onAppearance,
    required this.onDocumentSearch,
    required this.onDocumentOutline,
    required this.onOpenTabs,
  });

  final BrowserWorkspaceTab tab;
  final int count;
  final ValueChanged<WorkspaceOriginReference>? onReturnToOrigin;
  final ValueChanged<BrowserWorkspaceTab>? onGoBack;
  final ValueChanged<BrowserWorkspaceTab>? onGoForward;
  final ValueChanged<BrowserWorkspaceTab>? onShare;
  final IosBrowserWorkspaceRuntimeDelegate nativeRuntime;
  final VoidCallback onPresentQuickView;
  final VoidCallback onReturnToWeb;
  final VoidCallback? onSearch;
  final VoidCallback? onOutline;
  final VoidCallback? onAppearance;
  final VoidCallback? onDocumentSearch;
  final VoidCallback? onDocumentOutline;
  final VoidCallback onOpenTabs;

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 12, 12, safeBottom + 8),
      child: NexusGlassSurface(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        borderRadius: BorderRadius.circular(22),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            if (tab.kind == WorkspaceTabKind.web) ...[
              _ToolbarAction(
                icon: CupertinoIcons.chevron_back,
                label: 'Назад',
                onTap: tab.navigationState.canGoBack
                    ? () {
                        if (onGoBack != null) {
                          onGoBack!(tab);
                        } else {
                          unawaited(
                            nativeRuntime.command(
                              tab.id,
                              NativeBrowserCommand.goBack,
                            ),
                          );
                        }
                      }
                    : null,
              ),
              _ToolbarAction(
                icon: CupertinoIcons.chevron_forward,
                label: 'Вперёд',
                onTap: tab.navigationState.canGoForward
                    ? () {
                        if (onGoForward != null) {
                          onGoForward!(tab);
                        } else {
                          unawaited(
                            nativeRuntime.command(
                              tab.id,
                              NativeBrowserCommand.goForward,
                            ),
                          );
                        }
                      }
                    : null,
              ),
              _ToolbarAction(
                icon: CupertinoIcons.doc_plaintext,
                label: tab.quickViewState?.phase == QuickViewPhase.detecting
                    ? 'Определение статьи'
                    : 'Быстрый просмотр',
                loading:
                    tab.quickViewState?.phase == QuickViewPhase.detecting ||
                    tab.quickViewState?.phase == QuickViewPhase.preparing,
                onTap: tab.quickViewState?.phase == QuickViewPhase.available
                    ? onPresentQuickView
                    : null,
              ),
            ],
            if (tab.kind == WorkspaceTabKind.quickView) ...[
              _ToolbarAction(
                icon: CupertinoIcons.globe,
                label: 'Вернуться к исходной странице',
                onTap: onReturnToWeb,
              ),
              _ToolbarAction(
                icon: CupertinoIcons.search,
                label: 'Поиск в статье',
                onTap: onSearch,
              ),
              _ToolbarAction(
                icon: CupertinoIcons.list_bullet,
                label: 'Оглавление',
                onTap: onOutline,
              ),
              _ToolbarAction(
                icon: CupertinoIcons.textformat_size,
                label: 'Оформление текста',
                onTap: onAppearance,
              ),
            ],
            if (tab.kind == WorkspaceTabKind.document) ...[
              if (onDocumentSearch != null)
                _ToolbarAction(
                  icon: CupertinoIcons.search,
                  label: 'Поиск в документе',
                  onTap: onDocumentSearch,
                ),
              if (onDocumentOutline != null)
                _ToolbarAction(
                  icon: CupertinoIcons.list_bullet,
                  label: 'Страницы и оглавление',
                  onTap: onDocumentOutline,
                ),
            ],
            _ToolbarAction(
              icon: CupertinoIcons.share,
              label: 'Поделиться',
              onTap: onShare == null ? null : () => onShare!(tab),
            ),
            if (tab.originReference != null)
              _ToolbarAction(
                icon: CupertinoIcons.bubble_left,
                label: 'Вернуться к сообщению',
                onTap: tab.originAvailable && onReturnToOrigin != null
                    ? () => onReturnToOrigin!(tab.originReference!)
                    : null,
              ),
            _ToolbarAction(
              icon: CupertinoIcons.square_stack_3d_up,
              label: count == 1 ? 'Одна вкладка' : 'Вкладок: $count',
              onTap: onOpenTabs,
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolbarAction extends StatelessWidget {
  const _ToolbarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.loading = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      value: loading ? 'Загрузка' : null,
      liveRegion: loading,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        icon: loading
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 1.7),
              )
            : Icon(icon, size: 20),
      ),
    );
  }
}

class _DocumentSearchBar extends StatelessWidget {
  const _DocumentSearchBar({
    required this.controller,
    required this.snapshot,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final DocumentSearchSnapshot? snapshot;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = 48 + ((textScale - 1).clamp(0.0, 1.0) * 10);
    final result = snapshot;
    return NexusGlassSurface(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      borderRadius: BorderRadius.circular(22),
      configuration: const NexusGlassConfiguration(
        blurSigma: 18,
        borderOpacity: 0.11,
      ),
      child: Row(
        children: [
          const Icon(CupertinoIcons.search, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: true,
              maxLines: 1,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration.collapsed(
                hintText: 'Найти в документе',
              ),
              onChanged: onChanged,
            ),
          ),
          Text(
            result == null || !result.hasMatches
                ? '0'
                : '${result.currentIndex + 1}/${result.matchCount}',
            style: const TextStyle(
              color: NexusGlassTokens.secondaryText,
              fontSize: 12,
            ),
          ),
          IconButton(
            tooltip: 'Предыдущее совпадение',
            onPressed: result?.hasMatches == true ? onPrevious : null,
            icon: const Icon(CupertinoIcons.chevron_up, size: 17),
          ),
          IconButton(
            tooltip: 'Следующее совпадение',
            onPressed: result?.hasMatches == true ? onNext : null,
            icon: const Icon(CupertinoIcons.chevron_down, size: 17),
          ),
          IconButton(
            tooltip: 'Закрыть поиск',
            onPressed: onClose,
            icon: const Icon(CupertinoIcons.xmark, size: 17),
          ),
        ],
      ),
    );
  }
}

class _DocumentOutlineSheet extends StatelessWidget {
  const _DocumentOutlineSheet({required this.entries});

  final List<DocumentOutlineEntry> entries;

  @override
  Widget build(BuildContext context) => NexusGlassBottomSheet(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
    child: SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(7, 6, 7, 12),
              child: Text(
                'Страницы и оглавление',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  return Semantics(
                    button: true,
                    label: '${entry.title}, страница ${entry.pageIndex + 1}',
                    child: Material(
                      type: MaterialType.transparency,
                      child: ListTile(
                        contentPadding: EdgeInsets.only(
                          left: 8 + entry.level.clamp(0, 6) * 12,
                          right: 8,
                        ),
                        title: Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Text(
                          '${entry.pageIndex + 1}',
                          style: const TextStyle(
                            color: NexusGlassTokens.secondaryText,
                          ),
                        ),
                        onTap: () => Navigator.pop(context, entry),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class BrowserTabSwitcher extends StatefulWidget {
  const BrowserTabSwitcher({
    super.key,
    required this.coordinator,
    this.onNewTab,
    this.snapshots = const <String, Uint8List>{},
    this.onActivate,
    this.onClose,
  });
  final NexusBrowserWorkspaceCoordinator coordinator;
  final VoidCallback? onNewTab;
  final Map<String, Uint8List> snapshots;
  final Future<void> Function(BrowserWorkspaceTab tab)? onActivate;
  final Future<void> Function(BrowserWorkspaceTab tab)? onClose;

  @override
  State<BrowserTabSwitcher> createState() => _BrowserTabSwitcherState();
}

class _BrowserTabSwitcherState extends State<BrowserTabSwitcher> {
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    final tabs = widget.coordinator.snapshot.tabs;
    final active = tabs.indexWhere(
      (tab) => tab.id == widget.coordinator.snapshot.activeTabId,
    );
    _pageController = PageController(
      initialPage: active < 0 ? 0 : active,
      viewportFraction: 0.72,
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _activate(BrowserWorkspaceTab tab) =>
      widget.onActivate?.call(tab) ?? widget.coordinator.activate(tab.id);

  Future<void> _close(BrowserWorkspaceTab tab) =>
      widget.onClose?.call(tab) ?? widget.coordinator.close(tab.id);

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final tabs = widget.coordinator.snapshot.tabs;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Вкладки браузера',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: environment.reduceTransparency
              ? Colors.black
              : Colors.black.withValues(alpha: 0.86),
          gradient: environment.reduceTransparency
              ? null
              : const RadialGradient(
                  center: Alignment.topCenter,
                  radius: 1.15,
                  colors: [Color(0xFF202833), Color(0xF5000000)],
                ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Вкладки',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${tabs.length} открыто',
                            style: const TextStyle(
                              color: NexusGlassTokens.secondaryText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    NexusGlassIconButton(
                      icon: CupertinoIcons.add,
                      onPressed: widget.onNewTab,
                      tooltip: 'Новая вкладка',
                    ),
                    const SizedBox(width: 8),
                    NexusGlassIconButton(
                      icon: CupertinoIcons.xmark,
                      onPressed: () =>
                          widget.coordinator.setTabSwitcherVisible(false),
                      tooltip: 'Закрыть список вкладок',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: PageView.builder(
                  key: const ValueKey('browser-tab-card-stack'),
                  controller: _pageController,
                  scrollDirection: Axis.vertical,
                  physics: const BouncingScrollPhysics(),
                  padEnds: true,
                  itemCount: tabs.length,
                  itemBuilder: (context, index) {
                    final tab = tabs[index];
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
                      child: Dismissible(
                        key: ValueKey('workspace-tab-${tab.id}'),
                        direction: DismissDirection.horizontal,
                        onDismissed: (_) => unawaited(_close(tab)),
                        background: const _TabDismissBackground(
                          alignment: Alignment.centerLeft,
                        ),
                        secondaryBackground: const _TabDismissBackground(
                          alignment: Alignment.centerRight,
                        ),
                        child: AnimatedScale(
                          scale:
                              tab.id ==
                                      widget.coordinator.snapshot.activeTabId ||
                                  environment.reduceMotion
                              ? 1
                              : 0.975,
                          duration: NexusMotionTokens.control,
                          curve: NexusMotionTokens.standard,
                          child: _WorkspaceTabCard(
                            tab: tab,
                            snapshot: widget.snapshots[tab.id],
                            article: widget.coordinator.articleForTab(tab.id),
                            selected:
                                tab.id ==
                                widget.coordinator.snapshot.activeTabId,
                            onTap: () => unawaited(_activate(tab)),
                            onClose: () => unawaited(_close(tab)),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (tabs.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                  child: NexusGlassButton(
                    onPressed: () => unawaited(widget.coordinator.closeAll()),
                    child: const Text('Закрыть все вкладки'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceTabCard extends StatelessWidget {
  const _WorkspaceTabCard({
    required this.tab,
    required this.snapshot,
    required this.article,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  final BrowserWorkspaceTab tab;
  final Uint8List? snapshot;
  final QuickViewArticle? article;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${_kindLabel(tab.kind)}: ${tab.title}',
      hint: 'Открыть вкладку',
      child: NexusGlassSurface(
        borderRadius: BorderRadius.circular(28),
        selected: selected,
        configuration: const NexusGlassConfiguration(
          blurSigma: 14,
          shadowOpacity: 0.32,
          borderOpacity: 0.12,
        ),
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(28),
            onTap: onTap,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(27),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _WorkspaceTabPreview(
                    tab: tab,
                    snapshot: snapshot,
                    article: article,
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: NexusGlassSurface(
                      height: 56,
                      padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(27),
                      ),
                      configuration: const NexusGlassConfiguration(
                        blurSigma: 18,
                        shadowOpacity: 0,
                      ),
                      child: Row(
                        children: [
                          NexusGlassIconButton(
                            icon: CupertinoIcons.xmark,
                            onPressed: onClose,
                            tooltip: 'Закрыть ${tab.title}',
                          ),
                          const SizedBox(width: 4),
                          Icon(_iconFor(tab.kind), size: 17),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tab.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  tab.displayUrl.host.isEmpty
                                      ? _kindLabel(tab.kind)
                                      : tab.displayUrl.host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: NexusGlassTokens.secondaryText,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (tab.isPrivate)
                            const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: Icon(CupertinoIcons.eye_slash, size: 16),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static IconData _iconFor(WorkspaceTabKind kind) => switch (kind) {
    WorkspaceTabKind.web => CupertinoIcons.globe,
    WorkspaceTabKind.quickView => CupertinoIcons.doc_plaintext,
    WorkspaceTabKind.document => CupertinoIcons.doc,
  };

  static String _kindLabel(WorkspaceTabKind kind) => switch (kind) {
    WorkspaceTabKind.web => 'Веб-страница',
    WorkspaceTabKind.quickView => 'Быстрый просмотр',
    WorkspaceTabKind.document => 'Документ',
  };
}

class _WorkspaceTabPreview extends StatelessWidget {
  const _WorkspaceTabPreview({
    required this.tab,
    required this.snapshot,
    required this.article,
  });

  final BrowserWorkspaceTab tab;
  final Uint8List? snapshot;
  final QuickViewArticle? article;

  @override
  Widget build(BuildContext context) {
    if (snapshot != null) {
      return Image.memory(
        snapshot!,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
      );
    }
    final document = tab.document;
    return ColoredBox(
      color: const Color(0xFF111216),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 88, 24, 24),
        child: document == null
            ? _WebTabPlaceholder(tab: tab, article: article)
            : _DocumentTabPlaceholder(document: document),
      ),
    );
  }
}

class _WebTabPlaceholder extends StatelessWidget {
  const _WebTabPlaceholder({required this.tab, required this.article});

  final BrowserWorkspaceTab tab;
  final QuickViewArticle? article;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        tab.kind == WorkspaceTabKind.quickView
            ? CupertinoIcons.doc_plaintext
            : CupertinoIcons.globe,
        size: 38,
        color: NexusGlassTokens.accent,
      ),
      const SizedBox(height: 18),
      Text(
        article?.title ?? tab.title,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 27,
          height: 1.08,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 12),
      Text(
        tab.displayUrl.host,
        style: const TextStyle(color: NexusGlassTokens.secondaryText),
      ),
      const Spacer(),
      if (article != null)
        Text(
          _previewText(article!),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: NexusGlassTokens.secondaryText, height: 1.35),
        )
      else if (tab.kind == WorkspaceTabKind.quickView)
        const Text(
          'Чистое представление статьи без скриптов и навигационного шума',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: NexusGlassTokens.secondaryText, height: 1.35),
        ),
    ],
  );

  String _previewText(QuickViewArticle article) {
    for (final block in article.blocks) {
      final text = block.text?.text.trim();
      if (text != null && text.isNotEmpty) return text;
    }
    return 'Материал подготовлен для быстрого чтения';
  }
}

class _DocumentTabPlaceholder extends StatelessWidget {
  const _DocumentTabPlaceholder({required this.document});

  final DocumentTabPayload document;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFFF4F4F2),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            _documentIcon(document.fileName),
            size: 42,
            color: const Color(0xFF2C2C2E),
          ),
          const SizedBox(height: 20),
          Text(
            document.fileName,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF151515),
              fontSize: 25,
              height: 1.1,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            document.rendererKind == DocumentRendererKind.pdfKit
                ? 'PDF · страница ${document.viewingState.pageIndex + 1}'
                : 'Предварительный просмотр · только чтение',
            style: const TextStyle(color: Color(0xFF6C6C70)),
          ),
          const Spacer(),
          if (document.runtimeState.phase == DocumentTabPhase.downloading)
            LinearProgressIndicator(
              value: document.runtimeState.progress,
              color: NexusGlassTokens.accent,
              backgroundColor: const Color(0xFFE4E4E7),
            ),
        ],
      ),
    ),
  );

  IconData _documentIcon(String name) {
    final extension = name.split('.').last.toLowerCase();
    return switch (extension) {
      'pdf' => CupertinoIcons.doc_richtext,
      'xls' || 'xlsx' => CupertinoIcons.table,
      'ppt' || 'pptx' => CupertinoIcons.rectangle_stack,
      _ => CupertinoIcons.doc_text,
    };
  }
}

class _TabDismissBackground extends StatelessWidget {
  const _TabDismissBackground({required this.alignment});

  final Alignment alignment;

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 28),
      child: Icon(
        CupertinoIcons.trash,
        color: NexusGlassTokens.destructive,
        size: 28,
      ),
    ),
  );
}

class _WorkspaceMoreSheet extends StatelessWidget {
  const _WorkspaceMoreSheet({
    required this.tab,
    required this.quickViewAvailable,
    required this.onQuickView,
    required this.onReload,
    required this.onShare,
    required this.onCopyLink,
    required this.onReturnToOrigin,
    required this.onOpenTabs,
  });

  final BrowserWorkspaceTab tab;
  final bool quickViewAvailable;
  final VoidCallback? onQuickView;
  final VoidCallback? onReload;
  final VoidCallback? onShare;
  final VoidCallback? onCopyLink;
  final VoidCallback? onReturnToOrigin;
  final VoidCallback onOpenTabs;

  @override
  Widget build(BuildContext context) {
    return NexusGlassBottomSheet(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tab.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (tab.displayUrl.host.isNotEmpty)
                    Text(
                      tab.displayUrl.host,
                      style: const TextStyle(
                        color: NexusGlassTokens.secondaryText,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (tab.web != null)
              _WorkspaceMoreAction(
                icon: tab.kind == WorkspaceTabKind.quickView
                    ? CupertinoIcons.globe
                    : CupertinoIcons.doc_plaintext,
                title: tab.kind == WorkspaceTabKind.quickView
                    ? 'Вернуться к оригиналу'
                    : 'Быстрый просмотр',
                subtitle:
                    !quickViewAvailable &&
                        tab.kind != WorkspaceTabKind.quickView
                    ? 'Статья ещё не определена'
                    : null,
                onTap: quickViewAvailable ? onQuickView : null,
              ),
            if (onReload != null)
              _WorkspaceMoreAction(
                icon: CupertinoIcons.refresh,
                title: 'Обновить',
                onTap: onReload,
              ),
            if (onShare != null)
              _WorkspaceMoreAction(
                icon: CupertinoIcons.share,
                title: 'Поделиться',
                onTap: onShare,
              ),
            if (onCopyLink != null)
              _WorkspaceMoreAction(
                icon: CupertinoIcons.link,
                title: 'Скопировать ссылку',
                onTap: onCopyLink,
              ),
            if (onReturnToOrigin != null)
              _WorkspaceMoreAction(
                icon: CupertinoIcons.bubble_left,
                title: 'К исходному сообщению',
                onTap: onReturnToOrigin,
              ),
            _WorkspaceMoreAction(
              icon: CupertinoIcons.square_stack_3d_up,
              title: 'Все вкладки',
              onTap: onOpenTabs,
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceMoreAction extends StatelessWidget {
  const _WorkspaceMoreAction({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: onTap == null
                      ? NexusGlassTokens.secondaryText
                      : NexusGlassTokens.primaryText,
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: onTap == null
                              ? NexusGlassTokens.secondaryText
                              : NexusGlassTokens.primaryText,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: const TextStyle(
                            color: NexusGlassTokens.secondaryText,
                            fontSize: 11.5,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class DocumentErrorView extends StatelessWidget {
  const DocumentErrorView({
    super.key,
    required this.fileName,
    required this.errorCode,
    required this.onRetry,
  });
  final String fileName;
  final String errorCode;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.doc_text_search, size: 52),
            const SizedBox(height: 18),
            Text(
              'Не удалось открыть $fileName',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              _message(errorCode),
              textAlign: TextAlign.center,
              style: const TextStyle(color: NexusGlassTokens.secondaryText),
            ),
            const SizedBox(height: 20),
            NexusGlassButton(
              onPressed: onRetry,
              child: const Text('Повторить'),
            ),
          ],
        ),
      ),
    );
  }

  String _message(String code) => switch (code) {
    'document_too_large' => 'Файл превышает допустимый размер.',
    'document_checksum_mismatch' => 'Проверка целостности файла не пройдена.',
    'document_source_unavailable' => 'Источник файла больше недоступен.',
    'document_renderer_unsupported' =>
      'Этот формат нельзя безопасно показать внутри Nexus.',
    'document_permission_denied' => 'Доступ к этому документу отозван.',
    'document_storage_full' => 'Недостаточно места для безопасной копии файла.',
    'document_corrupted' => 'Файл повреждён или имеет неверный формат.',
    'document_security_failed' =>
      'Файл не прошёл обязательную проверку безопасности.',
    'web_content_process_terminated' =>
      'Система освободила страницу из памяти. Её можно загрузить снова.',
    _ => 'Проверьте подключение и попробуйте ещё раз.',
  };
}

class DocumentPasswordSheet extends StatelessWidget {
  const DocumentPasswordSheet({
    super.key,
    required this.fileName,
    required this.controller,
    required this.onSubmit,
    this.errorText,
  });

  final String fileName;
  final TextEditingController controller;
  final ValueChanged<String> onSubmit;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return NexusGlassBottomSheet(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Пароль для $fileName',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                hintText: 'Пароль',
                errorText: errorText,
              ),
              onSubmitted: onSubmit,
            ),
            const SizedBox(height: 14),
            NexusGlassButton(
              onPressed: () => onSubmit(controller.text),
              child: const Text('Открыть'),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceLoading extends StatelessWidget {
  const _WorkspaceLoading({required this.label, this.progress});
  final String label;
  final double? progress;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Center(
      child: Semantics(
        label: label,
        value: progress == null
            ? null
            : '${(progress! * 100).round()} процентов',
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: NexusGlassSurface(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              borderRadius: BorderRadius.circular(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.square(
                        dimension: 52,
                        child: CircularProgressIndicator(
                          value: progress == null || progress == 0
                              ? null
                              : progress,
                          strokeWidth: 2.4,
                        ),
                      ),
                      const Icon(CupertinoIcons.doc_text, size: 23),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 7),
                    Text(
                      '${(progress! * 100).round()}%',
                      style: const TextStyle(
                        color: NexusGlassTokens.secondaryText,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _EmptyWorkspace extends StatelessWidget {
  const _EmptyWorkspace({required this.onDone});
  final VoidCallback onDone;
  @override
  Widget build(BuildContext context) => Center(
    child: NexusGlassButton(onPressed: onDone, child: const Text('Готово')),
  );
}
