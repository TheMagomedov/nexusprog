import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../features/video_pip/video_pip.dart';
import '../documents/document_tab_coordinator.dart';
import '../domain/document_models.dart';
import '../domain/workspace_models.dart';
import '../ui/workspace_screen.dart';
import '../workspace_coordinator.dart';
import 'production_browser_workspace.dart';

@immutable
final class BrowserVideoLaunchCandidate {
  const BrowserVideoLaunchCandidate({required this.tabId, required this.asset});

  final String tabId;
  final NexusVideoAssetDescriptor asset;
}

/// Resolves only sources whose current model carries an explicit ordinary
/// media policy. Arbitrary HTML/JavaScript playback, redirects and DRM are not
/// intercepted and remain owned by WKWebView.
BrowserVideoLaunchCandidate? browserVideoLaunchCandidate(
  BrowserWorkspaceTab tab,
) {
  final web = tab.web;
  final policy = web?.directVideoPolicy;
  if (tab.kind == WorkspaceTabKind.web &&
      web != null &&
      !web.privateBrowsing &&
      policy != null &&
      policy.canOpenRegularVideo &&
      _isDirectVideoUri(web.url)) {
    return BrowserVideoLaunchCandidate(
      tabId: tab.id,
      asset: NexusVideoAssetDescriptor(
        uri: web.url,
        isLocal: false,
        allowsPiP: policy.allowsPiP,
        isProtected: policy.protectedContent,
        isViewOnce: policy.viewOnce,
        isEphemeral: policy.ephemeral,
        isEncrypted: false,
      ),
    );
  }

  final document = tab.document;
  if (tab.kind != WorkspaceTabKind.document ||
      document == null ||
      document.rendererKind != DocumentRendererKind.media ||
      document.runtimeState.phase != DocumentTabPhase.ready ||
      document.protectedContent ||
      document.encrypted ||
      document.viewOnce ||
      document.sourceDeleted ||
      !_isVideoDocument(document)) {
    return null;
  }
  final path = document.localFileIdentifier?.trim();
  if (path == null || path.isEmpty || !File(path).isAbsolute) return null;
  final file = File(path);
  if (!file.existsSync()) return null;
  return BrowserVideoLaunchCandidate(
    tabId: tab.id,
    asset: NexusVideoAssetDescriptor(
      uri: Uri.file(file.path),
      isLocal: true,
      allowsPiP: true,
      isProtected: false,
      isViewOnce: false,
      isEphemeral: false,
      isEncrypted: false,
    ),
  );
}

bool _isDirectVideoUri(Uri uri) {
  if ((uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return false;
  }
  final path = uri.path.toLowerCase();
  return const <String>{'.mp4', '.m4v', '.mov', '.m3u8'}.any(path.endsWith);
}

bool _isVideoDocument(DocumentTabPayload document) {
  final mime = document.mimeType?.trim().toLowerCase() ?? '';
  if (mime.startsWith('video/')) return true;
  final extension =
      document.fileExtension?.trim().toLowerCase() ??
      (document.fileName.contains('.')
          ? document.fileName.split('.').last.toLowerCase()
          : '');
  return const <String>{'mp4', 'm4v', 'mov'}.contains(extension);
}

abstract interface class BrowserPiPNavigator {
  bool get mounted;

  Future<bool> showWorkspace(BrowserPiPWorkspaceHandle workspace);

  Future<bool> showFullscreen(NexusVideoSessionStore store);
}

abstract interface class BrowserPiPWorkspaceHandle {
  NexusBrowserWorkspaceCoordinator get workspace;
  DocumentTabCoordinator? get documentCoordinator;
  bool get isReleased;
  Future<void> release();
}

final class BrowserWorkspaceLeasePiPHandle
    implements BrowserPiPWorkspaceHandle {
  BrowserWorkspaceLeasePiPHandle(this.lease);

  final NexusBrowserWorkspaceLease lease;

  @override
  NexusBrowserWorkspaceCoordinator get workspace => lease.session.workspace;

  @override
  DocumentTabCoordinator get documentCoordinator =>
      lease.session.documentCoordinator;

  @override
  bool get isReleased => lease.isReleased;

  @override
  Future<void> release() => lease.release();
}

/// Root-Navigator adapter retained without a source widget BuildContext.
final class FlutterBrowserPiPNavigator implements BrowserPiPNavigator {
  FlutterBrowserPiPNavigator(this.navigator);

  final NavigatorState navigator;

  @override
  bool get mounted => navigator.mounted;

  @override
  Future<bool> showWorkspace(BrowserPiPWorkspaceHandle workspace) async {
    if (!navigator.mounted) return false;
    unawaited(
      navigator
          .push<void>(
            NexusBrowserWorkspaceScreen.route(
              coordinator: workspace.workspace,
              documentCoordinator: workspace.documentCoordinator,
            ),
          )
          .whenComplete(workspace.workspace.hideWorkspace),
    );
    await WidgetsBinding.instance.endOfFrame;
    return navigator.mounted && workspace.workspace.snapshot.fullscreenVisible;
  }

  @override
  Future<bool> showFullscreen(NexusVideoSessionStore store) =>
      NexusVideoFullscreenPage.present(navigator: navigator, store: store);
}

/// Lifecycle-safe owner of a browser-origin video session. The retained
/// workspace lease keeps the exact source tab alive while native PiP is active;
/// the restore callback captures no screen State or BuildContext.
final class NexusBrowserVideoPiPBridge {
  NexusBrowserVideoPiPBridge({NexusPiPRestoreCoordinator? restoreCoordinator})
    : _restoreCoordinator =
          restoreCoordinator ?? NexusPiPRestoreCoordinator.instance;

  static final NexusBrowserVideoPiPBridge instance =
      NexusBrowserVideoPiPBridge();

  final NexusPiPRestoreCoordinator _restoreCoordinator;
  BrowserPiPWorkspaceHandle? _workspaceHandle;
  NexusVideoSessionStore? _store;
  BrowserPiPNavigator? _navigator;
  String? _tabId;
  String? _sessionId;
  bool _cleanupScheduled = false;

  Future<bool> open({
    required BrowserPiPWorkspaceHandle workspaceHandle,
    required String tabId,
    required BrowserPiPNavigator navigator,
    NexusVideoSessionStore? store,
    bool autoPiPEnabled = false,
  }) async {
    final activeStore = store ?? NexusVideoSessionStore.instance;
    final tab = _findTab(workspaceHandle.workspace, tabId);
    final candidate = tab == null ? null : browserVideoLaunchCandidate(tab);
    if (candidate == null || !candidate.asset.canUsePiP || !navigator.mounted) {
      await workspaceHandle.release();
      return false;
    }

    await _clearOwnership();
    try {
      final session = await activeStore.open(
        sourceContext: NexusVideoSourceContext.browserTab(browserTabId: tabId),
        asset: candidate.asset,
        autoPiPEnabled: autoPiPEnabled,
      );
      _workspaceHandle = workspaceHandle;
      _store = activeStore;
      _navigator = navigator;
      _tabId = tabId;
      _sessionId = session.id;
      activeStore.addListener(_storeChanged);
      workspaceHandle.workspace.addListener(_workspaceChanged);
      _restoreCoordinator.registerBrowserTabRestorer(
        owner: this,
        restorer: _restore,
      );
      final presented = await navigator.showFullscreen(activeStore);
      if (!presented) {
        await activeStore.close();
        await _clearOwnership();
      }
      return presented;
    } on Object {
      await workspaceHandle.release();
      await _clearOwnership();
      return false;
    }
  }

  Future<bool> _restore(
    NexusVideoSourceContext source,
    NexusVideoSessionStore store,
  ) async {
    final workspaceHandle = _workspaceHandle;
    final navigator = _navigator;
    final tabId = _tabId;
    final sessionId = _sessionId;
    if (workspaceHandle == null ||
        workspaceHandle.isReleased ||
        navigator == null ||
        tabId == null ||
        sessionId == null ||
        !navigator.mounted ||
        !identical(store, _store) ||
        source.browserTabId != tabId ||
        store.activeSession?.id != sessionId) {
      return false;
    }
    final tab = _findTab(workspaceHandle.workspace, tabId);
    if (tab == null || browserVideoLaunchCandidate(tab) == null) return false;
    final workspace = workspaceHandle.workspace;
    final routeWasVisible = workspace.snapshot.fullscreenVisible;
    await workspace.showExistingTab(tabId);
    if (store.activeSession?.id != sessionId) return false;
    if (!routeWasVisible && !await navigator.showWorkspace(workspaceHandle)) {
      return false;
    }
    if (store.activeSession?.id != sessionId) return false;
    return navigator.showFullscreen(store);
  }

  BrowserWorkspaceTab? _findTab(
    NexusBrowserWorkspaceCoordinator workspace,
    String tabId,
  ) {
    for (final tab in workspace.snapshot.tabs) {
      if (tab.id == tabId) return tab;
    }
    return null;
  }

  void _workspaceChanged() {
    final workspaceHandle = _workspaceHandle;
    final store = _store;
    final tabId = _tabId;
    if (workspaceHandle == null || store == null || tabId == null) return;
    final tab = _findTab(workspaceHandle.workspace, tabId);
    if (tab == null || browserVideoLaunchCandidate(tab) == null) {
      unawaited(store.revokeAccess(reason: 'browser_source_unavailable'));
    }
  }

  void _storeChanged() {
    final store = _store;
    if (store == null) return;
    final current = store.activeSession;
    if (current?.id == _sessionId &&
        current?.sourceContext.browserTabId == _tabId) {
      return;
    }
    if (_cleanupScheduled) return;
    _cleanupScheduled = true;
    scheduleMicrotask(() async {
      _cleanupScheduled = false;
      await _clearOwnership();
    });
  }

  Future<void> _clearOwnership() async {
    final store = _store;
    final workspaceHandle = _workspaceHandle;
    if (store != null) store.removeListener(_storeChanged);
    if (workspaceHandle != null) {
      workspaceHandle.workspace.removeListener(_workspaceChanged);
    }
    _restoreCoordinator.unregisterBrowserTabRestorer(this);
    _store = null;
    _workspaceHandle = null;
    _navigator = null;
    _tabId = null;
    _sessionId = null;
    await workspaceHandle?.release();
  }
}
