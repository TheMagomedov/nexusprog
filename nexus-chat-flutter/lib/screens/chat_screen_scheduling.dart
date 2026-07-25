part of 'chat_screen.dart';

extension _ChatScreenScheduling on _ChatScreenState {
  Future<void> _bindScheduledMessagesAccount() async {
    if (_cacheAccountId.trim().isEmpty) return;
    ScheduledMessageAccountLease? accountLease;
    _ScheduledMessageRealtimeLease? realtimeLease;
    ScheduleComposerCoordinator? composerCoordinator;
    try {
      accountLease = await _chatScheduledMessageAccounts.acquire(
        accountId: _cacheAccountId,
      );
      realtimeLease = _chatScheduledMessageRealtime.acquire(
        accountId: _cacheAccountId,
        processor: accountLease.events,
      );
      composerCoordinator = accountLease.createComposerCoordinator();
      if (!_installScheduledMessagesAccount(
        accountLease: accountLease,
        realtimeLease: realtimeLease,
        composerCoordinator: composerCoordinator,
      )) {
        composerCoordinator.dispose();
        realtimeLease.release();
        accountLease.release();
        return;
      }
      await accountLease.ready;
    } on Object catch (error, stackTrace) {
      if (!identical(_scheduledMessageAccountLease, accountLease)) {
        composerCoordinator?.dispose();
        realtimeLease?.release();
        accountLease?.release();
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'nexus scheduled messages',
          context: ErrorDescription('while binding the account schedule host'),
        ),
      );
    }
  }

  Rect? _globalFrameForKey(GlobalKey key, OverlayState overlay) {
    final renderObject = key.currentContext?.findRenderObject();
    final overlayRenderObject = overlay.context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize ||
        overlayRenderObject is! RenderBox ||
        !overlayRenderObject.attached ||
        !overlayRenderObject.hasSize) {
      return null;
    }
    final globalOrigin = renderObject.localToGlobal(Offset.zero);
    return overlayRenderObject.globalToLocal(globalOrigin) & renderObject.size;
  }

  Future<void> _showScheduledSendMenu() async {
    if (_editingMessage != null || _isSending || !_canSendMessages) return;
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    final frame = _globalFrameForKey(_sendButtonKey, overlay);
    if (frame == null || frame.isEmpty) return;
    final capturedComposerFingerprint = _scheduledComposerFingerprint();
    final capturedReference =
        _replyReference ??
        (_composerDocument.references.isEmpty
            ? null
            : _composerDocument.references.last);
    final scheduledReplyReference = capturedReference == null
        ? null
        : ScheduledMessageReference(
            chatId: capturedReference.sourceChatId,
            messageId: capturedReference.sourceMessageId,
            revision: capturedReference.sourceRevision,
          );

    final repository = _scheduledMessageRepository;
    final composerCoordinator = _scheduleComposerCoordinator;
    if (repository == null || composerCoordinator == null) {
      _showSnackBar(
        _isRu
            ? 'Расписания ещё синхронизируются'
            : 'Schedules are still synchronizing',
      );
      return;
    }
    composerCoordinator.openLongPressMenu();
    final capabilities = repository.capabilities;
    final normalizedChatType = widget.chat.type.trim().toLowerCase();
    final action = await showScheduledSendContextMenu(
      context: context,
      sendButtonFrame: frame,
      allowReminder:
          (capabilities?.supportsReminders ?? false) &&
          widget.chat.isSavedMessages,
      allowSendWhenOnline:
          (capabilities?.supportsSendWhenOnline ?? false) &&
          (normalizedChatType == 'personal' ||
              normalizedChatType == 'private') &&
          !widget.chat.isSavedMessages,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case ScheduledSendMenuAction.sendSilently:
        await _sendMessage(text, sendSilently: true);
        return;
      case ScheduledSendMenuAction.scheduleMessage:
        await _openScheduleComposer(
          actionType: ScheduledActionType.sendMessage,
          capturedText: text,
          capturedReplyReference: scheduledReplyReference,
          capturedComposerFingerprint: capturedComposerFingerprint,
        );
        return;
      case ScheduledSendMenuAction.createReminder:
        await _openScheduleComposer(
          actionType: ScheduledActionType.personalReminder,
          capturedText: text,
          capturedReplyReference: scheduledReplyReference,
          capturedComposerFingerprint: capturedComposerFingerprint,
        );
        return;
      case ScheduledSendMenuAction.sendWhenOnline:
        _showSnackBar(
          _isRu
              ? 'Отправка при появлении в сети пока не поддерживается сервером'
              : 'Send when online is not supported by the server yet',
          isError: true,
        );
        return;
    }
  }

  Future<void> _openScheduleComposer({
    required ScheduledActionType actionType,
    required String capturedText,
    required ScheduledMessageReference? capturedReplyReference,
    required String capturedComposerFingerprint,
  }) async {
    final composerCoordinator = _scheduleComposerCoordinator;
    if (composerCoordinator == null) return;
    final start = DateTime.now().add(const Duration(minutes: 5));
    final timeZone = await const PlatformScheduleTimeZoneSource()
        .currentIdentifier();
    if (!mounted) return;
    final content = ScheduledMessageContent(
      text: capturedText,
      replyReference: capturedReplyReference,
    );
    final schedule = MessageSchedule(
      start: LocalScheduleDate(
        year: start.year,
        month: start.month,
        day: start.day,
        hour: start.hour,
        minute: start.minute,
      ),
      timeZoneIdentifier: timeZone,
    );
    final draftKind = actionType == ScheduledActionType.personalReminder
        ? 'reminder'
        : 'message';
    await composerCoordinator.begin(
      draftId:
          'schedule:${Uri.encodeComponent(_cacheAccountId)}:'
          '${Uri.encodeComponent(widget.chat.id)}:$draftKind',
      chatId: widget.chat.id,
      actionType: actionType,
      content: content,
      initialSchedule: schedule,
    );
    if (!mounted) return;
    await _presentScheduleSheet(
      capturedText: capturedText,
      capturedComposerFingerprint: capturedComposerFingerprint,
    );
  }

  Future<void> _presentScheduleSheet({
    required String capturedText,
    required String capturedComposerFingerprint,
  }) async {
    final composerCoordinator = _scheduleComposerCoordinator;
    if (composerCoordinator == null) return;
    final system = NexusSystemScope.maybeOf(context);
    if (system == null) {
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.18),
        builder: (sheetContext) => ScheduleMessageSheet(
          coordinator: composerCoordinator,
          onClose: () => Navigator.of(sheetContext).pop(),
          onCreated: (message) {
            unawaited(
              _completeScheduleCreation(
                message,
                capturedText: capturedText,
                capturedComposerFingerprint: capturedComposerFingerprint,
                close: () => Navigator.of(sheetContext).pop(),
              ),
            );
          },
        ),
      );
      return;
    }

    NexusOverlayLease? lease;
    lease = await system.showOverlay(
      id: 'schedule-message:${widget.chat.id}',
      layer: NexusOverlayLayer.scheduledMessageSheet,
      activity: NexusActivity.scheduledMessageSheet,
      opaqueForAccessibility: true,
      builder: (_) => _ScheduledMessageSheetOverlay(
        onDismissed: () => unawaited(lease?.dismiss()),
        builder: (close) => ScheduleMessageSheet(
          coordinator: composerCoordinator,
          onClose: close,
          onCreated: (message) {
            unawaited(
              _completeScheduleCreation(
                message,
                capturedText: capturedText,
                capturedComposerFingerprint: capturedComposerFingerprint,
                close: close,
              ),
            );
          },
        ),
      ),
    );
    if (lease == null && mounted) {
      _showSnackBar(
        _isRu
            ? 'Сейчас открыто другое действие'
            : 'Another action is currently open',
      );
    }
  }

  Future<void> _completeScheduleCreation(
    ScheduledMessage message, {
    required String capturedText,
    required String capturedComposerFingerprint,
    required VoidCallback close,
  }) async {
    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    final source = _sendTransitionCoordinator.sourceRegistry.rectInOverlay(
      _textSendTransitionSourceId,
      overlay,
    );
    final destination = _globalFrameForKey(
      _scheduledMessagesButtonKey,
      overlay,
    );
    final captureId = 'scheduled:${message.id}';
    MessageTransitionSnapshot? snapshot;
    if (!MediaQuery.disableAnimationsOf(context) && source != null) {
      snapshot = await _sendTransitionCoordinator.snapshotProvider.capture(
        captureId: captureId,
        sourceId: _textSendTransitionSourceId,
        sourceRegistry: _sendTransitionCoordinator.sourceRegistry,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
    }
    if (!mounted) {
      _sendTransitionCoordinator.snapshotProvider.release(captureId);
      return;
    }

    Future<NexusMessageTransitionFlightResult>? flight;
    if (snapshot != null &&
        source != null &&
        destination != null &&
        !destination.isEmpty) {
      flight = _sendTransitionCoordinator.overlayController.present(
        overlay,
        NexusMessageTransitionFlightSpec(
          clientMessageId: captureId,
          content: MessageTransitionContent.text,
          source: source,
          destination: destination,
          snapshot: snapshot,
          duration: const Duration(milliseconds: 380),
          springResponse: NexusMotionTokens.springResponse,
          springDampingFraction: NexusMotionTokens.springDampingFraction,
          sourceCornerRadius: 23,
          destinationCornerRadius: 22,
          onProgress: (_) {},
        ),
      );
    }

    if (_scheduledComposerFingerprint() == capturedComposerFingerprint) {
      _controller.clear();
      _clearDraft();
      _clearScheduledComposerContext();
    }
    close();

    try {
      await flight;
    } finally {
      _sendTransitionCoordinator.snapshotProvider.release(captureId);
    }
    if (!mounted) return;
    final summary = const ScheduleSummaryFormatter().format(message.schedule);
    _showSnackBar(
      message.actionType == ScheduledActionType.personalReminder
          ? (_isRu
                ? 'Напоминание создано · $summary'
                : 'Reminder created · $summary')
          : (_isRu
                ? 'Сообщение запланировано · $summary'
                : 'Message scheduled · $summary'),
    );
    SemanticsService.sendAnnouncement(
      View.of(context),
      _isRu ? 'Сообщение запланировано' : 'Message scheduled',
      Directionality.of(context),
    );
  }

  void _openScheduledMessages() {
    final repository = _scheduledMessageRepository;
    if (repository == null) return;
    unawaited(repository.synchronize(chatId: widget.chat.id));
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ScheduledMessagesScreen(repository: repository),
      ),
    );
  }

  String _scheduledComposerFingerprint() {
    final rawText = _controller.text;
    final document = _composerDocumentFor(rawText.trim());
    return jsonEncode(<String, Object?>{
      'text': rawText,
      'document': document.toJson(),
      'reply': _replyReference?.toJson(),
    });
  }
}

final _ScheduledMessageRealtimeRegistry _chatScheduledMessageRealtime =
    _ScheduledMessageRealtimeRegistry();

class _ScheduledMessageRealtimeRegistry {
  final Map<String, _ScheduledMessageRealtimeBinding> _bindings =
      <String, _ScheduledMessageRealtimeBinding>{};

  _ScheduledMessageRealtimeLease acquire({
    required String accountId,
    required ScheduledMessageWebSocketEventProcessor processor,
  }) {
    final normalized = accountId.trim();
    if (normalized.isEmpty) throw ArgumentError.value(accountId, 'accountId');
    final existing = _bindings[normalized];
    if (existing != null) {
      if (!identical(existing.processor, processor)) {
        throw StateError('A different schedule processor owns this account.');
      }
      existing.references += 1;
      return _ScheduledMessageRealtimeLease._(this, normalized);
    }
    _bindings[normalized] = _ScheduledMessageRealtimeBinding(
      processor: processor,
      subscription: WebSocketService.messagesStream.listen((event) {
        unawaited(
          processor
              .process(event)
              .then<void>(
                (_) {},
                onError: (Object error, StackTrace stackTrace) {
                  FlutterError.reportError(
                    FlutterErrorDetails(
                      exception: error,
                      stack: stackTrace,
                      library: 'nexus scheduled messages',
                      context: ErrorDescription(
                        'while reducing a schedule websocket event',
                      ),
                    ),
                  );
                },
              ),
        );
      }),
    );
    return _ScheduledMessageRealtimeLease._(this, normalized);
  }

  void release(String accountId) {
    final binding = _bindings[accountId];
    if (binding == null) return;
    binding.references -= 1;
    if (binding.references > 0) return;
    _bindings.remove(accountId);
    unawaited(binding.subscription.cancel());
  }
}

class _ScheduledMessageRealtimeBinding {
  _ScheduledMessageRealtimeBinding({
    required this.processor,
    required this.subscription,
  });

  final ScheduledMessageWebSocketEventProcessor processor;
  final StreamSubscription<Map<String, dynamic>> subscription;
  int references = 1;
}

class _ScheduledMessageRealtimeLease {
  _ScheduledMessageRealtimeLease._(this._registry, this._accountId);

  final _ScheduledMessageRealtimeRegistry _registry;
  final String _accountId;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _registry.release(_accountId);
  }
}

class _ScheduledMessageSheetOverlay extends StatefulWidget {
  const _ScheduledMessageSheetOverlay({
    required this.builder,
    required this.onDismissed,
  });

  final Widget Function(VoidCallback close) builder;
  final VoidCallback onDismissed;

  @override
  State<_ScheduledMessageSheetOverlay> createState() =>
      _ScheduledMessageSheetOverlayState();
}

class _ScheduledMessageSheetOverlayState
    extends State<_ScheduledMessageSheetOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    final reduceMotion = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: reduceMotion ? 190 : 300),
      reverseDuration: Duration(milliseconds: reduceMotion ? 160 : 220),
    );
    _opacity = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slide = Tween<Offset>(
      begin: Offset(0, reduceMotion ? 0.025 : 0.10),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _controller.forward();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await _controller.reverse();
    widget.onDismissed();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlockSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FadeTransition(
              opacity: _opacity,
              child: Semantics(
                button: true,
                label: _isRussianLocale(context)
                    ? 'Закрыть планирование'
                    : 'Close scheduling',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.18),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SlideTransition(
                position: _slide,
                child: FadeTransition(
                  opacity: _opacity,
                  child: widget.builder(_close),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isRussianLocale(BuildContext context) =>
      Localizations.localeOf(context).languageCode == 'ru';
}
