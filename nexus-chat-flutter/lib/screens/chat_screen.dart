import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:camera/camera.dart' as cam;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import '../widgets/chat/voice_progress_bar.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../models/story.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/active_chat_service.dart';
import '../services/chat_service.dart';
import '../services/chat_cache_service.dart';
import '../services/draft_service.dart';
import '../services/double_tap_reaction.dart';
import '../services/entitlements_service.dart';
import '../services/auth_service.dart';
import '../services/file_service.dart';
import '../services/media_compressor.dart';
import '../services/media_download_service.dart';
import '../services/media_url_refresh_service.dart';
import '../services/native_call_service.dart';
import '../services/privacy_service.dart';
import '../services/secure_storage_service.dart';
import '../services/story_service.dart';
import '../services/upload_limits.dart';
import '../services/user_scoped_prefs.dart';
import '../services/voice_playback_service.dart';
import '../services/websocket_service.dart';
import '../utils/locale_utils.dart';
import '../utils/presence_status.dart';
import '../utils/safe_file_name.dart';
import '../utils/waveform_samples.dart';
import '../services/message_cache_service.dart';
import '../services/media_session_coordinator.dart';
import '../services/pending_message_service.dart';
import '../services/recording/unified_recorder.dart';
import '../attachments/attachment_hub.dart';
import '../browser_workspace/browser_workspace.dart';
import '../design_system/nexus_glass.dart';
import '../features/ephemeral_media/domain/ephemeral_media_capabilities.dart';
import '../features/ephemeral_media/integration/chat_message_ephemeral_boundary.dart';
import '../features/ephemeral_media/presentation/ephemeral_media_bubble.dart';
import '../features/forwarding/forwarding.dart';
import '../features/group_read_receipts/group_read_receipts.dart';
import '../features/downloads/domain/nexus_download_models.dart'
    show NexusDownloadPriority;
import '../features/message_transfers/message_transfers.dart';
import '../features/media_integration/message_capabilities.dart';
import '../features/one_time_recorded_notes/one_time_recorded_notes.dart';
import '../features/media_editor/integration/media_draft_reply_adapter.dart';
import '../features/media_editor/presentation/media_editor.dart';
import '../features/replies/data/dio_reply_service.dart';
import '../features/replies/data/reply_service.dart' as replies_service;
import '../features/replies/domain/composer_document.dart';
import '../features/replies/presentation/message_text_selection_overlay.dart';
import '../features/replies/presentation/message_quote_highlighter.dart';
import '../features/replies/presentation/nexus_chat_picker.dart'
    as canonical_replies;
import '../features/replies/presentation/rich_reply_composer.dart'
    as structured_reply;
import '../features/twitch/twitch.dart';
import '../features/video_pip/video_pip.dart';
import '../navigation/navigation.dart';
import '../message_editing/message_editing.dart' hide DocumentAssetVersion;
import '../nexus_system/chat_scroll_coordinator.dart';
import '../nexus_system/geometry_registry.dart';
import '../nexus_system/interaction_coordinator.dart';
import '../nexus_system/overlay_host.dart';
import '../nexus_system/tokens.dart';
import '../nexus_system/nexus_dust_snap.dart';
import '../nexus_system/system_host.dart';
import '../replies/replies.dart';
import '../scheduling/scheduling.dart';
import '../send_transitions/send_transitions.dart';
import '../threads/threads.dart';
import '../providers/chat_theme_provider.dart';
import '../providers/locale_provider.dart';
import '../widgets/avatar.dart';
import '../widgets/call_type_picker_sheet.dart';
import '../widgets/chat_actions_sheet.dart';
import '../widgets/chat_composer_chrome.dart';
import '../widgets/clickable_message_text.dart';
import '../widgets/connection_status_banner.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/message_context_overlay.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/reaction_pill.dart';
import '../widgets/stories/story_viewer.dart';
import '../widgets/video_circle.dart';
import 'call_screen.dart';
import 'channel_admin_screen.dart';
import 'channel_settings_screen.dart';
import 'group_call_screen.dart';
import 'group_info_screen.dart';
import 'user_profile_screen.dart';
import 'video_circle_record_screen.dart';
import 'package:dio/dio.dart';

part 'chat_screen_menus.dart';
part 'chat_screen_media_actions.dart';
part 'chat_screen_message_ui.dart';
part 'chat_screen_media_preview.dart';
part 'chat_screen_unified_recorder.dart';
part 'chat_screen_attachment_hub.dart';
part 'chat_screen_scheduling.dart';
part 'chat_screen_message_editing.dart';
part 'chat_screen_browser_workspace.dart';

final ScheduledMessageAccountRegistry _chatScheduledMessageAccounts =
    ScheduledMessageAccountRegistry(
      serviceFactory: (_) => HttpScheduledMessageService(
        transport: DioScheduledMessageTransport(ApiClient.I.dio),
      ),
    );

final NexusBrowserWorkspaceSessionRegistry _chatBrowserWorkspaceSessions =
    NexusBrowserWorkspaceSessionRegistry.production();

// ─────────────────────────────────────────────
// 🔒 Вспомогательная модель для блокировки
// ─────────────────────────────────────────────
class _ContactEntry {
  final String userId;
  final bool isBlocked;
  const _ContactEntry({required this.userId, required this.isBlocked});

  factory _ContactEntry.fromJson(Map<String, dynamic> json) => _ContactEntry(
    userId: json['userId']?.toString() ?? '',
    isBlocked: json['isBlocked'] == true,
  );
}

enum _CrossChatDraftChoice { addToCurrent, replace }

// ═══════════════════════════════════════════════════════════════
// 💬 ChatScreen
// ═══════════════════════════════════════════════════════════════
class ChatScreen extends StatefulWidget {
  final Chat chat;
  final String? initialMessageId;
  final String? initialThreadRootMessageId;
  final MessageReference? initialReplyReference;

  const ChatScreen({
    super.key,
    required this.chat,
    this.initialMessageId,
    this.initialThreadRootMessageId,
    this.initialReplyReference,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  static const int _messagePageSize = 100;
  static const Duration _foregroundSyncTimeout = Duration(seconds: 6);
  static const Duration _cachedTargetsSyncTimeout = Duration(seconds: 4);
  static const String _openedViewOncePrefsKey =
      'opened_view_once_media_keys_v1';
  static const String _oneTimeOnboardingPrefsKey =
      'one_time_recorded_note_onboarding_seen_v1';

  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  final MessageSendTransitionCoordinator _sendTransitionCoordinator =
      MessageSendTransitionCoordinator();
  final MessageReplyGestureCoordinator _swipeReplyController =
      MessageReplyGestureCoordinator();
  final ReplySourceTransitionController _replySourceTransitionController =
      ReplySourceTransitionController();
  late final ChatScrollCoordinator _chatScrollCoordinator;
  final NexusGeometryRegistry _fallbackMessageGeometry =
      NexusGeometryRegistry();
  NexusGeometryRegistry? _messageGeometry;
  MessageNavigationCoordinator<Message>? _messageNavigationCoordinator;
  late final AttachmentCoordinator _attachmentCoordinator;
  late final AttachmentCoordinator _messageEditAttachmentCoordinator;
  late final MessageRevisionCoordinator _messageRevisionCoordinator;
  late final NexusMessageEditProjection _messageEditProjection;
  final NexusMessageEditingAdapter _messageEditingAdapter =
      const NexusMessageEditingAdapter();
  Timer? _messageEditTextTimer;
  int _messageEditGeneration = 0;
  bool _messageEditProductionReady = false;
  bool _messageEditOpening = false;
  MessageEditAttachmentMode _messageEditAttachmentMode =
      MessageEditAttachmentMode.add;
  String? _messageEditReplacementTarget;
  NexusBrowserWorkspaceLease? _browserWorkspaceLease;
  NexusBrowserWorkspaceCoordinator? _browserWorkspaceCoordinator;
  DocumentTabCoordinator? _browserDocumentCoordinator;
  BrowserWorkspaceEventProcessor? _browserWorkspaceEventProcessor;
  StreamSubscription<MessageAssetReplacedEvent>?
  _messageEditAssetReplacementSub;
  Future<void>? _browserWorkspaceBinding;
  int _browserWorkspaceGeneration = 0;
  bool _browserWorkspaceRouteVisible = false;
  ScheduledMessageAccountLease? _scheduledMessageAccountLease;
  _ScheduledMessageRealtimeLease? _scheduledMessageRealtimeLease;
  ScheduledMessageRepository? _scheduledMessageRepository;
  ScheduleComposerCoordinator? _scheduleComposerCoordinator;
  final GlobalKey _sendButtonKey = GlobalKey(
    debugLabel: 'chat-composer-send-button',
  );
  final GlobalKey _scheduledMessagesButtonKey = GlobalKey(
    debugLabel: 'chat-scheduled-messages-button',
  );

  late final ChatService _chatService;
  late final StoryService _storyService;
  late final AuthService _authService;
  late final String _cacheAccountId;
  String get _currentUserId => _authService.currentUser?.id ?? '';
  bool get _isCacheAccountActive => _currentUserId == _cacheAccountId;
  bool get _usesSharedVoicePlayer => true;

  List<Message> _messages = [];
  final Set<String> _messageIds = {};
  final Set<String> _viewMarkedMessageIds = {};
  final Set<String> _openedViewOnceMediaKeys = {};
  late final OneTimeNoteDeletionCoordinator _oneTimeDeletionCoordinator;
  OneTimeRecordedNoteCoordinator? _activeOneTimeCoordinator;
  MediaSessionActivity? _activeOneTimeActivity;
  final Map<String, double> _oneTimeDissolveProgress = <String, double>{};
  bool _oneTimeOnboardingSeen = false;
  bool _oneTimeTooltipVisible = false;
  String? _oneTimeTooltipMessage;

  StreamSubscription<Map<String, dynamic>>? _wsSub;
  StreamSubscription<WsConnectionState>? _wsConnStateSub;
  Timer? _pendingRetryTimer;
  bool _processingPendingMessages = false;

  bool _peerIsTyping = false;
  Timer? _typingTimer;
  Timer? _myTypingTimer;
  Timer? _draftSaveTimer;

  bool _isPeerOnline = false;
  String? _peerLastSeen;
  Timer? _onlineTimer;

  bool _isPeerBlocked = false;
  bool _isSending = false;
  String? _composerSendLockId;
  bool _isLoadingFromServer = false;
  WsConnectionState _wsConnectionState = WebSocketService.connectionState;
  bool _isLoadingOlder = false;
  bool _hasMoreMessages = true;
  bool _showScrollToBottom = false;
  bool _isRussian = true;
  late bool _isMuted = widget.chat.isMuted;

  Message? _editingMessage;
  MessageReference? _replyReference;
  ComposerDocument _composerDocument = ComposerDocument();
  late final ReplyDraftStore _replyDraftStore;
  late final ThreadDraftStore _threadDraftStore;
  late final DioReplyThreadService<Message> _threadService;
  late final Future<void> _messageBootstrapFuture;
  final Map<String, ThreadController<Message>> _activeThreadControllers =
      <String, ThreadController<Message>>{};
  final Map<String, int> _threadRealtimeVersions = <String, int>{};
  final Set<String> _threadRealtimeEventIds = <String>{};
  final List<String> _threadRealtimeEventOrder = <String>[];

  /// Compatibility projection for legacy attachment/recorder call sites.
  /// Canonical state is always [_replyReference].
  Message? get _replyingMessage {
    final id = _replyReference?.sourceMessageId;
    return id == null ? null : _findMessageById(id);
  }

  set _replyingMessage(Message? message) {
    _replyReference = message == null
        ? null
        : messageReferenceFor(message, sourceChatTitle: widget.chat.name);
  }

  final Map<String, double> _uploadProgress = {};
  final Map<String, CancelToken> _uploadCancelTokens = {};
  final Map<String, Future<void> Function()> _mediaRetryActions = {};
  final Set<String> _mediaRetryInFlight = <String>{};
  // Ключи рендеренных сообщений — нужны для скролла к оригиналу
  // при тапе на превью ответа.
  final GlobalKey _messageListViewportKey = GlobalKey(
    debugLabel: 'chat-message-list-viewport',
  );
  final Map<String, GlobalKey> _messageKeys = {};
  // Separate visual keys are attached to the shrink-wrapped bubble rather
  // than the full list row. Context overlays use them for window coordinates.
  final Map<String, GlobalKey> _messageVisualKeys = {};
  late final GroupReadReceiptService _groupReadReceiptService;
  final GroupReadReceiptStore _groupReadReceiptStore =
      GroupReadReceiptStore.instance;
  late final GroupReadReceiptCoordinator _groupReadReceiptCoordinator;
  late final ReadCursorOutbox _readCursorOutbox;
  late final VisibleReadUpToTracker _visibleReadTracker;
  AppLifecycleState _readLifecycleState = AppLifecycleState.resumed;
  bool _readRouteVisible = true;
  bool _readUserScrolling = false;
  bool _readViewportUpdateScheduled = false;
  double _lastReadScrollPixels = 0;
  double _readUserScrollDelta = 0;
  String? _highlightedMessageId;
  String? _readReceiptHighlightedMessageId;
  String? _contextMenuMessageId;
  OverlayEntry? _messageContextOverlayEntry;
  LocalHistoryEntry? _messageContextHistoryEntry;
  Completer<MessageContextResult?>? _messageContextCompleter;
  bool _isFinishingMessageContext = false;
  bool _deleteMessageInFlight = false;
  final Set<String> _selectedMessageIds = <String>{};
  bool _scrollToBottomQueued = false;

  bool get _isSelectingMessages => _selectedMessageIds.isNotEmpty;

  // ─── Запись голоса ───────────────────────────────────────
  bool _isRecording = false;
  AudioRecorder? _recorder;
  Timer? _recordingTimer;
  int _recordingSeconds = 0;
  late final RecordingDraftStore _recordingDraftStore;
  late final UnifiedRecorderCoordinator _unifiedRecorder;
  VoidCallback? _unifiedRecorderListener;
  ComposerCaptureMode _composerCaptureMode = ComposerCaptureMode.voice;
  Offset? _composerCaptureGestureOrigin;
  bool _composerCaptureCancelled = false;
  bool _composerCaptureReleasePending = false;
  bool _composerCaptureLocked = false;
  double _composerCaptureDragX = 0;
  DateTime? _activeRecordingSegmentStartedAt;
  String? _activeRecordingSegmentPath;
  StreamSubscription<Amplitude>? _recordingAmplitudeSub;
  final List<double> _liveRecordingWaveform = <double>[];
  AudioPlayer? _recordingDraftPlayer;
  StreamSubscription<Duration>? _recordingDraftPositionSub;
  StreamSubscription<PlayerState>? _recordingDraftStateSub;
  Duration _recordingDraftPosition = Duration.zero;
  bool _recordingDraftPlaying = false;
  bool _recordingFinalizing = false;

  // ─── Inline запись видеокружка ────────────────────────────
  cam.CameraController? _videoCircleCameraController;
  Timer? _videoCircleTimer;
  int _videoCircleSeconds = 0;
  bool _isVideoCircleStarting = false;
  bool _isVideoCircleRecording = false;
  bool _videoCircleStopAfterStart = false;
  bool _videoCircleDiscardAfterStart = false;
  bool _isVideoCircleLocked = false;
  bool _videoCircleCancelByGesture = false;
  double _videoCircleSendDragDx = 0;
  Offset? _videoCircleGestureOrigin;
  DateTime? _videoCircleStartedAt;
  bool _videoCirclePaused = false;
  bool _videoCircleFlashEnabled = false;
  RecorderCameraPosition _videoCircleCameraPosition =
      RecorderCameraPosition.front;
  String? _videoCircleFreezeFramePath;
  VideoPlayerController? _videoCircleDraftPlayer;

  // ─── Воспроизведение голосовых ───────────────────────────
  AudioPlayer? _audioPlayer;
  String? _playingMessageId;
  bool _isAudioPlaying = false;
  bool _voiceCompleted = false;
  Duration _playPosition = Duration.zero;
  Duration _playDuration = Duration.zero;
  double _voicePlaybackSpeed = 1.0;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  VoidCallback? _voicePlaybackListener;
  bool _voiceBusy = false; // защита от двойного тапа на play/seek
  // Значение ползунка во время перетаскивания (null = не тащим)
  // Удалён: drag теперь хранится локально в _VoiceProgressBarState.
  // double? _sliderDragValue;

  // ═══════════════════════════════════════════════════════════
  // 🚀 INIT / DISPOSE
  // ═══════════════════════════════════════════════════════════
  @override
  void initState() {
    super.initState();
    final transferredReference = widget.initialReplyReference;
    if (transferredReference != null &&
        !transferredReference.isGenericEphemeral) {
      _replyReference = transferredReference.sourceChatId == widget.chat.id
          ? transferredReference
          : transferredReference.copyWith(
              id: '${transferredReference.id}:cross:${widget.chat.id}',
              referenceType: MessageReferenceType.crossChatReply,
            );
    }
    WidgetsBinding.instance.addObserver(this);
    _authService = Provider.of<AuthService>(context, listen: false);
    _cacheAccountId = _currentUserId;
    _oneTimeDeletionCoordinator = OneTimeNoteDeletionCoordinator(
      stopPlayback: _stopOneTimePlaybackForDeletion,
      releaseResources: _releaseOneTimeResourcesForDeletion,
      runCompactDissolve: _runOneTimeCompactDissolve,
      removeFromStore: _removeOneTimeMessageFromStore,
    );
    unawaited(_loadOneTimeOnboardingFlag());
    _replyDraftStore = CodecBackedReplyDraftStore(
      storage: const UserScopedReplyDraftKeyValueStorage(),
    );
    _threadDraftStore = ThreadDraftStore(_replyDraftStore);
    _initializeUnifiedRecorder();
    ChatCacheService.setCurrentUser(_cacheAccountId);
    MessageCacheService.setCurrentUser(_cacheAccountId);
    _isRussian =
        Provider.of<LocaleProvider>(
          context,
          listen: false,
        ).locale.languageCode ==
        'ru';
    _chatService = ChatService(authService: _authService);
    _groupReadReceiptService = DioGroupReadReceiptService(
      ApiClient.I.dio,
      // ApiClient.baseUrl already includes the project's `/api` prefix.
      apiPrefix: '',
    );
    _readCursorOutbox = ReadCursorOutbox(
      persistence: SharedPreferencesReadCursorOutboxPersistence(),
    );
    _groupReadReceiptCoordinator = GroupReadReceiptCoordinator(
      service: _groupReadReceiptService,
      store: _groupReadReceiptStore,
      unreadPrivacyEnabled: widget.chat.unreadReadReceiptMembersEnabled,
    );
    _readLifecycleState =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    _visibleReadTracker = VisibleReadUpToTracker(
      onAdvance: _handleVisibleReadAdvance,
      initialReadUpToSequence: widget.chat.readUpToSequence,
    );
    _chatScrollCoordinator = ChatScrollCoordinator(
      viewport: FlutterScrollViewport(_scrollController),
    );
    _threadService = DioReplyThreadService<Message>(
      dio: ApiClient.I.dio,
      messageDecoder: (json) =>
          _fixIsMe(Message.fromJson(json, currentUserId: _currentUserId)),
    );
    _attachmentCoordinator = AttachmentCoordinator(
      chatId: widget.chat.id,
      registry: createNexusIOSAttachmentModuleRegistry(
        chatService: _chatService,
      ),
      onSend: _handleAttachmentHubSend,
    );
    _messageEditProjection = NexusMessageEditProjection(
      adapter: _messageEditingAdapter,
      currentMessage: _currentMessageForEditProjection,
      replaceMessage: _replaceMessageFromEditProjection,
    );
    _messageRevisionCoordinator = MessageRevisionCoordinator(
      service: DioMessageEditingService(dio: ApiClient.I.dio),
      draftStore: const SecureMessageEditDraftStore(),
      projection: _messageEditProjection,
      fileCleaner: const _OwnedMessageEditTemporaryFileCleaner(),
    )..addListener(_handleMessageRevisionStateChanged);
    _messageEditAssetReplacementSub = _messageRevisionCoordinator
        .assetReplacementEvents
        .listen(_handleLocalMessageAssetReplacement);
    _messageEditAttachmentCoordinator = AttachmentCoordinator(
      chatId: widget.chat.id,
      registry: createNexusIOSAttachmentModuleRegistry(
        chatService: _chatService,
      ),
      onSend: _handleMessageEditAttachmentSend,
    );
    unawaited(_bindScheduledMessagesAccount());
    unawaited(_bindBrowserWorkspaceAccount());
    _storyService = StoryService();
    _bindVoicePlaybackService();
    _isPeerOnline =
        WebSocketService.connectionState == WsConnectionState.connected &&
        widget.chat.isOnline;
    _peerLastSeen = widget.chat.lastSeen;

    debugPrint('╔══════════════════════════════════╗');
    debugPrint('║  ChatScreen OPEN                 ║');
    debugPrint('║  chat.id   = "${widget.chat.id}"');
    debugPrint('║  chat.name = "${widget.chat.name}"');
    debugPrint('║  userId    = "$_currentUserId"');
    debugPrint('╚══════════════════════════════════╝');

    _messageBootstrapFuture = _bootstrapMessages();
    ActiveChatService.enter(
      widget.chat.id,
      revealMessage: _revealMessageForPiPRestore,
    );
    unawaited(_messageBootstrapFuture);
    _subscribeWebSocket();
    _subscribeConnectionState();
    _startPendingRetryLoop();
    _checkIfBlocked();
    _requestOnlineStatus();
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _requestOnlineStatus(),
    );
    _scrollController.addListener(_onScroll);
    unawaited(_loadDraft());
    if (_replyReference != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  Future<void> _bootstrapMessages() async {
    await _loadOpenedViewOnceMediaKeys();
    if (!mounted) return;
    await _loadMessages();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final rootId = widget.initialThreadRootMessageId;
      if (rootId?.isNotEmpty == true) {
        final root = _findMessageById(rootId!);
        if (root != null) {
          unawaited(
            _openThread(root, initialMessageId: widget.initialMessageId),
          );
        }
        return;
      }
      final messageId = widget.initialMessageId;
      if (messageId?.isNotEmpty == true) {
        unawaited(_scrollToMessage(messageId!));
      }
    });
  }

  Future<void> _loadOpenedViewOnceMediaKeys() async {
    try {
      final prefs = await UserScopedPrefs.instance();
      final keys = prefs.getStringList(_openedViewOncePrefsKey) ?? const [];
      if (!mounted || keys.isEmpty) return;
      setState(() => _openedViewOnceMediaKeys.addAll(keys));
    } catch (e) {
      debugPrint('⚠️ load view-once keys failed: $e');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isRussian =
        Provider.of<LocaleProvider>(
          context,
          listen: false,
        ).locale.languageCode ==
        'ru';
    final geometry =
        NexusSystemScope.maybeOf(context)?.geometry ?? _fallbackMessageGeometry;
    if (!identical(_messageGeometry, geometry)) {
      _messageNavigationCoordinator?.dispose();
      _messageGeometry = geometry;
      _messageNavigationCoordinator = MessageNavigationCoordinator<Message>(
        currentChatId: widget.chat.id,
        service: _threadService,
        scrollCoordinator: _chatScrollCoordinator,
        geometryRegistry: geometry,
        insertContext: _insertMessageNavigationContext,
        revealMessage: _revealLoadedMessage,
        routeToChat: (_) async {},
        announce: (message) {
          if (!mounted) return;
          SemanticsService.sendAnnouncement(
            View.of(context),
            message,
            Directionality.of(context),
          );
        },
      );
    }
  }

  Future<void> _shareChannel() async {
    try {
      final invite = await _chatService.getOrCreateActiveInvite(widget.chat.id);
      if (!mounted || invite == null) return;
      final link = ChatService.inviteLink(invite);
      final code = ChatService.extractInviteCode(link).isNotEmpty
          ? ChatService.extractInviteCode(link)
          : (invite['code'] ?? invite['invite_code'] ?? widget.chat.id)
                .toString();
      final webLink = 'https://app.nexus-corp.ru/join/$code';
      final appLink = 'nexus://join/$code';
      final inviteText =
          'Подпишись на канал «${widget.chat.name}» в Nexus Chat\n'
          '$webLink\n\n'
          'Открыть сразу в приложении:\n'
          '$appLink';
      await Clipboard.setData(ClipboardData(text: inviteText));
      if (mounted) _showSnackBar('Ссылка на канал скопирована');
    } catch (e) {
      debugPrint('share channel failed: $e');
      if (mounted) {
        _showSnackBar(
          _isRu
              ? 'Не удалось создать ссылку приглашения'
              : 'Could not create invite link',
          isError: true,
        );
      }
    }
  }

  bool get _canSendMessages => widget.chat.canSendMessages;

  Future<void> _toggleCurrentChatMuted() async {
    final next = !_isMuted;
    final ok = await _chatService.setChatMuted(widget.chat.id, next);
    if (!mounted) return;
    if (!ok) {
      _showSnackBar(
        _isRu
            ? 'Не удалось обновить уведомления'
            : 'Failed to update notifications',
        isError: true,
      );
      return;
    }
    setState(() => _isMuted = next);
    _showSnackBar(
      next
          ? (_isRu ? 'Уведомления выключены' : 'Notifications muted')
          : (_isRu ? 'Уведомления включены' : 'Notifications enabled'),
    );
  }

  void _openChannelAdmin() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChannelAdminScreen(chat: widget.chat)),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    _readLifecycleState = state;
    _updateVisibleReadEnvironment();
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _focusNode.unfocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      unawaited(_handleRecorderBackgrounding());
      unawaited(
        MediaSessionCoordinator.instance.handleBackground(entering: true),
      );
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(
        MediaSessionCoordinator.instance.handleBackground(entering: false),
      );
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      _requestOnlineStatus();
      unawaited(_processPendingMessages());
      unawaited(_flushReadCursorOutbox());
      unawaited(_loadMessages());
      _scheduleReadViewportUpdate();
    }
  }

  @override
  void didHaveMemoryPressure() {
    final workspace = _browserWorkspaceCoordinator;
    if (workspace != null) unawaited(workspace.handleMemoryPressure());
  }

  void _refreshBrowserWorkspaceDock() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messageContextHistoryEntry = null;
    _messageContextOverlayEntry?.remove();
    _messageContextOverlayEntry = null;
    if (!(_messageContextCompleter?.isCompleted ?? true)) {
      _messageContextCompleter?.complete(null);
    }
    _messageContextCompleter = null;
    final voiceListener = _voicePlaybackListener;
    if (voiceListener != null) {
      VoicePlaybackService.instance.snapshot.removeListener(voiceListener);
      _voicePlaybackListener = null;
    }
    try {
      WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: false);
    } catch (_) {}
    _wsSub?.cancel();
    _wsConnStateSub?.cancel();
    _pendingRetryTimer?.cancel();
    _typingTimer?.cancel();
    _myTypingTimer?.cancel();
    _draftSaveTimer?.cancel();
    _messageEditTextTimer?.cancel();
    _messageEditAssetReplacementSub?.cancel();
    _messageEditAssetReplacementSub = null;
    if (_editingMessage == null) {
      unawaited(_persistReplyDraft(_controller.text));
    }
    _onlineTimer?.cancel();
    _recordingTimer?.cancel();
    _disposeUnifiedRecorder();
    _videoCircleTimer?.cancel();
    final videoCircleController = _videoCircleCameraController;
    _videoCircleCameraController = null;
    if (videoCircleController != null) {
      unawaited(videoCircleController.dispose());
    }
    for (final token in _uploadCancelTokens.values) {
      token.cancel('chat_disposed');
    }
    _uploadCancelTokens.clear();
    _mediaRetryActions.clear();
    _mediaRetryInFlight.clear();
    // Голосовой плеер: сначала stop, потом dispose — иначе на Android
    // запись может «застрять» в фоновом аудио-потоке после выхода
    // из чата.
    _recorder?.dispose();
    _attachmentCoordinator.dispose();
    _messageEditAttachmentCoordinator.dispose();
    _messageRevisionCoordinator
      ..removeListener(_handleMessageRevisionStateChanged)
      ..dispose();
    _scheduleComposerCoordinator?.dispose();
    _scheduleComposerCoordinator = null;
    _scheduledMessageRealtimeLease?.release();
    _scheduledMessageRealtimeLease = null;
    _scheduledMessageAccountLease?.release();
    _scheduledMessageAccountLease = null;
    _scheduledMessageRepository = null;
    _browserWorkspaceGeneration++;
    final browserLease = _browserWorkspaceLease;
    _browserWorkspaceLease = null;
    _browserWorkspaceCoordinator = null;
    _browserDocumentCoordinator = null;
    _browserWorkspaceEventProcessor = null;
    _browserWorkspaceBinding = null;
    if (browserLease != null) unawaited(browserLease.release());
    for (final controller in _activeThreadControllers.values) {
      controller.dispose();
    }
    _activeThreadControllers.clear();
    _swipeReplyController.dispose();
    _replySourceTransitionController.dispose();
    _messageNavigationCoordinator?.dispose();
    _chatScrollCoordinator.dispose();
    _fallbackMessageGeometry.dispose();
    _sendTransitionCoordinator.dispose();
    _groupReadReceiptCoordinator.dispose();
    final oneTimeCoordinator = _activeOneTimeCoordinator;
    _activeOneTimeCoordinator = null;
    unawaited(oneTimeCoordinator?.shutdown());
    final oneTimeActivity = _activeOneTimeActivity;
    _activeOneTimeActivity = null;
    if (oneTimeActivity != null) {
      unawaited(MediaSessionCoordinator.instance.release(oneTimeActivity));
    }
    _visibleReadTracker.dispose();
    _scrollController.removeListener(_onScroll);
    _controller.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    unawaited(MessageCacheService.flushNow());
    ActiveChatService.leave(widget.chat.id);
    super.dispose();
  }

  void _bindVoicePlaybackService() {
    void syncVoiceState() {
      if (!mounted) return;
      final state = VoicePlaybackService.instance.snapshot.value;
      setState(() {
        _playingMessageId = state.messageId;
        _isAudioPlaying = state.playing;
        _voiceCompleted = state.completed;
        _playPosition = state.position;
        _playDuration = state.duration;
        _voicePlaybackSpeed = state.speed;
        _voiceBusy = state.busy;
      });
    }

    _voicePlaybackListener = syncVoiceState;
    VoicePlaybackService.instance.snapshot.addListener(syncVoiceState);
    syncVoiceState();
  }

  void _onScroll() {
    if (!mounted) return;
    if (!_scrollController.hasClients) return;
    final pixels = _scrollController.position.pixels;
    _readUserScrollDelta = pixels - _lastReadScrollPixels;
    _lastReadScrollPixels = pixels;
    _scheduleReadViewportUpdate();
    if (_scrollController.offset < 180) {
      unawaited(_loadOlderMessages());
    }
    final dist =
        _scrollController.position.maxScrollExtent - _scrollController.offset;
    final show = dist > 300;
    if (show != _showScrollToBottom) setState(() => _showScrollToBottom = show);
  }

  bool _handleReadScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      _readUserScrolling = notification.dragDetails != null;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _readUserScrolling = true;
    } else if (notification is ScrollEndNotification) {
      _readUserScrolling = false;
    }
    _scheduleReadViewportUpdate();
    return false;
  }

  void _scheduleReadViewportUpdate() {
    if (!mounted || _readViewportUpdateScheduled) return;
    _readViewportUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readViewportUpdateScheduled = false;
      if (!mounted) return;
      _updateVisibleReadEnvironment();
      _captureVisibleReadViewport();
    });
  }

  void _updateVisibleReadEnvironment() {
    if (!mounted) return;
    final overlayClear =
        _contextMenuMessageId == null &&
        _messageContextOverlayEntry == null &&
        !_isVideoNoteRecorderVisible;
    _visibleReadTracker.updateEnvironment(
      VisibleReadEnvironment(
        isAppResumed: _readLifecycleState == AppLifecycleState.resumed,
        isRouteVisible: _readRouteVisible,
        isOverlayClear: overlayClear,
      ),
    );
  }

  void _captureVisibleReadViewport() {
    final viewport = _messageListViewportRect();
    if (viewport == null) return;
    final items = <ReadViewportItem>[];
    for (final message in _messages) {
      final sequence = message.serverSequence;
      if (sequence == null || sequence < 0 || message.isTemp) continue;
      final renderObject = _messageKeys[message.id]?.currentContext
          ?.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        continue;
      }
      try {
        final rect =
            renderObject.localToGlobal(Offset.zero) & renderObject.size;
        if (rect.bottom <= viewport.top || rect.top >= viewport.bottom) {
          continue;
        }
        items.add(
          ReadViewportItem(
            sequence: sequence,
            top: rect.top,
            bottom: rect.bottom,
          ),
        );
      } on Object {
        // A lazily built row may detach between context lookup and geometry.
      }
    }
    _visibleReadTracker.updateViewport(
      ReadViewportFrame(
        items: items,
        viewportTop: viewport.top,
        viewportBottom: viewport.bottom,
        safeBoundaryInset: 24,
        userScrollDelta: _readUserScrollDelta,
        isUserScrolling: _readUserScrolling,
      ),
    );
    _readUserScrollDelta = 0;
  }

  Future<void> _handleVisibleReadAdvance(
    int upToSequence,
    DateTime clientObservedAt,
  ) async {
    if (!mounted || !_isCacheAccountActive) return;
    await _readCursorOutbox.enqueue(
      accountId: _cacheAccountId,
      chatId: widget.chat.id,
      threadId: null,
      upToSequence: upToSequence,
      clientObservedAt: clientObservedAt,
    );
    final flushReport = await _flushReadCursorOutbox();

    // Exact first-read timestamps come from the authoritative cursor endpoint.
    // Do not project a legacy message-id acknowledgement when that endpoint is
    // offline or rejected the range.
    if (flushReport == null ||
        flushReport.sentCount == 0 ||
        flushReport.lastError != null) {
      return;
    }

    // Compatibility projection for servers still accepting message-id read
    // acknowledgements. It is emitted only after the same viewport/dwell gate,
    // never during history load, prefetch or background sync.
    Message? lastVisible;
    for (final message in _messages) {
      final sequence = message.serverSequence;
      if (message.isTemp || sequence == null || sequence > upToSequence) {
        continue;
      }
      if (lastVisible == null ||
          sequence > (lastVisible.serverSequence ?? -1)) {
        lastVisible = message;
      }
    }
    final message = lastVisible;
    if (message != null && message.id.isNotEmpty) {
      WebSocketService.sendRead(chatId: widget.chat.id, messageId: message.id);
      unawaited(_chatService.markAsRead(widget.chat.id, message.id));
      var newestIncomingSequence = -1;
      for (final candidate in _messages) {
        final sequence = candidate.serverSequence;
        if (!candidate.isMe &&
            !candidate.isTemp &&
            sequence != null &&
            sequence > newestIncomingSequence) {
          newestIncomingSequence = sequence;
        }
      }
      if (newestIncomingSequence <= upToSequence) {
        _persistChatPreviewFromMessage(message, unreadCount: 0);
      }
    }
  }

  Future<ReadCursorFlushReport?> _flushReadCursorOutbox() async {
    if (_cacheAccountId.isEmpty) return null;
    return _readCursorOutbox.flush(
      accountId: _cacheAccountId,
      sender: (entry) => _groupReadReceiptService.advanceReadCursor(
        chatId: entry.chatId,
        threadId: entry.threadId,
        upToSequence: entry.upToSequence,
        clientObservedAt: entry.clientObservedAt,
        idempotencyKey: entry.idempotencyKey,
      ),
    );
  }

  ReadReceiptVisibilityDecision _readReceiptVisibilityFor(Message message) {
    final role = switch (widget.chat.myRole.trim().toLowerCase()) {
      'owner' || 'admin' => ReadReceiptViewerRole.administrator,
      'anonymous_admin' ||
      'anonymous-administrator' => ReadReceiptViewerRole.anonymousAdministrator,
      'bot' => ReadReceiptViewerRole.bot,
      'service' || 'service_account' => ReadReceiptViewerRole.serviceAccount,
      _ => ReadReceiptViewerRole.member,
    };
    final chatScope = switch (widget.chat.type.trim().toLowerCase()) {
      'group' => ReadReceiptChatScope.group,
      'channel' => ReadReceiptChatScope.channel,
      'comments' => ReadReceiptChatScope.comments,
      _ => ReadReceiptChatScope.direct,
    };
    final summary =
        message.readReceiptSummary ??
        _groupReadReceiptStore.summaryFor(widget.chat.id, message.id);
    final eligibleCount =
        summary?.eligibleMemberCount ??
        _currentEligibleReadReceiptMemberCount();
    final permission =
        widget.chat.myPermissions['can_view_read_receipts'] ?? false;
    return ReadReceiptVisibilityPolicy.evaluate(
      ReadReceiptVisibilityContext(
        capability: widget.chat.groupReadReceiptCapability,
        groupPolicy: widget.chat.groupReadReceiptPolicy,
        chatScope: chatScope,
        currentEligibleMemberCount: eligibleCount,
        // Include the author and never trust a stale group count that is lower
        // than the per-message recipient snapshot. Exact mode may be disabled,
        // but the client must never issue an unbounded readers request.
        currentGroupMemberCount: math.max(
          widget.chat.memberCount ?? 0,
          eligibleCount + 1,
        ),
        viewerRole: role,
        isOwnMessage: message.isMe,
        isSystemMessage: message.senderId.isEmpty || message.isEphemeral,
        isDeleted: false,
        viewerHasDetailsPermission: permission,
      ),
    );
  }

  int _currentEligibleReadReceiptMemberCount() {
    final authoritativeMemberCount = widget.chat.memberCount;
    if (authoritativeMemberCount != null) {
      // The exact snapshot may exclude additional bots/service accounts, but
      // over-counting is safe: it can only downgrade to aggregate mode.
      return math.max(0, authoritativeMemberCount - 1);
    }
    if (widget.chat.participants.isEmpty) {
      final known = widget.chat.participantIds
          .where((id) => id.isNotEmpty && id != _currentUserId)
          .toSet()
          .length;
      if (known > 0) return known;
      // Never issue a potentially unbounded participant request when neither
      // a per-message summary nor an authoritative chat size is available.
      return widget.chat.groupReadReceiptCapability.memberLimit + 1;
    }
    final eligible = <String>{};
    for (final participant in widget.chat.participants) {
      final id =
          (participant['id'] ?? participant['user_id'] ?? participant['userId'])
              ?.toString()
              .trim();
      if (id == null || id.isEmpty || id == _currentUserId) continue;
      final role = (participant['role'] ?? participant['type'])
          ?.toString()
          .trim()
          .toLowerCase();
      final isBot =
          participant['is_bot'] == true ||
          participant['isBot'] == true ||
          role == 'bot';
      final isService =
          participant['is_service'] == true ||
          participant['isService'] == true ||
          role == 'service' ||
          role == 'service_account';
      if (!isBot && !isService) eligible.add(id);
    }
    return eligible.length;
  }

  void _seedGroupReadReceiptSummaries(Iterable<Message> messages) {
    for (final message in messages) {
      final summary = message.readReceiptSummary;
      if (summary != null) _groupReadReceiptStore.applySummary(summary);
    }
  }

  Future<void> _openGroupReadReceiptDetails(Message message) async {
    if (!mounted) return;
    final visibility = _readReceiptVisibilityFor(message);
    if (!visibility.canShowEntryPoint) return;
    if (!visibility.canFetchParticipantList) {
      final exactMemberLimit =
          widget.chat.groupReadReceiptCapability.memberLimit;
      _showSnackBar(
        visibility.reason == ReadReceiptUnavailableReason.memberLimitExceeded
            ? (_isRu
                  ? 'Точное время доступно в группах до $exactMemberLimit участников'
                  : 'Exact times are available in groups up to '
                        '$exactMemberLimit members')
            : (_isRu
                  ? 'Доступно только общее состояние прочтения'
                  : 'Only aggregate read status is available'),
      );
      return;
    }
    unawaited(
      _groupReadReceiptCoordinator.open(
        chatId: widget.chat.id,
        messageId: message.id,
        visibility: visibility,
      ),
    );
    await GroupReadReceiptSheet.show<void>(
      context: context,
      coordinator: _groupReadReceiptCoordinator,
      memberLimit: widget.chat.groupReadReceiptCapability.memberLimit,
      canPerformRealtimeHaptic: () => _oneTimeDissolveProgress.isEmpty,
      onSourceHighlightChanged: (highlighted) {
        if (!mounted) return;
        setState(() {
          if (highlighted) {
            _readReceiptHighlightedMessageId = message.id;
          } else if (_readReceiptHighlightedMessageId == message.id) {
            _readReceiptHighlightedMessageId = null;
          }
        });
      },
      onRetry: () => unawaited(
        _groupReadReceiptCoordinator.open(
          chatId: widget.chat.id,
          messageId: message.id,
          visibility: visibility,
        ),
      ),
    );
  }

  void _handleGroupReadReceiptRealtime(Map<String, dynamic> envelope) {
    final nested = envelope['data'];
    final data = <String, dynamic>{
      ...envelope,
      if (nested is Map)
        for (final entry in nested.entries) entry.key.toString(): entry.value,
    };
    final messageId =
        data['message_id']?.toString() ?? data['messageId']?.toString();
    if (messageId == null || messageId.isEmpty) return;
    final index = _messages.indexWhere((message) => message.id == messageId);
    if (index < 0) return;
    final message = _messages[index];
    final rawSummary = data['summary'];
    final summaryJson = rawSummary is Map
        ? Map<String, dynamic>.from(rawSummary)
        : Map<String, dynamic>.from(data);
    summaryJson.putIfAbsent('chat_id', () => widget.chat.id);
    summaryJson.putIfAbsent('message_id', () => messageId);
    summaryJson.putIfAbsent(
      'message_sequence',
      () => message.serverSequence ?? 0,
    );
    final current =
        message.readReceiptSummary ??
        _groupReadReceiptStore.summaryFor(widget.chat.id, messageId);
    MessageReadReceiptSummary summary;
    try {
      summary = current == null
          ? MessageReadReceiptSummary.fromJson(summaryJson)
          : current.applyingRealtimeJson(summaryJson);
    } on Object {
      return;
    }
    if (current != null && summary.version <= current.version) return;

    ParticipantReadReceipt? reader;
    final rawReader =
        data['reader'] ?? data['participant'] ?? data['read_receipt'];
    if (rawReader is Map) {
      try {
        reader = ParticipantReadReceipt.fromJson(
          Map<String, dynamic>.from(rawReader),
        );
      } on Object {
        // A summary update remains useful when optional row data is malformed.
      }
    }
    _groupReadReceiptCoordinator.applyRealtimeUpdate(
      summary: summary,
      newReader: reader,
    );
    if (!mounted) return;
    setState(() {
      final currentIndex = _messages.indexWhere((item) => item.id == messageId);
      if (currentIndex >= 0) {
        _messages[currentIndex] = _messages[currentIndex].copyWith(
          readReceiptSummary: summary,
        );
      }
    });
    final updated = _findMessageById(messageId);
    if (updated != null) {
      unawaited(
        MessageCacheService.updateMessage(
          widget.chat.id,
          updated,
          accountId: _cacheAccountId,
        ),
      );
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🟢 ONLINE
  // ═══════════════════════════════════════════════════════════
  Future<void> _loadDraft() async {
    if (_editingMessage != null || _controller.text.isNotEmpty) return;
    ReplyDraft? draft;
    try {
      draft = await _replyDraftStore.load(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
      );
    } on Object {
      // A malformed protected draft must not crash chat startup.
      await _replyDraftStore.delete(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
      );
    }
    if (draft == null) {
      final legacyText = await DraftService.instance.getDraft(widget.chat.id);
      if (legacyText.isNotEmpty) {
        draft = ReplyDraft.plainText(widget.chat.id, legacyText);
        await _replyDraftStore.save(accountId: _cacheAccountId, draft: draft);
        await DraftService.instance.clearDraft(widget.chat.id);
      }
    }
    if (!mounted || draft == null || _controller.text.isNotEmpty) return;
    final restoredDraft = draft;
    final text = restoredDraft.document.plainText;
    _controller.text = text;
    final cursor = restoredDraft.cursor;
    final base = (cursor?.baseOffset ?? text.length).clamp(0, text.length);
    final extent = (cursor?.extentOffset ?? base).clamp(0, text.length);
    _controller.selection = TextSelection(
      baseOffset: base,
      extentOffset: extent,
    );
    setState(() {
      _composerDocument = restoredDraft.document;
      _replyReference ??=
          restoredDraft.transferredReference ?? restoredDraft.replyReference;
    });
  }

  void _queueDraftSave(String value) {
    if (_editingMessage != null) return;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 450), () {
      unawaited(_persistReplyDraft(value));
    });
  }

  Future<void> _persistReplyDraft(
    String value, {
    bool retainStructuredQuotes = true,
  }) async {
    if (_editingMessage != null || _cacheAccountId.isEmpty) return;
    ReplyDraft? existing;
    try {
      existing = await _replyDraftStore.load(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
      );
    } on Object {
      existing = null;
    }
    final selection = _controller.selection;
    final textLength = value.length;
    final base = selection.isValid
        ? selection.baseOffset.clamp(0, textLength)
        : textLength;
    final extent = selection.isValid
        ? selection.extentOffset.clamp(0, textLength)
        : base;
    final inMemoryQuotes = _composerDocument.blocks
        .whereType<ComposerQuoteBlock>();
    final blocks = <ComposerBlock>[
      if (retainStructuredQuotes) ...inMemoryQuotes,
      if (value.isNotEmpty) ComposerTextBlock.plain(value),
    ];
    final reference = _replyReference;
    if (reference != null &&
        (reference.isCrossChat ||
            reference.referenceType == MessageReferenceType.quote) &&
        !blocks.whereType<ComposerQuoteBlock>().any(
          (block) => block.reference == reference,
        )) {
      blocks.add(ComposerQuoteBlock(reference: reference));
    }
    final document = ComposerDocument(blocks: blocks);
    _composerDocument = document;
    final draft = ReplyDraft(
      chatId: widget.chat.id,
      document: document,
      replyReference: reference?.isCrossChat == true ? null : reference,
      transferredReference: reference?.isCrossChat == true ? reference : null,
      cursor: ReplyDraftCursor(baseOffset: base, extentOffset: extent),
      attachments: existing?.attachments ?? const <ReplyDraftAttachment>[],
      modifiedAt: DateTime.now().toUtc(),
    );
    if (draft.isEmpty) {
      await _replyDraftStore.delete(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
      );
    } else {
      await _replyDraftStore.save(accountId: _cacheAccountId, draft: draft);
    }
  }

  void _clearDraft() {
    _draftSaveTimer?.cancel();
    unawaited(
      _replyDraftStore.delete(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
      ),
    );
    // One-way migration cleanup; this is not a second active draft store.
    unawaited(DraftService.instance.clearDraft(widget.chat.id));
  }

  void _clearScheduledComposerContext() {
    if (!mounted) return;
    setState(() {
      _replyReference = null;
      _composerDocument = ComposerDocument();
    });
  }

  bool _installScheduledMessagesAccount({
    required ScheduledMessageAccountLease accountLease,
    required _ScheduledMessageRealtimeLease realtimeLease,
    required ScheduleComposerCoordinator composerCoordinator,
  }) {
    if (!mounted) return false;
    setState(() {
      _scheduledMessageAccountLease = accountLease;
      _scheduledMessageRealtimeLease = realtimeLease;
      _scheduledMessageRepository = accountLease.repository;
      _scheduleComposerCoordinator = composerCoordinator;
    });
    return true;
  }

  void _requestOnlineStatus() {
    if (!mounted) return;
    if (_wsConnectionState != WsConnectionState.connected) {
      if (_isPeerOnline) setState(() => _isPeerOnline = false);
      return;
    }
    final id = _getPeerId();
    if (id.isNotEmpty) WebSocketService.requestOnlineStatus(id);
  }

  String _getPeerId() => widget.chat.participantIds.firstWhere(
    (id) => id != _currentUserId,
    orElse: () => '',
  );

  // ═══════════════════════════════════════════════════════════
  // 🔒 BLOCK
  // ═══════════════════════════════════════════════════════════
  Future<void> _checkIfBlocked() async {
    try {
      final serverPeerId = _getPeerId();
      if (serverPeerId.isNotEmpty) {
        final blocked = await PrivacyService().getBlockedUsers();
        if (mounted) {
          setState(() {
            _isPeerBlocked = blocked.any((user) => user.id == serverPeerId);
          });
        }
        return;
      }
      final prefs = await UserScopedPrefs.instance();
      final raw = prefs.getString('contacts_list');
      if (raw == null) return;
      final list = jsonDecode(raw) as List;
      final peerId = _getPeerId();
      if (peerId.isEmpty) return;
      final contacts = list
          .whereType<Map<String, dynamic>>()
          .map(_ContactEntry.fromJson)
          .toList();
      final found = contacts.firstWhere(
        (c) => c.userId == peerId,
        orElse: () => _ContactEntry(userId: peerId, isBlocked: false),
      );
      if (mounted) setState(() => _isPeerBlocked = found.isBlocked);
    } catch (e) {
      debugPrint('⚠️ _checkIfBlocked: $e');
    }
  }

  Future<void> _unblockPeer() async {
    try {
      final serverPeerId = _getPeerId();
      if (serverPeerId.isNotEmpty) {
        final ok = await PrivacyService().unblockUser(serverPeerId);
        if (!ok) {
          _showSnackBar(
            _isRu
                ? 'Не удалось разблокировать пользователя'
                : 'Failed to unblock user',
            isError: true,
          );
          return;
        }
        if (mounted) {
          setState(() => _isPeerBlocked = false);
          _showSnackBar(
            _isRu ? 'Пользователь разблокирован' : 'User unblocked',
          );
        }
        return;
      }
      final prefs = await UserScopedPrefs.instance();
      final raw = prefs.getString('contacts_list');
      if (raw == null) return;
      final list = jsonDecode(raw) as List;
      final peerId = _getPeerId();
      final updated = list.map((e) {
        final map = e as Map<String, dynamic>;
        if (map['userId'] == peerId) return {...map, 'isBlocked': false};
        return map;
      }).toList();
      await prefs.setString('contacts_list', jsonEncode(updated));
      if (mounted) {
        setState(() => _isPeerBlocked = false);
        _showSnackBar(_isRu ? 'Пользователь разблокирован' : 'User unblocked');
      }
    } catch (e) {
      debugPrint('⚠️ _unblockPeer: $e');
    }
  }

  bool get _isRu => _isRussian;

  // ═══════════════════════════════════════════════════════════
  // 📂 LOAD MESSAGES
  // ═══════════════════════════════════════════════════════════
  Future<void> _loadMessages() async {
    if (!_isCacheAccountActive) return;
    final cachedRaw = await MessageCacheService.loadMessages(
      widget.chat.id,
      refreshMediaUrls: false,
      accountId: _cacheAccountId,
    );
    if (!mounted || !_isCacheAccountActive) return;
    final cached = _filterOpenedViewOnceMessages(cachedRaw);
    if (cached.length != cachedRaw.length) {
      unawaited(
        MessageCacheService.saveMessages(
          widget.chat.id,
          cached,
          accountId: _cacheAccountId,
        ),
      );
    }
    final hadCachedMessages = cached.isNotEmpty;
    if (cached.isNotEmpty && mounted) {
      setState(() {
        _messages = _applyGrouping(_preserveLocallyTrackedMessages(cached));
        _messageIds
          ..clear()
          ..addAll(_messages.map((m) => m.id));
      });
      _scrollToBottom(animated: false);
      unawaited(_autoDownloadMessagesMedia(cached));
    }
    // Показываем неотправленные сообщения из очереди (после перезапуска)
    await _processPendingMessages();

    if (!mounted) return;
    setState(() => _isLoadingFromServer = true);

    try {
      if (widget.chat.id.isEmpty) {
        debugPrint('❌ _loadMessages: chat.id пустой!');
        return;
      }
      final fresh = await _chatService
          .getMessages(
            widget.chat.id,
            limit: _messagePageSize,
            currentUserId: _currentUserId,
          )
          .timeout(_foregroundSyncTimeout, onTimeout: () => const <Message>[]);
      debugPrint('📥 _loadMessages: получено ${fresh.length} сообщений');
      if (!mounted || !_isCacheAccountActive) return;

      if (fresh.isNotEmpty) {
        final fixed = fresh.map(_fixIsMe).toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
        final terminalFiltered =
            await MessageCacheService.filterOneTimeTombstonedMessages(
              widget.chat.id,
              fixed,
              accountId: _cacheAccountId,
            );
        if (!mounted || !_isCacheAccountActive) return;
        final merged = _filterOpenedViewOnceMessages(
          _mergeMessagesForOfflineCache(cached, terminalFiltered),
        );
        late final List<Message> grouped;
        setState(() {
          grouped = _applyGrouping(_preserveLocallyTrackedMessages(merged));
          _messages = grouped;
          _hasMoreMessages = fresh.length == _messagePageSize;
          _messageIds
            ..clear()
            ..addAll(grouped.map((m) => m.id));
        });
        _seedGroupReadReceiptSummaries(grouped);
        await MessageCacheService.saveMessages(
          widget.chat.id,
          merged,
          accountId: _cacheAccountId,
        );
        await _processPendingMessages();
        _scrollToBottom(animated: false);
        if (grouped.isNotEmpty) {
          unawaited(_autoDownloadMessagesMedia(grouped));
          unawaited(_markChannelMessagesViewed(grouped));
          _persistChatPreviewFromMessage(grouped.last);
          _scheduleReadViewportUpdate();
        }
      } else if (!hadCachedMessages) {
        setState(() => _hasMoreMessages = false);
      }
    } catch (e) {
      debugPrint('❌ _loadMessages: $e');
    } finally {
      if (mounted) setState(() => _isLoadingFromServer = false);
    }
  }

  Future<void> _markChannelMessagesViewed(List<Message> messages) async {
    if (widget.chat.type != 'channel' || messages.isEmpty) return;
    final candidates = messages
        .where(
          (m) =>
              !m.isTemp &&
              m.id.isNotEmpty &&
              !_viewMarkedMessageIds.contains(m.id),
        )
        .toList(growable: false);
    if (candidates.isEmpty) return;

    for (final message in candidates) {
      _viewMarkedMessageIds.add(message.id);
      try {
        final count = await _chatService.markMessageViewed(message.id);
        if (!mounted || count == null) continue;
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == message.id);
          if (idx != -1 && _messages[idx].viewsCount != count) {
            _messages[idx] = _messages[idx].copyWith(viewsCount: count);
          }
        });
      } catch (_) {}
    }
    if (mounted) {
      unawaited(
        MessageCacheService.saveMessages(
          widget.chat.id,
          _messages,
          accountId: _cacheAccountId,
        ),
      );
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 👥 ГРУППИРОВКА
  // ═══════════════════════════════════════════════════════════
  Future<void> _loadOlderMessages() async {
    if (_isLoadingFromServer ||
        _isLoadingOlder ||
        !_hasMoreMessages ||
        _messages.isEmpty) {
      return;
    }

    Message? firstServerMessage;
    for (final message in _messages) {
      if (!message.isTemp && message.id.isNotEmpty) {
        firstServerMessage = message;
        break;
      }
    }
    if (firstServerMessage == null) return;

    final beforeMaxExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 0.0;
    final beforeOffset = _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;

    setState(() => _isLoadingOlder = true);
    try {
      final older = await _chatService
          .getMessages(
            widget.chat.id,
            limit: _messagePageSize,
            before: firstServerMessage.id,
            currentUserId: _currentUserId,
          )
          .timeout(_foregroundSyncTimeout, onTimeout: () => const <Message>[]);
      if (!mounted) return;

      final existing = _messageIds.toSet();
      final olderCandidates = older
          .map(_fixIsMe)
          .where((m) => m.id.isNotEmpty && !existing.contains(m.id))
          .toList();
      final terminalFiltered =
          await MessageCacheService.filterOneTimeTombstonedMessages(
            widget.chat.id,
            olderCandidates,
            accountId: _cacheAccountId,
          );
      if (!mounted) return;
      final toPrepend = _filterOpenedViewOnceMessages(terminalFiltered)
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

      setState(() {
        _hasMoreMessages = older.length == _messagePageSize;
        if (toPrepend.isNotEmpty) {
          _messages = _applyGrouping([...toPrepend, ..._messages]);
          _messageIds.addAll(toPrepend.map((m) => m.id));
        }
      });

      if (toPrepend.isNotEmpty) {
        unawaited(
          MessageCacheService.saveMessages(
            widget.chat.id,
            _messages,
            accountId: _cacheAccountId,
          ),
        );
        unawaited(_markChannelMessagesViewed(toPrepend));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          final afterMaxExtent = _scrollController.position.maxScrollExtent;
          final delta = afterMaxExtent - beforeMaxExtent;
          final target = (beforeOffset + delta)
              .clamp(
                _scrollController.position.minScrollExtent,
                _scrollController.position.maxScrollExtent,
              )
              .toDouble();
          _scrollController.jumpTo(target);
        });
      }
    } catch (e) {
      debugPrint('older messages load failed: $e');
    } finally {
      if (mounted) setState(() => _isLoadingOlder = false);
    }
  }

  List<Message> _mergeMessagesForOfflineCache(
    List<Message> cached,
    List<Message> fresh,
  ) {
    final byId = <String, Message>{};

    for (final message in cached) {
      if (message.id.isEmpty || message.isTemp) continue;
      byId[message.id] = message.copyWith(isGrouped: false);
    }

    for (final message in fresh) {
      if (message.id.isEmpty || message.isTemp) continue;
      byId[message.id] = _mergeFreshMessage(
        byId[message.id],
        message.copyWith(isGrouped: false),
      );
    }

    return byId.values.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  }

  /// A foreground/cache refresh must not invalidate optimistic destinations.
  /// Media sends are intentionally independent from the text outbox, so the
  /// in-memory stable client identity is the only safe merge key here.
  List<Message> _preserveLocallyTrackedMessages(List<Message> replacement) {
    final result = replacement
        .map((message) => message.copyWith(isGrouped: false))
        .toList(growable: true);
    final ids = result.map((message) => message.id).toSet();
    final stableIds = result.map((message) => message.stableClientId).toSet();

    for (final message in _messages) {
      final localClientId = message.clientMessageId;
      final isLocallyTracked =
          message.isTemp ||
          (message.isMe && localClientId?.startsWith('temp_') == true) ||
          _uploadProgress.containsKey(message.id) ||
          _uploadProgress.containsKey(message.stableClientId);
      if (!isLocallyTracked) {
        continue;
      }
      if (MessageCacheService.isOneTimeMessageTombstoned(
        widget.chat.id,
        message.id,
        accountId: _cacheAccountId,
      )) {
        continue;
      }
      final existingIndex = result.indexWhere(
        (candidate) =>
            candidate.id == message.id ||
            candidate.stableClientId == message.stableClientId,
      );
      if (existingIndex != -1) {
        result[existingIndex] = _preserveOutgoingDeliveryState(
          result[existingIndex],
          message,
        );
        continue;
      }
      result.add(message.copyWith(isGrouped: false));
      ids.add(message.id);
      stableIds.add(message.stableClientId);
    }
    result.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return result;
  }

  String _viewOnceMediaKey(Message message, MessageAttachment attachment) {
    final source = attachment.url.isNotEmpty
        ? attachment.url
        : attachment.localPath ?? attachment.name ?? attachment.type;
    return '${message.id}|$source';
  }

  Message? _filterOpenedViewOnceMessage(Message message) {
    final oneTimeState = message.oneTimeRecordedNote?.state;
    if (MessageCacheService.isOneTimeMessageTombstoned(
          widget.chat.id,
          message.id,
          accountId: _cacheAccountId,
        ) ||
        _oneTimeDeletionCoordinator.wasRemoved(message.id) ||
        oneTimeState == OneTimeNoteState.consumed ||
        oneTimeState == OneTimeNoteState.deleting ||
        oneTimeState == OneTimeNoteState.deleted ||
        oneTimeState == OneTimeNoteState.revoked) {
      return null;
    }
    if (message.attachments.isEmpty || _openedViewOnceMediaKeys.isEmpty) {
      return message;
    }
    var changed = false;
    final attachments = <MessageAttachment>[];
    for (final attachment in message.attachments) {
      final opened =
          attachment.viewOnce &&
          _openedViewOnceMediaKeys.contains(
            _viewOnceMediaKey(message, attachment),
          );
      if (opened) {
        changed = true;
      } else {
        attachments.add(attachment);
      }
    }
    if (!changed) return message;
    // A legacy disappearing-media caption belongs to the protected payload.
    // Never leave it behind as an ordinary text message after consumption.
    if (message.isEphemeral) return null;
    if (attachments.isEmpty && message.text.trim().isEmpty) return null;
    return message.copyWith(attachments: attachments, isGrouped: false);
  }

  List<Message> _filterOpenedViewOnceMessages(List<Message> messages) {
    if (messages.isEmpty) return messages;
    final result = <Message>[];
    for (final message in messages) {
      final filtered = _filterOpenedViewOnceMessage(message);
      if (filtered != null) result.add(filtered);
    }
    return result;
  }

  Message _mergeFreshMessage(Message? cached, Message fresh) {
    if (cached == null) return fresh;

    final status =
        _messageStatusRank(cached.status) > _messageStatusRank(fresh.status)
        ? cached.status
        : fresh.status;
    if (fresh.attachments.isEmpty || cached.attachments.isEmpty) {
      return fresh.copyWith(status: status);
    }

    var changed = false;
    final attachments = <MessageAttachment>[];
    for (var i = 0; i < fresh.attachments.length; i++) {
      final next = _withCachedLocalPath(fresh.attachments[i], cached, i);
      if (!identical(next, fresh.attachments[i])) changed = true;
      attachments.add(next);
    }

    return fresh.copyWith(
      status: status,
      attachments: changed ? attachments : fresh.attachments,
    );
  }

  MessageAttachment _withCachedLocalPath(
    MessageAttachment fresh,
    Message cached,
    int index,
  ) {
    final currentPath = fresh.localPath;
    if (currentPath != null && currentPath.isNotEmpty) return fresh;

    MessageAttachment? cachedAttachment;
    if (index < cached.attachments.length &&
        _sameAttachment(cached.attachments[index], fresh)) {
      cachedAttachment = cached.attachments[index];
    } else {
      for (final candidate in cached.attachments) {
        if (_sameAttachment(candidate, fresh)) {
          cachedAttachment = candidate;
          break;
        }
      }
    }

    final cachedPath = cachedAttachment?.localPath;
    if (cachedPath == null || cachedPath.isEmpty) return fresh;
    return fresh.copyWith(localPath: cachedPath);
  }

  bool _sameAttachment(MessageAttachment a, MessageAttachment b) {
    if (a.url.isNotEmpty && b.url.isNotEmpty) return a.url == b.url;
    if (a.name != null && b.name != null && a.name == b.name) {
      return a.type == b.type && a.size == b.size;
    }
    return false;
  }

  int _messageStatusRank(MessageStatus status) {
    switch (status) {
      case MessageStatus.sending:
      case MessageStatus.error:
        return 0;
      case MessageStatus.sent:
        return 1;
      case MessageStatus.delivered:
        return 2;
      case MessageStatus.read:
        return 3;
    }
  }

  List<Message> _applyGrouping(List<Message> msgs) {
    if (msgs.isEmpty) return msgs;
    final result = <Message>[];
    for (var i = 0; i < msgs.length; i++) {
      final curr = msgs[i];
      final prev = i > 0 ? msgs[i - 1] : null;
      final grouped =
          prev != null &&
          prev.senderId == curr.senderId &&
          curr.timestamp.difference(prev.timestamp).inMinutes < 2;
      result.add(curr.copyWith(isGrouped: grouped));
    }
    return result;
  }

  // ═══════════════════════════════════════════════════════════
  // 📡 WEBSOCKET
  // ═══════════════════════════════════════════════════════════
  // ═══════════════════════════════════════════════════════════
  // 📴 PENDING MESSAGES (offline queue)
  // ═══════════════════════════════════════════════════════════
  void _subscribeConnectionState() {
    _wsConnStateSub = WebSocketService.connectionStateStream.listen((state) {
      if (mounted && _wsConnectionState != state) {
        setState(() {
          _wsConnectionState = state;
          if (state != WsConnectionState.connected) {
            _isPeerOnline = false;
          }
        });
      }
      if (state == WsConnectionState.connected && mounted) {
        _processPendingMessages();
      }
    });
  }

  void _startPendingRetryLoop() {
    _pendingRetryTimer?.cancel();
    unawaited(_processPendingMessages());
    _pendingRetryTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      unawaited(_processPendingMessages());
    });
  }

  /// Загружает неотправленные сообщения из очереди и, если есть связь, отправляет их.
  Future<void> _processPendingMessages() async {
    if (_processingPendingMessages) return;
    _processingPendingMessages = true;
    try {
      final pending = await PendingMessagesQueue.getPending(
        widget.chat.id,
        accountId: _cacheAccountId,
      );
      if (pending.isEmpty || !mounted || !_isCacheAccountActive) return;

      // Добавляем в UI те, которых ещё нет (после перезапуска приложения)
      final toAdd = <Message>[];
      for (final pm in pending) {
        if (!_messageIds.contains(pm.tempId)) {
          toAdd.add(
            Message(
              id: pm.tempId,
              clientMessageId: pm.tempId,
              chatId: widget.chat.id,
              text: pm.text,
              senderId: _currentUserId,
              timestamp: DateTime.fromMillisecondsSinceEpoch(pm.queuedAt),
              isMe: true,
              status: _messageStatusForPending(pm),
              replyMetadata: pm.replyMetadata,
              replyToId: pm.replyToId,
            ),
          );
          _messageIds.add(pm.tempId);
        } else {
          final idx = _messages.indexWhere((m) => m.id == pm.tempId);
          final status = _messageStatusForPending(pm);
          if (idx != -1 && _messages[idx].status != status && mounted) {
            setState(() {
              _messages[idx] = _messages[idx].copyWith(status: status);
            });
          }
        }
      }
      if (toAdd.isNotEmpty && mounted) {
        setState(() {
          _messages = _applyGrouping([..._messages, ...toAdd]);
        });
      }

      // Отправляем по одному
      for (final pm in pending) {
        if (!mounted) return;
        if (!PendingMessagesQueue.shouldRetry(pm)) continue;
        await PendingMessagesQueue.update(
          pm.copyWith(
            status: PendingStatus.sending,
            lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
          ),
          accountId: _cacheAccountId,
        );
        // Сбрасываем статус на sending если был error
        final idx = _messages.indexWhere((m) => m.id == pm.tempId);
        if (idx != -1 &&
            _messages[idx].status != MessageStatus.sending &&
            mounted) {
          setState(() {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.sending,
            );
          });
        }
        await _sendViaHttp(
          pm.tempId,
          pm.text,
          replyToId: pm.replyToId,
          replyMetadata: pm.replyMetadata,
          composerDocument: pm.composerDocument,
          pendingMessage: pm,
        );
      }
    } finally {
      _processingPendingMessages = false;
    }
  }

  MessageStatus _messageStatusForPending(PendingMessage pending) {
    if (pending.status == PendingStatus.failed &&
        !PendingMessagesQueue.shouldRetry(pending)) {
      return MessageStatus.error;
    }
    return MessageStatus.sending;
  }

  void _subscribeWebSocket() {
    _wsSub = WebSocketService.messagesStream.listen((data) {
      if (!mounted) return;
      final event = data['event']?.toString() ?? '';
      final cid = _extractChatId(data);
      final tid = widget.chat.id;

      debugPrint('📨 WS → event="$event" cid="$cid" tid="$tid"');

      final isForThisChat = cid == tid || (cid.isEmpty && event == 'message');
      unawaited(_forwardBrowserWorkspaceRealtime(data));

      switch (event) {
        case 'sync_required':
          unawaited(_loadMessages());
        case 'message':
          if (isForThisChat) _handleIncomingMessage(data);
        case 'message_sent':
          if (isForThisChat) _handleMessageSent(data);
        case 'message_delivered':
          if (isForThisChat) _handleDelivered(data);
        case 'read':
        case 'chat_read':
          if (isForThisChat &&
              data['local'] != true &&
              data['user_id']?.toString() != _currentUserId) {
            _handleRead(data);
          }
        case 'message_read_summary_updated':
        case 'group_read_receipt_added':
          if (isForThisChat) _handleGroupReadReceiptRealtime(data);
        case 'one_time_note_available':
        case 'one_time_note_claimed':
        case 'one_time_note_playback_started':
        case 'one_time_note_consumed':
        case 'one_time_note_deleted':
          if (isForThisChat) _handleOneTimeNoteRealtime(data);
        case 'message_edited':
          if (isForThisChat) _handleEdited(data);
        case 'message_deleted':
          if (isForThisChat) _handleDeleted(data);
        case 'media_access_revoked':
          if (isForThisChat) _handleMediaAccessRevoked(data);
        case 'message_pinned':
        case 'message_unpinned':
          if (isForThisChat) _handlePinned(data);
        case 'reaction':
        case 'reaction_update':
          if (isForThisChat) _handleReaction(data);
        case 'thread_reply_added':
        case 'thread_reply_edited':
        case 'thread_reply_deleted':
        case 'thread_summary_updated':
        case 'thread_read_updated':
        case 'thread_following_updated':
        case 'thread_notification_updated':
          if (isForThisChat) _handleThreadRealtimeEvent(data);
        case 'typing':
          if (isForThisChat && data['user_id']?.toString() != _currentUserId) {
            _handleTyping(data);
          }
        case 'online_status':
          _handleOnlineStatus(data);
      }
    });
  }

  String _extractChatId(Map<String, dynamic> data) {
    return data['chat_id']?.toString() ??
        data['chatId']?.toString() ??
        data['conversation_id']?.toString() ??
        data['room_id']?.toString() ??
        (data['message'] as Map<String, dynamic>?)?['chat_id']?.toString() ??
        (data['data'] as Map<String, dynamic>?)?['chat_id']?.toString() ??
        '';
  }

  String? _extractClientMessageId(Map<String, dynamic> data) {
    String? from(Map<dynamic, dynamic>? value) {
      if (value == null) return null;
      for (final key in const [
        'client_message_id',
        'clientMessageId',
        'client_temp_id',
        'clientTempId',
        'temp_id',
        'tempId',
      ]) {
        final candidate = value[key]?.toString().trim();
        if (candidate != null && candidate.isNotEmpty) return candidate;
      }
      return null;
    }

    return from(data) ??
        from(data['message'] as Map<dynamic, dynamic>?) ??
        from(data['data'] as Map<dynamic, dynamic>?);
  }

  void _handleThreadRealtimeEvent(Map<String, dynamic> envelope) {
    final nested = envelope['data'];
    final payload = <String, dynamic>{
      ...envelope,
      if (nested is Map)
        for (final entry in nested.entries) entry.key.toString(): entry.value,
      'event':
          envelope['event']?.toString() ??
          (nested is Map ? nested['event']?.toString() : null),
      'chat_id': _extractChatId(envelope),
    };
    late final ThreadRealtimeEvent event;
    try {
      event = ThreadRealtimeEvent.fromJson(payload);
    } on FormatException catch (error) {
      debugPrint('Ignoring malformed thread event: ${error.message}');
      return;
    }
    if (event.chatId != widget.chat.id) return;
    if (event.accountId?.isNotEmpty == true &&
        event.accountId != _cacheAccountId) {
      return;
    }
    final eventId = event.eventId;
    if (eventId != null && !_threadRealtimeEventIds.add(eventId)) return;
    if (eventId != null) {
      _threadRealtimeEventOrder.add(eventId);
      if (_threadRealtimeEventOrder.length > 256) {
        _threadRealtimeEventIds.remove(_threadRealtimeEventOrder.removeAt(0));
      }
    }
    final knownVersion = _threadRealtimeVersions[event.rootMessageId] ?? 0;
    if (event.version > 0 && event.version <= knownVersion) return;
    if (event.version > 0) {
      _threadRealtimeVersions[event.rootMessageId] = event.version;
    }

    Message? decodedMessage;
    final messagePayload = event.messagePayload;
    if (messagePayload != null) {
      try {
        decodedMessage = _fixIsMe(
          Message.fromJson(messagePayload, currentUserId: _currentUserId),
        );
      } on Object {
        // Summary reconciliation must still proceed if a newer message body is
        // not understood by this client.
      }
    }
    _activeThreadControllers[event.rootMessageId]?.applyRealtimeEvent(
      event,
      decodedMessage: decodedMessage,
    );

    final rawServerSummary = event.summary;
    final serverSummary =
        rawServerSummary == null || rawServerSummary.version >= event.version
        ? rawServerSummary
        : rawServerSummary.copyWith(version: event.version);
    if (serverSummary != null) {
      _setRootThreadSummary(event.rootMessageId, serverSummary);
      return;
    }
    final root = _findMessageById(event.rootMessageId);
    final current =
        root?.threadSummary ?? MessageThreadSummary.empty(event.rootMessageId);
    switch (event.type) {
      case ThreadRealtimeEventType.replyAdded:
        if (decodedMessage == null ||
            current.latestReplyMessageId == decodedMessage.id) {
          return;
        }
        final participants = <String>[
          ...current.participantIds,
          if (decodedMessage.senderId.isNotEmpty) decodedMessage.senderId,
        ];
        _setRootThreadSummary(
          event.rootMessageId,
          current.copyWith(
            replyCount: current.replyCount + 1,
            unreadReplyCount: decodedMessage.isMe
                ? current.unreadReplyCount
                : current.unreadReplyCount + 1,
            participantIds: participants,
            latestReplyMessageId: decodedMessage.id,
            latestReplyAt: decodedMessage.timestamp,
            version: event.version > current.version
                ? event.version
                : current.version,
          ),
        );
      case ThreadRealtimeEventType.replyDeleted:
        if (current.replyCount == 0) return;
        final nextCount = current.replyCount - 1;
        final nextUnread = math.min(current.unreadReplyCount, nextCount);
        _setRootThreadSummary(
          event.rootMessageId,
          nextCount == 0
              ? null
              : current.copyWith(
                  replyCount: nextCount,
                  unreadReplyCount: nextUnread,
                  mentionUnreadCount: math.min(
                    current.mentionUnreadCount,
                    nextUnread,
                  ),
                  latestReplyMessageId:
                      event.messageId == current.latestReplyMessageId
                      ? null
                      : current.latestReplyMessageId,
                  latestReplyAt: event.messageId == current.latestReplyMessageId
                      ? null
                      : current.latestReplyAt,
                  version: event.version > current.version
                      ? event.version
                      : current.version,
                ),
        );
      case ThreadRealtimeEventType.followingUpdated:
        if (event.following != null) {
          _setRootThreadSummary(
            event.rootMessageId,
            current.copyWith(
              followed: event.following,
              version: event.version > current.version
                  ? event.version
                  : current.version,
            ),
          );
        }
      case ThreadRealtimeEventType.notificationUpdated:
        if (event.muted != null) {
          _setRootThreadSummary(
            event.rootMessageId,
            current.copyWith(
              muted: event.muted,
              version: event.version > current.version
                  ? event.version
                  : current.version,
            ),
          );
        }
      case ThreadRealtimeEventType.replyEdited:
      case ThreadRealtimeEventType.summaryUpdated:
      case ThreadRealtimeEventType.readUpdated:
        return;
    }
  }

  // ─────────────────────────────────────────────
  // 📩 Входящее сообщение
  // ─────────────────────────────────────────────
  void _handleIncomingMessage(Map<String, dynamic> data) {
    final msgData = (data['message'] is Map<String, dynamic>)
        ? data['message'] as Map<String, dynamic>
        : data;
    var msg = _fixIsMe(
      Message.fromJson(msgData, currentUserId: _currentUserId),
    );
    final incomingClientId = _extractClientMessageId(data);
    if (incomingClientId != null) {
      msg = msg.copyWith(clientMessageId: incomingClientId);
    }
    final visibleMsg = _filterOpenedViewOnceMessage(msg);
    if (visibleMsg == null) return;
    _seedGroupReadReceiptSummaries(<Message>[visibleMsg]);

    if (visibleMsg.id.isEmpty) return;
    if (_messageIds.contains(visibleMsg.id)) {
      debugPrint('♻️ Дубликат id=${visibleMsg.id}');
      return;
    }

    if (visibleMsg.isMe) {
      var reconciled = visibleMsg;
      final clientId = visibleMsg.clientMessageId;
      var tempIdx = clientId == null
          ? -1
          : _messages.indexWhere((m) => m.stableClientId == clientId);
      // Compatibility fallback for older servers that do not echo the client
      // id. Restrict it to one candidate so rapid identical sends can never be
      // reconciled to an arbitrary destination.
      if (tempIdx == -1) {
        final candidates = <int>[];
        for (var index = 0; index < _messages.length; index++) {
          final message = _messages[index];
          if (message.isTemp &&
              message.text == visibleMsg.text &&
              message.senderId == _currentUserId) {
            candidates.add(index);
          }
        }
        if (candidates.length == 1) tempIdx = candidates.single;
      }
      if (tempIdx != -1) {
        if (!mounted) return;
        final localMessage = _messages[tempIdx];
        final stableClientId = localMessage.stableClientId;
        reconciled = _preserveOutgoingDeliveryState(
          visibleMsg.copyWith(
            status: MessageStatus.sent,
            clientMessageId: stableClientId,
          ),
          localMessage,
        );
        setState(() {
          _messageIds.remove(_messages[tempIdx].id);
          _messages[tempIdx] = reconciled;
          _messageIds.add(visibleMsg.id);
          _messages = _applyGrouping(_messages);
        });
      } else {
        // A message accepted just as the user cancels a local upload, or a
        // message sent from another device, must remain visible even though no
        // optimistic candidate is left to reconcile.
        setState(() {
          _messages = _applyGrouping(<Message>[..._messages, reconciled]);
          _messageIds.add(reconciled.id);
        });
      }
      unawaited(
        MessageCacheService.addMessage(
          widget.chat.id,
          reconciled,
          accountId: _cacheAccountId,
        ),
      );
      _persistChatPreviewFromMessage(reconciled, unreadCount: 0);
      unawaited(_autoDownloadMessageMedia(reconciled));
      return;
    }

    if (!mounted) return;
    setState(() {
      _messages = _applyGrouping([..._messages, visibleMsg]);
      _messageIds.add(visibleMsg.id);
    });
    if (!_showScrollToBottom) _scrollToBottom();
    unawaited(_markChannelMessagesViewed([visibleMsg]));
    unawaited(
      MessageCacheService.addMessage(
        widget.chat.id,
        visibleMsg,
        accountId: _cacheAccountId,
      ),
    );
    _persistChatPreviewFromMessage(visibleMsg);
    unawaited(_autoDownloadMessageMedia(visibleMsg));
    _scheduleReadViewportUpdate();
  }

  // ─────────────────────────────────────────────
  // ✅ Подтверждение отправки
  // ─────────────────────────────────────────────
  void _handleMessageSent(Map<String, dynamic> data) {
    final msgData = (data['message'] is Map<String, dynamic>)
        ? data['message'] as Map<String, dynamic>
        : data;
    var confirmed = _fixIsMe(
      Message.fromJson(msgData, currentUserId: _currentUserId),
    ).copyWith(status: MessageStatus.sent);
    final confirmedClientId = _extractClientMessageId(data);
    if (confirmedClientId != null) {
      confirmed = confirmed.copyWith(clientMessageId: confirmedClientId);
    }
    final visibleConfirmed = _filterOpenedViewOnceMessage(confirmed);
    if (visibleConfirmed == null) return;
    _seedGroupReadReceiptSummaries(<Message>[visibleConfirmed]);

    if (!mounted) return;
    var reconciled = visibleConfirmed;
    setState(() {
      final tempId = _extractClientMessageId(data);
      int idx = -1;
      if (tempId != null && tempId.isNotEmpty) {
        idx = _messages.indexWhere((m) => m.stableClientId == tempId);
      }
      if (idx == -1) {
        idx = _messages.indexWhere((m) => m.id == visibleConfirmed.id);
      }
      if (idx == -1) {
        final candidates = <int>[];
        for (var index = 0; index < _messages.length; index++) {
          final message = _messages[index];
          if (message.isTemp &&
              message.text == visibleConfirmed.text &&
              message.senderId == _currentUserId) {
            candidates.add(index);
          }
        }
        if (candidates.length == 1) idx = candidates.single;
      }
      if (idx != -1) {
        final localMessage = _messages[idx];
        final stableClientId = localMessage.stableClientId;
        _messageIds.remove(localMessage.id);
        reconciled = _preserveOutgoingDeliveryState(
          visibleConfirmed.copyWith(clientMessageId: stableClientId),
          localMessage,
        );
        _messages[idx] = reconciled;
        _messageIds.add(visibleConfirmed.id);
      } else if (!_messageIds.contains(visibleConfirmed.id)) {
        _messages.add(reconciled);
        _messageIds.add(visibleConfirmed.id);
      }
      _messages = _applyGrouping(_messages);
    });
    unawaited(
      MessageCacheService.addMessage(
        widget.chat.id,
        reconciled,
        accountId: _cacheAccountId,
      ),
    );
    _persistChatPreviewFromMessage(reconciled, unreadCount: 0);
    unawaited(_autoDownloadMessageMedia(reconciled));
  }

  void _persistChatPreviewFromMessage(Message message, {int? unreadCount}) {
    final preview = _chatPreviewForCache(message);
    if (preview.isEmpty) return;
    unawaited(
      ChatCacheService.updateChatPreview(
        widget.chat.id,
        lastMessage: preview,
        lastMessageTime: message.timestamp,
        unreadCount: unreadCount,
        accountId: _cacheAccountId,
      ),
    );
  }

  String _chatPreviewForCache(Message message) {
    if (message.isEphemeral) {
      if (message.isOneTimeVoice) {
        return _isRu
            ? 'Одноразовое голосовое сообщение'
            : 'One-time voice message';
      }
      if (message.isOneTimeVideoNote) {
        return _isRu ? 'Одноразовое видеосообщение' : 'One-time video message';
      }
      final presentation = chatEphemeralMediaPresentationFor(message);
      return presentation?.mediaType.wireName == 'video'
          ? (_isRu ? 'Исчезающее видео' : 'Disappearing video')
          : (_isRu ? 'Исчезающее фото' : 'Disappearing photo');
    }
    final text = message.text.trim();
    final storyReply = _storyReplyInfoForMessage(message);
    if (storyReply != null) {
      final replyText = storyReply.replyText.trim();
      if (replyText.isNotEmpty) return replyText;
      return _isRu ? 'Ответ на статус' : 'Status reply';
    }
    if (message.attachments.any(_isCallLikeAttachment)) {
      return _isRu ? '\u0417\u0432\u043e\u043d\u043e\u043a' : 'Call';
    }
    if (text.isNotEmpty && !_looksLikeVoiceOrAudioFileName(text)) return text;
    if (message.attachments.any(_isVoiceLikeAttachment) ||
        (message.isVoice && text.isEmpty)) {
      return _isRu ? 'Голосовое сообщение' : 'Voice message';
    }
    if (message.hasMedia) return _isRu ? 'Медиа' : 'Media';
    if (message.hasAttachments) return _isRu ? 'Вложение' : 'Attachment';
    return text;
  }

  Future<void> _autoDownloadMessagesMedia(List<Message> messages) async {
    final updated = await MediaDownloadService.instance.downloadMessagesMedia(
      messages,
    );
    if (!mounted || !_hasMediaLocalPathChanges(messages, updated)) return;
    final byId = {for (final message in updated) message.id: message};
    setState(() {
      _messages = _messages
          .map((message) => byId[message.id] ?? message)
          .toList(growable: false);
      _messages = _applyGrouping(_messages);
    });
    await MessageCacheService.saveMessages(
      widget.chat.id,
      _messages,
      accountId: _cacheAccountId,
    );
  }

  Future<void> _autoDownloadMessageMedia(Message message) async {
    final updated = await MediaDownloadService.instance.downloadMessageMedia(
      message,
    );
    if (!mounted || !_hasMediaLocalPathChanges([message], [updated])) return;
    setState(() {
      final idx = _messages.indexWhere((item) => item.id == updated.id);
      if (idx != -1) {
        _messages[idx] = updated;
        _messages = _applyGrouping(_messages);
      }
    });
    await MessageCacheService.updateMessage(
      widget.chat.id,
      updated,
      accountId: _cacheAccountId,
    );
  }

  bool _hasMediaLocalPathChanges(List<Message> before, List<Message> after) {
    if (before.length != after.length) return true;
    for (var i = 0; i < before.length; i++) {
      final a = before[i].attachments;
      final b = after[i].attachments;
      if (a.length != b.length) return true;
      for (var j = 0; j < a.length; j++) {
        if (a[j].localPath != b[j].localPath) return true;
      }
    }
    return false;
  }

  // ─────────────────────────────────────────────
  // 📬 Доставлено
  // ─────────────────────────────────────────────
  void _handleDelivered(Map<String, dynamic> data) {
    final msgId = data['message_id']?.toString() ?? data['id']?.toString();
    if (!mounted || msgId == null || msgId.isEmpty) return;
    String? stableClientId;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msgId);
      if (idx != -1 && _messages[idx].status != MessageStatus.read) {
        stableClientId = _messages[idx].stableClientId;
        _messages[idx] = _messages[idx].copyWith(
          status: MessageStatus.delivered,
        );
      }
    });
    if (stableClientId != null) {
      _sendTransitionCoordinator.markDelivered(stableClientId!);
      _sendTransitionCoordinator.forget(stableClientId!);
    }
    unawaited(
      MessageCacheService.updateStatus(
        widget.chat.id,
        msgId,
        MessageStatus.delivered,
        accountId: _cacheAccountId,
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 👁️ Прочитано
  // ─────────────────────────────────────────────
  void _handleRead(Map<String, dynamic> data) {
    final readMsgId = data['message_id']?.toString();
    if (!mounted || readMsgId == null || _messages.isEmpty) return;
    final readAt =
        DateTime.tryParse(data['read_at']?.toString() ?? '')?.toLocal() ??
        DateTime.now();
    final readIndex = _messages.indexWhere((m) => m.id == readMsgId);
    if (readIndex == -1) return;
    final readMsg = _messages[readIndex];
    final readClientIds = <String>[];
    setState(() {
      _messages = _messages.map((m) {
        if (m.isMe &&
            !m.timestamp.isAfter(readMsg.timestamp) &&
            m.status != MessageStatus.read) {
          readClientIds.add(m.stableClientId);
          return m.copyWith(status: MessageStatus.read, readAt: readAt);
        }
        return m;
      }).toList();
    });
    for (final clientId in readClientIds) {
      _sendTransitionCoordinator.markRead(clientId);
      _sendTransitionCoordinator.forget(clientId);
    }
  }

  // ─────────────────────────────────────────────
  // ✏️ Редактирование
  // ─────────────────────────────────────────────
  void _handleEdited(Map<String, dynamic> data) {
    final msgData = (data['message'] is Map<String, dynamic>)
        ? data['message'] as Map<String, dynamic>
        : data;
    final edited = _fixIsMe(
      Message.fromJson(msgData, currentUserId: _currentUserId),
    );
    final visibleEdited = _filterOpenedViewOnceMessage(edited);
    if (visibleEdited == null) return;
    if (!mounted) return;
    _setStatePreservingMessageViewport(() {
      final idx = _messages.indexWhere((m) => m.id == visibleEdited.id);
      if (idx != -1) _messages[idx] = visibleEdited;
    });
    unawaited(
      MessageCacheService.updateMessage(
        widget.chat.id,
        visibleEdited,
        accountId: _cacheAccountId,
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 🗑️ Удаление
  // ─────────────────────────────────────────────
  void _handleDeleted(Map<String, dynamic> data) {
    final deletedId = data['message_id']?.toString();
    if (!mounted || deletedId == null) return;
    // Closing an app-level video/PiP session is owned by the account-lifetime
    // realtime processor, which remains alive after this route is disposed.
    _invalidateTwitchSourceIfMatching(
      messageId: deletedId,
      reason: 'source_deleted',
    );
    _groupReadReceiptCoordinator.sourceDeleted(
      chatId: widget.chat.id,
      messageId: deletedId,
    );
    final existingIndex = _messages.indexWhere((m) => m.id == deletedId);
    final existing = existingIndex < 0 ? null : _messages[existingIndex];
    if (existing?.hasOneTimeRecordedNoteEnvelope == true) {
      final rawVersion =
          data['version'] ??
          (data['data'] is Map ? (data['data'] as Map)['version'] : null);
      final version = rawVersion is num
          ? rawVersion.toInt()
          : int.tryParse(rawVersion?.toString() ?? '') ??
                ((existing?.oneTimeRecordedNote?.version ?? 0) + 1);
      unawaited(
        _processOneTimeDeletion(
          OneTimeNoteDeletionEvent(
            messageId: deletedId,
            state: OneTimeNoteState.deleted,
            version: math.max(1, version),
          ),
        ),
      );
      return;
    }
    final preserveThread = existing?.threadSummary?.isVisible == true;
    Message? placeholder;
    _setStatePreservingMessageViewport(() {
      if (preserveThread && existing != null) {
        placeholder = existing.copyWith(
          text: _isRu
              ? 'Исходное сообщение удалено'
              : 'Original message deleted',
          attachments: const <MessageAttachment>[],
          mediaCaption: null,
          ephemeralMedia: null,
          ephemeralPolicy: null,
          hasEphemeralEnvelope: false,
          status: MessageStatus.sent,
        );
        _messages[existingIndex] = placeholder!;
      } else {
        _messages.removeWhere((m) => m.id == deletedId);
        _messageIds.remove(deletedId);
      }
      _messages = _applyGrouping(_messages);
    });
    if (placeholder != null) {
      unawaited(
        MessageCacheService.updateMessage(
          widget.chat.id,
          placeholder!,
          accountId: _cacheAccountId,
        ),
      );
      return;
    }
    if (existing != null) {
      _sendTransitionCoordinator.forget(existing.stableClientId);
      _mediaRetryActions.remove(existing.stableClientId);
    }
    unawaited(
      MessageCacheService.removeMessage(
        widget.chat.id,
        deletedId,
        accountId: _cacheAccountId,
      ),
    );
  }

  void _handleMediaAccessRevoked(Map<String, dynamic> data) {
    final messageId = data['message_id']?.toString();
    if (messageId != null && messageId.isNotEmpty) {
      _invalidateTwitchSourceIfMatching(
        messageId: messageId,
        reason: data['reason']?.toString() ?? 'media_access_revoked',
      );
    }
    if (messageId != null) {
      final oneTimeMessage = _findMessageById(messageId);
      if (oneTimeMessage?.hasOneTimeRecordedNoteEnvelope == true) {
        final note = oneTimeMessage?.oneTimeRecordedNote;
        final rawVersion = data['version'];
        final version = rawVersion is num
            ? rawVersion.toInt()
            : int.tryParse(rawVersion?.toString() ?? '') ??
                  ((note?.version ?? 0) + 1);
        unawaited(
          _processOneTimeDeletion(
            OneTimeNoteDeletionEvent(
              messageId: messageId,
              state: OneTimeNoteState.revoked,
              version: math.max(1, version),
            ),
          ),
        );
        return;
      }
    }
    // Regular-video/PiP revocation is owned by the account-lifetime realtime
    // processor. This route keeps only source-specific presentation work so an
    // open ChatScreen cannot issue a second native revoke for the same event.
  }

  void _invalidateTwitchSourceIfMatching({
    required String messageId,
    required String reason,
  }) {
    final source = TwitchStreamCoordinator.instance.session?.sourceContext;
    if (source?.kind != TwitchSourceKind.chatMessage ||
        source?.primaryId != widget.chat.id ||
        source?.secondaryId != messageId) {
      return;
    }
    unawaited(
      TwitchStreamCoordinator.instance.markSourceUnavailable(code: reason),
    );
  }

  OneTimeRecordedNoteHostBinding? get _oneTimeNoteBinding =>
      OneTimeRecordedNoteHost.instance.bindingFor(_cacheAccountId);

  Future<void> _loadOneTimeOnboardingFlag() async {
    final preferences = await UserScopedPrefs.instance();
    final seen = preferences.getBool(_oneTimeOnboardingPrefsKey) ?? false;
    if (mounted) setState(() => _oneTimeOnboardingSeen = seen);
  }

  void _showOneTimeTooltip(String message) {
    if (!mounted) return;
    setState(() {
      _oneTimeTooltipMessage = message;
      _oneTimeTooltipVisible = true;
    });
  }

  Future<void> _dismissOneTimeTooltip({bool remember = true}) async {
    if (mounted) {
      setState(() {
        _oneTimeTooltipVisible = false;
        _oneTimeTooltipMessage = null;
        if (remember) _oneTimeOnboardingSeen = true;
      });
    }
    if (remember) {
      final preferences = await UserScopedPrefs.instance();
      await preferences.setBool(_oneTimeOnboardingPrefsKey, true);
    }
  }

  Future<void> _stopOneTimePlaybackForDeletion(String messageId) async {
    final coordinator = _activeOneTimeCoordinator;
    if (coordinator?.messageId == messageId) {
      await coordinator!.handleSecurityPolicyViolation();
    }
  }

  Future<void> _releaseOneTimeResourcesForDeletion(String messageId) async {
    final coordinator = _activeOneTimeCoordinator;
    if (coordinator?.messageId == messageId) {
      _activeOneTimeCoordinator = null;
    }
    final activity = _activeOneTimeActivity;
    if (activity?.messageId == messageId) {
      _activeOneTimeActivity = null;
      await MediaSessionCoordinator.instance.release(activity!);
    }
  }

  Future<void> _runOneTimeCompactDissolve(String messageId) async {
    if (!mounted || !_messages.any((message) => message.id == messageId)) {
      return;
    }
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = reduceMotion
        ? NexusMotionTokens.reduceMotion
        : const Duration(milliseconds: 420);
    // One state change mounts a bubble-local tween. Rebuilding the entire chat
    // at seven coarse progress steps made the dissolve visibly stair-step and
    // spent frame budget on unrelated rows.
    setState(() => _oneTimeDissolveProgress[messageId] = 1);
    await Future<void>.delayed(duration + const Duration(milliseconds: 20));
  }

  Future<void> _removeOneTimeMessageFromStore(String messageId) async {
    if (mounted) {
      _setStatePreservingMessageViewport(() {
        _messages.removeWhere((message) => message.id == messageId);
        _messageIds.remove(messageId);
        _messageKeys.remove(messageId);
        _messageVisualKeys.remove(messageId);
        _oneTimeDissolveProgress.remove(messageId);
        _messages = _applyGrouping(_messages);
      });
    }
    await MessageCacheService.removeMessage(
      widget.chat.id,
      messageId,
      accountId: _cacheAccountId,
    );
    if (mounted) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          _isRu ? 'Одноразовое сообщение удалено' : 'One-time message deleted',
          TextDirection.ltr,
        ),
      );
    }
  }

  Future<OneTimeDeletionDisposition> _processOneTimeDeletion(
    OneTimeNoteDeletionEvent event,
  ) async {
    // Installs the volatile cache guard synchronously before either the visual
    // deletion or any pending debounced history/cache write can complete.
    final tombstone = MessageCacheService.tombstoneOneTimeMessage(
      widget.chat.id,
      event.messageId,
      version: event.version,
      accountId: _cacheAccountId,
    );
    try {
      return await _oneTimeDeletionCoordinator.process(event);
    } finally {
      await tombstone;
    }
  }

  void _handleOneTimeNoteRealtime(Map<String, dynamic> envelope) {
    OneTimeNoteRealtimeEvent? event;
    try {
      event = OneTimeRecordedNoteBoundary.parseRealtimeEvent(envelope);
    } on Object catch (error) {
      debugPrint('Ignoring malformed one-time event: $error');
      return;
    }
    if (event == null) return;
    final target = _findMessageById(event.messageId);
    final currentNote = target?.oneTimeRecordedNote;
    if (currentNote != null && event.version < currentNote.version) return;
    if (currentNote != null && event.version == currentNote.version) {
      final currentIsTerminal =
          currentNote.state == OneTimeNoteState.consumed ||
          currentNote.state == OneTimeNoteState.deleting ||
          currentNote.state == OneTimeNoteState.deleted ||
          currentNote.state == OneTimeNoteState.revoked;
      if (event.deletionEvent != null && !currentIsTerminal) return;
    }
    if (currentNote != null && event.version > currentNote.version && mounted) {
      final nextState = switch (event.type) {
        OneTimeNoteRealtimeEventType.available => OneTimeNoteState.available,
        OneTimeNoteRealtimeEventType.claimed => OneTimeNoteState.claimed,
        OneTimeNoteRealtimeEventType.playbackStarted =>
          OneTimeNoteState.playing,
        OneTimeNoteRealtimeEventType.consumed => OneTimeNoteState.consumed,
        OneTimeNoteRealtimeEventType.deleted => OneTimeNoteState.deleted,
        OneTimeNoteRealtimeEventType.accessRevoked => OneTimeNoteState.revoked,
      };
      final updated = target!.copyWith(
        oneTimeRecordedNote: currentNote.copyWith(
          state: nextState,
          version: event.version,
        ),
      );
      setState(() {
        final index = _messages.indexWhere(
          (message) => message.id == target.id,
        );
        if (index >= 0) _messages[index] = updated;
      });
      unawaited(
        MessageCacheService.updateMessage(
          widget.chat.id,
          updated,
          accountId: _cacheAccountId,
        ),
      );
    }
    final deletion = event.deletionEvent;
    if (deletion != null) {
      unawaited(_processOneTimeDeletion(deletion));
    }
  }

  // ─────────────────────────────────────────────
  // 📌 Закрепление
  // ─────────────────────────────────────────────
  void _handlePinned(Map<String, dynamic> data) {
    final msgId = data['message_id']?.toString() ?? data['id']?.toString();
    if (!mounted || msgId == null || msgId.isEmpty) return;
    final pinned =
        data['is_pinned'] == true || data['event'] == 'message_pinned';
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msgId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(isPinned: pinned);
      }
    });
    final idx = _messages.indexWhere((m) => m.id == msgId);
    if (idx != -1) {
      unawaited(
        MessageCacheService.updateMessage(
          widget.chat.id,
          _messages[idx],
          accountId: _cacheAccountId,
        ),
      );
    }
  }

  // ─────────────────────────────────────────────
  // 😀 Реакция
  // ─────────────────────────────────────────────
  void _handleReaction(Map<String, dynamic> data) {
    final msgId = data['message_id']?.toString() ?? data['id']?.toString();
    if (!mounted || msgId == null || msgId.isEmpty) return;
    // Сервер шлёт массив актуальных реакций. Если поле пустое или
    // отсутствует — считаем что у сообщения реакций больше нет.
    final raw = data['reactions'];
    final list = (raw is List) ? raw : const <dynamic>[];
    final reactions = list
        .whereType<Map<String, dynamic>>()
        .map(MessageReaction.fromJson)
        .map((r) => r.copyWith(isMine: r.userIds.contains(_currentUserId)))
        .toList();
    debugPrint(
      '😀 reaction_update: msg=${msgId.substring(0, 8)} '
      'count=${reactions.length} '
      '${reactions.map((r) => "${r.emoji}×${r.count}").join(",")}',
    );
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msgId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(reactions: reactions);
      }
    });
    unawaited(
      MessageCacheService.updateReactions(
        widget.chat.id,
        msgId,
        reactions,
        accountId: _cacheAccountId,
      ),
    );
  }

  // ─────────────────────────────────────────────
  // ⌨️ Печатает
  // ─────────────────────────────────────────────
  void _handleTyping(Map<String, dynamic> data) {
    final isTyping = data['is_typing'] == true;
    if (!mounted) return;
    setState(() => _peerIsTyping = isTyping);
    _typingTimer?.cancel();
    if (isTyping) {
      _typingTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _peerIsTyping = false);
      });
    }
  }

  // ─────────────────────────────────────────────
  // 🟢 Онлайн статус
  // ─────────────────────────────────────────────
  void _handleOnlineStatus(Map<String, dynamic> data) {
    final targetId = data['user_id']?.toString();
    if (targetId != _getPeerId() || !mounted) return;
    setState(() {
      _isPeerOnline = data['is_online'] == true;
      _peerLastSeen = data['last_seen']?.toString();
    });
  }

  Message _fixIsMe(Message m) {
    if (_currentUserId.isEmpty || m.senderId.isEmpty) return m;
    final should = m.senderId == _currentUserId;
    return should == m.isMe ? m : m.copyWith(isMe: should);
  }

  Message? _findMessageById(String id) {
    for (final message in _messages) {
      if (message.id == id) return message;
    }
    return null;
  }

  Rect? _messageListViewportRect() {
    final renderObject = _messageListViewportKey.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    try {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    } on Object {
      return null;
    }
  }

  double? _messageViewportOffset(String messageId) {
    final viewport = _messageListViewportRect();
    final renderObject = _messageKeys[messageId]?.currentContext
        ?.findRenderObject();
    if (viewport == null ||
        renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    try {
      return renderObject.localToGlobal(Offset.zero).dy - viewport.top;
    } on Object {
      return null;
    }
  }

  Iterable<ChatViewportAnchor> _captureVisibleMessageAnchors() sync* {
    final viewport = _messageListViewportRect();
    if (viewport == null) return;
    final visible = <ChatViewportAnchor>[];
    for (final entry in _messageKeys.entries) {
      final renderObject = entry.value.currentContext?.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        continue;
      }
      try {
        final rect =
            renderObject.localToGlobal(Offset.zero) & renderObject.size;
        if (rect.bottom <= viewport.top || rect.top >= viewport.bottom) {
          continue;
        }
        visible.add(
          ChatViewportAnchor(
            id: entry.key,
            viewportOffset: rect.top - viewport.top,
          ),
        );
      } on Object {
        // A sliver may detach between currentContext and measurement.
      }
    }
    visible.sort(
      (left, right) => left.viewportOffset.compareTo(right.viewportOffset),
    );
    yield* visible.take(8);
  }

  /// Applies a row mutation without moving the logical message currently
  /// under the user's viewport. This is shared by edited captions/text,
  /// thread-summary reflow and disappearing-bubble collapse.
  void _setStatePreservingMessageViewport(VoidCallback mutation) {
    if (!mounted) return;
    unawaited(
      _chatScrollCoordinator.preserveLayout(
        captureAnchors: _captureVisibleMessageAnchors,
        resolveViewportOffset: _messageViewportOffset,
        mutate: () {
          if (mounted) setState(mutation);
        },
      ),
    );
  }

  Future<void> _insertMessageNavigationContext(
    ThreadMessageContextPage<Message> page,
  ) async {
    if (!mounted) return;
    final byId = <String, Message>{
      for (final message in _messages) message.id: message,
    };
    for (final raw in page.messages) {
      final message = _fixIsMe(raw);
      if (message.id.isEmpty) continue;
      byId[message.id] = _mergeFreshMessage(byId[message.id], message);
    }
    final merged = byId.values.toList(growable: false)
      ..sort((a, b) {
        final byDate = a.timestamp.compareTo(b.timestamp);
        if (byDate != 0) return byDate;
        final sequenceA = a.serverSequence;
        final sequenceB = b.serverSequence;
        if (sequenceA != null && sequenceB != null) {
          return sequenceA.compareTo(sequenceB);
        }
        return a.id.compareTo(b.id);
      });
    setState(() {
      _messages = _applyGrouping(merged);
      _messageIds
        ..clear()
        ..addAll(_messages.map((message) => message.id));
    });
    await MessageCacheService.saveMessages(
      widget.chat.id,
      _messages.where((message) => !message.isTemp).toList(growable: false),
      accountId: _cacheAccountId,
    );
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _revealLoadedMessage(String messageId) async {
    if (!mounted) return;
    BuildContext? targetContext = _messageKeys[messageId]?.currentContext;
    if (targetContext == null && _scrollController.hasClients) {
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index >= 0) {
        final position = _scrollController.position;
        final fraction = _messages.length <= 1
            ? 0.0
            : index / (_messages.length - 1);
        final estimate =
            position.minScrollExtent +
            (position.maxScrollExtent - position.minScrollExtent) * fraction;
        await _scrollController.animateTo(
          estimate.clamp(position.minScrollExtent, position.maxScrollExtent),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
        await WidgetsBinding.instance.endOfFrame;
        targetContext = _messageKeys[messageId]?.currentContext;
      }
    }
    if (targetContext == null) {
      throw StateError('Message context is not renderable');
    }
    await HapticFeedback.selectionClick();
    if (!mounted || !targetContext.mounted) return;
    await Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: 0.4,
    );
  }

  Future<void> _navigateToReference(MessageReference reference) async {
    if (!mounted) return;
    if (reference.sourceChatId != widget.chat.id) {
      final sourceChat = await _chatService.getChat(reference.sourceChatId);
      if (!mounted) return;
      if (sourceChat == null) {
        _showSnackBar(
          _isRu ? 'Исходный чат недоступен' : 'Source chat is unavailable',
        );
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            chat: sourceChat,
            initialMessageId: reference.sourceMessageId,
            initialThreadRootMessageId: reference.sourceThreadId,
          ),
        ),
      );
      return;
    }
    final coordinator = _messageNavigationCoordinator;
    if (coordinator == null) {
      await _scrollToMessage(reference.sourceMessageId);
      return;
    }
    try {
      await coordinator.navigateToReference(reference);
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _isRu
              ? 'Исходное сообщение недоступно'
              : 'Source message is unavailable',
        );
      }
    }
  }

  Message _preserveReplyPreview(Message sent, Message? tempMessage) {
    final fallbackMetadata = tempMessage?.replyMetadata;
    final fallbackReply = tempMessage?.replyTo;
    if (sent.replyMetadata != null &&
        (sent.replyTo != null || fallbackReply == null) &&
        (sent.composerDocument != null ||
            tempMessage?.composerDocument == null)) {
      return sent;
    }
    return sent.copyWith(
      replyMetadata: sent.replyMetadata ?? fallbackMetadata,
      composerDocument: sent.composerDocument ?? tempMessage?.composerDocument,
      replyToId: sent.replyToId ?? tempMessage?.replyToId,
      replyTo: sent.replyTo ?? fallbackReply,
    );
  }

  Message _preserveOutgoingDeliveryState(Message server, Message? local) {
    if (local == null) return server;
    final status =
        _messageStatusRank(local.status) > _messageStatusRank(server.status)
        ? local.status
        : server.status;
    return server.copyWith(
      clientMessageId: server.clientMessageId ?? local.clientMessageId,
      status: status,
      readAt: local.readAt ?? server.readAt,
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 📤 SEND
  // ═══════════════════════════════════════════════════════════
  String get _textSendTransitionSourceId =>
      'chat:${widget.chat.id}:composer:text';

  MessageTransitionContent _transitionContentForText(
    String text, {
    required bool hasReply,
  }) {
    if (hasReply) return MessageTransitionContent.mixed;
    if (RegExp(r'https?://\S+', caseSensitive: false).hasMatch(text)) {
      return MessageTransitionContent.linkPreview;
    }
    final hasLettersOrDigits = RegExp(r'[A-Za-zА-Яа-яЁё0-9]').hasMatch(text);
    final visibleRunes = text.runes.where(
      (rune) =>
          rune != 0x20 && rune != 0x0A && rune != 0xFE0F && rune != 0x200D,
    );
    if (!hasLettersOrDigits && visibleRunes.length <= 12) {
      return MessageTransitionContent.largeEmoji;
    }
    return MessageTransitionContent.text;
  }

  void _sendOrEditMessage() {
    final text = _controller.text.trim();
    if (_editingMessage != null) {
      unawaited(_submitEdit(text));
      return;
    }
    if (text.isEmpty && _composerDocument.references.isEmpty) return;
    if (!_canSendMessages) return;
    unawaited(_sendMessage(text));
  }

  Future<void> _sendMessage(String text, {bool sendSilently = false}) async {
    if (_isSending || !_canSendMessages) return;
    if (!_ensureSecretChatSendingReady()) return;
    _isSending = true;
    _myTypingTimer?.cancel();
    WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: false);

    final now = DateTime.now();
    final tempId = 'temp_${now.microsecondsSinceEpoch}';
    _composerSendLockId = tempId;
    final composerDocument = _composerDocumentFor(text);
    final structuredReferences = composerDocument.references;
    final replyReference =
        _replyReference ??
        (structuredReferences.isEmpty ? null : structuredReferences.last);
    final replyMetadata = replyReference == null
        ? null
        : ReplyMetadata.replyingTo(source: replyReference);
    final reply = _replyingMessage;
    final composerTextAtSend = _controller.text;
    final pending = PendingMessage(
      chatId: widget.chat.id,
      tempId: tempId,
      text: text,
      replyToId: reply?.id,
      replyMetadata: replyMetadata,
      composerDocument: composerDocument,
      sendSilently: sendSilently,
      queuedAt: now.millisecondsSinceEpoch,
      lastAttemptAt: now.millisecondsSinceEpoch,
      status: PendingStatus.sending,
    );
    await PendingMessagesQueue.enqueue(pending, accountId: _cacheAccountId);
    if (!mounted) {
      _releaseComposerSendLock(tempId);
      return;
    }

    final tempMsg = Message(
      id: tempId,
      clientMessageId: tempId,
      chatId: widget.chat.id,
      text: text,
      senderId: _currentUserId,
      timestamp: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
      sendSilently: sendSilently,
      replyMetadata: replyMetadata,
      composerDocument: composerDocument,
      replyToId: reply?.id,
      replyTo: reply != null
          ? MessageReply(
              messageId: reply.id,
              senderName: reply.senderName,
              text: reply.text,
              attachmentType: _replyAttachmentTypeForMessage(reply),
            )
          : null,
    );

    var destinationInserted = false;

    Future<void> reserveDestination() async {
      if (destinationInserted) return;
      destinationInserted = true;
      if (!mounted) {
        _releaseComposerSendLock(tempId);
        return;
      }
      setState(() {
        _messages = _applyGrouping([..._messages, tempMsg]);
        _messageIds.add(tempId);
        _replyReference = null;
        _composerDocument = ComposerDocument();
      });
      _persistChatPreviewFromMessage(tempMsg, unreadCount: 0);
      _scrollToBottom();
    }

    Future<void> clearCapturedComposer() async {
      try {
        if (!mounted) return;
        final current = _controller.text;
        if (current == composerTextAtSend) {
          _controller.clear();
          _clearDraft();
          setState(() {});
        } else if (composerTextAtSend.isNotEmpty &&
            current.startsWith(composerTextAtSend)) {
          // Preserve characters typed during the short geometry preparation.
          final remainder = current.substring(composerTextAtSend.length);
          _controller.value = TextEditingValue(
            text: remainder,
            selection: TextSelection.collapsed(offset: remainder.length),
          );
          _onTextChanged(remainder);
          setState(() {});
        }
      } finally {
        _releaseComposerSendLock(tempId);
      }
    }

    Future<void> startNetworkSend() => _sendViaHttp(
      tempId,
      text,
      replyToId: reply?.id,
      replyMetadata: replyMetadata,
      composerDocument: composerDocument,
      pendingMessage: pending,
      sendSilently: sendSilently,
    );

    try {
      final handle = _sendTransitionCoordinator.begin(
        context,
        MessageSendTransitionRequest(
          sourceId: _textSendTransitionSourceId,
          clientMessageId: tempId,
          content: _transitionContentForText(
            text,
            hasReply: replyReference != null || structuredReferences.isNotEmpty,
          ),
          onReserveDestination: reserveDestination,
          onSourceCaptured: clearCapturedComposer,
          onStartNetworkSend: startNetworkSend,
        ),
      );
      unawaited(() async {
        try {
          await handle.sourceCaptured;
        } catch (_) {
          // Visual callback failures must not keep the composer locked.
        } finally {
          _releaseComposerSendLock(tempId);
        }
      }());
    } catch (error) {
      // A visual coordinator failure must never prevent a real send.
      try {
        await reserveDestination();
        await clearCapturedComposer();
        unawaited(startNetworkSend());
      } finally {
        _releaseComposerSendLock(tempId);
      }
    }
  }

  void _releaseComposerSendLock(String clientMessageId) {
    if (_composerSendLockId != clientMessageId) return;
    _composerSendLockId = null;
    _isSending = false;
  }

  bool _ensureSecretChatSendingReady() {
    if (!widget.chat.isSecret) return true;
    _showSnackBar(
      _isRu
          ? 'Защищенные чаты будут доступны после включения настоящего E2EE на iOS'
          : 'Secret chats will be available after real E2EE is enabled on iOS',
      isError: true,
    );
    return false;
  }

  Future<void> _sendViaHttp(
    String tempId,
    String text, {
    String? replyToId,
    ReplyMetadata? replyMetadata,
    ComposerDocument? composerDocument,
    PendingMessage? pendingMessage,
    bool sendSilently = false,
  }) async {
    _sendTransitionCoordinator.markAwaitingServer(tempId);
    try {
      final sent = await _chatService.sendMessageHttp(
        widget.chat.id,
        text,
        currentUserId: _currentUserId,
        replyToMessageId: replyToId,
        replyMetadata: replyMetadata,
        composerDocument: composerDocument,
        clientTempId: tempId,
        sendSilently: sendSilently,
      );
      if (!mounted) return;
      if (sent != null) {
        // Успешно отправлено — убираем из очереди если было там
        await PendingMessagesQueue.remove(
          widget.chat.id,
          tempId,
          accountId: _cacheAccountId,
        );
        final tempIndex = _messages.indexWhere(
          (message) => message.id == tempId || message.stableClientId == tempId,
        );
        final tempMessage = tempIndex == -1 ? null : _messages[tempIndex];
        final fixed = _preserveOutgoingDeliveryState(
          _preserveReplyPreview(
            _fixIsMe(sent).copyWith(
              status: MessageStatus.sent,
              clientMessageId: tempId,
              sendSilently: sendSilently,
            ),
            tempMessage,
          ),
          tempMessage,
        );
        setState(() {
          final idx = _messages.indexWhere(
            (message) =>
                message.id == tempId || message.stableClientId == tempId,
          );
          if (idx != -1) {
            _messageIds.remove(_messages[idx].id);
            _messages[idx] = fixed;
            _messageIds.add(fixed.id);
          } else if (!_messageIds.contains(fixed.id)) {
            _messages.removeWhere((m) => m.id == tempId);
            _messageIds.remove(tempId);
            _messages.add(fixed);
            _messageIds.add(fixed.id);
          }
          _messages = _applyGrouping(_messages);
        });
        await MessageCacheService.addMessage(
          widget.chat.id,
          fixed,
          accountId: _cacheAccountId,
        );
        _persistChatPreviewFromMessage(fixed, unreadCount: 0);
        _sendTransitionCoordinator.markDelivered(tempId);
        _sendTransitionCoordinator.forget(tempId);
      } else {
        await _markPendingFailed(pendingMessage);
        _markSending(tempId);
        _showSnackBar(
          _isRu
              ? 'Сообщение сохранено в очереди и отправится автоматически'
              : 'Message saved to outbox and will be sent automatically',
        );
      }
    } on MessageSendRejected catch (e) {
      _markError(tempId);
      if (pendingMessage != null) {
        await PendingMessagesQueue.remove(
          widget.chat.id,
          tempId,
          accountId: _cacheAccountId,
        );
      }
      _showSnackBar(e.message);
    } on DioException catch (e) {
      // Временная сетевая ошибка: сообщение остаётся в outbox и выглядит как
      // ожидающее отправки, а не как окончательно сломанное.
      if (_isRetryableSendFailure(e)) {
        debugPrint('📴 Нет сети — сообщение $tempId добавлено в очередь');
        if (pendingMessage == null) {
          await PendingMessagesQueue.enqueue(
            PendingMessage(
              chatId: widget.chat.id,
              tempId: tempId,
              text: text,
              replyToId: replyToId,
              replyMetadata: replyMetadata,
              composerDocument: composerDocument,
              sendSilently: sendSilently,
              queuedAt: DateTime.now().millisecondsSinceEpoch,
            ),
            accountId: _cacheAccountId,
          );
        } else {
          await _markPendingFailed(pendingMessage);
          _markSending(tempId);
        }
      } else {
        _markError(tempId);
        if (pendingMessage != null) {
          await PendingMessagesQueue.remove(
            widget.chat.id,
            tempId,
            accountId: _cacheAccountId,
          );
        }
      }
    } catch (e) {
      debugPrint('❌ _sendViaHttp: $e');
      await _markPendingFailed(pendingMessage);
      _markSending(tempId);
    }
  }

  bool _isRetryableSendFailure(DioException e) {
    final status = e.response?.statusCode;
    return e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        (e.type == DioExceptionType.badResponse &&
            (status == 408 ||
                status == 429 ||
                (status != null && status >= 500)));
  }

  Future<void> _markPendingFailed(PendingMessage? pendingMessage) async {
    if (pendingMessage == null) return;
    await PendingMessagesQueue.update(
      pendingMessage.copyWith(
        attempt: pendingMessage.attempt + 1,
        lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
        status: PendingStatus.failed,
      ),
      accountId: _cacheAccountId,
    );
  }

  void _markError(String tempId) {
    if (!mounted) return;
    _uploadCancelTokens.remove(tempId);
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == tempId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(status: MessageStatus.error);
      }
      _uploadProgress.remove(tempId);
    });
    _sendTransitionCoordinator.markFailed(
      tempId,
      const SendFailure(
        code: 'send_failed',
        message: 'Outgoing message could not be delivered',
      ),
    );
  }

  void _markSending(String tempId) {
    if (!mounted) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == tempId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(status: MessageStatus.sending);
      }
    });
    _sendTransitionCoordinator.markAwaitingServer(tempId);
  }

  void _retryMessage(Message msg) {
    if (!msg.isTemp) return;
    unawaited(_retryMessageAsync(msg));
  }

  Future<void> _retryMessageAsync(Message msg) async {
    final stableClientId = msg.stableClientId;
    final mediaRetry = _mediaRetryActions[stableClientId];
    if (mediaRetry != null) {
      if (!_mediaRetryInFlight.add(stableClientId)) return;
      try {
        setState(() {
          final idx = _messages.indexWhere(
            (message) => message.stableClientId == stableClientId,
          );
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.sending,
            );
          }
        });
        _sendTransitionCoordinator.markAwaitingServer(stableClientId);
        await mediaRetry();
      } finally {
        _mediaRetryInFlight.remove(stableClientId);
      }
      return;
    }
    final text = msg.text.trim();
    if (text.isEmpty && msg.composerDocument?.references.isEmpty != false) {
      return;
    }
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msg.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(status: MessageStatus.sending);
      }
    });
    final pending = PendingMessage(
      chatId: widget.chat.id,
      tempId: msg.id,
      text: text,
      replyToId: msg.replyToId,
      replyMetadata: msg.replyMetadata,
      composerDocument: msg.composerDocument,
      sendSilently: msg.sendSilently,
      queuedAt: msg.timestamp.millisecondsSinceEpoch,
      lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
      status: PendingStatus.sending,
    );
    await PendingMessagesQueue.enqueue(pending, accountId: _cacheAccountId);
    if (!mounted) return;
    unawaited(
      _sendViaHttp(
        msg.id,
        text,
        replyToId: msg.replyToId,
        replyMetadata: msg.replyMetadata,
        composerDocument: msg.composerDocument,
        pendingMessage: pending,
        sendSilently: msg.sendSilently,
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // ✏️ EDIT
  // ═══════════════════════════════════════════════════════════
  void _mutateMessageEditUi(VoidCallback mutation) {
    if (mounted) setState(mutation);
  }

  Future<void> _submitEdit(String newText) async {
    await _commitMessageEdit(newText);
  }

  void _startEdit(Message message) {
    unawaited(_beginMessageEdit(message));
  }

  void _cancelEdit() {
    unawaited(_cancelMessageEdit());
  }

  // ═══════════════════════════════════════════════════════════
  // ↩️ REPLY
  // ═══════════════════════════════════════════════════════════
  void _startReply(Message message) {
    final keyContext = _messageVisualKeys[message.id]?.currentContext;
    final render = keyContext?.findRenderObject();
    final box = render is RenderBox ? render : null;
    final sourceRect = box == null || !box.hasSize
        ? Rect.zero
        : box.localToGlobal(Offset.zero) & box.size;
    unawaited(
      _startReplyReference(
        messageReferenceFor(message, sourceChatTitle: widget.chat.name),
        sourceRect,
      ),
    );
    HapticFeedback.selectionClick();
  }

  Future<void> _startReplyReference(
    MessageReference reference,
    Rect sourceRect,
  ) async {
    if (!mounted) return;
    setState(() => _replyReference = reference);
    _queueDraftSave(_controller.text);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _replyReference?.id != reference.id) return;
    final media = MediaQuery.of(context);
    final destination =
        NexusSystemScope.maybeOf(
          context,
        )?.geometry.frame(NexusGeometryKind.replyPanel, reference.id) ??
        Rect.fromLTWH(
          12,
          media.size.height - media.viewInsets.bottom - 142,
          media.size.width - 24,
          54,
        );
    if (!sourceRect.isEmpty) {
      _replySourceTransitionController.begin(
        ReplySourceTransfer(
          reference: reference,
          sourceRect: sourceRect,
          destinationRect: destination,
        ),
      );
    }
    _focusNode.requestFocus();
  }

  void _cancelReply() {
    setState(() => _replyReference = null);
    _draftSaveTimer?.cancel();
    unawaited(_persistReplyDraft(_controller.text));
  }

  Future<void> _handleReplyPanelAction(NexusReplyPanelAction action) async {
    final reference = _replyReference;
    if (reference == null) return;
    switch (action) {
      case NexusReplyPanelAction.navigateToMessage:
        await _navigateToReference(reference);
      case NexusReplyPanelAction.selectExactQuote:
        await _selectExactQuote(reference);
      case NexusReplyPanelAction.replyInAnotherChat:
        await _replyInAnotherChat(reference);
      case NexusReplyPanelAction.openThread:
        final rootId = reference.sourceThreadId ?? reference.sourceMessageId;
        final root = _findMessageById(rootId);
        if (root != null) await _openThread(root);
      case NexusReplyPanelAction.cancelReply:
        _cancelReply();
    }
  }

  Future<void> _replyInAnotherChat(MessageReference reference) async {
    if (reference.isGenericEphemeral || widget.chat.isSecret) {
      _showSnackBar(
        _isRu
            ? 'Защищённое сообщение нельзя перенести в другой чат'
            : 'Protected messages cannot cross chat boundaries',
        isError: true,
      );
      return;
    }

    final chats = (await _loadForwardTargets())
        .where(
          (chat) => chat.canSendMessages && !chat.isLocked && !chat.isSecret,
        )
        .toList(growable: false);
    if (!mounted) return;
    if (chats.isEmpty) {
      _showSnackBar(
        _isRu ? 'Нет доступных чатов для ответа' : 'No writable target chats',
      );
      return;
    }

    final system = NexusSystemScope.maybeOf(context);
    final permit = await system?.interactions.request(
      NexusActivity.crossChatPicker,
    );
    if (!mounted) {
      await permit?.release();
      return;
    }
    if (permit != null && !permit.granted) {
      _showSnackBar(
        _isRu
            ? 'Сначала завершите текущее действие'
            : 'Finish the current interaction first',
      );
      return;
    }

    Chat? target;
    try {
      final entries = chats
          .map(
            (chat) => canonical_replies.NexusChatPickerEntry<Chat>(
              id: chat.id,
              value: chat,
              title: chat.name,
              subtitle: chat.lastMessage,
              section: switch (chat.type.trim().toLowerCase()) {
                'personal' || 'private' => _isRu ? 'Личные' : 'Personal',
                'group' => _isRu ? 'Группы' : 'Groups',
                'channel' => _isRu ? 'Каналы' : 'Channels',
                _ => _isRu ? 'Чаты' : 'Chats',
              },
              avatar: chat.avatarUrl?.trim().isNotEmpty == true
                  ? NetworkImage(chat.avatarUrl!)
                  : null,
              searchTerms: <String>[
                chat.type,
                ...chat.participants.expand(
                  (participant) => <String>[
                    participant['display_name']?.toString() ?? '',
                    participant['username']?.toString() ?? '',
                  ],
                ),
              ],
            ),
          )
          .toList(growable: false);
      target = await showLifecycleSafeModalBottomSheet<Chat>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => Container(
          height: MediaQuery.sizeOf(sheetContext).height * 0.76,
          decoration: BoxDecoration(
            color: Theme.of(
              sheetContext,
            ).colorScheme.surface.withValues(alpha: 0.96),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: <Widget>[
                _sheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.reply_all_rounded),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _isRu
                              ? 'Ответить в другом чате'
                              : 'Reply in another chat',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: canonical_replies.NexusChatPicker<Chat>(
                    items: entries,
                    searchHint: _isRu ? 'Поиск чата…' : 'Search chats…',
                    emptyLabel: _isRu
                        ? 'Подходящие чаты не найдены'
                        : 'No matching chats',
                    onSelected: (chat) => Navigator.pop(sheetContext, chat),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      await permit?.release();
    }
    if (!mounted || target == null) return;

    var transferred = reference.copyWith(
      id: '${reference.id}:cross:${target.id}',
      referenceType: MessageReferenceType.crossChatReply,
    );
    try {
      final validation = await DioReplyService(dio: ApiClient.I.dio)
          .validateReference(
            replies_service.ValidateMessageReferenceRequest(
              reference: transferred,
              targetChatId: target.id,
            ),
          );
      if (!mounted) return;
      if (!validation.allowed) {
        _showSnackBar(
          validation.availability ==
                  replies_service.MessageReferenceAvailability.deleted
              ? (_isRu
                    ? 'Исходное сообщение удалено'
                    : 'The source message was deleted')
              : (_isRu
                    ? 'У вас нет доступа к исходному сообщению'
                    : 'You no longer have access to the source message'),
          isError: true,
        );
        return;
      }
      if (validation.canonicalQuote != null) {
        transferred = transferred.copyWith(quote: validation.canonicalQuote);
      }
    } on replies_service.ReplyServiceException catch (error) {
      if (!mounted) return;
      // Cross-chat transfer is deliberately fail-closed. A snapshot or media
      // preview must not enter another chat until the source server confirms
      // access and protected-content policy.
      _showSnackBar(
        error.retryable
            ? (_isRu
                  ? 'Не удалось проверить доступ. Повторите при подключении'
                  : 'Could not verify access. Try again when connected')
            : (_isRu
                  ? 'Нельзя ответить в выбранный чат'
                  : 'This reference cannot be used in the selected chat'),
        isError: true,
      );
      return;
    }

    final targetDraft = await _replyDraftStore.load(
      accountId: _cacheAccountId,
      chatId: target.id,
    );
    if (!mounted) return;
    final targetHasAttachments = targetDraft?.attachments.isNotEmpty == true;
    var draftChoice = targetHasAttachments
        ? _CrossChatDraftChoice.replace
        : _CrossChatDraftChoice.addToCurrent;
    if (targetDraft?.isEmpty == false) {
      final choice = await showDialog<_CrossChatDraftChoice>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            _isRu ? 'В чате уже есть черновик' : 'This chat has a draft',
          ),
          content: Text(
            targetHasAttachments
                ? (_isRu
                      ? 'В черновике есть вложения. Чтобы они не были скрыты или потеряны, cross-chat ответ можно только заменить.'
                      : 'The draft contains attachments. To avoid hiding or losing them, the cross-chat reply can only replace it.')
                : (_isRu
                      ? 'Добавить ответ к текущему черновику или заменить его?'
                      : 'Add the reply to the existing draft or replace it?'),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_isRu ? 'Отмена' : 'Cancel'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _CrossChatDraftChoice.replace),
              child: Text(_isRu ? 'Заменить' : 'Replace'),
            ),
            if (!targetHasAttachments)
              FilledButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  _CrossChatDraftChoice.addToCurrent,
                ),
                child: Text(_isRu ? 'Добавить к черновику' : 'Add to draft'),
              ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      draftChoice = choice;
    }

    await _persistReplyDraft(_controller.text);
    final baseDraft = draftChoice == _CrossChatDraftChoice.replace
        ? ReplyDraft.empty(target.id)
        : targetDraft ?? ReplyDraft.empty(target.id);
    var targetDocument = baseDraft.document;
    final alreadyContainsReference = targetDocument.references.any(
      (item) =>
          item.sourceChatId == transferred.sourceChatId &&
          item.sourceMessageId == transferred.sourceMessageId,
    );
    if (!alreadyContainsReference) {
      targetDocument = targetDocument.append(
        ComposerQuoteBlock(reference: transferred),
      );
    }
    await _replyDraftStore.save(
      accountId: _cacheAccountId,
      draft: ReplyDraft(
        chatId: target.id,
        document: targetDocument,
        replyReference: draftChoice == _CrossChatDraftChoice.replace
            ? null
            : baseDraft.replyReference,
        transferredReference: transferred,
        cursor: draftChoice == _CrossChatDraftChoice.replace
            ? null
            : baseDraft.cursor,
        attachments: draftChoice == _CrossChatDraftChoice.replace
            ? const <ReplyDraftAttachment>[]
            : baseDraft.attachments,
        modifiedAt: DateTime.now().toUtc(),
      ),
    );
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            ChatScreen(chat: target!, initialReplyReference: transferred),
      ),
    );
  }

  Future<void> _selectExactQuote(MessageReference reference) async {
    if (reference.isGenericEphemeral) return;
    final source = _findMessageById(reference.sourceMessageId);
    if (source == null || source.text.trim().isEmpty) {
      _showSnackBar(
        _isRu ? 'В сообщении нет текста для цитаты' : 'No text to quote',
      );
      return;
    }
    final selection = QuoteSelectionController(sourceText: source.text);
    final quote = await showModalBottomSheet<QuoteFragment>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 12,
        ),
        child: MessageTextSelectionOverlay(
          controller: selection,
          quoteLabel: _isRu ? 'Цитировать' : 'Quote',
          cancelLabel: _isRu ? 'Отмена' : 'Cancel',
          selectAllLabel: _isRu ? 'Выбрать всё' : 'Select all',
          onQuote: (value) => Navigator.pop(sheetContext, value),
          onCancel: () => Navigator.pop(sheetContext),
        ),
      ),
    );
    selection.dispose();
    if (!mounted || quote == null) return;
    final quotedReference = reference.copyWith(
      id: '${reference.id}:quote:${quote.startUTF16}:${quote.lengthUTF16}',
      quote: quote,
      referenceType: MessageReferenceType.quote,
    );
    setState(() {
      final blocks = _composerDocument.blocks
          .whereType<ComposerQuoteBlock>()
          .toList(growable: true);
      final existingIndex = blocks.indexWhere(
        (block) => block.reference.id == reference.id,
      );
      final nextBlock = ComposerQuoteBlock(reference: quotedReference);
      if (existingIndex == -1) {
        blocks.add(nextBlock);
      } else {
        blocks[existingIndex] = nextBlock;
      }
      _composerDocument = _composerDocumentFor(
        _controller.text,
        quoteBlocks: blocks,
      );
      _replyReference = quotedReference;
    });
    _queueDraftSave(_controller.text);
    _focusNode.requestFocus();
  }

  MessageReference _referenceInsideThread(
    Message message,
    String rootMessageId,
  ) {
    final source = messageReferenceFor(
      message.chatId.isEmpty
          ? message.copyWith(chatId: widget.chat.id)
          : message,
      sourceChatTitle: widget.chat.name,
    );
    if (source.isGenericEphemeral) return source;
    if (source.sourceThreadId == rootMessageId && source.isThreadReply) {
      return source;
    }
    return source.copyWith(
      id: '${source.id}:thread:$rootMessageId',
      sourceThreadId: rootMessageId,
      referenceType: MessageReferenceType.threadReply,
    );
  }

  void _setRootThreadSummary(
    String rootMessageId,
    MessageThreadSummary? summary,
  ) {
    if (!mounted) return;
    final index = _messages.indexWhere((item) => item.id == rootMessageId);
    if (index < 0) return;
    final previous = _messages[index].threadSummary;
    if (previous == summary ||
        (previous != null &&
            summary != null &&
            summary.version < previous.version)) {
      return;
    }
    late final Message updated;
    _setStatePreservingMessageViewport(() {
      updated = _messages[index].copyWith(threadSummary: summary);
      _messages[index] = updated;
      _messages = _applyGrouping(_messages);
    });
    unawaited(
      MessageCacheService.updateMessage(
        widget.chat.id,
        updated,
        accountId: _cacheAccountId,
      ),
    );
  }

  Future<void> _openThread(Message root, {String? initialMessageId}) async {
    if (root.isEphemeral) {
      _showSnackBar(
        _isRu
            ? 'Исчезающие медиа нельзя добавлять в ветки'
            : 'Disappearing media cannot be added to threads',
      );
      return;
    }
    if (_activeThreadControllers.containsKey(root.id) || !mounted) return;

    final savedScrollOffset = _scrollController.hasClients
        ? _scrollController.offset
        : null;
    final controller = ThreadController<Message>(
      chatId: widget.chat.id,
      rootMessageId: root.id,
      service: _threadService,
      identity: ThreadMessageIdentity<Message>(
        id: (message) => message.id,
        serverSequence: (message) => message.serverSequence,
        clientSequence: (message) => message.clientSequence,
        clientMessageId: (message) => message.clientMessageId,
        timestamp: (message) => message.timestamp,
      ),
    );
    _activeThreadControllers[root.id] = controller;

    final textController = TextEditingController();
    final focusNode = FocusNode();
    final swipeController = MessageReplyGestureCoordinator();
    final threadReplyTransitionController = ReplySourceTransitionController();
    final selectedReference = ValueNotifier<MessageReference?>(null);
    final sending = ValueNotifier<bool>(false);
    final highlightedThreadMessage = ValueNotifier<String?>(null);
    final threadMessageKeys = <String, GlobalKey>{};
    Timer? threadDraftSaveTimer;

    try {
      final draft = await _threadDraftStore.load(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
        rootMessageId: root.id,
      );
      if (draft != null) {
        final text = draft.document.plainText;
        textController.text = text;
        final cursor = draft.cursor;
        textController.selection = TextSelection(
          baseOffset: (cursor?.baseOffset ?? text.length).clamp(0, text.length),
          extentOffset: (cursor?.extentOffset ?? text.length).clamp(
            0,
            text.length,
          ),
        );
        selectedReference.value =
            draft.replyReference ?? draft.transferredReference;
      }
    } on Object {
      await _threadDraftStore.clear(
        accountId: _cacheAccountId,
        chatId: widget.chat.id,
        rootMessageId: root.id,
      );
    }
    if (!mounted) {
      controller.dispose();
      swipeController.dispose();
      threadReplyTransitionController.dispose();
      selectedReference.dispose();
      sending.dispose();
      highlightedThreadMessage.dispose();
      textController.dispose();
      focusNode.dispose();
      _activeThreadControllers.remove(root.id);
      return;
    }

    Future<void> persistThreadDraft() async {
      final text = textController.text;
      final selection = textController.selection;
      final base = selection.isValid
          ? selection.baseOffset.clamp(0, text.length)
          : text.length;
      final extent = selection.isValid
          ? selection.extentOffset.clamp(0, text.length)
          : base;
      final draft = ThreadDraft(
        chatId: widget.chat.id,
        document: ComposerDocument.plain(text),
        replyReference: selectedReference.value,
        cursor: ReplyDraftCursor(baseOffset: base, extentOffset: extent),
        modifiedAt: DateTime.now().toUtc(),
      );
      if (draft.isEmpty) {
        await _threadDraftStore.clear(
          accountId: _cacheAccountId,
          chatId: widget.chat.id,
          rootMessageId: root.id,
        );
      } else {
        await _threadDraftStore.save(
          accountId: _cacheAccountId,
          rootMessageId: root.id,
          draft: draft,
        );
      }
    }

    void scheduleThreadDraftSave() {
      threadDraftSaveTimer?.cancel();
      threadDraftSaveTimer = Timer(
        const Duration(milliseconds: 350),
        () => unawaited(persistThreadDraft()),
      );
    }

    textController.addListener(scheduleThreadDraftSave);
    selectedReference.addListener(scheduleThreadDraftSave);
    final readTracker = ThreadReadTracker<Message>(
      chatId: widget.chat.id,
      rootMessageId: root.id,
      service: _threadService,
      initialLastReadSequence: root.threadSummary?.lastReadThreadSequence ?? 0,
    );

    void syncSummary() {
      final summary = controller.summary;
      if (summary != null) _setRootThreadSummary(root.id, summary);
    }

    controller.addListener(syncSummary);

    Message? threadMessageById(String messageId) {
      if (messageId == root.id) return root;
      for (final candidate in controller.messages) {
        if (candidate.id == messageId) return candidate;
      }
      return null;
    }

    ReplyPreviewAvailability threadReplyAvailability(
      MessageReference reference,
    ) {
      final source = threadMessageById(reference.sourceMessageId);
      if (source == null) return ReplyPreviewAvailability.available;
      final text = source.text.trim();
      if (text == 'Исходное сообщение удалено' ||
          text == 'Original message deleted') {
        return ReplyPreviewAvailability.deleted;
      }
      if (source.isEdited || source.revision > reference.sourceRevision) {
        return ReplyPreviewAvailability.edited;
      }
      return ReplyPreviewAvailability.available;
    }

    Future<void> navigateToThreadSource(
      BuildContext routeContext,
      String messageId,
    ) async {
      if (messageId == root.id) {
        SemanticsService.sendAnnouncement(
          View.of(routeContext),
          _isRu ? 'Исходное сообщение' : 'Source message',
          Directionality.of(routeContext),
        );
        return;
      }
      var targetContext = threadMessageKeys[messageId]?.currentContext;
      if (targetContext == null) {
        try {
          final page = await _threadService.fetchMessageContext(
            chatId: widget.chat.id,
            messageId: messageId,
          );
          for (final message in page.messages) {
            if (message.id != root.id) controller.upsertRemote(message);
          }
          await WidgetsBinding.instance.endOfFrame;
          targetContext = threadMessageKeys[messageId]?.currentContext;
        } catch (_) {
          // Fall through to the honest unavailable message below.
        }
      }
      if (!routeContext.mounted) return;
      if (targetContext == null) {
        ScaffoldMessenger.of(routeContext).showSnackBar(
          SnackBar(
            content: Text(
              _isRu
                  ? 'Исходное сообщение недоступно'
                  : 'Source message is unavailable',
            ),
          ),
        );
        return;
      }
      await Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        alignment: 0.4,
      );
      if (!routeContext.mounted) return;
      highlightedThreadMessage.value = messageId;
      SemanticsService.sendAnnouncement(
        View.of(routeContext),
        _isRu ? 'Исходное сообщение' : 'Source message',
        Directionality.of(routeContext),
      );
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (highlightedThreadMessage.value == messageId) {
        highlightedThreadMessage.value = null;
      }
    }

    void handleThreadReplyPreviewAction(
      MessageReference reference,
      ReplyPreviewLongPressAction action,
    ) {
      switch (action) {
        case ReplyPreviewLongPressAction.openThread:
          break;
        case ReplyPreviewLongPressAction.copyQuote:
          final quote = reference.quote?.plainTextSnapshot;
          if (quote?.isNotEmpty == true) {
            unawaited(Clipboard.setData(ClipboardData(text: quote!)));
          }
        case ReplyPreviewLongPressAction.replyToSource:
          selectedReference.value = reference;
          focusNode.requestFocus();
      }
    }

    Future<void> selectThreadQuote(
      BuildContext routeContext,
      MessageReference reference,
    ) async {
      if (reference.isGenericEphemeral) return;
      Message? source;
      if (reference.sourceMessageId == root.id) {
        source = root;
      } else {
        for (final candidate in controller.messages) {
          if (candidate.id == reference.sourceMessageId) {
            source = candidate;
            break;
          }
        }
      }
      if (source == null || source.text.trim().isEmpty) {
        if (routeContext.mounted) {
          ScaffoldMessenger.of(routeContext).showSnackBar(
            SnackBar(
              content: Text(
                _isRu
                    ? 'В сообщении нет текста для цитаты'
                    : 'No text to quote',
              ),
            ),
          );
        }
        return;
      }
      final selection = QuoteSelectionController(sourceText: source.text);
      final quote = await showModalBottomSheet<QuoteFragment>(
        context: routeContext,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => Padding(
          padding: EdgeInsets.only(
            left: 12,
            right: 12,
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 12,
          ),
          child: MessageTextSelectionOverlay(
            controller: selection,
            quoteLabel: _isRu ? 'Цитировать' : 'Quote',
            cancelLabel: _isRu ? 'Отмена' : 'Cancel',
            selectAllLabel: _isRu ? 'Выбрать всё' : 'Select all',
            onQuote: (value) => Navigator.pop(sheetContext, value),
            onCancel: () => Navigator.pop(sheetContext),
          ),
        ),
      );
      selection.dispose();
      if (!routeContext.mounted || quote == null) return;
      selectedReference.value = reference.copyWith(
        id: '${reference.id}:quote:${quote.startUTF16}:${quote.lengthUTF16}',
        quote: quote,
        referenceType: MessageReferenceType.quote,
      );
      focusNode.requestFocus();
    }

    Future<void> handlePanelAction(
      BuildContext routeContext,
      NexusReplyPanelAction action,
    ) async {
      final reference = selectedReference.value;
      if (reference == null) return;
      switch (action) {
        case NexusReplyPanelAction.navigateToMessage:
          await navigateToThreadSource(routeContext, reference.sourceMessageId);
        case NexusReplyPanelAction.selectExactQuote:
          await selectThreadQuote(routeContext, reference);
        case NexusReplyPanelAction.replyInAnotherChat:
          // Thread composer intentionally cannot export a branch implicitly.
          ScaffoldMessenger.of(routeContext).showSnackBar(
            SnackBar(
              content: Text(
                _isRu
                    ? 'Ответ из ветки нельзя перенести в другой чат'
                    : 'A thread reply cannot be moved to another chat',
              ),
            ),
          );
        case NexusReplyPanelAction.openThread:
          break;
        case NexusReplyPanelAction.cancelReply:
          selectedReference.value = null;
      }
    }

    Future<void> sendThreadReply(BuildContext routeContext) async {
      final text = textController.text.trim();
      if (text.isEmpty || sending.value) return;
      final now = DateTime.now();
      final clientId = 'thread_${root.id}_${now.microsecondsSinceEpoch}';
      final rootReference = _referenceInsideThread(root, root.id);
      final directReference = selectedReference.value ?? rootReference;
      if (directReference.isGenericEphemeral) return;
      final metadata = ReplyMetadata(
        replyToMessageId: directReference.sourceMessageId,
        threadRootMessageId: root.id,
        sourceReference: directReference,
      );
      final optimistic = Message(
        id: clientId,
        clientMessageId: clientId,
        chatId: widget.chat.id,
        text: text,
        senderId: _currentUserId,
        senderName: _authService.currentUser?.displayName ?? '',
        senderAvatar: _authService.currentUser?.avatarUrl,
        timestamp: now,
        isMe: true,
        status: MessageStatus.sending,
        replyMetadata: metadata,
        replyToId: directReference.sourceMessageId,
        replyTo: MessageReply(
          messageId: directReference.sourceMessageId,
          senderName: directReference.sourceAuthorNameSnapshot,
          text: directReference.displayPreview(isRussian: _isRu),
          attachmentType: directReference.mediaPreview?.kind.name,
        ),
        clientSequence: now.microsecondsSinceEpoch,
      );
      final request = SendThreadReplyRequest(
        reply: replies_service.SendReplyRequest(
          chatId: widget.chat.id,
          document: ComposerDocument.plain(text),
          clientMessageId: clientId,
          replyReference: directReference,
        ),
        replyToMessageId: directReference.sourceMessageId,
        threadRootMessageId: root.id,
      );

      final previousSummary =
          controller.summary ??
          _findMessageById(root.id)?.threadSummary ??
          MessageThreadSummary.empty(root.id);
      final participants = <String>[
        ...previousSummary.participantIds,
        if (_currentUserId.isNotEmpty) _currentUserId,
      ];
      final optimisticSummary = previousSummary.copyWith(
        replyCount: previousSummary.replyCount + 1,
        participantIds: participants,
        latestReplyMessageId: clientId,
        latestReplyAt: now,
        followed: true,
        muted: false,
      );
      controller.updateSummary(optimisticSummary);
      _setRootThreadSummary(root.id, optimisticSummary);
      sending.value = true;
      textController.clear();
      selectedReference.value = null;
      scheduleThreadDraftSave();
      focusNode.requestFocus();
      try {
        final acknowledged = await controller.sendOptimistic(
          optimistic: optimistic,
          request: request,
        );
        final acknowledgedSummary = controller.summary ?? optimisticSummary;
        final finalSummary = acknowledgedSummary.copyWith(
          latestReplyMessageId: acknowledged.id,
          latestReplyAt: acknowledged.timestamp,
        );
        controller.updateSummary(finalSummary);
        _setRootThreadSummary(root.id, finalSummary);
      } catch (error) {
        controller.upsertRemote(
          optimistic.copyWith(status: MessageStatus.error),
        );
        controller.updateSummary(previousSummary);
        _setRootThreadSummary(
          root.id,
          previousSummary.isVisible ? previousSummary : null,
        );
        if (routeContext.mounted) {
          ScaffoldMessenger.of(routeContext).showSnackBar(
            SnackBar(
              content: Text(
                _isRu
                    ? 'Не удалось отправить ответ. Нажмите ещё раз после восстановления сети.'
                    : 'Could not send the reply. Try again when the connection returns.',
              ),
            ),
          );
        }
      } finally {
        sending.value = false;
      }
    }

    try {
      final reduceMotion =
          MediaQuery.maybeOf(context)?.disableAnimations == true;
      await Navigator.of(context).push<void>(
        nexusThreadRoute<Message>(
          reduceMotion: reduceMotion,
          settings: RouteSettings(name: '/thread/${root.id}'),
          builder: (routeContext) {
            final routeIsDark =
                Theme.of(routeContext).brightness == Brightness.dark;
            final screen = NexusThreadScreen<Message>(
              controller: controller,
              rootMessage: root,
              subtitle: widget.chat.name,
              readTracker: readTracker,
              serverSequence: (message) => message.serverSequence,
              initialMessageId: initialMessageId,
              onNavigateToMessage: navigateToThreadSource,
              rootRenderer: (bubbleContext, message) => _buildMessageBubble(
                message,
                _isRu,
                routeIsDark,
                renderContext: bubbleContext,
                onReplySourceTap: (messageId) =>
                    navigateToThreadSource(bubbleContext, messageId),
                onReplyPreviewAction: handleThreadReplyPreviewAction,
                replyAvailabilityResolver: threadReplyAvailability,
              ),
              bubbleBuilder: (bubbleContext, message, index) {
                final reference = _referenceInsideThread(message, root.id);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: ValueListenableBuilder<String?>(
                    valueListenable: highlightedThreadMessage,
                    builder: (context, highlightedId, _) => KeyedSubtree(
                      key: threadMessageKeys.putIfAbsent(
                        message.id,
                        GlobalKey.new,
                      ),
                      child: MessageSwipeReplyGesture(
                        reference: reference,
                        controller: swipeController,
                        policy: SwipeReplyPolicy(
                          canReply: !message.isEphemeral,
                          isDeletedPlaceholder:
                              message.text.trim() ==
                                  'Исходное сообщение удалено' ||
                              message.text.trim() == 'Original message deleted',
                          isSendTransitionActive:
                              message.isTemp ||
                              message.status == MessageStatus.sending,
                        ),
                        priorityResolver: (position) {
                          if (message.isVoice &&
                              position.dx > 42 &&
                              position.dy < 72) {
                            return ReplyGesturePriorityOwner.waveform;
                          }
                          if (message.attachments.length > 1 &&
                              position.dy < 260) {
                            return ReplyGesturePriorityOwner.album;
                          }
                          return ReplyGesturePriorityOwner.none;
                        },
                        onReply: (sourceReference, sourceRect) async {
                          final selected = _referenceInsideThread(
                            message,
                            root.id,
                          );
                          selectedReference.value = selected;
                          await WidgetsBinding.instance.endOfFrame;
                          if (!routeContext.mounted ||
                              selectedReference.value?.id != selected.id) {
                            return;
                          }
                          final media = MediaQuery.of(routeContext);
                          final destination =
                              NexusSystemScope.maybeOf(
                                routeContext,
                              )?.geometry.frame(
                                NexusGeometryKind.replyPanel,
                                selected.id,
                              ) ??
                              Rect.fromLTWH(
                                12,
                                media.size.height -
                                    media.viewInsets.bottom -
                                    142,
                                media.size.width - 24,
                                54,
                              );
                          if (!sourceRect.isEmpty) {
                            threadReplyTransitionController.begin(
                              ReplySourceTransfer(
                                reference: sourceReference,
                                sourceRect: sourceRect,
                                destinationRect: destination,
                              ),
                            );
                          }
                          focusNode.requestFocus();
                        },
                        child: _buildMessageBubble(
                          message,
                          _isRu,
                          routeIsDark,
                          renderContext: bubbleContext,
                          onReplySourceTap: (messageId) =>
                              navigateToThreadSource(bubbleContext, messageId),
                          onReplyPreviewAction: handleThreadReplyPreviewAction,
                          replyAvailabilityResolver: threadReplyAvailability,
                          highlighted: highlightedId == message.id,
                        ),
                      ),
                    ),
                  ),
                );
              },
              composerBuilder: (composerContext, rootMessageId) =>
                  ValueListenableBuilder<MessageReference?>(
                    valueListenable: selectedReference,
                    builder: (context, reference, _) => RichReplyComposer(
                      reference: reference,
                      focusNode: focusNode,
                      onCancelReply: () => selectedReference.value = null,
                      onPanelAction: (action) =>
                          unawaited(handlePanelAction(composerContext, action)),
                      capabilities: NexusReplyPanelCapabilities(
                        canCrossChat: false,
                        canOpenThread: false,
                        canQuote: reference?.isGenericEphemeral != true,
                      ),
                      composer: Material(
                        color: Theme.of(context).colorScheme.surface,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: <Widget>[
                              Expanded(
                                child: TextField(
                                  controller: textController,
                                  focusNode: focusNode,
                                  maxLines: null,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  decoration: InputDecoration(
                                    hintText: _isRu
                                        ? 'Ответ в ветке…'
                                        : 'Reply in thread…',
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(22),
                                      borderSide: BorderSide.none,
                                    ),
                                    filled: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              AnimatedBuilder(
                                animation: Listenable.merge(<Listenable>[
                                  textController,
                                  sending,
                                ]),
                                builder: (context, _) => IconButton.filled(
                                  tooltip: _isRu ? 'Отправить' : 'Send',
                                  onPressed:
                                      textController.text.trim().isEmpty ||
                                          sending.value
                                      ? null
                                      : () => unawaited(
                                          sendThreadReply(composerContext),
                                        ),
                                  icon: sending.value
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.arrow_upward_rounded),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              onGoToChat: () {
                Navigator.of(routeContext).pop();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) unawaited(_scrollToMessage(root.id));
                });
              },
            );
            return ReplySourceTransitionOverlay(
              controller: threadReplyTransitionController,
              snapshotBuilder: (context, reference) => Material(
                color: Colors.transparent,
                child: MessageReplyPreview(reference: reference, compact: true),
              ),
              child: screen,
            );
          },
        ),
      );
    } finally {
      try {
        await readTracker.flush();
      } catch (_) {
        // The server remains authoritative and will resend the unread summary.
      }
      final latestSummary =
          controller.summary ?? _findMessageById(root.id)?.threadSummary;
      if (latestSummary != null &&
          readTracker.lastAcknowledgedSequence >
              latestSummary.lastReadThreadSequence) {
        _setRootThreadSummary(
          root.id,
          latestSummary.copyWith(
            lastReadThreadSequence: readTracker.lastAcknowledgedSequence,
          ),
        );
      }
      controller.removeListener(syncSummary);
      _activeThreadControllers.remove(root.id);
      threadDraftSaveTimer?.cancel();
      textController.removeListener(scheduleThreadDraftSave);
      selectedReference.removeListener(scheduleThreadDraftSave);
      try {
        await persistThreadDraft();
      } on Object {
        // A draft persistence failure must never block route dismissal.
      }
      readTracker.dispose();
      controller.dispose();
      swipeController.dispose();
      threadReplyTransitionController.dispose();
      selectedReference.dispose();
      sending.dispose();
      highlightedThreadMessage.dispose();
      textController.dispose();
      focusNode.dispose();
      if (mounted &&
          savedScrollOffset != null &&
          _scrollController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          final position = _scrollController.position;
          _scrollController.jumpTo(
            savedScrollOffset.clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            ),
          );
        });
      }
    }
  }

  Future<void> _togglePin(Message message) async {
    if (message.isEphemeral) return;
    final nextPinned = !message.isPinned;
    final idx = _messages.indexWhere((m) => m.id == message.id);
    if (idx == -1) return;

    final oldMessage = _messages[idx];
    setState(() {
      _messages[idx] = oldMessage.copyWith(isPinned: nextPinned);
      _messages = _applyGrouping(_messages);
    });

    final updated = await _chatService.setMessagePinned(
      message.id,
      nextPinned,
      currentUserId: _currentUserId,
    );
    if (!mounted) return;
    if (updated == null) {
      setState(() {
        final rollbackIdx = _messages.indexWhere((m) => m.id == message.id);
        if (rollbackIdx != -1) _messages[rollbackIdx] = oldMessage;
      });
      _showSnackBar(
        _isRu
            ? 'Не удалось обновить закреп'
            : 'Failed to update pinned message',
        isError: true,
      );
      return;
    }

    final fixed = _fixIsMe(updated);
    setState(() {
      final updateIdx = _messages.indexWhere((m) => m.id == fixed.id);
      if (updateIdx != -1) _messages[updateIdx] = fixed;
      _messages = _applyGrouping(_messages);
    });
    unawaited(
      MessageCacheService.updateMessage(
        widget.chat.id,
        fixed,
        accountId: _cacheAccountId,
      ),
    );
  }

  Future<List<Chat>> _loadForwardTargets() async {
    final accountId = _cacheAccountId;
    final cached = await ChatCacheService.loadCachedChats(accountId: accountId);
    final fresh = await _chatService.getChats().timeout(
      _cachedTargetsSyncTimeout,
      onTimeout: () => const <Chat>[],
    );
    final source = fresh.isNotEmpty ? fresh : cached;
    if (fresh.isNotEmpty) {
      unawaited(ChatCacheService.saveChats(fresh, accountId: accountId));
    }
    return source.where((c) => c.id != widget.chat.id).toList();
  }

  ForwardSourceReference _quickForwardSourceFor(Message message) {
    final deleted =
        message.text.trim() == 'Исходное сообщение удалено' ||
        message.text.trim() == 'Original message deleted';
    final protected =
        message.isEphemeral ||
        message.attachments.any(
          (attachment) => attachment.protectedContent || attachment.viewOnce,
        );
    final contentType = message.attachments.isEmpty
        ? 'text'
        : message.attachments.length > 1
        ? 'album'
        : message.attachments.first.type;
    return ForwardSourceReference(
      id: '${widget.chat.id}:${message.id}:${message.revision}',
      sourceChatId: widget.chat.id,
      sourceMessageId: message.id,
      sourceRevision: message.revision,
      contentType: contentType,
      caption: message.text.trim().isEmpty ? null : message.text.trim(),
      protectedContent: protected,
      publicPost: widget.chat.isPublic,
      channelPost: widget.chat.type == 'channel',
      viewOnce: message.attachments.any((item) => item.viewOnce),
      deleted: deleted,
      serviceMessage: _isCallEventMessage(message),
      sourceAccess: !message.isTemp && message.status != MessageStatus.error,
    );
  }

  Widget? _quickForwardPreviewThumbnail(Message message) {
    if (message.attachments.isEmpty) return null;
    final attachment = message.attachments.first;
    final type = attachment.type.trim().toLowerCase();
    final isImage =
        type == 'image' ||
        type == 'photo' ||
        type == 'gif' ||
        type == 'animation';
    final isVideo = type == 'video' || attachment.videoCircle;
    final localPath = attachment.localPath?.trim();
    if (isImage && localPath != null && localPath.isNotEmpty) {
      // Do not synchronously touch the filesystem while a message row builds.
      // ImageProvider resolves off the layout path and keeps scrolling smooth
      // when a local optimistic asset disappears during transfer cleanup.
      return Image.file(
        File(localPath),
        width: 42,
        height: 42,
        fit: BoxFit.cover,
        cacheWidth: 126,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => const Icon(
          CupertinoIcons.photo,
          color: NexusColorTokens.secondaryText,
        ),
      );
    }
    if (isVideo) {
      return _VideoThumb(attachment: attachment, width: 42, height: 42);
    }
    if (isImage) {
      final url = ApiConfig.absoluteUrl(attachment.url);
      if (url != null && url.isNotEmpty) {
        return CachedNetworkImage(
          imageUrl: url,
          width: 42,
          height: 42,
          fit: BoxFit.cover,
          memCacheWidth: 126,
          fadeInDuration: const Duration(milliseconds: 120),
          errorWidget: (_, _, _) => const Icon(
            CupertinoIcons.photo,
            color: NexusColorTokens.secondaryText,
          ),
        );
      }
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: NexusColorTokens.blue.withValues(alpha: 0.12),
      ),
      child: Icon(
        type == 'poll'
            ? CupertinoIcons.chart_bar_alt_fill
            : type == 'file' || type == 'document'
            ? CupertinoIcons.doc_fill
            : CupertinoIcons.text_bubble_fill,
        color: NexusColorTokens.blue,
        size: 20,
      ),
    );
  }

  Future<void> _openQuickForward(Message message) async {
    final source = _quickForwardSourceFor(message);
    if (!source.canQuickForward) {
      _showSnackBar(
        _isRu
            ? 'Эту публикацию нельзя переслать'
            : 'This publication cannot be forwarded',
        isError: true,
      );
      return;
    }
    final chats = await _loadForwardTargets();
    if (!mounted) return;
    final destinations = chats
        .map((chat) {
          final avatar = chat.avatarUrl?.trim();
          return QuickForwardDestination(
            chatId: chat.id,
            title: chat.name,
            kind: chat.type,
            avatarUrl: avatar == null || avatar.isEmpty
                ? null
                : Uri.tryParse(avatar),
            writable: chat.canSendMessages,
            disabledReason: chat.canSendMessages
                ? null
                : (_isRu
                      ? 'В этот чат нельзя писать'
                      : 'This destination is read-only'),
            muted: chat.isMuted,
          );
        })
        .toList(growable: false);
    if (destinations.isEmpty) {
      _showSnackBar(_isRu ? 'Нет доступных чатов' : 'No available chats');
      return;
    }

    final interactions =
        NexusSystemScope.maybeOf(context)?.interactions ??
        NexusInteractionCoordinator.instance;
    final permit = await interactions.request(NexusActivity.quickForwardSheet);
    if (!permit.granted || !mounted) return;

    final coordinator = QuickForwardCoordinator(
      accountId: _cacheAccountId,
      service: DioQuickForwardService(ApiClient.I.dio),
    )..present(source: source, destinations: destinations);
    var openFlexibleForwarding = false;
    QuickForwardResult? completedResult;
    try {
      await showLifecycleSafeModalBottomSheet<QuickForwardResult>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.34),
        builder: (sheetContext) => QuickForwardSheet(
          coordinator: coordinator,
          sourcePreview: QuickForwardSourcePreview(
            channelTitle: widget.chat.name,
            preview: message.text.trim().isNotEmpty
                ? message.text.trim()
                : (_isRu ? 'Публикация канала' : 'Channel publication'),
            thumbnail: _quickForwardPreviewThumbnail(message),
            onTap: () {
              openFlexibleForwarding = true;
              Navigator.maybePop(sheetContext);
            },
          ),
          avatarBuilder: (_, destination) => Avatar(
            url: destination.avatarUrl?.toString(),
            name: destination.title,
            radius: 29,
          ),
          isRussian: _isRu,
          onOpenFlexibleForwarding: () {
            // The adapter has already materialised the same ForwardDraft, so
            // the full flow never creates an incompatible second source.
            coordinator.buildFlexibleDraft();
            openFlexibleForwarding = true;
            Navigator.maybePop(sheetContext);
          },
          onCompleted: (result) {
            completedResult = result;
          },
        ),
      );
    } finally {
      await permit.release();
      coordinator.dispose();
    }
    if (!mounted) return;
    if (openFlexibleForwarding) {
      await _forwardMessage(message);
      return;
    }
    final result = completedResult;
    if (result == null) return;
    final succeeded = result.succeeded.length;
    if (result.isPartial) {
      _showSnackBar(
        _isRu
            ? 'Отправлено в $succeeded из ${result.results.length} чатов'
            : 'Sent to $succeeded of ${result.results.length} chats',
      );
    } else if (result.isSuccess) {
      _showSnackBar(
        _isRu
            ? 'Переслано в $succeeded ${succeeded == 1 ? 'чат' : 'чата'}'
            : 'Forwarded to $succeeded chat${succeeded == 1 ? '' : 's'}',
      );
    } else {
      _showSnackBar(
        _isRu ? 'Не удалось переслать публикацию' : 'Forwarding failed',
        isError: true,
      );
    }
  }

  Future<void> _forwardMessage(Message message) async {
    if (message.isEphemeral) {
      if (mounted) {
        _showSnackBar(
          _isRu
              ? 'Исчезающее медиа нельзя пересылать'
              : 'Disappearing media cannot be forwarded',
          isError: true,
        );
      }
      return;
    }
    final chats = await _loadForwardTargets();
    if (!mounted) return;
    if (chats.isEmpty) {
      _showSnackBar(_isRu ? 'Нет чатов для пересылки' : 'No chats to forward');
      return;
    }

    final search = TextEditingController();
    var visible = chats;
    String normalize(String value) => value
        .toLowerCase()
        .replaceAll('@', '')
        .replaceAll('ё', 'е')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    bool matches(Chat chat, String rawQuery) {
      final query = normalize(rawQuery);
      if (query.isEmpty) return true;
      final tokens = query.split(' ').where((t) => t.isNotEmpty).toList();
      final haystack = normalize(
        [
          chat.name,
          chat.description ?? '',
          chat.lastMessage ?? '',
          chat.type == 'personal' ? 'личный private personal' : chat.type,
          ...chat.participants.expand(
            (p) => [
              p['display_name']?.toString() ?? '',
              p['username']?.toString() ?? '',
            ],
          ),
        ].join(' '),
      );
      return tokens.every(haystack.contains);
    }

    final target = await showLifecycleSafeModalBottomSheet<Chat>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1F1F26)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setSheetState) => SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: 16 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.72,
                child: Column(
                  children: [
                    _sheetHandle(),
                    Row(
                      children: [
                        const Icon(Icons.forward_rounded),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _isRu ? 'Переслать в чат' : 'Forward to chat',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    LiquidGlassSearchField(
                      controller: search,
                      hintText: _isRu ? 'Поиск чата...' : 'Search chats...',
                      height: 50,
                      onChanged: (q) {
                        setSheetState(() {
                          visible = chats.where((c) => matches(c, q)).toList();
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: visible.isEmpty
                          ? Center(
                              child: Text(
                                _isRu ? 'Ничего не найдено' : 'No results',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black45,
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: visible.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final chat = visible[i];
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Avatar(
                                    url: chat.avatarUrl,
                                    name: chat.name,
                                    radius: 22,
                                  ),
                                  title: Text(
                                    chat.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    chat.type == 'channel'
                                        ? (_isRu ? 'Канал' : 'Channel')
                                        : chat.type == 'group'
                                        ? (_isRu ? 'Группа' : 'Group')
                                        : (_isRu
                                              ? 'Личный чат'
                                              : 'Private chat'),
                                  ),
                                  onTap: () => Navigator.pop(ctx, chat),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    search.dispose();

    if (target == null || !mounted) return;
    final sent = await _chatService.forwardMessage(
      messageId: message.id,
      toChatId: target.id,
      currentUserId: _currentUserId,
    );
    if (!mounted) return;
    if (sent == null) {
      _showSnackBar(
        _isRu ? 'Не удалось переслать сообщение' : 'Failed to forward message',
        isError: true,
      );
      return;
    }
    _showSnackBar(_isRu ? 'Сообщение переслано' : 'Message forwarded');
  }

  void _startMessageSelection(Message message) {
    if (!mounted || message.id.isEmpty || message.isEphemeral) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedMessageIds.add(message.id));
  }

  void _toggleMessageSelection(Message message) {
    if (!mounted || message.id.isEmpty || message.isEphemeral) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selectedMessageIds.remove(message.id)) {
        _selectedMessageIds.add(message.id);
      }
    });
  }

  void _clearMessageSelection() {
    if (!mounted || _selectedMessageIds.isEmpty) return;
    setState(_selectedMessageIds.clear);
  }

  List<Message> get _selectedMessages => _messages
      .where((message) => _selectedMessageIds.contains(message.id))
      .toList(growable: false);

  Future<void> _copySelectedMessages() async {
    final text = _selectedMessages
        .where((message) => !message.isEphemeral)
        .map((message) => message.text.trim())
        .where((value) => value.isNotEmpty)
        .join('\n');
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    _clearMessageSelection();
    if (mounted) _showSnackBar(_isRu ? 'Скопировано' : 'Copied');
  }

  Future<void> _forwardSelectedMessage() async {
    final selected = _selectedMessages;
    if (selected.length != 1 || selected.single.isEphemeral) return;
    _clearMessageSelection();
    await _forwardMessage(selected.single);
  }

  void _openDeleteForSelectedMessage() {
    final selected = _selectedMessages;
    if (selected.length != 1) return;
    final message = selected.single;
    _clearMessageSelection();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showMessageMenu(message));
    });
  }

  ComposerDocument _composerDocumentFor(
    String text, {
    Iterable<ComposerQuoteBlock>? quoteBlocks,
  }) {
    final quotes =
        quoteBlocks ?? _composerDocument.blocks.whereType<ComposerQuoteBlock>();
    return ComposerDocument(
      blocks: <ComposerBlock>[
        ...quotes,
        if (text.isNotEmpty) ComposerTextBlock.plain(text),
      ],
    );
  }

  void _removeStructuredQuote(int index) {
    final quotes = _composerDocument.blocks
        .whereType<ComposerQuoteBlock>()
        .toList(growable: true);
    if (index < 0 || index >= quotes.length) return;
    final removed = quotes.removeAt(index).reference;
    setState(() {
      _composerDocument = _composerDocumentFor(
        _controller.text,
        quoteBlocks: quotes,
      );
      if (_replyReference?.id == removed.id) _replyReference = null;
    });
    unawaited(_persistReplyDraft(_controller.text));
  }

  void _reorderStructuredQuote(int oldIndex, int newIndex) {
    final quotes = _composerDocument.blocks
        .whereType<ComposerQuoteBlock>()
        .toList(growable: true);
    if (oldIndex < 0 || oldIndex >= quotes.length) return;
    newIndex = newIndex.clamp(0, quotes.length - 1);
    final moved = quotes.removeAt(oldIndex);
    quotes.insert(newIndex, moved);
    setState(() {
      _composerDocument = _composerDocumentFor(
        _controller.text,
        quoteBlocks: quotes,
      );
    });
    unawaited(_persistReplyDraft(_controller.text));
  }

  Widget _buildStructuredQuoteBlocks(bool isRu) {
    final quotes = _composerDocument.blocks
        .whereType<ComposerQuoteBlock>()
        .toList(growable: false);
    if (quotes.isEmpty) return const SizedBox.shrink();
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 244),
        child: ReorderableListView.builder(
          shrinkWrap: true,
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
          itemCount: quotes.length,
          onReorderItem: _reorderStructuredQuote,
          itemBuilder: (context, index) {
            final block = quotes[index];
            return Padding(
              key: ValueKey<String>('composer-quote-${block.reference.id}'),
              padding: const EdgeInsets.only(bottom: 4),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(_selectExactQuote(block.reference)),
                child: structured_reply.ComposerQuoteBlockView(
                  block: block,
                  dragIndex: index,
                  onRemove: () => _removeStructuredQuote(index),
                  removeTooltip: isRu ? 'Удалить цитату' : 'Remove quote',
                  messageFallbackLabel: isRu
                      ? 'Ответ на сообщение'
                      : 'Reply to message',
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildUnifiedReplyComposer(bool isRu, bool isDark) {
    if (_editingMessage != null &&
        _messageEditProductionReady &&
        _messageRevisionCoordinator.draft != null) {
      return _buildProductionMessageEditComposer(isRu: isRu, isDark: isDark);
    }
    final reference = _replyReference;
    final referenceIsStructured =
        reference != null &&
        _composerDocument.references.any((item) => item.id == reference.id);
    final panelReference = referenceIsStructured ? null : reference;
    final rootId =
        panelReference?.sourceThreadId ?? panelReference?.sourceMessageId;
    final root = rootId == null ? null : _findMessageById(rootId);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _buildStructuredQuoteBlocks(isRu),
        RichReplyComposer(
          reference: panelReference,
          focusNode: _focusNode,
          onCancelReply: _cancelReply,
          onPanelAction: (action) => unawaited(_handleReplyPanelAction(action)),
          capabilities: NexusReplyPanelCapabilities(
            canNavigate: panelReference != null,
            canQuote:
                panelReference != null && !panelReference.isGenericEphemeral,
            canCrossChat:
                panelReference != null && !panelReference.isGenericEphemeral,
            canOpenThread:
                panelReference != null &&
                !panelReference.isGenericEphemeral &&
                (panelReference.sourceThreadId != null ||
                    root?.threadSummary?.isVisible == true),
          ),
          composer: _buildInputField(isRu, isDark),
        ),
      ],
    );
  }

  /// Кнопка-строка в меню сообщения: цветной круглый significato + текст.
  // Меню, медиа-действия и построение UI вынесены в part-файлы.
  // 🏗️ BUILD
  // ═══════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final routeVisible = ModalRoute.of(context)?.isCurrent ?? true;
    if (_readRouteVisible != routeVisible) {
      _readRouteVisible = routeVisible;
    }
    _scheduleReadViewportUpdate();
    final isRu =
        Provider.of<LocaleProvider>(context).locale.languageCode == 'ru';
    _isRussian = isRu;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chatTheme = context.watch<ChatThemeProvider>().theme;
    final bgColors = isDark
        ? chatTheme.backgroundDark
        : chatTheme.backgroundLight;
    final wallpaperPath = chatTheme.wallpaperPath;
    final hasWallpaper =
        !kIsWeb &&
        wallpaperPath != null &&
        wallpaperPath.isNotEmpty &&
        File(wallpaperPath).existsSync();
    final isVideoCircleActive = _isVideoNoteRecorderVisible;
    return Scaffold(
      resizeToAvoidBottomInset: !isVideoCircleActive,
      appBar: isVideoCircleActive
          ? null
          : _isSelectingMessages
          ? _buildMessageSelectionAppBar(isRu, isDark)
          : _buildAppBar(isRu, isDark),
      body: ReplySourceTransitionOverlay(
        controller: _replySourceTransitionController,
        snapshotBuilder: (context, reference) => Material(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          elevation: 2,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: MessageReplyPreview(reference: reference, compact: true),
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: bgColors,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            ),
            if (hasWallpaper)
              Positioned.fill(
                child: Opacity(
                  opacity: chatTheme.wallpaperOpacity,
                  child: Image.file(File(wallpaperPath), fit: BoxFit.cover),
                ),
              ),
            Column(
              children: [
                ConnectionStatusBanner(
                  state: _wsConnectionState,
                  isRussian: isRu,
                ),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => _focusNode.unfocus(),
                    child: _buildMessageList(isRu, isDark),
                  ),
                ),
                if (_canSendMessages &&
                    _editingMessage != null &&
                    !_messageEditProductionReady)
                  _buildEditBanner(isRu, isDark),
                if (!_canSendMessages)
                  _buildChannelReadOnlyBanner(isRu, isDark)
                else if (_isPeerBlocked)
                  _buildUnblockBanner(isRu, isDark)
                else if (!isVideoCircleActive) ...[
                  _buildBrowserWorkspaceDock(),
                  _buildUnifiedReplyComposer(isRu, isDark),
                ],
              ],
            ),
            if (isVideoCircleActive)
              Positioned.fill(child: _buildVideoCircleRecordingOverlay(isRu)),
            if (_showScrollToBottom && !isVideoCircleActive)
              Positioned(
                bottom: 80,
                right: 16,
                child: _buildScrollToBottomBtn(isDark),
              ),
            NexusAttachmentHubOverlay(
              coordinator: _attachmentCoordinator,
              isRussian: isRu,
              transitionSourceBuilder: (child) => MessageTransitionSource(
                sourceId: _attachmentSendTransitionSourceId,
                registry: _sendTransitionCoordinator.sourceRegistry,
                child: child,
              ),
            ),
            NexusAttachmentHubOverlay(
              coordinator: _messageEditAttachmentCoordinator,
              isRussian: isRu,
              onDismissed: _resumeMessageEditAfterAttachmentHub,
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
} // ✅ конец класса _ChatScreenState

// _VoiceProgressBar и _FillAndThumb перенесены в
// lib/widgets/chat/voice_progress_bar.dart как первый шаг разделения
// этого «божественного объекта» на самостоятельные виджеты.
