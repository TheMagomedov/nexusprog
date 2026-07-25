part of 'chat_screen.dart';

enum _DocumentRevisionChoice { openLatest, keepCurrent }

extension _ChatScreenBrowserWorkspace on _ChatScreenState {
  Future<void> _bindBrowserWorkspaceAccount() {
    final active = _browserWorkspaceBinding;
    if (active != null) return active;
    final generation = ++_browserWorkspaceGeneration;
    final operation = _acquireBrowserWorkspaceAccount(generation);
    _browserWorkspaceBinding = operation;
    return operation.whenComplete(() {
      if (identical(_browserWorkspaceBinding, operation)) {
        _browserWorkspaceBinding = null;
      }
    });
  }

  Future<void> _acquireBrowserWorkspaceAccount(int generation) async {
    NexusBrowserWorkspaceLease? lease;
    try {
      lease = await _chatBrowserWorkspaceSessions.acquire(_cacheAccountId);
      if (!mounted ||
          generation != _browserWorkspaceGeneration ||
          !_isCacheAccountActive) {
        await lease.release();
        return;
      }
      final previous = _browserWorkspaceLease;
      final session = lease.session;
      _browserWorkspaceLease = lease;
      _browserWorkspaceCoordinator = session.workspace;
      _browserDocumentCoordinator = session.documentCoordinator;
      _browserWorkspaceEventProcessor = session.eventProcessor;
      // The workspace is acquired asynchronously after the first chat frame.
      // Rebuild once so its persistent document dock can start listening.
      _refreshBrowserWorkspaceDock();
      if (previous != null && !identical(previous, lease)) {
        await previous.release();
      }
    } catch (error, stackTrace) {
      if (lease != null) await lease.release();
      debugPrint('Browser workspace account binding failed: $error');
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
    }
  }

  Future<bool> _openMessageUrlInWorkspace(Message message, Uri url) async {
    if (url.scheme != 'http' && url.scheme != 'https') return false;
    if (_browserWorkspaceCoordinator == null) {
      await _bindBrowserWorkspaceAccount();
    }
    if (!mounted) return false;
    final workspace = _browserWorkspaceCoordinator;
    if (workspace == null) return false;
    try {
      await workspace.openWeb(
        url: url,
        title: url.host,
        origin: WorkspaceOriginReference(
          chatId: widget.chat.id,
          messageId: message.id,
        ),
        directVideoPolicy: BrowserDirectVideoPolicy(
          allowsPlayback: !widget.chat.isSecret && !message.isEphemeral,
          allowsPiP: !widget.chat.isSecret && !message.isEphemeral,
          protectedContent: widget.chat.isSecret,
          viewOnce: message.isEphemeral,
          ephemeral: message.isEphemeral,
        ),
      );
      _presentBrowserWorkspace();
      return true;
    } catch (error) {
      debugPrint('Browser workspace refused navigation: $error');
      return false;
    }
  }

  Future<bool> _openDocumentInWorkspace(
    Message message,
    MessageAttachment attachment,
  ) async {
    if (!attachment.hasImmutableAssetVersion || attachment.viewOnce) {
      return false;
    }
    if (_browserWorkspaceCoordinator == null) {
      await _bindBrowserWorkspaceAccount();
    }
    if (!mounted) return false;
    final workspace = _browserWorkspaceCoordinator;
    if (workspace == null) return false;
    final remoteUrl = _workspaceHttpUri(attachment.url);
    try {
      await workspace.openDocumentAsset(
        assetId: attachment.assetId!.trim(),
        assetRevision: attachment.assetRevision!,
        checksum: attachment.checksum!.trim(),
        fileName: attachment.name?.trim().isNotEmpty == true
            ? attachment.name!.trim()
            : (_isRu ? 'Документ' : 'Document'),
        chatId: widget.chat.id,
        messageId: message.id,
        senderId: message.senderId,
        remoteUrl: remoteUrl,
        // Chat temp/provider paths never cross into persistent workspace
        // state. The production resolver reuses only its controlled cache.
        localFileIdentifier: null,
        mimeType: attachment.mimeType,
        size: attachment.size,
        protectedContent: attachment.protectedContent,
        encrypted: attachment.encrypted,
        viewOnce: attachment.viewOnce,
      );
      _presentBrowserWorkspace();
      return true;
    } catch (error) {
      debugPrint('Document workspace open failed: $error');
      return false;
    }
  }

  Uri? _workspaceHttpUri(String raw) {
    final parsed = Uri.tryParse(raw.trim());
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return null;
    }
    return parsed;
  }

  void _presentBrowserWorkspace() {
    final workspace = _browserWorkspaceCoordinator;
    if (!mounted || workspace == null || _browserWorkspaceRouteVisible) return;
    _browserWorkspaceRouteVisible = true;
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      navigator
          .push<void>(
            NexusBrowserWorkspaceScreen.route(
              coordinator: workspace,
              documentCoordinator: _browserDocumentCoordinator,
              onOpenLink: _openLinkFromBrowserWorkspace,
              onReturnToOrigin: _returnFromBrowserWorkspace,
              onShare: _shareBrowserWorkspaceTab,
              onDocumentUpdate: _confirmDocumentRevisionUpdate,
              canOpenRegularVideo: _canOpenBrowserRegularVideo,
              onOpenRegularVideo: _openBrowserRegularVideo,
            ),
          )
          .whenComplete(() {
            workspace.hideWorkspace();
            _browserWorkspaceRouteVisible = false;
          }),
    );
  }

  Widget _buildBrowserWorkspaceDock() {
    final workspace = _browserWorkspaceCoordinator;
    if (workspace == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: workspace,
      builder: (context, _) {
        final snapshot = workspace.snapshot;
        if (snapshot.fullscreenVisible || snapshot.tabs.isEmpty) {
          return const SizedBox.shrink();
        }
        final selection = DocumentTabStripSelection.resolve(snapshot);
        if (selection == null) return const SizedBox.shrink();
        final document = selection.tab;
        return Padding(
          key: const ValueKey('chat-browser-workspace-dock'),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
          child: Align(
            alignment: Alignment.center,
            child: DocumentTabStrip(
              fileName: document.document!.fileName,
              otherTabCount: selection.otherTabCount,
              onOpenTabs: () => unawaited(
                _reopenBrowserWorkspaceTab(
                  document.id,
                  showSwitcher: selection.otherTabCount > 0,
                ),
              ),
              onClose: () => unawaited(_closeDockedWorkspaceTab(document.id)),
            ),
          ),
        );
      },
    );
  }

  Future<void> _reopenBrowserWorkspaceTab(
    String tabId, {
    required bool showSwitcher,
  }) async {
    final workspace = _browserWorkspaceCoordinator;
    if (!mounted || workspace == null) return;
    try {
      await workspace.showExistingTab(tabId);
      if (showSwitcher) workspace.setTabSwitcherVisible(true);
      if (mounted) _presentBrowserWorkspace();
    } on Object catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
    }
  }

  Future<void> _closeDockedWorkspaceTab(String tabId) async {
    final workspace = _browserWorkspaceCoordinator;
    if (workspace == null) return;
    await workspace.close(tabId);
    // close() normally activates the previous tab for an onscreen workspace.
    // This action originates from chat, so keep any remaining tabs suspended.
    workspace.hideWorkspace();
  }

  bool _canOpenBrowserRegularVideo(BrowserWorkspaceTab tab) =>
      browserVideoLaunchCandidate(tab) != null;

  Future<void> _openBrowserRegularVideo(BrowserWorkspaceTab tab) async {
    final candidate = browserVideoLaunchCandidate(tab);
    if (!mounted || candidate == null) return;
    final store = NexusVideoSessionStore.instance;
    final current = store.activeSession;
    final sameSource =
        current?.sourceContext.kind == NexusVideoSourceKind.browserTab &&
        current?.sourceContext.browserTabId == tab.id;
    if (sameSource) {
      if (store.isPiPActive && !await store.restoreActivePiPInApp()) return;
      if (!mounted) return;
      final navigator = Navigator.of(context, rootNavigator: true);
      if (navigator.mounted) {
        await NexusVideoFullscreenPage.present(
          navigator: navigator,
          store: store,
        );
      }
      return;
    }
    if (current != null) {
      final replace = await showNexusGlassAlert<bool>(
        context: context,
        title: _isRu ? 'Уже воспроизводится видео' : 'Video is playing',
        message: _isRu
            ? 'Остановить текущее видео и воспроизвести новое?'
            : 'Stop the current video and play the new one?',
        icon: CupertinoIcons.play_rectangle,
        actions: const <NexusGlassAction<bool>>[
          NexusGlassAction<bool>(label: 'Продолжить текущее', value: false),
          NexusGlassAction<bool>(
            label: 'Воспроизвести новое',
            value: true,
            role: NexusGlassActionRole.preferred,
          ),
        ],
      );
      if (replace != true || !mounted) return;
      await store.close();
    }

    NexusBrowserWorkspaceLease? playbackLease;
    try {
      playbackLease = await _chatBrowserWorkspaceSessions.acquire(
        _cacheAccountId,
      );
      if (!mounted || !_isCacheAccountActive) {
        await playbackLease.release();
        return;
      }
      final navigator = Navigator.of(context, rootNavigator: true);
      final opened = await NexusBrowserVideoPiPBridge.instance.open(
        workspaceHandle: BrowserWorkspaceLeasePiPHandle(playbackLease),
        tabId: tab.id,
        navigator: FlutterBrowserPiPNavigator(navigator),
        store: store,
        autoPiPEnabled: await NexusPiPPreferences.instance.isAutoPiPEnabled(),
      );
      // Ownership moved to the bridge on success. release() is idempotent if
      // the bridge already rejected and released the lease.
      if (!opened && mounted) {
        _showSnackBar(
          _isRu ? 'Не удалось открыть видео' : 'Could not open video',
          isError: true,
        );
      }
    } on Object catch (error, stackTrace) {
      await playbackLease?.release();
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
      if (mounted) {
        _showSnackBar(
          _isRu ? 'Не удалось открыть видео' : 'Could not open video',
          isError: true,
        );
      }
    }
  }

  void _openLinkFromBrowserWorkspace(Uri url) {
    final workspace = _browserWorkspaceCoordinator;
    if (workspace == null || (url.scheme != 'http' && url.scheme != 'https')) {
      return;
    }
    unawaited(
      workspace
          .openWeb(url: url, title: url.host)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              FlutterError.reportError(
                FlutterErrorDetails(exception: error, stack: stackTrace),
              );
            },
          ),
    );
  }

  void _returnFromBrowserWorkspace(WorkspaceOriginReference origin) {
    final workspace = _browserWorkspaceCoordinator;
    workspace?.hideWorkspace();
    if (_browserWorkspaceRouteVisible && mounted) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
    if (origin.chatId != widget.chat.id) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_scrollToMessage(origin.messageId));
    });
  }

  void _shareBrowserWorkspaceTab(BrowserWorkspaceTab tab) {
    unawaited(
      Clipboard.setData(ClipboardData(text: tab.originalUrl.toString())).then((
        _,
      ) {
        if (!mounted) return;
        _showSnackBar(_isRu ? 'Ссылка скопирована' : 'Link copied');
      }),
    );
  }

  Future<void> _confirmDocumentRevisionUpdate(BrowserWorkspaceTab tab) async {
    final processor = _browserWorkspaceEventProcessor;
    if (!mounted || processor == null || tab.document?.hasUpdate != true) {
      return;
    }
    final choice = await showNexusGlassAlert<_DocumentRevisionChoice>(
      context: context,
      title: _isRu
          ? 'Документ в сообщении обновлён'
          : 'The document was updated',
      message: _isRu
          ? 'Текущая версия останется открытой, пока вы сами не выберете новую.'
          : 'The current revision stays open until you choose the new one.',
      icon: CupertinoIcons.arrow_clockwise,
      actions: const <NexusGlassAction<_DocumentRevisionChoice>>[
        NexusGlassAction<_DocumentRevisionChoice>(
          label: 'Открыть новую версию',
          value: _DocumentRevisionChoice.openLatest,
          role: NexusGlassActionRole.preferred,
        ),
        NexusGlassAction<_DocumentRevisionChoice>(
          label: 'Оставить текущую',
          value: _DocumentRevisionChoice.keepCurrent,
        ),
      ],
    );
    if (!mounted || choice != _DocumentRevisionChoice.openLatest) return;
    processor.acceptDocumentReplacement(tab.id);
  }

  void _handleLocalMessageAssetReplacement(MessageAssetReplacedEvent event) {
    final processor = _browserWorkspaceEventProcessor;
    if (processor == null || event.chatId != widget.chat.id) return;
    final replacement = event.newVersion;
    unawaited(
      processor.apply(
        WorkspaceBackendEvent(
          eventId:
              'local-message-edit:${event.chatId}:${event.messageId}:'
              '${replacement.assetId}:${replacement.revision}',
          type: WorkspaceBackendEventType.messageAssetReplaced,
          chatId: event.chatId,
          messageId: event.messageId,
          previousAssetId: event.oldVersion.assetId,
          assetVersion: DocumentAssetVersion(
            assetId: replacement.assetId,
            revision: replacement.revision,
            checksum: replacement.checksum,
            createdAt: replacement.createdAt,
          ),
          assetId: replacement.assetId,
        ),
      ),
    );
  }

  Future<void> _forwardBrowserWorkspaceRealtime(
    Map<String, dynamic> data,
  ) async {
    final processor = _browserWorkspaceEventProcessor;
    if (processor == null) return;
    final event = const WorkspaceRealtimeEventDecoder().decode(data);
    if (event != null) await processor.apply(event);
  }
}
