import 'dart:async';
import 'dart:convert';
// Web-only screen: used by lib/main_web.dart for blob URLs and downloads.
// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http_parser/http_parser.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';

import '../models/chat.dart';
import '../models/message.dart';
import '../models/story.dart';
import '../models/user.dart';
import '../providers/theme_provider.dart';
import '../services/api_client.dart';
import '../services/api_config.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_cache_service.dart';
import '../services/chat_service.dart';
import '../services/firebase_web_runtime_config.dart';
import '../services/incoming_call_payload.dart';
import '../services/media_url_refresh_service.dart';
import '../services/message_cache_service.dart';
import '../services/notification_settings_service.dart';
import '../services/outbox_worker.dart';
import '../services/pending_message_service.dart';
import '../services/privacy_service.dart';
import '../services/push_service.dart';
import '../services/story_service.dart';
import '../services/upload_limits.dart';
import '../services/user_search_utils.dart';
import '../services/web_auth_storage_cleanup.dart';
import '../services/websocket_service.dart';
import '../utils/presence_status.dart';
import '../utils/safe_file_name.dart';
import '../utils/unread_indicators.dart';
import '../widgets/chat/voice_progress_bar.dart';
import '../widgets/clickable_message_text.dart';
import '../widgets/connection_status_banner.dart';
import '../widgets/stories/story_audience_picker.dart';
import '../widgets/stories/story_status_tray.dart';
import '../widgets/stories/story_viewer.dart';

class _WebSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
}

class _WebRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const pill = 999.0;
}

class _WebSizes {
  static const sidebarDesktop = 380.0;
  static const sidebarMedium = 320.0;
  static const headerHeight = 64.0;
  static const avatarSm = 36.0;
  static const avatarMd = 44.0;
  static const avatarLg = 52.0;
}

class _WebAdaptiveSizes {
  static double iconSize(double width) {
    if (width < 480) return 20;
    if (width < 768) return 22;
    return 24;
  }

  static double buttonSize(double width) {
    if (width < 480) return 36;
    if (width < 768) return 40;
    return 44;
  }

  static EdgeInsets buttonPadding(double width) {
    if (width < 480) return const EdgeInsets.all(6);
    if (width < 768) return const EdgeInsets.all(8);
    return const EdgeInsets.all(10);
  }

  static double avatarRadius(double width) {
    if (width < 360) return _WebSizes.avatarSm / 2;
    if (width < 768) return 20;
    if (width >= 1280) return _WebSizes.avatarLg / 2;
    return _WebSizes.avatarMd / 2;
  }
}

class _WebPalette {
  static const accent = Color(0xFF2AABEE);
  static const accentDeep = Color(0xFF1E88E5);
  static const accentSoft = Color(0xFF6EC8FF);
  static const darkCanvas = Color(0xFF080D13);
  static const darkCanvasAlt = Color(0xFF0B121A);
  static const darkPanel = Color(0xFF101821);
  static const darkPanelAlt = Color(0xFF121D28);
  static const darkPanelSoft = Color(0xFF162231);
  static const darkInput = Color(0xFF172230);
  static const darkBubble = Color(0xFF1A2532);
  static const darkBorder = Color(0xFF263443);
  static const lightCanvas = Color(0xFFF4F7FB);
  static const lightPanelAlt = Color(0xFFF6F9FC);
  static const lightInput = Color(0xFFF0F4F8);
  static const lightBorder = Color(0xFFE1E8F0);
  static const success = Color(0xFF21A67A);
  static const danger = Color(0xFFE94B5A);
}

class WebMessengerScreen extends StatefulWidget {
  const WebMessengerScreen({super.key});

  @override
  State<WebMessengerScreen> createState() => _WebMessengerScreenState();
}

class _WebMessengerScreenState extends State<WebMessengerScreen> {
  static const _uploadTimeout = Duration(seconds: 120);
  static const _uploadRetryDelays = [
    Duration(milliseconds: 450),
    Duration(milliseconds: 1400),
  ];
  static const _mobileBreakpoint = 768.0;
  static const _tabletBreakpoint = 1024.0;
  static const _desktopBreakpoint = 1280.0;
  static const _webScreenLockSchema = 'web-local-v3';
  static const _webScreenLockStorageRoot = 'nexus.web.screenLock.';
  static const Set<String> _webScreenLockStorageNames = {
    'enabled',
    'hash',
    'salt',
    'minutes',
    'locked',
    'schema',
  };
  static const Set<String> _webChatCacheTypes = {
    'personal',
    'private',
    'group',
    'channel',
  };

  final _messageController = TextEditingController();
  final _searchController = TextEditingController();
  final _messageScrollController = ScrollController();
  final _messageFocusNode = FocusNode();
  final _recorder = AudioRecorder();
  final StoryService _storyService = StoryService();
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  StreamSubscription<WsConnectionState>? _wsStateSub;
  StreamSubscription<html.Event>? _audioTimeSub;
  StreamSubscription<html.Event>? _audioDurationSub;
  StreamSubscription<html.Event>? _audioEndedSub;
  StreamSubscription<html.Event>? _audioErrorSub;
  StreamSubscription<html.Event>? _windowResizeSub;
  StreamSubscription<html.MouseEvent>? _dragEnterSub;
  StreamSubscription<html.MouseEvent>? _dragOverSub;
  StreamSubscription<html.MouseEvent>? _dragLeaveSub;
  StreamSubscription<html.MouseEvent>? _dropSub;
  StreamSubscription<html.MouseEvent>? _contextMenuSub;
  StreamSubscription<html.Event>? _pwaInstallStateSub;
  StreamSubscription<html.Event>? _serviceWorkerMessageSub;
  StreamSubscription<html.Event>? _browserOnlineSub;
  StreamSubscription<html.Event>? _browserOfflineSub;
  StreamSubscription<Map<String, dynamic>>? _callIncomingSub;
  StreamSubscription<CallSnapshot>? _callStateSub;
  final List<StreamSubscription> _activitySubs = [];
  final GlobalKey<_AttachmentPreviewDialogState> _attachmentPreviewKey =
      GlobalKey<_AttachmentPreviewDialogState>();
  final List<_PendingWebAttachment> _queuedPreviewAttachments = [];
  Timer? _viewportPollTimer;
  Timer? _outboxRetryTimer;
  Timer? _chatSyncTimer;
  Timer? _sidebarSearchDebounce;
  Timer? _dragLeaveTimer;
  Timer? _ringingPollTimer;
  Timer? _screenLockTimer;
  Timer? _audioProgressTimer;
  Timer? _peerTypingTimer;
  Timer? _myTypingStopTimer;
  final List<Timer> _ringingPollBurstTimers = <Timer>[];
  List<Chat> _chats = const [];
  List<Chat> _archivedChats = const [];
  List<Message> _messages = const [];
  List<StoryGroup> _storyGroups = const [];
  StoryAudienceDraft _storyAudience = const StoryAudienceDraft.contacts();
  List<User> _sidebarUserResults = const [];
  Set<String> _selectedMessageIds = const {};
  final Set<String> _visibleIncomingCallIds = <String>{};
  final Map<String, DateTime> _recentBrowserNotifications =
      <String, DateTime>{};
  Chat? _savedChat;
  Chat? _selected;
  _WebIncomingCall? _incomingCall;
  Chat? _activeCallChat;
  String? _pendingNotificationChatId;
  String? _pendingNotificationCallId;
  String? _activeCallPeerId;
  String? _activeCallId;
  Map<String, dynamic>? _activeCallInitialOffer;
  List<Map<dynamic, dynamic>> _activeCallInitialRemoteIce = const [];
  html.AudioElement? _audioElement;
  WsConnectionState _wsState = WebSocketService.connectionState;
  bool _loadingChats = true;
  bool _loadingMessages = false;
  bool _sending = false;
  bool _uploading = false;
  bool _recording = false;
  bool _voiceBusy = false;
  bool _selectedPeerTyping = false;
  bool _myTypingSent = false;
  bool _settingsOpen = false;
  bool _compactChatOpen = false;
  bool _chatSyncInFlight = false;
  bool _chatSyncQueued = false;
  bool _draggingFiles = false;
  bool _deletingMessages = false;
  bool _ringingPollInFlight = false;
  bool _activeCallIncoming = false;
  bool _activeCallVideo = false;
  bool _attachmentPreviewOpen = false;
  bool _pickingWebAttachments = false;
  bool _screenLockEnabled = false;
  bool _screenLocked = false;
  bool _showArchivedChats = false;
  bool _pwaInstallAvailable = false;
  bool _pwaInstalled = false;
  bool _browserOnline = true;
  bool _sidebarUserSearchLoading = false;
  bool _sidebarUserSearchRan = false;
  bool _storiesLoading = false;
  bool _storyPublishing = false;
  int _screenLockMinutes = 15;
  String _query = '';
  String? _playingMessageId;
  Message? _activeVoiceMessage;
  String? _activeVoiceChatId;
  String? _activeVoiceChatTitle;
  bool _audioPlaying = false;
  bool _audioEnded = false;
  double _voicePlaybackSpeed = 1.0;
  int? _lastSyncedAppBadgeCount;
  int _audioGeneration = 0;
  Duration _playPosition = Duration.zero;
  Duration _playDuration = Duration.zero;
  final Map<String, Duration> _completedVoiceDurations = <String, Duration>{};
  DateTime? _lastManualAudioSeekAt;
  DateTime? _recordingStartedAt;
  DateTime? _lastRingingPollFailureLogAt;
  String _recordingFileExtension = 'webm';
  String _recordingMimeType = 'audio/webm';
  DateTime _lastActivityAt = DateTime.now();
  Size _viewportSize = Size.zero;

  static const Duration _webRingingPollInterval = Duration(seconds: 2);
  static const Duration _incomingCallExpiryGrace = Duration(seconds: 10);
  static const List<Duration> _webRingingPollBurstDelays = [
    Duration.zero,
    Duration(milliseconds: 250),
    Duration(milliseconds: 900),
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 9),
    Duration(seconds: 15),
  ];

  @override
  void initState() {
    super.initState();
    _messageController.addListener(_handleComposerTextChanged);
    _browserOnline = _readBrowserOnline();
    _syncViewportSize(notify: false);
    _windowResizeSub = html.window.onResize.listen((_) {
      _syncViewportSize();
      Future<void>.delayed(const Duration(milliseconds: 80), () {
        if (mounted) _syncViewportSize();
      });
    });
    _dragEnterSub = html.window.onDragEnter.listen(_handleDragEnter);
    _dragOverSub = html.window.onDragOver.listen(_handleDragOver);
    _dragLeaveSub = html.window.onDragLeave.listen(_handleDragLeave);
    _dropSub = html.window.onDrop.listen((event) {
      unawaited(_handleDrop(event));
    });
    _contextMenuSub = html.document.onContextMenu.listen((event) {
      event.preventDefault();
    });
    _pwaInstallStateSub = const html.EventStreamProvider<html.Event>(
      'nexus-pwa-install-state',
    ).forTarget(html.window).listen((_) => _syncPwaInstallState());
    _serviceWorkerMessageSub = const html.EventStreamProvider<html.CustomEvent>(
      'nexus-service-worker-message',
    ).forTarget(html.window).listen(_handleServiceWorkerMessage);
    _browserOnlineSub = html.window.onOnline.listen(_handleBrowserOnline);
    _browserOfflineSub = html.window.onOffline.listen(_handleBrowserOffline);
    _readInitialNotificationRoute();
    _activitySubs
      ..add(html.window.onMouseMove.listen((_) => _trackWebActivity()))
      ..add(html.window.onKeyDown.listen(_handleWebKeyDown))
      ..add(html.window.onClick.listen((_) => _trackWebActivity()))
      ..add(html.window.onScroll.listen((_) => _trackWebActivity()))
      ..add(
        html.document.onVisibilityChange.listen(
          (_) => _handleWebVisibilityChange(),
        ),
      );
    _viewportPollTimer = Timer.periodic(
      const Duration(milliseconds: 400),
      (_) => _syncViewportSize(),
    );
    _wsSub = WebSocketService.messagesStream.listen(_handleWsEvent);
    _wsStateSub = WebSocketService.connectionStateStream.listen((state) {
      if (mounted) {
        setState(() {
          _wsState = state;
          if (state == WsConnectionState.connected) {
            _browserOnline = true;
          }
        });
      }
      if (state == WsConnectionState.connected) {
        unawaited(_flushWebOutbox());
        _scheduleChatSync(delay: Duration.zero);
        unawaited(_ensureWebCallSignaling());
        unawaited(_loadStories());
        _scheduleWebRingingPollBurst('ws_connected');
        final selected = _selected;
        if (selected != null) _requestWebPresenceForChat(selected);
      }
    });
    _callIncomingSub = CallService.instance.incomingCalls.listen((data) {
      unawaited(_handleIncomingCall(data));
    });
    _callStateSub = CallService.instance.stream.listen((snapshot) {
      if (_recording &&
          (_isLiveCallState(snapshot.state) ||
              snapshot.state == CallState.ended ||
              snapshot.state == CallState.idle)) {
        unawaited(_cancelVoiceRecording());
      }
      final pending = _incomingCall;
      if (!mounted || pending == null) return;
      if (snapshot.callId == pending.callId &&
          (snapshot.state == CallState.ended ||
              snapshot.state == CallState.idle)) {
        setState(() {
          _incomingCall = null;
          _visibleIncomingCallIds.remove(pending.callId);
        });
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncDocumentTitle();
      _syncPwaInstallState();
      unawaited(_prepareWebLockSettings());
      unawaited(
        _loadChats(showLoading: true, includeSavedLookup: true).then((_) {
          if (mounted) unawaited(_openPendingNotificationChat());
        }),
      );
      unawaited(_loadStories());
      unawaited(_flushWebOutbox());
      unawaited(_ensureWebCallSignaling());
      _startWebRingingPoll(reason: 'startup');
    });
    _outboxRetryTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      unawaited(_flushWebOutbox());
    });
  }

  @override
  void dispose() {
    _viewportPollTimer?.cancel();
    _outboxRetryTimer?.cancel();
    _chatSyncTimer?.cancel();
    _dragLeaveTimer?.cancel();
    _screenLockTimer?.cancel();
    _cancelWebRingingPollBurst();
    _peerTypingTimer?.cancel();
    _myTypingStopTimer?.cancel();
    _stopWebTyping(updatePeer: false);
    for (final subscription in _activitySubs) {
      subscription.cancel();
    }
    _activitySubs.clear();
    _windowResizeSub?.cancel();
    _dragEnterSub?.cancel();
    _dragOverSub?.cancel();
    _dragLeaveSub?.cancel();
    _dropSub?.cancel();
    _contextMenuSub?.cancel();
    _pwaInstallStateSub?.cancel();
    _serviceWorkerMessageSub?.cancel();
    _browserOnlineSub?.cancel();
    _browserOfflineSub?.cancel();
    _callIncomingSub?.cancel();
    _callStateSub?.cancel();
    _wsSub?.cancel();
    _wsStateSub?.cancel();
    _ringingPollTimer?.cancel();
    _sidebarSearchDebounce?.cancel();
    final callSnapshot = CallService.instance.snapshot;
    if (callSnapshot.state != CallState.idle &&
        callSnapshot.state != CallState.ended) {
      unawaited(
        CallService.instance.end(notifyPeer: callSnapshot.callId != null),
      );
    } else {
      unawaited(CallService.instance.stopIncomingSignaling());
    }
    _disposeAudioPlayer();
    if (_recording) {
      unawaited(
        _cancelVoiceRecording(updateUi: false).whenComplete(_recorder.dispose),
      );
    } else {
      unawaited(_recorder.dispose());
    }
    _lastSyncedAppBadgeCount = null;
    unawaited(_syncWebAppBadge(0));
    _messageController.removeListener(_handleComposerTextChanged);
    _messageController.dispose();
    _messageFocusNode.dispose();
    _searchController.dispose();
    _messageScrollController.dispose();
    unawaited(MessageCacheService.flushNow());
    html.document.title = 'Nexus Chat';
    super.dispose();
  }

  ChatService _chatService() {
    return ChatService(authService: context.read<AuthService>());
  }

  String _bindWebCacheUser() {
    final userId = context.read<AuthService>().currentUser?.id ?? '';
    ChatCacheService.setCurrentUser(userId);
    MessageCacheService.setCurrentUser(userId);
    return userId;
  }

  void _handleComposerTextChanged() {
    final selected = _selected;
    if (selected == null || !selected.canSendMessages) {
      _stopWebTyping(chatId: selected?.id, updatePeer: false);
      return;
    }
    final hasText = _messageController.text.trim().isNotEmpty;
    if (!hasText) {
      _stopWebTyping(chatId: selected.id, updatePeer: false);
      return;
    }
    if (!_myTypingSent) {
      WebSocketService.sendTyping(chatId: selected.id, isTyping: true);
      _myTypingSent = true;
    }
    _myTypingStopTimer?.cancel();
    _myTypingStopTimer = Timer(const Duration(seconds: 3), () {
      _stopWebTyping(chatId: selected.id, updatePeer: false);
    });
  }

  void _stopWebTyping({String? chatId, bool updatePeer = true}) {
    _myTypingStopTimer?.cancel();
    _myTypingStopTimer = null;
    final id = chatId ?? _selected?.id ?? '';
    if (_myTypingSent && id.isNotEmpty) {
      WebSocketService.sendTyping(chatId: id, isTyping: false);
    }
    _myTypingSent = false;
    if (updatePeer && _selectedPeerTyping && mounted) {
      setState(() => _selectedPeerTyping = false);
    }
  }

  bool _isLiveCallState(CallState state) {
    return state != CallState.idle && state != CallState.ended;
  }

  bool get _hasLiveWebCall {
    return _activeCallChat != null ||
        _isLiveCallState(CallService.instance.snapshot.state);
  }

  bool _readBrowserOnline() {
    try {
      return html.window.navigator.onLine ?? true;
    } catch (_) {
      return true;
    }
  }

  WsConnectionState get _effectiveWsState {
    if (!_browserOnline) return WsConnectionState.disconnected;
    return _wsState;
  }

  void _handleBrowserOffline(html.Event event) {
    if (!mounted) return;
    setState(() {
      _browserOnline = false;
      _wsState = WsConnectionState.disconnected;
    });
  }

  void _handleBrowserOnline(html.Event event) {
    if (!mounted) return;
    setState(() => _browserOnline = true);
    unawaited(WebSocketService.connect(force: true));
    unawaited(_flushWebOutbox());
    _scheduleChatSync(delay: Duration.zero);
    unawaited(_ensureWebCallSignaling());
    _scheduleWebRingingPollBurst('browser_online');
  }

  void _syncViewportSize({bool notify = true}) {
    final next = _readViewportSize();
    final suspicious = next.width < 240 || next.height < 320;
    if (suspicious && _viewportSize != Size.zero) {
      return;
    }
    if ((next.width - _viewportSize.width).abs() < 1 &&
        (next.height - _viewportSize.height).abs() < 1) {
      return;
    }
    if (!notify || !mounted) {
      _viewportSize = next;
      return;
    }
    setState(() => _viewportSize = next);
  }

  int get _totalUnreadCount {
    return totalUnreadCount([
      ..._chats.map((chat) => chat.unreadCount),
      ..._archivedChats.map((chat) => chat.unreadCount),
    ]);
  }

  void _syncDocumentTitle() {
    final unread = _totalUnreadCount;
    html.document.title = unreadDocumentTitle(unread);
    if (_lastSyncedAppBadgeCount == unread) return;
    _lastSyncedAppBadgeCount = unread;
    unawaited(_syncWebAppBadge(unread));
  }

  Future<void> _syncWebAppBadge(int unread) async {
    try {
      html.window.dispatchEvent(
        html.CustomEvent(
          'nexus-app-badge-change',
          detail: <String, dynamic>{'count': unread},
        ),
      );
    } catch (_) {
      // Browser app badges are optional and unsupported in some browsers.
    }
  }

  String get _browserNotificationPermission {
    if (!html.Notification.supported) return 'unsupported';
    return html.Notification.permission ?? 'default';
  }

  bool get _webPushServiceConfigured {
    final config = FirebaseWebRuntimeConfig.current();
    return config.firebaseConfigured && config.vapidConfigured;
  }

  String get _webPushStatusLabel {
    final permission = _browserNotificationPermission;
    if (permission == 'unsupported') {
      return 'Браузер не поддерживает уведомления';
    }

    final config = FirebaseWebRuntimeConfig.current();
    if (!config.firebaseConfigured && !config.vapidConfigured) {
      return 'Web-уведомления недоступны на сервере';
    }
    if (!config.firebaseConfigured) {
      return 'Web-уведомления недоступны на сервере';
    }
    if (!config.vapidConfigured) {
      return 'Web-уведомления недоступны на сервере';
    }
    return _notificationPermissionLabel(permission);
  }

  Future<void> _requestBrowserNotifications() async {
    if (!_webPushServiceConfigured) {
      _showInfo(_webPushStatusLabel);
      return;
    }
    if (!html.Notification.supported) {
      _showInfo('Браузер не поддерживает уведомления');
      return;
    }
    var permission = html.Notification.permission ?? 'default';
    if (permission == 'default') {
      permission = await html.Notification.requestPermission();
    }
    if (!mounted) return;
    setState(() {});
    if (permission == 'granted') {
      final result = await PushService.instance
          .registerForCurrentUserWithResult();
      if (!mounted) return;
      if (result.status == PushRegistrationStatus.registered) {
        _showInfo('Уведомления включены и привязаны к этому браузеру');
      } else if (result.status == PushRegistrationStatus.tokenUnavailable) {
        _showInfo(
          'Не удалось получить push-токен. Обновите страницу и попробуйте снова',
        );
      } else {
        _showInfo('Разрешение есть, но не удалось привязать уведомления');
      }
    } else if (permission == 'denied') {
      _showInfo('Уведомления заблокированы в настройках браузера');
    } else {
      _showInfo('Уведомления не включены');
    }
  }

  void _syncPwaInstallState() {
    final dataset = html.document.documentElement?.dataset;
    final available = dataset?['nexusPwaInstallAvailable'] == 'true';
    final installed = dataset?['nexusPwaInstalled'] == 'true';
    if (_pwaInstallAvailable == available && _pwaInstalled == installed) {
      return;
    }
    if (!mounted) {
      _pwaInstallAvailable = available;
      _pwaInstalled = installed;
      return;
    }
    setState(() {
      _pwaInstallAvailable = available;
      _pwaInstalled = installed;
    });
  }

  Future<void> _installPwa() async {
    _syncPwaInstallState();
    if (_pwaInstalled) {
      _showInfo('Nexus Chat уже установлен как приложение');
      return;
    }

    try {
      final resultCompleter = Completer<String>();
      late final StreamSubscription<html.Event> resultSub;
      resultSub =
          html.EventStreamProvider<html.Event>(
            'nexus-pwa-install-result',
          ).forTarget(html.window).listen((_) {
            final outcome =
                html
                    .document
                    .documentElement
                    ?.dataset['nexusPwaInstallOutcome'] ??
                'unavailable';
            if (!resultCompleter.isCompleted) {
              resultCompleter.complete(outcome);
            }
          });

      html.window.dispatchEvent(html.CustomEvent('nexus-pwa-install-request'));
      final outcome = await resultCompleter.future.timeout(
        const Duration(minutes: 2),
        onTimeout: () => 'unavailable',
      );
      await resultSub.cancel();
      _syncPwaInstallState();

      if (outcome == 'accepted') {
        _showInfo('Установка Nexus Chat запущена');
      } else if (outcome == 'installed') {
        _showInfo('Nexus Chat уже установлен');
      } else if (outcome == 'dismissed') {
        _showInfo('Установка отменена');
      } else {
        _showInfo('Установка пока недоступна. Попробуйте меню браузера');
      }
    } catch (e) {
      _showError('Не удалось открыть установку приложения: $e');
    }
  }

  Future<void> _showIncomingBrowserNotification(Message message) async {
    if (message.isMe ||
        !html.Notification.supported ||
        html.Notification.permission != 'granted') {
      return;
    }
    final isCurrentChatOpen = _selected?.id == message.chatId;
    if (isCurrentChatOpen && html.document.visibilityState == 'visible') {
      return;
    }
    final chat = _findChatById([..._chats, ..._archivedChats], message.chatId);
    final category = _notificationCategoryForWebMessage(message, chat);
    final enabled = await NotificationSettingsService.instance
        .isCategoryEnabled(category);
    if (!enabled || !_rememberBrowserNotification(message)) return;

    final title = chat == null ? 'Nexus Chat' : _webChatTitle(chat);
    final preview = _messagePreview(message).trim();
    final body = preview.isEmpty ? 'Новое сообщение' : preview;
    final tag = message.chatId;
    final options = <String, dynamic>{
      'body': body,
      if (tag.isNotEmpty) 'tag': tag,
      'icon': './icons/Icon-192.png',
      'badge': './icons/Icon-192.png',
      'data': {
        'chatId': message.chatId,
        'messageId': message.id,
        'url': html.window.location.href,
      },
      'renotify': true,
    };
    final serviceWorker = html.window.navigator.serviceWorker;
    if (serviceWorker != null) {
      try {
        final registration = await serviceWorker.ready.timeout(
          const Duration(seconds: 2),
        );
        await registration.showNotification(title, options);
        return;
      } catch (_) {
        // Fallback to the page-level Notification API below.
      }
    }
    try {
      final notification = html.Notification(
        title,
        body: body,
        tag: tag.isEmpty ? null : tag,
        icon: './icons/Icon-192.png',
      );
      notification.onClick.listen((_) {
        notification.close();
        if (message.chatId.isNotEmpty) {
          _pendingNotificationChatId = message.chatId;
          unawaited(_openPendingNotificationChat());
        }
      });
      Timer(const Duration(seconds: 6), notification.close);
    } catch (_) {
      // Browser permissions can change outside the app; ignore stale failures.
    }
  }

  String _notificationCategoryForWebMessage(Message message, Chat? chat) {
    if (chat?.type == 'channel') return 'channels';
    final currentUser = context.read<AuthService>().currentUser;
    final username = currentUser?.username.trim().toLowerCase() ?? '';
    if (username.isNotEmpty &&
        message.text.toLowerCase().contains('@$username')) {
      return 'mentions';
    }
    return 'messages';
  }

  bool _rememberBrowserNotification(Message message) {
    final now = DateTime.now();
    _recentBrowserNotifications.removeWhere(
      (_, seenAt) => now.difference(seenAt) > const Duration(minutes: 2),
    );
    final key = message.id.isNotEmpty
        ? message.id
        : '${message.chatId}:${message.timestamp.millisecondsSinceEpoch}:'
              '${message.text.hashCode}';
    if (_recentBrowserNotifications.containsKey(key)) return false;
    _recentBrowserNotifications[key] = now;
    return true;
  }

  void _readInitialNotificationRoute() {
    final uri = Uri.base;
    final chatId =
        uri.queryParameters['chat_id'] ?? uri.queryParameters['chatId'];
    if (chatId != null && chatId.trim().isNotEmpty) {
      _pendingNotificationChatId = chatId.trim();
    }
    final callId =
        uri.queryParameters['call_id'] ?? uri.queryParameters['callId'];
    if (callId != null && callId.trim().isNotEmpty) {
      _pendingNotificationCallId = callId.trim();
    }
  }

  void _handleServiceWorkerMessage(html.CustomEvent event) {
    final payload = _jsonMapFromDynamic(event.detail);
    if (payload.isEmpty) return;
    final type = payload['type']?.toString() ?? '';
    if (type == 'pwa_update_ready' || type == 'update_ready') {
      // Web updates are installed silently by the service worker. A visible
      // "update web version" prompt feels broken in a messenger tab.
      return;
    }
    if (type != 'notification_click') return;
    final data = _jsonMapFromDynamic(payload['data']);
    final source = data.isEmpty ? payload : data;
    final callId = _notificationCallId(source);
    if (callId.isNotEmpty) {
      _pendingNotificationCallId = callId;
      unawaited(_openPendingNotificationCall(callId));
      return;
    }
    final chatId = _notificationChatId(source);
    if (chatId.isNotEmpty) {
      _pendingNotificationChatId = chatId;
      unawaited(_openPendingNotificationChat());
    }
  }

  Map<String, dynamic> _jsonMapFromDynamic(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    if (value is String && value.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) {
          return decoded.map((key, item) => MapEntry(key.toString(), item));
        }
      } catch (_) {}
    }
    return const {};
  }

  String _notificationChatId(Map<String, dynamic> data) {
    return (data['chatId'] ??
            data['chat_id'] ??
            data['chat'] ??
            data['room_id'] ??
            '')
        .toString()
        .trim();
  }

  String _notificationCallId(Map<String, dynamic> data) {
    return (data['callId'] ?? data['call_id'] ?? data['call'] ?? '')
        .toString()
        .trim();
  }

  Future<void> _openPendingNotificationChat() async {
    final callId = _pendingNotificationCallId;
    if (mounted && callId != null && callId.isNotEmpty) {
      await _openPendingNotificationCall(callId);
    }

    final chatId = _pendingNotificationChatId;
    if (!mounted || chatId == null || chatId.isEmpty) return;

    var chat = _findChatById([..._chats, ..._archivedChats], chatId);
    if (chat == null && !_chatSyncInFlight) {
      await _loadChats(includeSavedLookup: true);
      if (!mounted) return;
      chat = _findChatById([..._chats, ..._archivedChats], chatId);
    }
    if (chat == null) return;

    _pendingNotificationChatId = null;
    await _selectChat(chat);
  }

  Future<void> _openPendingNotificationCall(String callId) async {
    if (!mounted || callId.trim().isEmpty) return;
    _pendingNotificationCallId = null;
    await _ensureWebCallSignaling();
    await _pollRingingCalls(reason: 'notification_call_$callId');
  }

  Size _readViewportSize() {
    final root = html.document.documentElement;
    final rootWidth = root?.clientWidth.toDouble() ?? 0;
    final rootHeight = root?.clientHeight.toDouble() ?? 0;
    if (rootWidth > 0 && rootHeight > 0) {
      return Size(rootWidth, rootHeight);
    }

    final innerWidth = html.window.innerWidth?.toDouble() ?? 0;
    final innerHeight = html.window.innerHeight?.toDouble() ?? 0;
    if (innerWidth > 0 && innerHeight > 0) {
      return Size(innerWidth, innerHeight);
    }

    return Size.zero;
  }

  Future<void> _loadChats({
    bool showLoading = false,
    bool includeSavedLookup = false,
  }) async {
    if (!mounted) return;
    _bindWebCacheUser();
    if (_chatSyncInFlight) {
      _chatSyncQueued = true;
      return;
    }

    _chatSyncInFlight = true;
    if (showLoading && _chats.isEmpty) {
      setState(() => _loadingChats = true);
    }
    final screenWidth = MediaQuery.sizeOf(context).width;
    final shouldAutoSelect = screenWidth >= _mobileBreakpoint;
    if (_chats.isEmpty && _archivedChats.isEmpty) {
      final cached = await ChatCacheService.loadCachedChats();
      if (mounted && cached.isNotEmpty) {
        _applyWebChatLists(cached, shouldAutoSelect: shouldAutoSelect);
      }
    }

    try {
      final chatService = _chatService();
      final chats = await chatService.getChats();
      Chat? saved = _savedChat;
      if (includeSavedLookup || saved == null) {
        saved = await chatService.getSavedChat();
        _savedChat = saved;
      }
      if (!mounted) return;

      final byId = <String, Chat>{
        for (final chat in chats)
          if (chat.id.isNotEmpty) chat.id: chat,
      };
      if (saved != null && saved.id.isNotEmpty) {
        byId[saved.id] = saved;
      }
      final decorated = byId.values.map(_decorateChat).toList();
      if (decorated.isEmpty &&
          (_chats.isNotEmpty || _archivedChats.isNotEmpty)) {
        if (mounted) setState(() => _loadingChats = false);
        return;
      }
      await ChatCacheService.saveChats(decorated);
      if (!mounted) return;
      _applyWebChatLists(decorated, shouldAutoSelect: shouldAutoSelect);

      final selected = _selected;
      if (selected != null && _messages.isEmpty) {
        await _selectChat(selected);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingChats = false);
      }
    } finally {
      _chatSyncInFlight = false;
      if (_chatSyncQueued) {
        _chatSyncQueued = false;
        _scheduleChatSync();
      }
    }
  }

  Future<void> _refreshSidebarData({
    bool showLoading = false,
    bool includeSavedLookup = false,
  }) async {
    await Future.wait([
      _loadChats(
        showLoading: showLoading,
        includeSavedLookup: includeSavedLookup,
      ),
      _loadStories(),
    ]);
  }

  Future<void> _loadStories() async {
    if (!mounted || _storiesLoading) return;
    setState(() => _storiesLoading = true);
    try {
      final groups = await _storyService.getStories();
      if (!mounted) return;
      setState(() => _storyGroups = groups);
    } catch (e) {
      debugPrint('web stories load failed: $e');
    } finally {
      if (mounted) setState(() => _storiesLoading = false);
    }
  }

  void _openStoryGroup(StoryGroup group) {
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => StoryViewerPage(
              group: group,
              currentUserId: currentUserId,
              storyService: _storyService,
              onChanged: _loadStories,
            ),
          ),
        )
        .then((_) => _loadStories());
  }

  Future<List<User>> _loadWebStoryAudienceContacts() {
    final auth = Provider.of<AuthService>(context, listen: false);
    return ChatService(authService: auth).getContacts();
  }

  Future<StoryAudienceDraft?> _pickWebStoryAudience() async {
    final selected = await showStoryAudiencePicker(
      context: context,
      initial: _storyAudience,
      loadContacts: _loadWebStoryAudienceContacts,
      isRussian: true,
    );
    if (selected != null && mounted) {
      setState(() => _storyAudience = selected);
    }
    return selected;
  }

  Future<void> _openStoryArchive() async {
    if (_storyPublishing) return;
    final user = context.read<AuthService>().currentUser;
    if (user == null) return;
    setState(() => _storiesLoading = true);
    try {
      final stories = await _storyService.getMyStoryArchive();
      if (!mounted) return;
      if (stories.isEmpty) {
        _showInfo('Архив статусов пуст');
        return;
      }
      final selected = await showDialog<StoryItem>(
        context: context,
        builder: (context) =>
            _WebStoryArchiveDialog(user: user, stories: stories),
      );
      if (!mounted || selected == null) return;
      final index = stories.indexWhere((story) => story.id == selected.id);
      final group = StoryGroup(
        user: user,
        stories: stories,
        latestAt: stories.first.createdAt,
        hasUnviewed: false,
      );
      Navigator.of(context)
          .push(
            MaterialPageRoute(
              builder: (_) => StoryViewerPage(
                group: group,
                currentUserId: user.id,
                storyService: _storyService,
                initialIndex: index < 0 ? 0 : index,
                onChanged: _loadStories,
              ),
            ),
          )
          .then((_) => _loadStories());
    } catch (e) {
      if (mounted) _showError('Не удалось открыть архив статусов: $e');
    } finally {
      if (mounted) setState(() => _storiesLoading = false);
    }
  }

  Future<void> _openCreateStoryMenu() async {
    if (_storyPublishing) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? _WebPalette.darkPanel : Colors.white,
          title: const Text('Новый статус'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _WebStoryActionTile(
                icon: Icons.text_fields_rounded,
                title: 'Текстовый статус',
                subtitle: 'Короткий текст на 24 часа',
                onTap: () => Navigator.pop(context, 'text'),
              ),
              const SizedBox(height: _WebSpacing.sm),
              _WebStoryActionTile(
                icon: Icons.photo_library_rounded,
                title: 'Фото или видео',
                subtitle: 'Опубликовать медиа-статус',
                onTap: () => Navigator.pop(context, 'media'),
              ),
              const SizedBox(height: _WebSpacing.sm),
              _WebStoryActionTile(
                icon: Icons.history_rounded,
                title: 'Архив статусов',
                subtitle: 'Ваши прошлые статусы и просмотры',
                onTap: () => Navigator.pop(context, 'archive'),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || choice == null) return;
    if (choice == 'text') {
      await _createWebTextStory();
    } else if (choice == 'media') {
      await _pickAndCreateWebMediaStory();
    } else if (choice == 'archive') {
      await _openStoryArchive();
    }
  }

  Future<void> _createWebTextStory() async {
    final controller = TextEditingController();
    String color = '#166FD9';
    final text = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final colors = <String>[
            '#166FD9',
            '#0D9488',
            '#7C3AED',
            '#E11D48',
            '#EA580C',
          ];
          return AlertDialog(
            backgroundColor: isDark ? _WebPalette.darkPanel : Colors.white,
            title: const Text('Текстовый статус'),
            content: SizedBox(
              width: (MediaQuery.sizeOf(context).width - 72)
                  .clamp(280.0, 420.0)
                  .toDouble(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: 500,
                    decoration: const InputDecoration(
                      hintText: 'Что хотите показать?',
                    ),
                  ),
                  const SizedBox(height: _WebSpacing.md),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final item in colors)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: InkWell(
                            onTap: () => setDialogState(() => color = item),
                            borderRadius: BorderRadius.circular(
                              _WebRadius.pill,
                            ),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: _webStoryColor(item),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: color == item
                                      ? (isDark ? Colors.white : Colors.black87)
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, controller.text),
                child: const Text('Опубликовать'),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
    final clean = text?.trim();
    if (clean == null || clean.isEmpty || !mounted) return;
    final audience = await _pickWebStoryAudience();
    if (audience == null || !mounted) return;
    await _publishWebStory(
      mediaType: 'text',
      caption: clean,
      backgroundColor: color,
      audience: audience,
    );
  }

  Future<void> _pickAndCreateWebMediaStory() async {
    if (_storyPublishing) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.media,
        allowMultiple: false,
        withData: true,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        _showError('Не удалось прочитать файл');
        return;
      }
      if (UploadLimits.exceedsMediaLimit(file.size)) {
        _showError(_tooLargeUploadMessage(file.name, file.size));
        return;
      }
      final mimeType = _mimeFromName(file.name, file.extension);
      final storyType = _attachmentTypeFromMime(
        file.name,
        mimeType,
        mediaOnly: true,
      );
      if (storyType != 'image' && storyType != 'video') {
        _showError('Для статуса выберите фото или видео');
        return;
      }
      final draft = await showDialog<_WebStoryMediaPublishResult?>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _WebStoryMediaPreviewDialog(
          bytes: bytes,
          fileName: file.name,
          mediaType: storyType,
          mimeType: mimeType,
        ),
      );
      if (!mounted || draft == null) return;
      final audience = await _pickWebStoryAudience();
      if (audience == null || !mounted) return;
      setState(() => _storyPublishing = true);
      final url = await _uploadBytesToServer(
        bytes,
        fileName: file.name,
        mimeType: mimeType,
      );
      if (!mounted) return;
      if (url == null || url.isEmpty) {
        _showError('Не удалось загрузить статус');
        return;
      }
      await _publishWebStory(
        mediaUrl: url,
        mediaType: storyType,
        caption: draft.caption,
        durationSeconds: draft.durationSeconds,
        audience: audience,
      );
    } catch (e) {
      if (mounted) _showError('Не удалось создать статус: $e');
    } finally {
      if (mounted) setState(() => _storyPublishing = false);
    }
  }

  Future<void> _publishWebStory({
    String? mediaUrl,
    required String mediaType,
    String? caption,
    String? backgroundColor,
    int? durationSeconds,
    StoryAudienceDraft audience = const StoryAudienceDraft.contacts(),
  }) async {
    if (mediaType == 'text') setState(() => _storyPublishing = true);
    try {
      final created = await _storyService.createStory(
        mediaUrl: mediaUrl,
        mediaType: mediaType,
        caption: caption,
        backgroundColor: backgroundColor,
        durationSeconds: durationSeconds,
        audience: audience,
      );
      if (!mounted) return;
      if (created == null) {
        _showError('Не удалось опубликовать статус');
        return;
      }
      _showInfo('Статус опубликован');
      await _loadStories();
    } finally {
      if (mounted) setState(() => _storyPublishing = false);
    }
  }

  Color _webStoryColor(String value) {
    final raw = value.startsWith('#') ? value.substring(1) : value;
    return Color(int.parse('FF$raw', radix: 16));
  }

  void _applyWebChatLists(
    Iterable<Chat> source, {
    required bool shouldAutoSelect,
  }) {
    final decorated = source.map(_decorateChat).toList();
    final visible = decorated.where((chat) => !chat.isArchived).toList();
    final archived = decorated
        .where((chat) => chat.isArchived && !_isSavedChat(chat))
        .toList();
    final sortedVisible = _sortChatsForSidebar(visible);
    final sortedArchived = _sortChatsForSidebar(archived);
    final selectedId = _selected?.id;
    final currentList = _showArchivedChats ? sortedArchived : sortedVisible;
    final updatedSelected = selectedId == null
        ? null
        : _findChatById([...sortedVisible, ...sortedArchived], selectedId);
    final listChanged = !_sameChatList(_chats, sortedVisible);
    final archivedChanged = !_sameChatList(_archivedChats, sortedArchived);
    setState(() {
      if (listChanged) _chats = sortedVisible;
      if (archivedChanged) _archivedChats = sortedArchived;
      _loadingChats = false;
      if (updatedSelected != null) {
        _selected = updatedSelected;
      } else if (shouldAutoSelect && _selected == null) {
        _selected = currentList.isEmpty ? null : currentList.first;
      }
    });
    _syncDocumentTitle();
  }

  void _scheduleChatSync({Duration delay = const Duration(milliseconds: 350)}) {
    _chatSyncTimer?.cancel();
    _chatSyncTimer = Timer(delay, () {
      if (mounted) unawaited(_loadChats());
    });
  }

  Chat? _findChatById(List<Chat> chats, String id) {
    for (final chat in chats) {
      if (chat.id == id) return chat;
    }
    return null;
  }

  Chat? _findExistingChatWithUser(String userId) {
    if (userId.trim().isEmpty) return null;
    for (final chat in [..._chats, ..._archivedChats]) {
      if (chat.type != 'personal') continue;
      if (chat.participantIds.contains(userId)) return chat;
      final hasParticipant = chat.participants.any(
        (participant) => _participantUserId(participant) == userId,
      );
      if (hasParticipant) return chat;
    }
    return null;
  }

  bool _isSavedChat(Chat chat) {
    final savedId = _savedChat?.id;
    final normalizedName = chat.name.trim().toLowerCase();
    return (savedId != null && savedId == chat.id) ||
        chat.isSavedMessages ||
        (chat.type == 'personal' &&
            (chat.participantIds.length == 1 ||
                chat.participants.length == 1)) ||
        normalizedName == 'saved messages' ||
        normalizedName == 'избранное';
  }

  Chat _decorateChat(Chat chat) {
    if (!_isSavedChat(chat)) return chat;
    return chat.copyWith(name: 'Избранное', avatarUrl: chat.avatarUrl);
  }

  Chat _chatFromPeer(Chat chat, User peer) {
    return _decorateChat(
      chat.copyWith(
        name: peer.displayName.isNotEmpty ? peer.displayName : peer.username,
        avatarUrl: chat.avatarUrl ?? peer.avatarUrl,
        isOnline: peer.isOnline,
        lastSeen: peer.lastSeen ?? chat.lastSeen,
      ),
    );
  }

  bool _sameChatList(List<Chat> current, List<Chat> next) {
    if (current.length != next.length) return false;
    for (var i = 0; i < current.length; i++) {
      final a = current[i];
      final b = next[i];
      if (a.id != b.id ||
          a.type != b.type ||
          a.name != b.name ||
          a.avatarUrl != b.avatarUrl ||
          a.isOnline != b.isOnline ||
          a.lastSeen != b.lastSeen ||
          a.myRole != b.myRole ||
          a.canSendMessages != b.canSendMessages ||
          a.lastMessage != b.lastMessage ||
          a.lastMessageTime?.millisecondsSinceEpoch !=
              b.lastMessageTime?.millisecondsSinceEpoch ||
          a.unreadCount != b.unreadCount ||
          a.isArchived != b.isArchived ||
          a.isMuted != b.isMuted ||
          a.isPinned != b.isPinned) {
        return false;
      }
    }
    return true;
  }

  List<Chat> _sortChatsForSidebar(Iterable<Chat> chats) {
    final list = chats.toList();
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      final aTime = a.lastMessageTime?.millisecondsSinceEpoch ?? 0;
      final bTime = b.lastMessageTime?.millisecondsSinceEpoch ?? 0;
      if (aTime != bTime) return bTime.compareTo(aTime);
      if (_isSavedChat(a)) return -1;
      if (_isSavedChat(b)) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  void _saveWebChatCache() {
    unawaited(
      ChatCacheService.saveChats([
        ..._chats,
        ..._archivedChats,
      ], replaceTypes: _webChatCacheTypes),
    );
  }

  void _saveSelectedWebMessagesCache() {
    final selected = _selected;
    if (selected == null || selected.id.isEmpty) return;
    unawaited(MessageCacheService.saveMessages(selected.id, _messages));
  }

  void _applyMessageToChatList(Message message) {
    if (message.chatId.isEmpty || !mounted) return;
    final index = _chats.indexWhere((chat) => chat.id == message.chatId);
    if (index < 0) {
      final archivedIndex = _archivedChats.indexWhere(
        (chat) => chat.id == message.chatId,
      );
      if (archivedIndex < 0) {
        _scheduleChatSync();
        return;
      }
      final chat = _archivedChats[archivedIndex];
      final isOpen = _selected?.id == message.chatId;
      final updated = _decorateChat(
        chat.copyWith(
          lastMessage: _messagePreview(message),
          lastMessageTime: message.timestamp,
          unreadCount: isOpen || message.isMe ? 0 : chat.unreadCount + 1,
        ),
      );
      final next = List<Chat>.of(_archivedChats)
        ..removeAt(archivedIndex)
        ..insert(0, updated);
      setState(() {
        _archivedChats = _sortChatsForSidebar(next);
        if (_selected?.id == updated.id) {
          _selected = updated;
        }
      });
      _syncDocumentTitle();
      _saveWebChatCache();
      return;
    }

    final chat = _chats[index];
    final isOpen = _selected?.id == message.chatId;
    final updated = _decorateChat(
      chat.copyWith(
        lastMessage: _messagePreview(message),
        lastMessageTime: message.timestamp,
        unreadCount: isOpen || message.isMe ? 0 : chat.unreadCount + 1,
      ),
    );
    final next = List<Chat>.of(_chats)
      ..removeAt(index)
      ..insert(0, updated);

    setState(() {
      _chats = _sortChatsForSidebar(next);
      if (_selected?.id == updated.id) {
        _selected = updated;
      }
    });
    _syncDocumentTitle();
    _saveWebChatCache();
  }

  void _markChatReadLocal(String chatId) {
    final index = _chats.indexWhere((chat) => chat.id == chatId);
    if (index < 0) {
      final archivedIndex = _archivedChats.indexWhere(
        (chat) => chat.id == chatId,
      );
      if (archivedIndex < 0 || _archivedChats[archivedIndex].unreadCount == 0) {
        return;
      }
      final next = List<Chat>.of(_archivedChats);
      final updated = next[archivedIndex].copyWith(unreadCount: 0);
      next[archivedIndex] = updated;
      setState(() {
        _archivedChats = next;
        if (_selected?.id == chatId) _selected = updated;
      });
      _syncDocumentTitle();
      _saveWebChatCache();
      return;
    }
    if (_chats[index].unreadCount == 0) return;
    final next = List<Chat>.of(_chats);
    final updated = next[index].copyWith(unreadCount: 0);
    next[index] = updated;
    setState(() {
      _chats = next;
      if (_selected?.id == chatId) _selected = updated;
    });
    _syncDocumentTitle();
    _saveWebChatCache();
  }

  void _markChatUnreadLocal(String chatId) {
    final index = _chats.indexWhere((chat) => chat.id == chatId);
    if (index < 0) {
      final archivedIndex = _archivedChats.indexWhere(
        (chat) => chat.id == chatId,
      );
      if (archivedIndex < 0 || _archivedChats[archivedIndex].unreadCount > 0) {
        return;
      }
      final next = List<Chat>.of(_archivedChats);
      final updated = next[archivedIndex].copyWith(unreadCount: 1);
      next[archivedIndex] = updated;
      setState(() {
        _archivedChats = next;
        if (_selected?.id == chatId) _selected = updated;
      });
      _syncDocumentTitle();
      _saveWebChatCache();
      return;
    }
    if (_chats[index].unreadCount > 0) return;
    final next = List<Chat>.of(_chats);
    final updated = next[index].copyWith(unreadCount: 1);
    next[index] = updated;
    setState(() {
      _chats = next;
      if (_selected?.id == chatId) _selected = updated;
    });
    _syncDocumentTitle();
    _saveWebChatCache();
  }

  String _messagePreview(Message message) {
    final text = message.text.trim();
    if (message.attachments.isEmpty) return text;

    if (_isCallEventMessage(message)) return _callEventLabel(message);

    final attachment = message.attachments.first;
    final type = attachment.type.toLowerCase();
    final isAudio = _isAudioAttachment(attachment);
    if (_isCallAttachment(attachment)) return _callEventFallbackLabel(message);
    if (isAudio &&
        (text.isEmpty ||
            _looksLikeVoiceFileName(text) ||
            _isAudioPlaceholderText(text, message.attachments))) {
      return 'Голосовое сообщение';
    }
    if (text.isNotEmpty) return text;
    if (_isCallAttachmentType(type)) return 'Звонок';
    if (type.contains('image') || type == 'photo') return 'Фото';
    if (type.contains('video')) return 'Видео';
    if (isAudio) return 'Голосовое сообщение';
    return 'Файл';
  }

  Message _pendingToWebMessage(PendingMessage pending) {
    final user = context.read<AuthService>().currentUser;
    return Message(
      id: pending.tempId,
      chatId: pending.chatId,
      text: pending.text,
      senderId: user?.id ?? '',
      senderName: user?.displayName.isNotEmpty == true
          ? user!.displayName
          : (user?.username ?? ''),
      timestamp: DateTime.fromMillisecondsSinceEpoch(pending.queuedAt),
      isMe: true,
      status: _messageStatusForPending(pending),
      replyToId: pending.replyToId,
    );
  }

  MessageStatus _messageStatusForPending(PendingMessage pending) {
    if (pending.status == PendingStatus.failed &&
        !PendingMessagesQueue.shouldRetry(pending)) {
      return MessageStatus.error;
    }
    return MessageStatus.sending;
  }

  Future<List<Message>> _pendingWebMessages(String chatId) async {
    final pending = await PendingMessagesQueue.getPending(chatId);
    final messages = pending.map(_pendingToWebMessage).toList();
    messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return messages;
  }

  Future<void> _flushWebOutbox() async {
    if (!mounted) return;
    final auth = context.read<AuthService>();
    final pendingCount = await PendingMessagesQueue.getTotalCount();
    if (pendingCount <= 0) return;
    await OutboxWorker.instance.flush(auth, includeActiveChat: true);
    if (!mounted) return;
    final selected = _selected;
    if (selected != null) {
      final userId = auth.currentUser?.id;
      final messages = await _chatService().getMessages(
        selected.id,
        currentUserId: userId,
      );
      final pending = await _pendingWebMessages(selected.id);
      if (!mounted || _selected?.id != selected.id) return;
      if (messages.isNotEmpty) {
        await MessageCacheService.saveMessages(selected.id, messages);
        if (!mounted || _selected?.id != selected.id) return;
        setState(() => _messages = [...messages, ...pending]);
      } else if (pending.isNotEmpty) {
        setState(() {
          final withoutPending = _messages
              .where((message) => !message.id.startsWith('temp_'))
              .toList(growable: false);
          _messages = [...withoutPending, ...pending];
        });
      }
      _scrollToBottom();
    }
    _scheduleChatSync(delay: Duration.zero);
  }

  Future<void> _retryWebMessage(Message message) async {
    final chat = _selected;
    if (chat == null || !message.id.startsWith('temp_')) return;
    final text = message.text.trim();
    if (text.isEmpty) return;

    final pending = await PendingMessagesQueue.getPending(chat.id);
    PendingMessage? existing;
    for (final item in pending) {
      if (item.tempId == message.id) {
        existing = item;
        break;
      }
    }
    final retry =
        (existing ??
                PendingMessage(
                  chatId: chat.id,
                  tempId: message.id,
                  text: text,
                  replyToId: message.replyToId,
                  queuedAt: message.timestamp.millisecondsSinceEpoch,
                ))
            .copyWith(
              attempt: 0,
              lastAttemptAt: 0,
              status: PendingStatus.queued,
            );
    if (existing == null) {
      await PendingMessagesQueue.enqueue(retry);
    } else {
      await PendingMessagesQueue.update(retry);
    }

    if (!mounted || _selected?.id != chat.id) return;
    setState(() {
      final index = _messages.indexWhere((item) => item.id == message.id);
      if (index != -1) {
        _messages[index] = _messages[index].copyWith(
          status: MessageStatus.sending,
        );
      }
    });
    await _flushWebOutbox();
  }

  Future<void> _selectChat(Chat chat) async {
    _bindWebCacheUser();
    _stopWebTyping(chatId: _selected?.id, updatePeer: false);
    _peerTypingTimer?.cancel();
    setState(() {
      _selected = chat;
      _compactChatOpen = true;
      _settingsOpen = false;
      _loadingMessages = true;
      _messages = const [];
      _selectedMessageIds = const {};
      _selectedPeerTyping = false;
    });
    _focusComposerSoon();
    _requestWebPresenceForChat(chat);
    final cached = await MessageCacheService.loadMessages(
      chat.id,
      refreshMediaUrls: false,
    );
    final pending = await _pendingWebMessages(chat.id);
    if (!mounted || _selected?.id != chat.id) return;
    if (cached.isNotEmpty || pending.isNotEmpty) {
      setState(() {
        _messages = [...cached, ...pending];
        _loadingMessages = false;
      });
      _scrollToBottom(jump: true);
    }
    final userId = context.read<AuthService>().currentUser?.id;
    List<Message> messages;
    try {
      messages = await _chatService().getMessages(
        chat.id,
        currentUserId: userId,
      );
    } catch (e) {
      debugPrint('Web _selectChat network load failed: $e');
      if (!mounted || _selected?.id != chat.id) return;
      setState(() => _loadingMessages = false);
      _scrollToBottom(jump: true);
      _focusComposerSoon();
      return;
    }
    if (!mounted || _selected?.id != chat.id) return;
    if (messages.isNotEmpty) {
      final mergedCached = _mergeWebMessages(cached, messages);
      final visible = _mergeWebMessages(mergedCached, pending);
      await MessageCacheService.saveMessages(chat.id, mergedCached);
      if (!mounted || _selected?.id != chat.id) return;
      setState(() {
        _messages = visible;
        _loadingMessages = false;
      });
    } else {
      setState(() => _loadingMessages = false);
    }
    _scrollToBottom(jump: true);
    _focusComposerSoon();
    final lastId = messages.isEmpty ? null : messages.last.id;
    if (lastId != null && lastId.isNotEmpty) {
      unawaited(_chatService().markAsRead(chat.id, lastId));
      _markChatReadLocal(chat.id);
    }
  }

  List<Message> _mergeWebMessages(
    Iterable<Message> base,
    Iterable<Message> incoming,
  ) {
    final byKey = <String, Message>{};
    for (final message in base) {
      byKey[_webMessageMergeKey(message)] = message;
    }
    for (final message in incoming) {
      byKey[_webMessageMergeKey(message)] = message;
    }
    return byKey.values.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  }

  String _webMessageMergeKey(Message message) {
    if (message.id.trim().isNotEmpty) return 'id:${message.id}';
    final stamp = message.timestamp.microsecondsSinceEpoch;
    return 'local:${message.senderId}:$stamp:${message.text.hashCode}';
  }

  void _focusComposerSoon() {
    if (!_shouldAutoFocusComposer()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_shouldAutoFocusComposer()) return;
      _messageFocusNode.requestFocus();
    });
  }

  bool _shouldAutoFocusComposer({bool allowTouchDevice = false}) {
    final selected = _selected;
    if (!mounted ||
        selected == null ||
        !selected.canSendMessages ||
        _screenLocked ||
        _settingsOpen ||
        _attachmentPreviewOpen ||
        _selectedMessageIds.isNotEmpty ||
        _hasLiveWebCall) {
      return false;
    }
    if (!allowTouchDevice) {
      try {
        final maxTouchPoints = html.window.navigator.maxTouchPoints;
        if (maxTouchPoints != null && maxTouchPoints > 0) return false;
      } catch (_) {}
    }
    return true;
  }

  Future<void> _openNewChat() async {
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final peer = await showDialog<User>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      builder: (context) => _WebNewChatDialog(
        auth: context.read<AuthService>(),
        existingChats: [..._chats, ..._archivedChats],
      ),
    );
    if (peer == null || !mounted) return;
    await _openOrCreatePersonalChat(peer);
  }

  Future<void> _openOrCreatePersonalChat(User peer) async {
    if (peer.isBlocked || peer.blockedMe) {
      _showError(
        peer.isBlocked
            ? 'Пользователь заблокирован'
            : 'Пользователь ограничил общение',
      );
      return;
    }
    final existing = _findExistingChatWithUser(peer.id);
    if (existing != null) {
      if (mounted) {
        setState(_clearSidebarSearch);
      }
      await _selectChat(_chatFromPeer(existing, peer));
      return;
    }

    setState(() => _loadingChats = true);
    try {
      final created = await _chatService().createPersonalChat(peer.id);
      if (!mounted) return;
      if (created == null) {
        await _loadChats(showLoading: true);
        if (!mounted) return;
        final found = _findExistingChatWithUser(peer.id);
        if (found != null) {
          await _selectChat(_chatFromPeer(found, peer));
          return;
        }
        _showError('Не удалось создать чат');
        return;
      }

      final chat = _chatFromPeer(created, peer);
      setState(() {
        _clearSidebarSearch();
        _chats = [chat, ..._chats.where((item) => item.id != chat.id)];
        _loadingChats = false;
      });
      _saveWebChatCache();
      await _selectChat(chat);
      _scheduleChatSync();
    } catch (e) {
      _showError(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loadingChats = false);
    }
  }

  void _handleWsEvent(Map<String, dynamic> data) {
    final normalizedCallPayload = IncomingCallPayload.normalize(data);
    final event = IncomingCallPayload.event(
      normalizedCallPayload['event'] ??
          normalizedCallPayload['type'] ??
          normalizedCallPayload['action'] ??
          normalizedCallPayload['signal'],
    );
    if (event == 'incoming_call' ||
        IncomingCallPayload.looksLike(normalizedCallPayload)) {
      unawaited(_handleIncomingCall(normalizedCallPayload));
    } else if (event == 'message' || event == 'message_sent') {
      final currentUserId = context.read<AuthService>().currentUser?.id;
      final rawMessage = data['message'];
      final messagePayload = rawMessage is Map<String, dynamic>
          ? rawMessage
          : data;
      String? cleanString(dynamic value) {
        final text = value?.toString();
        if (text == null || text.isEmpty) return null;
        return text;
      }

      final tempId =
          cleanString(data['temp_id']) ??
          cleanString(data['client_temp_id']) ??
          cleanString(messagePayload['temp_id']) ??
          cleanString(messagePayload['client_temp_id']);
      final parsed = Message.fromJson(
        messagePayload,
        currentUserId: currentUserId,
      );
      final message = event == 'message_sent'
          ? parsed.copyWith(status: MessageStatus.sent)
          : parsed;
      if (message.chatId == _selected?.id && message.id.isNotEmpty) {
        if (mounted) {
          setState(() {
            final next = List<Message>.from(_messages)
              ..removeWhere(
                (item) => item.id == message.id && item.id != tempId,
              );
            final tempIndex = tempId == null
                ? -1
                : next.indexWhere((item) => item.id == tempId);
            if (tempIndex != -1) {
              next[tempIndex] = message;
            } else {
              final existingIndex = next.indexWhere(
                (item) => item.id == message.id,
              );
              if (existingIndex == -1) {
                next.add(message);
              } else {
                next[existingIndex] = message;
              }
            }
            _messages = next;
          });
          _scrollToBottom();
          _saveSelectedWebMessagesCache();
          unawaited(_chatService().markAsRead(message.chatId, message.id));
        }
        if (tempId != null) {
          unawaited(PendingMessagesQueue.remove(message.chatId, tempId));
        }
      } else {
        unawaited(MessageCacheService.addMessage(message.chatId, message));
      }
      _applyMessageToChatList(message);
      if (!message.isMe) {
        unawaited(_showIncomingBrowserNotification(message));
      }
      _scheduleChatSync();
    } else if (event == 'typing') {
      _handleWebTypingEvent(data);
    } else if (event == 'online_status') {
      _handleWebOnlineStatus(data);
    } else if (event == 'message_delivered' || event == 'delivered') {
      _applyWebDeliveredEvent(data);
      _scheduleChatSync();
    } else if (event == 'read' ||
        event == 'message_read' ||
        event == 'chat_read') {
      _applyWebReadEvent(data);
      _scheduleChatSync();
    } else if (event == 'chat_unread' ||
        event == 'chat_updated' ||
        event == 'sync_required') {
      _scheduleChatSync();
    } else if (event == 'story_created' ||
        event == 'story_deleted' ||
        event == 'story_reacted' ||
        event == 'story_reaction_deleted' ||
        event == 'stories_updated') {
      unawaited(_loadStories());
    } else if (event == 'message_deleted' ||
        event == 'message_delete' ||
        event == 'message_removed') {
      final deletedId =
          data['message_id']?.toString() ??
          data['messageId']?.toString() ??
          data['id']?.toString();
      if (deletedId == null || deletedId.isEmpty || !mounted) return;
      setState(() {
        _messages = _messages
            .where((message) => message.id != deletedId)
            .toList();
        _selectedMessageIds = {
          for (final id in _selectedMessageIds)
            if (id != deletedId) id,
        };
      });
      _saveSelectedWebMessagesCache();
      _scheduleChatSync();
    }
  }

  void _applyWebDeliveredEvent(Map<String, dynamic> data) {
    final selected = _selected;
    final messageId = data['message_id']?.toString() ?? data['id']?.toString();
    final chatId = data['chat_id']?.toString();
    if (!mounted ||
        selected == null ||
        messageId == null ||
        messageId.isEmpty ||
        (chatId != null && chatId.isNotEmpty && chatId != selected.id)) {
      return;
    }
    setState(() {
      final index = _messages.indexWhere((message) => message.id == messageId);
      if (index != -1 && _messages[index].status != MessageStatus.read) {
        _messages[index] = _messages[index].copyWith(
          status: MessageStatus.delivered,
        );
      }
    });
    _saveSelectedWebMessagesCache();
  }

  void _applyWebReadEvent(Map<String, dynamic> data) {
    final selected = _selected;
    final messageId =
        data['message_id']?.toString() ??
        data['id']?.toString() ??
        data['last_read_message_id']?.toString() ??
        data['lastReadMessageId']?.toString();
    final chatId = data['chat_id']?.toString();
    if (!mounted ||
        selected == null ||
        messageId == null ||
        messageId.isEmpty ||
        (chatId != null && chatId.isNotEmpty && chatId != selected.id) ||
        _messages.isEmpty) {
      return;
    }
    final readAt =
        DateTime.tryParse(data['read_at']?.toString() ?? '')?.toLocal() ??
        DateTime.now();
    final readIndex = _messages.indexWhere(
      (message) => message.id == messageId,
    );
    if (readIndex == -1) return;
    final readMessage = _messages[readIndex];
    setState(() {
      _messages = _messages
          .map((message) {
            if (message.isMe &&
                !message.timestamp.isAfter(readMessage.timestamp) &&
                message.status != MessageStatus.read) {
              return message.copyWith(
                status: MessageStatus.read,
                readAt: readAt,
              );
            }
            return message;
          })
          .toList(growable: false);
    });
    _saveSelectedWebMessagesCache();
  }

  Future<void> _send() async {
    final chat = _selected;
    final text = _messageController.text.trim();
    if (chat == null || text.isEmpty || _sending || !chat.canSendMessages) {
      return;
    }
    final now = DateTime.now();
    final tempId = 'temp_web_${now.microsecondsSinceEpoch}';
    final pending = PendingMessage(
      chatId: chat.id,
      tempId: tempId,
      text: text,
      queuedAt: now.millisecondsSinceEpoch,
      lastAttemptAt: now.millisecondsSinceEpoch,
      status: PendingStatus.sending,
    );
    setState(() => _sending = true);
    _messageController.clear();
    await PendingMessagesQueue.enqueue(pending);
    if (!mounted) return;
    final tempMessage = _pendingToWebMessage(pending);
    setState(() => _messages = [..._messages, tempMessage]);
    _scrollToBottom();
    _applyMessageToChatList(tempMessage);
    try {
      final userId = context.read<AuthService>().currentUser?.id;
      final sent = await _chatService().sendMessageHttp(
        chat.id,
        text,
        currentUserId: userId,
        clientTempId: tempId,
      );
      if (!mounted) return;
      if (sent != null) {
        await PendingMessagesQueue.remove(chat.id, tempId);
        setState(() {
          final next = List<Message>.from(_messages)
            ..removeWhere(
              (message) => message.id == sent.id && message.id != tempId,
            );
          final index = next.indexWhere((message) => message.id == tempId);
          if (index != -1) {
            next[index] = sent;
          } else if (!next.any((message) => message.id == sent.id)) {
            next.add(sent);
          }
          _messages = next;
        });
        _saveSelectedWebMessagesCache();
        _scrollToBottom();
        _applyMessageToChatList(sent);
      } else {
        await PendingMessagesQueue.update(
          pending.copyWith(
            attempt: pending.attempt + 1,
            lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
            status: PendingStatus.failed,
          ),
        );
        _setWebTempMessageStatus(tempId, MessageStatus.sending);
        _showInfo('Сообщение сохранено в очереди и отправится автоматически.');
      }
      _scheduleChatSync();
    } on MessageSendRejected catch (e) {
      await PendingMessagesQueue.remove(chat.id, tempId);
      if (!mounted) return;
      _setWebTempMessageStatus(tempId, MessageStatus.error);
      _showError(e.message);
    } on DioException catch (_) {
      await PendingMessagesQueue.update(
        pending.copyWith(
          attempt: pending.attempt + 1,
          lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
          status: PendingStatus.failed,
        ),
      );
      if (!mounted) return;
      _setWebTempMessageStatus(tempId, MessageStatus.sending);
      _showInfo('Нет соединения. Сообщение отправится автоматически.');
    } catch (e) {
      if (!mounted) return;
      await PendingMessagesQueue.update(
        pending.copyWith(
          attempt: pending.attempt + 1,
          lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
          status: PendingStatus.failed,
        ),
      );
      _setWebTempMessageStatus(tempId, MessageStatus.sending);
      _showInfo('Сообщение сохранено в очереди и отправится автоматически.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _setWebTempMessageStatus(String tempId, MessageStatus status) {
    if (!mounted) return;
    setState(() {
      final index = _messages.indexWhere((message) => message.id == tempId);
      if (index != -1) {
        _messages[index] = _messages[index].copyWith(status: status);
      }
    });
  }

  List<Message> get _selectedMessages {
    if (_selectedMessageIds.isEmpty) return const [];
    return _messages
        .where((message) => _selectedMessageIds.contains(message.id))
        .toList();
  }

  void _startMessageSelection(Message message) {
    if (message.id.isEmpty) return;
    setState(() => _selectedMessageIds = {message.id});
  }

  void _toggleMessageSelection(Message message) {
    if (message.id.isEmpty) return;
    final next = Set<String>.of(_selectedMessageIds);
    if (next.contains(message.id)) {
      next.remove(message.id);
    } else {
      next.add(message.id);
    }
    setState(() => _selectedMessageIds = next);
  }

  void _clearMessageSelection() {
    if (_selectedMessageIds.isEmpty) return;
    setState(() => _selectedMessageIds = const {});
  }

  Future<void> _confirmDeleteMessage(Message message) async {
    await _confirmDeleteMessages([message]);
  }

  Future<void> _confirmDeleteSelectedMessages() async {
    await _confirmDeleteMessages(_selectedMessages);
  }

  Future<void> _confirmDeleteMessages(List<Message> messages) async {
    final valid = messages.where((message) => message.id.isNotEmpty).toList();
    if (!mounted || valid.isEmpty || _deletingMessages) return;
    final canDeleteForEveryone = valid.every((message) => message.isMe);
    final count = valid.length;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(count == 1 ? 'Удалить сообщение?' : 'Удалить сообщения?'),
        content: Text(
          count == 1
              ? 'Выберите, как удалить это сообщение.'
              : 'Выбрано сообщений: $count',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('me'),
            child: const Text('Удалить у себя'),
          ),
          if (canDeleteForEveryone)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(context).pop('all'),
              child: const Text('Удалить у всех'),
            ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    await _deleteMessages(valid, forEveryone: result == 'all');
  }

  Future<void> _deleteMessages(
    List<Message> messages, {
    required bool forEveryone,
  }) async {
    final chat = _selected;
    if (chat == null || messages.isEmpty || _deletingMessages) return;
    final ids = messages.map((message) => message.id).toSet();
    final previousMessages = List<Message>.of(_messages);
    final previousSelection = Set<String>.of(_selectedMessageIds);
    setState(() {
      _deletingMessages = true;
      _messages = _messages
          .where((message) => !ids.contains(message.id))
          .toList();
      _selectedMessageIds = const {};
    });
    _saveSelectedWebMessagesCache();

    var ok = true;
    for (final message in messages) {
      final deleted = forEveryone
          ? await _chatService().deleteMessageForEveryone(message.id)
          : await _chatService().deleteMessageForMe(message.id);
      if (!deleted) {
        ok = false;
        break;
      }
    }

    if (!mounted) return;
    if (!ok) {
      setState(() {
        _messages = previousMessages;
        _selectedMessageIds = previousSelection;
        _deletingMessages = false;
      });
      _saveSelectedWebMessagesCache();
      _showError('Не удалось удалить сообщение');
      return;
    }

    setState(() => _deletingMessages = false);
    _saveSelectedWebMessagesCache();
    _scheduleChatSync();
  }

  Future<void> _ensureWebCallSignaling() async {
    if (!mounted || context.read<AuthService>().currentUser == null) return;
    try {
      final callService = CallService.instance;
      await callService.ensureIncomingSignaling(
        force: !callService.incomingSignalingHealthy,
      );
    } catch (e) {
      debugPrint('web call signaling failed: $e');
    }
  }

  void _startWebRingingPoll({String reason = 'start'}) {
    _ringingPollTimer?.cancel();
    _scheduleWebRingingPollBurst(reason);
    _ringingPollTimer = Timer.periodic(_webRingingPollInterval, (_) {
      unawaited(_ensureWebCallSignaling());
      unawaited(_pollRingingCalls(reason: 'timer'));
    });
  }

  void _cancelWebRingingPollBurst() {
    for (final timer in _ringingPollBurstTimers) {
      timer.cancel();
    }
    _ringingPollBurstTimers.clear();
  }

  void _scheduleWebRingingPollBurst(String reason) {
    _cancelWebRingingPollBurst();
    for (final delay in _webRingingPollBurstDelays) {
      _ringingPollBurstTimers.add(
        Timer(delay, () {
          unawaited(_ensureWebCallSignaling());
          unawaited(
            _pollRingingCalls(
              reason: delay == Duration.zero
                  ? '${reason}_initial'
                  : '${reason}_${delay.inMilliseconds}ms',
            ),
          );
        }),
      );
    }
  }

  Future<void> _pollRingingCalls({String reason = 'fallback'}) async {
    if (!mounted || context.read<AuthService>().currentUser == null) return;
    if (_ringingPollInFlight) return;
    _ringingPollInFlight = true;
    try {
      final response = await ApiClient.I.dio
          .get<dynamic>('/calls/ringing')
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        final now = DateTime.now();
        final lastLog = _lastRingingPollFailureLogAt;
        if (lastLog == null || now.difference(lastLog).inSeconds >= 15) {
          _lastRingingPollFailureLogAt = now;
          debugPrint(
            'web call ringing poll non-ok reason=$reason '
            'status=${response.statusCode}',
          );
        }
        return;
      }
      final data = response.data;
      if (data is! List) {
        final now = DateTime.now();
        final lastLog = _lastRingingPollFailureLogAt;
        if (lastLog == null || now.difference(lastLog).inSeconds >= 15) {
          _lastRingingPollFailureLogAt = now;
          debugPrint(
            'web call ringing poll bad payload reason=$reason '
            'type=${data.runtimeType}',
          );
        }
        return;
      }
      if (data.isNotEmpty) {
        debugPrint(
          'web call ringing poll found count=${data.length} reason=$reason',
        );
      }
      for (final item in data) {
        if (item is Map) {
          await _handleIncomingCall(
            item.map((key, value) => MapEntry(key.toString(), value)),
          );
        }
      }
    } catch (e) {
      final now = DateTime.now();
      final lastLog = _lastRingingPollFailureLogAt;
      if (lastLog == null || now.difference(lastLog).inSeconds >= 15) {
        _lastRingingPollFailureLogAt = now;
        debugPrint('web call ringing poll failed reason=$reason error=$e');
      }
    } finally {
      _ringingPollInFlight = false;
    }
  }

  Future<void> _handleIncomingCall(Map<String, dynamic> rawData) async {
    final data = IncomingCallPayload.normalize(rawData);
    final event = IncomingCallPayload.event(
      data['event'] ?? data['type'] ?? data['action'] ?? data['signal'],
    );
    if (event != 'incoming_call' && !IncomingCallPayload.looksLike(data)) {
      return;
    }

    final callId = IncomingCallPayload.firstValue(data, const [
      'call_id',
      'callId',
      'id',
    ]);
    var peerId = IncomingCallPayload.firstValue(data, const [
      'from',
      'from_user_id',
      'fromUserId',
      'caller_id',
      'callerId',
      'caller_user_id',
      'callerUserId',
      'sender_id',
      'senderId',
      'user_id',
      'userId',
    ]);
    if (peerId.isEmpty) {
      peerId = IncomingCallPayload.firstNestedValue(
        data,
        const ['caller', 'from_user', 'fromUser', 'sender', 'user'],
        const ['id', 'user_id', 'userId', 'from_user_id', 'caller_id'],
      );
    }
    if (callId.isEmpty || peerId.isEmpty) return;

    final expiresAt = DateTime.tryParse(
      data['expires_at']?.toString() ?? '',
    )?.toLocal();
    if (expiresAt != null &&
        expiresAt.add(_incomingCallExpiryGrace).isBefore(DateTime.now())) {
      debugPrint(
        'web incoming call arrived after local expiry call_id=$callId; '
        'continuing because browser clock/network delay can be wrong',
      );
    }

    final currentCall = CallService.instance.snapshot;
    final sameLiveCall =
        _activeCallId == callId ||
        (currentCall.callId == callId &&
            currentCall.state != CallState.idle &&
            currentCall.state != CallState.ended);
    if (sameLiveCall) {
      final offerSdp = data['offer_sdp']?.toString() ?? '';
      if (_activeCallInitialOffer == null && offerSdp.isNotEmpty && mounted) {
        setState(() {
          _activeCallInitialOffer = <String, dynamic>{
            'sdp': offerSdp,
            'type': data['offer_type']?.toString() ?? 'offer',
          };
        });
      }
      unawaited(
        CallService.instance.acknowledgeIncomingCall(
          callId,
          source: 'web_active_duplicate',
          deliveryRetry: data['delivery_retry'],
          displayed: true,
          surface: 'web_call_overlay_duplicate',
        ),
      );
      return;
    }
    final busy =
        _activeCallChat != null ||
        (currentCall.state != CallState.idle &&
            currentCall.state != CallState.ended &&
            currentCall.callId != callId);
    if (busy) {
      unawaited(
        CallService.instance.rejectIncoming(peerId: peerId, callId: callId),
      );
      return;
    }

    final fromNameRaw = data['from_display_name']?.toString() ?? '';
    final title = data['title']?.toString() ?? '';
    final peerName = fromNameRaw.trim().isNotEmpty
        ? fromNameRaw.trim()
        : (title.trim().isNotEmpty ? title.trim() : 'Звонящий');
    final avatar = ApiConfig.absoluteUrl(data['from_avatar_url']?.toString());
    final isVideo = data['call_type']?.toString() == 'video';
    final offerSdp = data['offer_sdp']?.toString() ?? '';
    final initialOffer = offerSdp.isNotEmpty
        ? <String, dynamic>{
            'sdp': offerSdp,
            'type': data['offer_type']?.toString() ?? 'offer',
          }
        : null;
    final initialIce = <Map<dynamic, dynamic>>[];
    final rawIce = data['ice'];
    if (rawIce is List) {
      for (final item in rawIce) {
        if (item is Map) initialIce.add(Map<dynamic, dynamic>.from(item));
      }
    }

    final incoming = _WebIncomingCall(
      callId: callId,
      peerId: peerId,
      peerName: peerName,
      peerAvatar: avatar,
      isVideo: isVideo,
      initialOffer: initialOffer,
      initialRemoteIce: initialIce,
    );

    CallService.instance.setIncoming(
      callId: callId,
      peerId: peerId,
      peerName: peerName,
      peerAvatar: avatar,
      video: isVideo,
    );

    if (!mounted) return;
    if (_visibleIncomingCallIds.contains(callId)) {
      if (_incomingCall?.initialOffer == null && initialOffer != null) {
        setState(() => _incomingCall = incoming);
      }
      unawaited(
        CallService.instance.acknowledgeIncomingCall(
          callId,
          source: 'web_duplicate',
          deliveryRetry: data['delivery_retry'],
          displayed: true,
          surface: 'web_incoming_overlay_duplicate',
        ),
      );
      return;
    }

    _visibleIncomingCallIds.add(callId);
    unawaited(
      CallService.instance.acknowledgeIncomingCall(
        callId,
        source: 'web',
        deliveryRetry: data['delivery_retry'],
        displayed: true,
        surface: 'web_incoming_overlay',
      ),
    );
    setState(() => _incomingCall = incoming);
  }

  Future<void> _acceptWebIncomingCall(_WebIncomingCall call) async {
    await _cancelVoiceRecording();
    if (!mounted) return;
    setState(() {
      _incomingCall = null;
      _visibleIncomingCallIds.remove(call.callId);
      _activeCallChat = Chat(
        id: 'incoming_${call.callId}',
        type: 'personal',
        name: call.peerName,
        avatarUrl: call.peerAvatar,
        participantIds: [call.peerId],
      );
      _activeCallPeerId = call.peerId;
      _activeCallId = call.callId;
      _activeCallInitialOffer = call.initialOffer;
      _activeCallInitialRemoteIce = call.initialRemoteIce;
      _activeCallIncoming = true;
      _activeCallVideo = call.isVideo;
    });
  }

  Future<void> _rejectWebIncomingCall(_WebIncomingCall call) async {
    if (mounted) {
      setState(() {
        if (_incomingCall?.callId == call.callId) _incomingCall = null;
        _visibleIncomingCallIds.remove(call.callId);
      });
    }
    try {
      await CallService.instance.rejectIncoming(
        peerId: call.peerId,
        callId: call.callId,
      );
    } catch (_) {}
  }

  Future<void> _openWebCallPicker() async {
    final chat = _selected;
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    if (chat == null || !_canCallWebChat(chat, currentUserId)) {
      _showError('Звонок недоступен');
      return;
    }
    final peerId = chat.getPeerId(currentUserId);
    if (peerId.trim().isEmpty) {
      _showError('Звонок недоступен');
      return;
    }
    final selectedVideo = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (context) => const _WebCallTypeDialog(),
    );
    if (selectedVideo == null || !mounted) return;
    await _startWebCall(chat: chat, peerId: peerId, video: selectedVideo);
  }

  Future<void> _startWebCall({
    required Chat chat,
    required String peerId,
    required bool video,
  }) async {
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    if (!_canCallWebChat(chat, currentUserId)) {
      _showError('Звонок недоступен');
      return;
    }
    if (peerId.trim().isEmpty) {
      _showError('Звонок недоступен');
      return;
    }
    await _cancelVoiceRecording();
    if (!mounted) return;
    setState(() {
      _activeCallChat = chat;
      _activeCallPeerId = peerId;
      _activeCallId = null;
      _activeCallInitialOffer = null;
      _activeCallInitialRemoteIce = const [];
      _activeCallIncoming = false;
      _activeCallVideo = video;
    });
  }

  void _closeWebCall() {
    if (!mounted) return;
    unawaited(_cancelVoiceRecording());
    final callSnapshot = CallService.instance.snapshot;
    if (_isLiveCallState(callSnapshot.state)) {
      unawaited(
        CallService.instance.end(notifyPeer: callSnapshot.callId != null),
      );
    }
    setState(() {
      _activeCallChat = null;
      _activeCallPeerId = null;
      _activeCallId = null;
      _activeCallInitialOffer = null;
      _activeCallInitialRemoteIce = const [];
      _activeCallIncoming = false;
      _activeCallVideo = false;
    });
    unawaited(_ensureWebCallSignaling());
  }

  Future<void> _pickAndSendFiles({required bool mediaOnly}) async {
    final chat = _selected;
    if (chat == null ||
        _uploading ||
        _pickingWebAttachments ||
        !chat.canSendMessages) {
      return;
    }
    setState(() => _pickingWebAttachments = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: mediaOnly ? FileType.media : FileType.any,
        allowMultiple: true,
        withData: true,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final attachments = <_PendingWebAttachment>[];
      final rejected = <String>[];
      for (final file in result.files) {
        if (UploadLimits.exceedsMediaLimit(file.size)) {
          rejected.add(_tooLargeUploadMessage(file.name, file.size));
          continue;
        }
        final bytes = file.bytes;
        if (bytes == null || bytes.isEmpty) continue;
        final mimeType = _mimeFromName(file.name, file.extension);
        final dimensions = await _readWebMediaDimensions(
          bytes,
          mimeType: mimeType,
          fileName: file.name,
        );
        if (!mounted) return;
        attachments.add(
          _PendingWebAttachment(
            bytes: bytes,
            fileName: file.name,
            type: _attachmentTypeFromMime(
              file.name,
              mimeType,
              mediaOnly: mediaOnly,
            ),
            mimeType: mimeType,
            sizeBytes: file.size,
            width: dimensions?.width,
            height: dimensions?.height,
          ),
        );
      }
      _showRejectedUploads(rejected);
      if (mounted) {
        setState(() => _pickingWebAttachments = false);
      }
      await _previewAndSendAttachments(attachments);
    } catch (e) {
      _showError('Не удалось выбрать файл: $e');
    } finally {
      if (mounted && _pickingWebAttachments) {
        setState(() => _pickingWebAttachments = false);
      }
    }
  }

  void _handleDragEnter(html.MouseEvent event) {
    _handleDragMotion(event);
  }

  void _handleDragOver(html.MouseEvent event) {
    _handleDragMotion(event);
  }

  void _handleDragMotion(html.MouseEvent event) {
    if (!_hasDraggedFiles(event)) return;
    final selected = _selected;
    if (selected == null || !selected.canSendMessages) return;
    event.preventDefault();
    event.stopPropagation();
    _dragLeaveTimer?.cancel();
    if (!mounted || _draggingFiles || _uploading) return;
    setState(() => _draggingFiles = true);
  }

  void _handleDragLeave(html.MouseEvent event) {
    if (!_hasDraggedFiles(event)) return;
    event.preventDefault();
    event.stopPropagation();
    _dragLeaveTimer?.cancel();
    _dragLeaveTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _draggingFiles = false);
    });
  }

  Future<void> _handleDrop(html.MouseEvent event) async {
    if (!_hasDraggedFiles(event)) return;
    event.preventDefault();
    event.stopPropagation();
    _dragLeaveTimer?.cancel();
    if (mounted) setState(() => _draggingFiles = false);
    final selected = _selected;
    if (selected == null || _uploading || !selected.canSendMessages) return;
    final files = event.dataTransfer.files;
    if (files == null || files.isEmpty) return;

    final attachments = <_PendingWebAttachment>[];
    final rejected = <String>[];
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      if (UploadLimits.exceedsMediaLimit(file.size)) {
        rejected.add(_tooLargeUploadMessage(file.name, file.size));
        continue;
      }
      final bytes = await _readHtmlFile(file);
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) continue;
      final mimeType = file.type.isNotEmpty
          ? file.type
          : _mimeFromName(file.name, _extFromName(file.name));
      final dimensions = await _readWebMediaDimensions(
        bytes,
        mimeType: mimeType,
        fileName: file.name,
      );
      if (!mounted) return;
      attachments.add(
        _PendingWebAttachment(
          bytes: bytes,
          fileName: file.name,
          type: _attachmentTypeFromMime(file.name, mimeType, mediaOnly: false),
          mimeType: mimeType,
          sizeBytes: file.size,
          width: dimensions?.width,
          height: dimensions?.height,
        ),
      );
    }
    _showRejectedUploads(rejected);
    await _previewAndSendAttachments(attachments);
  }

  bool _hasDraggedFiles(html.MouseEvent event) {
    final transfer = event.dataTransfer;
    return (transfer.types?.contains('Files') ?? false) ||
        (transfer.files != null && transfer.files!.isNotEmpty);
  }

  Future<Uint8List?> _readHtmlFile(html.File file) {
    final completer = Completer<Uint8List?>();
    final reader = html.FileReader();
    reader.onError.first.then((_) {
      if (!completer.isCompleted) completer.complete(null);
    });
    reader.onLoad.first.then((_) {
      if (completer.isCompleted) return;
      final result = reader.result;
      if (result is ByteBuffer) {
        completer.complete(result.asUint8List());
      } else if (result is Uint8List) {
        completer.complete(result);
      } else {
        completer.complete(null);
      }
    });
    reader.readAsArrayBuffer(file);
    return completer.future;
  }

  Future<void> _previewAndSendAttachments(
    List<_PendingWebAttachment> attachments,
  ) async {
    final rejected = <String>[];
    final valid = attachments.where((item) {
      if (item.bytes.isEmpty) return false;
      if (UploadLimits.exceedsMediaLimit(item.bytes.length)) {
        rejected.add(_tooLargeUploadMessage(item.fileName, item.bytes.length));
        return false;
      }
      return true;
    }).toList();
    _showRejectedUploads(rejected);
    if (!mounted || valid.isEmpty) return;
    if (_attachmentPreviewOpen) {
      _addAttachmentsToOpenPreview(valid);
      return;
    }

    _attachmentPreviewOpen = true;
    _queuedPreviewAttachments.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _flushQueuedPreviewAttachments();
    });
    try {
      final draft = await showDialog<_AttachmentSendDraft>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _AttachmentPreviewDialog(
          key: _attachmentPreviewKey,
          attachments: valid,
          initialCaption: _messageController.text.trim(),
        ),
      );
      if (!mounted || draft == null || draft.attachments.isEmpty) return;
      _messageController.clear();
      await _uploadAndSendAttachments(
        draft.attachments,
        caption: draft.caption.trim(),
      );
    } finally {
      _attachmentPreviewOpen = false;
      _queuedPreviewAttachments.clear();
    }
  }

  void _addAttachmentsToOpenPreview(List<_PendingWebAttachment> attachments) {
    if (attachments.isEmpty) return;
    final preview = _attachmentPreviewKey.currentState;
    if (preview == null) {
      _queuedPreviewAttachments.addAll(attachments);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _flushQueuedPreviewAttachments();
      });
      return;
    }
    preview.addAttachments(attachments);
  }

  void _flushQueuedPreviewAttachments() {
    if (!_attachmentPreviewOpen || _queuedPreviewAttachments.isEmpty) return;
    final preview = _attachmentPreviewKey.currentState;
    if (preview == null) return;
    final queued = List<_PendingWebAttachment>.of(_queuedPreviewAttachments);
    _queuedPreviewAttachments.clear();
    preview.addAttachments(queued);
  }

  Future<void> _uploadAndSendAttachments(
    List<_PendingWebAttachment> attachments, {
    required String caption,
  }) async {
    final chat = _selected;
    if (chat == null || attachments.isEmpty || !chat.canSendMessages) return;
    setState(() => _uploading = true);
    try {
      final uploaded = <Map<String, dynamic>>[];
      for (final attachment in attachments) {
        final url = await _uploadBytesToServer(
          attachment.bytes,
          fileName: attachment.fileName,
          mimeType: attachment.mimeType,
        );
        if (url == null || url.isEmpty) {
          _showError('Не удалось загрузить ${attachment.fileName}');
          continue;
        }
        uploaded.add({
          'url': url,
          'type': attachment.type,
          'media_type': attachment.type,
          'mime': attachment.mimeType,
          'mime_type': attachment.mimeType,
          'name': attachment.fileName,
          'size': attachment.sizeBytes,
          if (attachment.width != null) 'width': attachment.width,
          if (attachment.height != null) 'height': attachment.height,
        });
      }
      if (!mounted || uploaded.isEmpty) return;
      final userId = context.read<AuthService>().currentUser?.id;
      final tempId = 'temp_web_${DateTime.now().microsecondsSinceEpoch}';
      final sent = await _chatService().sendMessageWithAttachment(
        chat.id,
        text: caption,
        attachments: uploaded,
        currentUserId: userId,
        clientTempId: tempId,
      );
      if (!mounted) return;
      if (sent != null && !_messages.any((item) => item.id == sent.id)) {
        setState(() => _messages = [..._messages, sent]);
        _saveSelectedWebMessagesCache();
        _scrollToBottom();
        _applyMessageToChatList(sent);
      } else if (sent == null) {
        _showError('Не удалось отправить медиа');
      }
      _scheduleChatSync();
    } on UploadTooLargeException catch (e) {
      _showError(_tooLargeUploadMessage(e.fileName, e.sizeBytes));
    } on MessageSendRejected catch (e) {
      _showError(e.message);
    } on DioException catch (_) {
      _showInfo('Нет соединения. Медиа не отправлено, попробуйте повторить.');
    } catch (e) {
      _showError(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _toggleRecording() async {
    if (_recording) {
      await _stopAndSendVoice();
      return;
    }
    final selected = _selected;
    if (_uploading || selected == null || !selected.canSendMessages) return;
    if (_hasLiveWebCall) {
      _showError('Сначала завершите звонок');
      return;
    }
    try {
      final hasPermission = await _recorder.hasPermission();
      if (!hasPermission) {
        _showError('Разрешите доступ к микрофону в браузере');
        return;
      }
      final preferAac = _prefersAacVoiceRecording();
      var started = await _startVoiceRecorder(
        encoder: preferAac ? AudioEncoder.aacLc : AudioEncoder.opus,
        extension: preferAac ? 'm4a' : 'webm',
        mimeType: preferAac ? 'audio/mp4' : 'audio/webm',
      );
      if (!started && preferAac) {
        started = await _startVoiceRecorder(
          encoder: AudioEncoder.opus,
          extension: 'webm',
          mimeType: 'audio/webm',
        );
      }
      if (!started) {
        _showError('Браузер не поддерживает запись голосовых сообщений');
        return;
      }
      if (!mounted) return;
      setState(() {
        _recording = true;
        _recordingStartedAt = DateTime.now();
      });
    } catch (e) {
      _showError('Не удалось начать запись: $e');
    }
  }

  bool _prefersAacVoiceRecording() {
    final ua = html.window.navigator.userAgent.toLowerCase();
    return ua.contains('iphone') ||
        ua.contains('ipad') ||
        ua.contains('ipod') ||
        (ua.contains('macintosh') && ua.contains('mobile'));
  }

  Future<bool> _startVoiceRecorder({
    required AudioEncoder encoder,
    required String extension,
    required String mimeType,
  }) async {
    try {
      await _recorder.start(
        RecordConfig(encoder: encoder),
        path: 'voice_${DateTime.now().millisecondsSinceEpoch}.$extension',
      );
      _recordingFileExtension = extension;
      _recordingMimeType = mimeType;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _stopAndSendVoice() async {
    if (!_recording) return;
    final startedAt = _recordingStartedAt;
    setState(() {
      _recording = false;
      _recordingStartedAt = null;
    });
    try {
      final path = await _recorder.stop();
      if (path == null || path.isEmpty) return;
      final isBlobUrl = Uri.parse(path).toString().startsWith('blob:');
      final response = isBlobUrl ? await _fetchBlobBytes(path) : null;
      final bytes = response;
      if (bytes == null || bytes.isEmpty) {
        _showError('Не удалось получить запись');
        return;
      }
      final duration = startedAt == null
          ? null
          : DateTime.now().difference(startedAt).inSeconds.clamp(1, 3600);
      final extension = _recordingFileExtension;
      await _uploadAndSendBytes(
        bytes,
        fileName: 'voice_${DateTime.now().millisecondsSinceEpoch}.$extension',
        type: 'voice',
        mimeType: _recordingMimeType,
        duration: duration,
        sizeBytes: bytes.length,
      );
    } catch (e) {
      _showError('Не удалось отправить голосовое: $e');
    }
  }

  Future<void> _cancelVoiceRecording({bool updateUi = true}) async {
    if (!_recording) return;
    if (updateUi && mounted) {
      setState(() {
        _recording = false;
        _recordingStartedAt = null;
      });
    } else {
      _recording = false;
      _recordingStartedAt = null;
    }
    try {
      await _recorder.stop();
    } catch (e) {
      debugPrint('cancel voice recording failed: $e');
    }
  }

  Future<Uint8List?> _fetchBlobBytes(String url) async {
    final request = await html.HttpRequest.request(
      url,
      responseType: 'arraybuffer',
    );
    final data = request.response;
    if (data is ByteBuffer) return data.asUint8List();
    if (data is Uint8List) return data;
    return null;
  }

  Future<String?> _uploadBytesToServer(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
  }) async {
    if (bytes.isEmpty) return null;
    if (UploadLimits.exceedsMediaLimit(bytes.length)) {
      throw UploadTooLargeException(
        fileName: fileName,
        sizeBytes: bytes.length,
      );
    }
    final mimeParts = mimeType.split('/');
    final mediaType = mimeParts.length == 2
        ? MediaType(mimeParts[0], mimeParts[1])
        : MediaType('application', 'octet-stream');
    final response = await _postWebUploadWithRetry(() {
      final form = FormData.fromMap({
        'file': MultipartFile.fromBytes(
          bytes,
          filename: fileName.trim().isEmpty ? 'file' : fileName.trim(),
          contentType: mediaType,
        ),
      });
      return ApiClient.I.dio.post<dynamic>(
        '/files/upload',
        data: form,
        options: Options(
          sendTimeout: _uploadTimeout,
          receiveTimeout: _uploadTimeout,
        ),
      );
    });
    if ((response.statusCode == 200 || response.statusCode == 201) &&
        response.data is Map) {
      final data = (response.data as Map).cast<String, dynamic>();
      return ApiConfig.absoluteUrl(data['url']?.toString());
    }
    return null;
  }

  Future<Response<dynamic>> _postWebUploadWithRetry(
    Future<Response<dynamic>> Function() request,
  ) async {
    for (var attempt = 0; attempt <= _uploadRetryDelays.length; attempt++) {
      try {
        final response = await request();
        final retryable = _isRetryableWebUploadStatus(response.statusCode);
        if (!retryable || attempt >= _uploadRetryDelays.length) {
          return response;
        }
        await Future<void>.delayed(_uploadRetryDelays[attempt]);
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final retryable =
            e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            (e.type == DioExceptionType.badResponse &&
                _isRetryableWebUploadStatus(status));
        if (!retryable || attempt >= _uploadRetryDelays.length) {
          rethrow;
        }
        await Future<void>.delayed(_uploadRetryDelays[attempt]);
      }
    }
    throw StateError('unreachable web upload retry state');
  }

  bool _isRetryableWebUploadStatus(int? status) =>
      status == 408 || status == 429 || (status != null && status >= 500);

  Future<void> _uploadAndSendBytes(
    Uint8List bytes, {
    required String fileName,
    required String type,
    required String mimeType,
    int? sizeBytes,
    int? duration,
  }) async {
    final chat = _selected;
    if (chat == null || !chat.canSendMessages) return;
    if (UploadLimits.exceedsMediaLimit(sizeBytes ?? bytes.length)) {
      _showError(_tooLargeUploadMessage(fileName, sizeBytes ?? bytes.length));
      return;
    }
    setState(() => _uploading = true);
    final tempId = 'temp_web_${DateTime.now().microsecondsSinceEpoch}';
    try {
      final url = await _uploadBytesToServer(
        bytes,
        fileName: fileName,
        mimeType: mimeType,
      );
      if (url == null || url.isEmpty) {
        _showError('Не удалось загрузить файл');
        return;
      }
      if (!mounted) return;
      final userId = context.read<AuthService>().currentUser?.id;
      final text = type == 'voice' ? '' : _messageController.text.trim();
      _messageController.clear();
      final sent = await _chatService().sendMessageWithAttachment(
        chat.id,
        text: text,
        attachments: [
          {
            'url': url,
            'type': type,
            'name': fileName,
            'size': sizeBytes ?? bytes.length,
            ...duration == null
                ? const <String, dynamic>{}
                : {'duration': duration},
          },
        ],
        currentUserId: userId,
        clientTempId: tempId,
      );
      if (!mounted) return;
      if (sent != null && !_messages.any((item) => item.id == sent.id)) {
        setState(() => _messages = [..._messages, sent]);
        _saveSelectedWebMessagesCache();
        _scrollToBottom();
        _applyMessageToChatList(sent);
      } else if (sent == null) {
        _showError('Не удалось отправить медиа');
      }
      _scheduleChatSync();
    } on UploadTooLargeException catch (e) {
      _showError(_tooLargeUploadMessage(e.fileName, e.sizeBytes));
    } on MessageSendRejected catch (e) {
      _showError(e.message);
    } on DioException catch (_) {
      _showInfo('Нет соединения. Медиа не отправлено, попробуйте повторить.');
    } catch (e) {
      _showError(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _toggleAudio(Message message) async {
    if (_voiceBusy || message.attachments.isEmpty) return;
    final attachment = message.attachments.firstWhere(
      (a) => _isAudioAttachment(a),
      orElse: () => message.attachments.first,
    );
    final initialAudioUrl =
        ApiConfig.absoluteUrl(attachment.url) ?? attachment.url;
    if (initialAudioUrl.trim().isEmpty) return;

    if (_playingMessageId == message.id && _audioPlaying) {
      _audioElement?.pause();
      if (mounted) {
        setState(() {
          _rememberActiveVoiceMessage(message);
          _audioPlaying = false;
          _audioEnded = false;
        });
      }
      return;
    }

    if (_playingMessageId == message.id &&
        !_audioPlaying &&
        _audioElement != null) {
      final audio = _audioElement!;
      if (_audioEnded ||
          audio.ended ||
          (audio.duration.isFinite &&
              audio.duration > 0 &&
              audio.currentTime >= audio.duration - 0.05)) {
        audio.currentTime = 0;
        if (mounted) {
          setState(() {
            _audioEnded = false;
            _playPosition = Duration.zero;
            _completedVoiceDurations.remove(message.id);
          });
        }
      }
      audio.playbackRate = _voicePlaybackSpeed;
      final playFuture = audio.play();
      if (mounted) {
        setState(() {
          _rememberActiveVoiceMessage(message);
          _audioPlaying = true;
          _audioEnded = false;
        });
      }
      try {
        await playFuture;
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _audioPlaying = false;
          _audioEnded = false;
        });
        _showError('Не удалось воспроизвести аудио');
      }
      return;
    }

    _voiceBusy = true;
    try {
      var playableAttachment = attachment;
      try {
        playableAttachment = await MediaUrlRefreshService.instance
            .refreshAttachment(attachment);
      } catch (e) {
        debugPrint('web voice url refresh skipped: $e');
      }
      final audioUrl =
          ApiConfig.absoluteUrl(playableAttachment.url) ??
          playableAttachment.url;
      if (audioUrl.trim().isEmpty) {
        throw Exception('Не удалось открыть голосовое сообщение');
      }
      final requestedStartPosition =
          _playingMessageId == message.id && !_audioEnded
          ? _playPosition
          : Duration.zero;
      _disposeAudioPlayer();
      final audioGeneration = ++_audioGeneration;
      final audio = html.AudioElement()
        ..src = audioUrl
        ..preload = 'auto'
        ..controls = false
        ..loop = false
        ..style.display = 'none'
        ..playbackRate = _voicePlaybackSpeed;
      audio
        ..setAttribute('playsinline', 'true')
        ..setAttribute('webkit-playsinline', 'true');
      _audioElement = audio;
      html.document.body?.append(audio);
      final fallbackDuration = Duration(
        seconds: playableAttachment.duration ?? attachment.duration ?? 0,
      );
      var endedMarked = false;
      var initialSeekApplied = requestedStartPosition <= Duration.zero;

      bool isCurrentAudio() {
        return mounted &&
            _playingMessageId == message.id &&
            _audioGeneration == audioGeneration &&
            identical(_audioElement, audio);
      }

      void applyInitialSeek() {
        if (initialSeekApplied || !isCurrentAudio()) return;
        final durationSeconds = audio.duration;
        final targetSeconds = requestedStartPosition.inMilliseconds / 1000;
        final cappedTarget = durationSeconds.isFinite && durationSeconds > 0
            ? targetSeconds.clamp(
                0.0,
                durationSeconds > 0.08
                    ? durationSeconds - 0.05
                    : durationSeconds,
              )
            : targetSeconds;
        try {
          audio.currentTime = cappedTarget.toDouble();
          initialSeekApplied = true;
        } catch (_) {}
      }

      void markAudioEnded() {
        if (!isCurrentAudio()) return;
        if (endedMarked) return;
        endedMarked = true;
        _lastManualAudioSeekAt = null;
        final durationSeconds = audio.duration;
        final currentSeconds = audio.currentTime;
        final currentDuration = currentSeconds.isFinite && currentSeconds > 0
            ? Duration(milliseconds: (currentSeconds * 1000).round())
            : Duration.zero;
        final resolvedDuration = durationSeconds.isFinite && durationSeconds > 0
            ? Duration(milliseconds: (durationSeconds * 1000).round())
            : (_playDuration > Duration.zero
                  ? _playDuration
                  : currentDuration > Duration.zero
                  ? currentDuration
                  : fallbackDuration);
        final completedDuration = resolvedDuration > Duration.zero
            ? resolvedDuration
            : fallbackDuration;
        try {
          audio.pause();
        } catch (_) {}
        _disposeAudioPlayer(resetElement: false);
        if (!mounted) return;
        setState(() {
          _rememberActiveVoiceMessage(message);
          _playingMessageId = message.id;
          _audioPlaying = false;
          _audioEnded = true;
          if (completedDuration > Duration.zero) {
            _playDuration = completedDuration;
            _playPosition = completedDuration;
            _completedVoiceDurations[message.id] = completedDuration;
          } else {
            _playDuration = Duration.zero;
            _playPosition = Duration.zero;
          }
        });
      }

      void syncAudioProgress() {
        if (!isCurrentAudio()) return;
        applyInitialSeek();
        if (endedMarked || _audioEnded) return;
        final seconds = audio.currentTime;
        final durationSeconds = audio.duration;
        final hasDuration = durationSeconds.isFinite && durationSeconds > 0;
        final reachedNaturalEnd =
            audio.ended ||
            (hasDuration &&
                seconds.isFinite &&
                seconds >= durationSeconds - 0.08);
        if (reachedNaturalEnd) {
          markAudioEnded();
          return;
        }
        final now = DateTime.now();
        final recentManualSeek =
            _lastManualAudioSeekAt != null &&
            now.difference(_lastManualAudioSeekAt!) <
                const Duration(milliseconds: 900);
        var nextDuration = _playDuration;
        if (durationSeconds.isFinite && durationSeconds > 0) {
          nextDuration = Duration(
            milliseconds: (durationSeconds * 1000).round(),
          );
        } else if (_playDuration == Duration.zero &&
            fallbackDuration > Duration.zero) {
          nextDuration = fallbackDuration;
        }

        var nextPlayPosition = _playPosition;
        if (seconds.isFinite && seconds >= 0) {
          final candidatePosition = Duration(
            milliseconds: (seconds * 1000).round(),
          );
          final regressedWithoutSeek =
              _audioPlaying &&
              !recentManualSeek &&
              _playPosition.inMilliseconds > 500 &&
              candidatePosition.inMilliseconds + 350 <
                  _playPosition.inMilliseconds;
          if (regressedWithoutSeek) {
            final nearEnd =
                _playDuration > Duration.zero &&
                _playPosition >=
                    _playDuration - const Duration(milliseconds: 500);
            if (nearEnd) {
              markAudioEnded();
            }
            return;
          }
          nextPlayPosition =
              nextDuration > Duration.zero && candidatePosition > nextDuration
              ? nextDuration
              : candidatePosition;
        }

        if (nextDuration == _playDuration &&
            nextPlayPosition == _playPosition) {
          return;
        }

        setState(() {
          _playDuration = nextDuration;
          _playPosition = nextPlayPosition;
        });
      }

      _audioTimeSub = audio.onTimeUpdate.listen((_) => syncAudioProgress());
      _audioDurationSub = audio.onDurationChange.listen((_) {
        applyInitialSeek();
        syncAudioProgress();
      });
      _audioProgressTimer?.cancel();
      _audioProgressTimer = Timer.periodic(
        const Duration(milliseconds: 50),
        (_) => syncAudioProgress(),
      );
      _audioEndedSub = audio.onEnded.listen((_) {
        markAudioEnded();
      });
      _audioErrorSub = audio.onError.listen((_) {
        if (!isCurrentAudio()) return;
        setState(() {
          _audioPlaying = false;
          _audioEnded = false;
        });
        _showError('Браузер не смог открыть это голосовое сообщение');
      });

      final playFuture = audio.play();
      if (!mounted) return;
      setState(() {
        _rememberActiveVoiceMessage(message);
        _playingMessageId = message.id;
        _audioPlaying = true;
        _audioEnded = false;
        _playPosition = requestedStartPosition;
        _playDuration = fallbackDuration;
        _lastManualAudioSeekAt = null;
        _completedVoiceDurations.remove(message.id);
      });
      applyInitialSeek();
      await playFuture;
      syncAudioProgress();
    } catch (e) {
      _disposeAudioPlayer();
      if (mounted) {
        setState(() {
          _playingMessageId = null;
          _activeVoiceMessage = null;
          _activeVoiceChatId = null;
          _activeVoiceChatTitle = null;
          _audioPlaying = false;
          _audioEnded = false;
          _playPosition = Duration.zero;
          _playDuration = Duration.zero;
          _lastManualAudioSeekAt = null;
        });
        _showError('Не удалось воспроизвести аудио');
      }
    } finally {
      _voiceBusy = false;
    }
  }

  Future<void> _seekAudio(Message message, double fraction) async {
    final value = fraction.clamp(0.0, 1.0).toDouble();
    final attachmentDuration = message.attachments
        .where((a) => _isAudioAttachment(a))
        .map((a) => Duration(seconds: a.duration ?? 0))
        .firstWhere(
          (duration) => duration.inMilliseconds > 0,
          orElse: () => Duration.zero,
        );
    final activeDuration = _playingMessageId == message.id
        ? _playDuration
        : Duration.zero;
    final duration =
        (activeDuration.inMilliseconds > 0 ? activeDuration : null) ??
        attachmentDuration;
    if (duration.inMilliseconds <= 0) return;

    final hadPlayer = _playingMessageId == message.id && _audioElement != null;
    if (!hadPlayer) {
      final target = Duration(
        milliseconds: (duration.inMilliseconds * value).round(),
      );
      if (_playingMessageId != message.id) {
        _disposeAudioPlayer();
      }
      if (mounted) {
        setState(() {
          _rememberActiveVoiceMessage(message);
          _playingMessageId = message.id;
          _audioPlaying = false;
          _audioEnded = value >= 0.995;
          _playDuration = duration;
          _playPosition = target > duration ? duration : target;
          _lastManualAudioSeekAt = null;
          if (_audioEnded) {
            _completedVoiceDurations[message.id] = duration;
          } else {
            _completedVoiceDurations.remove(message.id);
          }
        });
      }
      return;
    }
    final audio = _audioElement;
    if (audio == null) return;

    final target = Duration(
      milliseconds: (duration.inMilliseconds * value).round(),
    );
    try {
      final reachedEnd = target >= duration && duration > Duration.zero;
      final targetSeconds = reachedEnd
          ? (duration.inMilliseconds / 1000 - 0.02).clamp(0.0, double.infinity)
          : target.inMilliseconds / 1000;
      _lastManualAudioSeekAt = DateTime.now();
      audio.currentTime = targetSeconds;
      if (reachedEnd) {
        audio.pause();
        _disposeAudioPlayer();
      }
      if (mounted && _playingMessageId == message.id) {
        setState(() {
          _rememberActiveVoiceMessage(message);
          _audioEnded = reachedEnd;
          _playDuration = duration;
          _playPosition = reachedEnd ? duration : target;
          if (_audioEnded) _audioPlaying = false;
          if (_audioEnded) _lastManualAudioSeekAt = null;
          if (_audioEnded) {
            _completedVoiceDurations[message.id] = duration;
          } else {
            _completedVoiceDurations.remove(message.id);
          }
        });
      }
    } catch (_) {
      if (mounted) _showError('Не удалось перемотать голосовое');
    }
  }

  Future<void> _cycleVoiceSpeed() async {
    const speeds = [1.0, 1.5, 2.0];
    final current = speeds.indexWhere(
      (speed) => (speed - _voicePlaybackSpeed).abs() < 0.01,
    );
    final next = speeds[(current + 1) % speeds.length];
    if (mounted) setState(() => _voicePlaybackSpeed = next);
    try {
      _audioElement?.playbackRate = next;
    } catch (_) {
      if (mounted) _showError('Не удалось изменить скорость');
    }
  }

  void _rememberActiveVoiceMessage(Message message) {
    final selected = _selected;
    final chatId = message.chatId.trim().isNotEmpty
        ? message.chatId.trim()
        : selected?.id;
    _activeVoiceMessage = message;
    _activeVoiceChatId = chatId;
    _activeVoiceChatTitle = selected != null && selected.id == chatId
        ? _webChatTitle(selected)
        : null;
  }

  void _toggleActiveVoice() {
    final message = _activeVoiceMessage;
    if (message == null) return;
    unawaited(_toggleAudio(message));
  }

  void _seekActiveVoice(double fraction) {
    final message = _activeVoiceMessage;
    if (message == null) return;
    unawaited(_seekAudio(message, fraction));
  }

  void _closeActiveVoice() {
    _disposeAudioPlayer();
    if (!mounted) return;
    setState(() {
      _playingMessageId = null;
      _activeVoiceMessage = null;
      _activeVoiceChatId = null;
      _activeVoiceChatTitle = null;
      _audioPlaying = false;
      _audioEnded = false;
      _playPosition = Duration.zero;
      _playDuration = Duration.zero;
      _lastManualAudioSeekAt = null;
    });
  }

  void _disposeAudioPlayer({bool resetElement = true}) {
    _audioGeneration++;
    _audioProgressTimer?.cancel();
    _audioProgressTimer = null;
    unawaited(_audioTimeSub?.cancel());
    unawaited(_audioDurationSub?.cancel());
    unawaited(_audioEndedSub?.cancel());
    unawaited(_audioErrorSub?.cancel());
    _audioTimeSub = null;
    _audioDurationSub = null;
    _audioEndedSub = null;
    _audioErrorSub = null;
    final audio = _audioElement;
    _audioElement = null;
    if (audio != null) {
      try {
        audio.pause();
        audio.remove();
        if (resetElement) {
          audio.removeAttribute('src');
          audio.load();
        }
      } catch (_) {}
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
    );
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFF1E88E5),
      ),
    );
  }

  void _showRejectedUploads(List<String> messages) {
    if (!mounted || messages.isEmpty) return;
    final shown = messages.length == 1
        ? messages.first
        : 'Не добавлено файлов: ${messages.length}. Максимальный размер файла - ${UploadLimits.formatBytes(UploadLimits.maxMediaBytes)}.';
    _showError(shown);
  }

  String _tooLargeUploadMessage(String fileName, int sizeBytes) {
    final name = fileName.trim().isEmpty ? 'Файл' : fileName.trim();
    return '$name слишком большой (${UploadLimits.formatBytes(sizeBytes)}). '
        'Максимум ${UploadLimits.formatBytes(UploadLimits.maxMediaBytes)}.';
  }

  Future<void> _logout() async {
    await context.read<AuthService>().logout(switchToNext: false);
  }

  String get _screenLockStoragePrefix {
    final user = context.read<AuthService>().currentUser;
    final id = user?.id.trim().isNotEmpty == true
        ? user!.id.trim()
        : (user?.username.trim().isNotEmpty == true
              ? user!.username.trim()
              : 'guest');
    return '$_webScreenLockStorageRoot$id';
  }

  String _screenLockKey(String name) => '$_screenLockStoragePrefix.$name';

  Future<void> _prepareWebLockSettings() async {
    final hadLegacyMobileLock = hasLegacyWebMobileAppLockArtifacts();
    await clearLegacyWebMobileAppLockArtifacts();
    if (hadLegacyMobileLock) {
      _clearAllWebLockSettingsStorage();
    }
    _clearStaleWebLockSettingsStorage();
    if (!mounted) return;
    _loadWebLockSettings();
  }

  void _clearWebLockSettingsStorage() {
    _clearWebLockSettingsStorageForPrefix(_screenLockStoragePrefix);
  }

  void _clearWebLockSettingsStorageForPrefix(String prefix) {
    final storage = html.window.localStorage;
    for (final name in _webScreenLockStorageNames) {
      storage.remove('$prefix.$name');
    }
  }

  void _clearAllWebLockSettingsStorage() {
    final storage = html.window.localStorage;
    final keys = storage.keys
        .where((key) => key.startsWith(_webScreenLockStorageRoot))
        .toList(growable: false);
    for (final key in keys) {
      storage.remove(key);
    }
  }

  void _clearStaleWebLockSettingsStorage() {
    final storage = html.window.localStorage;
    final prefixes = <String>{};
    for (final key in storage.keys.toList(growable: false)) {
      if (!key.startsWith(_webScreenLockStorageRoot)) continue;
      final separator = key.lastIndexOf('.');
      if (separator <= _webScreenLockStorageRoot.length) continue;
      final name = key.substring(separator + 1);
      if (_webScreenLockStorageNames.contains(name)) {
        prefixes.add(key.substring(0, separator));
      }
    }

    for (final prefix in prefixes) {
      final schema = storage['$prefix.schema'];
      final hasSecret =
          (storage['$prefix.hash'] ?? '').isNotEmpty ||
          (storage['$prefix.salt'] ?? '').isNotEmpty;
      if ((schema != null && schema != _webScreenLockSchema) ||
          (schema == null && hasSecret)) {
        _clearWebLockSettingsStorageForPrefix(prefix);
      }
    }
  }

  int _normalizeLockMinutes(int value) {
    const allowed = [1, 15, 60];
    return allowed.contains(value) ? value : 15;
  }

  String _newScreenLockSalt() {
    final source =
        '${DateTime.now().microsecondsSinceEpoch}:'
        '${html.window.navigator.userAgent}:'
        '${_screenLockStoragePrefix.hashCode}';
    return sha256.convert(utf8.encode(source)).toString();
  }

  String _hashScreenLockPassword(String password, String salt) {
    var digest = sha256.convert(utf8.encode('$salt:$password')).toString();
    for (var i = 0; i < 2048; i++) {
      digest = sha256.convert(utf8.encode('$salt:$digest:$i')).toString();
    }
    return digest;
  }

  void _loadWebLockSettings() {
    final storage = html.window.localStorage;
    final hash = storage[_screenLockKey('hash')] ?? '';
    final salt = storage[_screenLockKey('salt')] ?? '';
    final schema = storage[_screenLockKey('schema')] ?? '';
    if (schema.isNotEmpty && schema != _webScreenLockSchema) {
      _clearWebLockSettingsStorage();
    }
    if (schema.isEmpty && (hash.isNotEmpty || salt.isNotEmpty)) {
      _clearWebLockSettingsStorage();
    }
    final nextHash = storage[_screenLockKey('hash')] ?? '';
    final nextSalt = storage[_screenLockKey('salt')] ?? '';
    final nextSchema = storage[_screenLockKey('schema')] ?? '';
    final enabled =
        storage[_screenLockKey('enabled')] == '1' &&
        nextSchema == _webScreenLockSchema &&
        nextHash.isNotEmpty &&
        nextSalt.isNotEmpty;
    final minutes = _normalizeLockMinutes(
      int.tryParse(storage[_screenLockKey('minutes')] ?? '') ?? 15,
    );
    final locked = enabled && storage[_screenLockKey('locked')] == '1';
    if (!mounted) return;
    setState(() {
      _screenLockEnabled = enabled;
      _screenLockMinutes = minutes;
      _screenLocked = locked;
      _lastActivityAt = DateTime.now();
    });
    _scheduleScreenLockTimer();
  }

  bool _verifyScreenLockPassword(String password) {
    final storage = html.window.localStorage;
    if (storage[_screenLockKey('schema')] != _webScreenLockSchema) {
      return false;
    }
    final salt = storage[_screenLockKey('salt')] ?? '';
    final hash = storage[_screenLockKey('hash')] ?? '';
    if (salt.isEmpty || hash.isEmpty) return false;
    return _hashScreenLockPassword(password, salt) == hash;
  }

  void _trackWebActivity() {
    if (!_screenLockEnabled || _screenLocked) return;
    _lastActivityAt = DateTime.now();
    _scheduleScreenLockTimer();
  }

  void _handleWebKeyDown(html.KeyboardEvent event) {
    _trackWebActivity();
    final shouldInsert = _shouldRedirectTypingToComposer(event);
    final shouldFocus =
        shouldInsert || _shouldFocusComposerForEditingKey(event);
    if (!shouldFocus) return;

    event.preventDefault();
    _messageFocusNode.requestFocus();

    if (!shouldInsert) return;

    final key = event.key;
    if (key == null || key.length != 1) return;
    final value = _messageController.value;
    final text = value.text;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    final safeStart = start.clamp(0, text.length).toInt();
    final safeEnd = end.clamp(safeStart, text.length).toInt();
    final updated = text.replaceRange(safeStart, safeEnd, key);
    _messageController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: safeStart + key.length),
    );
  }

  bool _shouldRedirectTypingToComposer(html.KeyboardEvent event) {
    if (!_canRedirectKeyToComposer(event)) return false;
    final key = event.key;
    if (key == null ||
        key.length != 1 ||
        key == 'Dead' ||
        key == '\n' ||
        key == '\r' ||
        key == '\t') {
      return false;
    }
    return true;
  }

  bool _shouldFocusComposerForEditingKey(html.KeyboardEvent event) {
    if (!_canRedirectKeyToComposer(event) || _messageController.text.isEmpty) {
      return false;
    }
    switch (event.key) {
      case 'Backspace':
      case 'Delete':
      case 'ArrowLeft':
      case 'ArrowRight':
      case 'Home':
      case 'End':
        return true;
    }
    return false;
  }

  bool _canRedirectKeyToComposer(html.KeyboardEvent event) {
    if (!_shouldAutoFocusComposer(allowTouchDevice: true) ||
        _messageFocusNode.hasFocus ||
        _hasBlockingRouteOverlay() ||
        event.defaultPrevented ||
        event.ctrlKey ||
        event.metaKey ||
        event.altKey) {
      return false;
    }
    final target = event.target;
    if (_isEditableHtmlTarget(target)) return false;
    return !_isEditableHtmlTarget(html.document.activeElement);
  }

  bool _isEditableHtmlTarget(Object? target) {
    if (target is html.InputElement ||
        target is html.TextAreaElement ||
        target is html.SelectElement) {
      return true;
    }
    return target is html.Element && target.isContentEditable == true;
  }

  bool _hasBlockingRouteOverlay() {
    try {
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return true;
      final navigator = Navigator.maybeOf(context, rootNavigator: true);
      return navigator?.canPop() ?? false;
    } catch (_) {
      return false;
    }
  }

  void _handleWebVisibilityChange() {
    if (html.document.visibilityState == 'visible') {
      unawaited(WebSocketService.connect(force: true));
      unawaited(_ensureWebCallSignaling());
      _scheduleWebRingingPollBurst('visibility_visible');
      _scheduleChatSync(delay: Duration.zero);
      if (_screenLockEnabled && !_screenLocked) {
        if (_screenLockTimedOut()) {
          _lockWebScreen();
        } else {
          _scheduleScreenLockTimer();
        }
      }
      return;
    }
    if (_screenLockEnabled && !_screenLocked) {
      _screenLockTimer?.cancel();
    }
    unawaited(MessageCacheService.flushNow());
  }

  bool _screenLockTimedOut() {
    if (!_screenLockEnabled) return false;
    final timeout = Duration(minutes: _screenLockMinutes);
    return DateTime.now().difference(_lastActivityAt) >= timeout;
  }

  void _scheduleScreenLockTimer() {
    _screenLockTimer?.cancel();
    if (!_screenLockEnabled || _screenLocked) return;
    final timeout = Duration(minutes: _screenLockMinutes);
    final elapsed = DateTime.now().difference(_lastActivityAt);
    final remaining = timeout - elapsed;
    _screenLockTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      _lockWebScreen,
    );
  }

  void _lockWebScreen() {
    if (!_screenLockEnabled || _screenLocked || !mounted) return;
    html.window.localStorage[_screenLockKey('locked')] = '1';
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _settingsOpen = false;
      _screenLocked = true;
    });
    _screenLockTimer?.cancel();
  }

  bool _unlockWebScreen(String password) {
    if (!_verifyScreenLockPassword(password)) return false;
    html.window.localStorage[_screenLockKey('locked')] = '0';
    if (!mounted) return true;
    setState(() {
      _screenLocked = false;
      _lastActivityAt = DateTime.now();
    });
    _scheduleScreenLockTimer();
    return true;
  }

  Future<void> _openWebLockSettings() async {
    final result = await showDialog<_WebLockSettingsResult>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (context) => _WebLockSettingsDialog(
        enabled: _screenLockEnabled,
        minutes: _screenLockMinutes,
        verifyPassword: _verifyScreenLockPassword,
      ),
    );
    if (result == null || !mounted) return;

    final storage = html.window.localStorage;
    if (result.disabled) {
      _clearWebLockSettingsStorage();
      setState(() {
        _screenLockEnabled = false;
        _screenLocked = false;
        _screenLockMinutes = 15;
      });
      _screenLockTimer?.cancel();
      return;
    }

    final newPassword = result.newPassword;
    if (newPassword != null && newPassword.isNotEmpty) {
      final salt = _newScreenLockSalt();
      storage[_screenLockKey('salt')] = salt;
      storage[_screenLockKey('hash')] = _hashScreenLockPassword(
        newPassword,
        salt,
      );
    }
    storage[_screenLockKey('enabled')] = '1';
    storage[_screenLockKey('minutes')] = result.minutes.toString();
    storage[_screenLockKey('locked')] = '0';
    storage[_screenLockKey('schema')] = _webScreenLockSchema;
    setState(() {
      _screenLockEnabled = true;
      _screenLocked = false;
      _screenLockMinutes = result.minutes;
      _lastActivityAt = DateTime.now();
    });
    _scheduleScreenLockTimer();
  }

  void _scrollToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_messageScrollController.hasClients) return;
      const target = 0.0;
      if (jump) {
        _messageScrollController.jumpTo(target);
      } else {
        _messageScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _openSettings() async {
    if (!mounted) return;
    setState(() => _settingsOpen = true);
  }

  String _peerIdForChat(Chat chat) {
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    if (currentUserId.isEmpty) return '';
    final fromModel = chat.getPeerId(currentUserId).trim();
    if (fromModel.isNotEmpty) return fromModel;
    for (final participant in chat.participants) {
      final id = _participantUserId(participant);
      if (id.isNotEmpty && id != currentUserId) return id;
    }
    return '';
  }

  void _requestWebPresenceForChat(Chat chat) {
    if (!_isPersonalPeerChat(chat)) return;
    final peerId = _peerIdForChat(chat);
    if (peerId.isNotEmpty) WebSocketService.requestOnlineStatus(peerId);
  }

  void _handleWebTypingEvent(Map<String, dynamic> data) {
    final selected = _selected;
    if (selected == null) return;
    final chatId = data['chat_id']?.toString() ?? data['chatId']?.toString();
    if (chatId != null && chatId.isNotEmpty && chatId != selected.id) return;
    final userId = data['user_id']?.toString() ?? data['userId']?.toString();
    final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
    if (userId == null || userId.isEmpty || userId == currentUserId) return;
    if (userId != _peerIdForChat(selected)) return;

    final isTyping =
        data['is_typing'] == true ||
        data['typing'] == true ||
        data['isTyping'] == true;
    _peerTypingTimer?.cancel();
    if (!mounted) return;
    setState(() => _selectedPeerTyping = isTyping);
    if (isTyping) {
      _peerTypingTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _selectedPeerTyping = false);
      });
    }
  }

  void _handleWebOnlineStatus(Map<String, dynamic> data) {
    final userId = data['user_id']?.toString() ?? data['userId']?.toString();
    if (userId == null || userId.isEmpty || !mounted) return;
    final isOnline = data['is_online'] == true || data['online'] == true;
    final lastSeen =
        data['last_seen']?.toString() ??
        data['lastSeen']?.toString() ??
        data['seen_at']?.toString();

    Chat applyPresence(Chat chat) {
      if (chat.type != 'personal' && chat.type != 'private') return chat;
      if (_peerIdForChat(chat) != userId) return chat;
      final participants = chat.participants
          .map((participant) {
            if (_participantUserId(participant) != userId) return participant;
            return {
              ...participant,
              'is_online': isOnline,
              'isOnline': isOnline,
              'last_seen': lastSeen ?? '',
              'lastSeen': lastSeen ?? '',
            };
          })
          .toList(growable: false);
      return chat.copyWith(
        isOnline: isOnline,
        lastSeen: lastSeen ?? '',
        participants: participants,
      );
    }

    setState(() {
      _chats = _chats.map(applyPresence).toList(growable: false);
      _archivedChats = _archivedChats
          .map(applyPresence)
          .toList(growable: false);
      final selected = _selected;
      if (selected != null) {
        _selected = applyPresence(selected);
        if (!isOnline) _selectedPeerTyping = false;
      }
    });
    _saveWebChatCache();
  }

  void _replaceChatLocally(Chat updated) {
    _chats = _chats
        .map((item) => item.id == updated.id ? updated : item)
        .toList();
    _archivedChats = _archivedChats
        .map((item) => item.id == updated.id ? updated : item)
        .toList();
    if (_selected?.id == updated.id) {
      _selected = updated;
    }
  }

  Future<Chat> _resolveChatForProfile(Chat chat) async {
    if (_peerIdForChat(chat).isNotEmpty) return chat;
    try {
      final fresh = await _chatService().getChat(chat.id);
      if (fresh != null && mounted) {
        setState(() => _replaceChatLocally(fresh));
        return fresh;
      }
    } catch (e) {
      debugPrint('web profile chat refresh failed: $e');
    }
    return chat;
  }

  bool _isPersonalPeerChat(Chat chat) {
    final type = chat.type.toLowerCase();
    return (type == 'personal' || type == 'private') &&
        !_isSavedChat(chat) &&
        _peerIdForChat(chat).isNotEmpty;
  }

  Future<void> _openChatProfile(Chat chat) async {
    final resolvedChat = await _resolveChatForProfile(chat);
    if (!mounted) return;
    final peerId = _peerIdForChat(resolvedChat);
    if (peerId.isEmpty) {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.42),
        builder: (context) => _WebChatInfoDialog(chat: resolvedChat),
      );
      return;
    }
    final service = _chatService();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (context) => _WebUserProfileDialog(
        userFuture: service.getUserById(peerId),
        fallbackName: _webChatTitle(resolvedChat),
        fallbackAvatarUrl: resolvedChat.avatarUrl,
        isOnline: resolvedChat.isOnline,
        lastSeen: resolvedChat.lastSeen,
        onSetBlocked: (blocked) => _setPeerBlocked(resolvedChat, blocked),
        onDeleteChat: () => _deleteChatFromDialog(resolvedChat),
      ),
    );
  }

  Future<void> _openChatSearch(Chat chat) async {
    final service = _chatService();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.36),
      builder: (context) => _WebMessageSearchDialog(
        chatTitle: _webChatTitle(chat),
        onSearch: (query) => service.searchMessages(chat.id, query, limit: 30),
      ),
    );
  }

  Future<void> _archiveChat(Chat chat) async {
    final next = !chat.isArchived;
    final ok = await _chatService().archiveChat(chat.id, archive: next);
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось обновить архив');
      return;
    }
    setState(() {
      final updated = chat.copyWith(isArchived: next);
      if (next) {
        _chats = _chats.where((item) => item.id != chat.id).toList();
        _archivedChats = _sortChatsForSidebar([
          updated,
          ..._archivedChats.where((item) => item.id != chat.id),
        ]);
      } else {
        _archivedChats = _archivedChats
            .where((item) => item.id != chat.id)
            .toList();
        _chats = _sortChatsForSidebar([
          updated,
          ..._chats.where((item) => item.id != chat.id),
        ]);
        if (_showArchivedChats && _archivedChats.isEmpty) {
          _showArchivedChats = false;
        }
      }
      if (_selected?.id == chat.id) {
        _selected = updated;
      }
    });
    _saveWebChatCache();
    _scheduleChatSync();
  }

  Future<void> _toggleChatMuted(Chat chat) async {
    final next = !chat.isMuted;
    final ok = await _chatService().setChatMuted(chat.id, next);
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось обновить уведомления');
      return;
    }
    setState(() {
      _chats = _chats
          .map(
            (item) => item.id == chat.id ? item.copyWith(isMuted: next) : item,
          )
          .toList();
      _archivedChats = _archivedChats
          .map(
            (item) => item.id == chat.id ? item.copyWith(isMuted: next) : item,
          )
          .toList();
      if (_selected?.id == chat.id) {
        _selected = _selected!.copyWith(isMuted: next);
      }
    });
    _saveWebChatCache();
    _scheduleChatSync();
  }

  Future<void> _toggleChatPinned(Chat chat) async {
    final next = !chat.isPinned;
    final ok = await _chatService().setChatPinned(chat.id, next);
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось обновить закрепление');
      return;
    }
    setState(() {
      _chats = _sortChatsForSidebar(
        _chats.map(
          (item) => item.id == chat.id ? item.copyWith(isPinned: next) : item,
        ),
      );
      _archivedChats = _sortChatsForSidebar(
        _archivedChats.map(
          (item) => item.id == chat.id ? item.copyWith(isPinned: next) : item,
        ),
      );
      if (_selected?.id == chat.id) {
        _selected = _selected!.copyWith(isPinned: next);
      }
    });
    _saveWebChatCache();
    _scheduleChatSync();
  }

  Future<void> _markChatReadFromMenu(Chat chat) async {
    final ok = await _chatService().markAsRead(chat.id, '');
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось пометить чат прочитанным');
      return;
    }
    _markChatReadLocal(chat.id);
    _scheduleChatSync();
  }

  Future<void> _markChatUnread(Chat chat) async {
    if ((chat.lastMessage ?? '').trim().isEmpty) return;
    final ok = await _chatService().markAsUnread(chat.id);
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось пометить чат непрочитанным');
      return;
    }
    _markChatUnreadLocal(chat.id);
    _scheduleChatSync();
  }

  Future<void> _clearChatHistory(Chat chat) async {
    final confirmed = await _confirmWebAction(
      title: 'Очистить чат?',
      message: 'История этого чата будет удалена только у вас.',
      actionLabel: 'Очистить',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final ok = await _chatService().clearHistoryForMe(chat.id);
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось очистить чат');
      return;
    }
    if (_selected?.id == chat.id) {
      setState(() => _messages = const []);
      unawaited(MessageCacheService.clearChat(chat.id));
    }
    _markChatReadLocal(chat.id);
    _saveWebChatCache();
    _scheduleChatSync();
  }

  Future<void> _deleteChat(Chat chat) async {
    final confirmed = await _confirmWebAction(
      title: 'Удалить чат?',
      message: _isPersonalPeerChat(chat)
          ? 'Чат будет удалён из вашего списка. У собеседника он останется.'
          : 'Чат будет удалён из вашего списка.',
      actionLabel: 'Удалить',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final ok = await _chatService().deleteChat(chat.id);
    if (!mounted) return;
    if (!ok) {
      _showError('Не удалось удалить чат');
      return;
    }
    setState(() {
      _chats = _chats.where((item) => item.id != chat.id).toList();
      _archivedChats = _archivedChats
          .where((item) => item.id != chat.id)
          .toList();
      if (_showArchivedChats && _archivedChats.isEmpty) {
        _showArchivedChats = false;
      }
      if (_selected?.id == chat.id) {
        _selected = null;
        _messages = const [];
        _compactChatOpen = false;
      }
    });
    _syncDocumentTitle();
    _saveWebChatCache();
    unawaited(MessageCacheService.clearChat(chat.id));
    _scheduleChatSync();
  }

  Future<bool> _setPeerBlocked(Chat chat, bool blocked) async {
    final peerId = _peerIdForChat(chat);
    if (peerId.isEmpty) {
      _showError(
        blocked
            ? 'Нельзя заблокировать этот чат'
            : 'Нельзя разблокировать этот чат',
      );
      return false;
    }

    if (blocked) {
      final confirmed = await _confirmWebAction(
        title: 'Заблокировать пользователя?',
        message: 'Он не сможет отправлять вам сообщения и звонить.',
        actionLabel: 'Заблокировать',
        destructive: true,
      );
      if (!confirmed || !mounted) return false;
    }

    try {
      final privacy = PrivacyService();
      final ok = blocked
          ? await privacy.blockUser(peerId)
          : await privacy.unblockUser(peerId);
      if (!mounted) return false;
      if (!ok) {
        _showError(
          blocked
              ? 'Не удалось заблокировать пользователя'
              : 'Не удалось разблокировать пользователя',
        );
        return false;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            blocked
                ? 'Пользователь заблокирован'
                : 'Пользователь разблокирован',
          ),
        ),
      );
      return true;
    } catch (e) {
      if (mounted) {
        _showError(
          blocked
              ? 'Не удалось заблокировать пользователя'
              : 'Не удалось разблокировать пользователя',
        );
      }
      return false;
    }
  }

  Future<void> _togglePeerBlockedFromMenu(Chat chat) async {
    final resolvedChat = await _resolveChatForProfile(chat);
    if (!mounted) return;
    final peerId = _peerIdForChat(resolvedChat);
    if (peerId.isEmpty) {
      _showError('Нельзя изменить блокировку этого чата');
      return;
    }

    final user = await _chatService().getUserById(peerId);
    if (!mounted) return;
    final currentlyBlocked = user?.isBlocked == true;
    await _setPeerBlocked(resolvedChat, !currentlyBlocked);
  }

  Future<void> _deleteChatFromDialog(Chat chat) async {
    Navigator.of(context, rootNavigator: true).maybePop();
    await _deleteChat(chat);
  }

  Future<bool> _confirmWebAction({
    required String title,
    required String message,
    required String actionLabel,
    bool destructive = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(backgroundColor: Colors.redAccent)
                : null,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  void _clearSidebarSearch() {
    _sidebarSearchDebounce?.cancel();
    _query = '';
    _searchController.clear();
    _sidebarUserResults = const [];
    _sidebarUserSearchLoading = false;
    _sidebarUserSearchRan = false;
  }

  void _onSidebarSearchChanged(String value) {
    final clean = normalizeUserSearchInput(value);
    _sidebarSearchDebounce?.cancel();
    setState(() {
      _query = value;
      if (clean.length < 2) {
        _sidebarUserResults = const [];
        _sidebarUserSearchLoading = false;
        _sidebarUserSearchRan = false;
      } else {
        _sidebarUserSearchLoading = true;
        _sidebarUserSearchRan = true;
      }
    });

    if (clean.length < 2) return;
    _sidebarSearchDebounce = Timer(
      const Duration(milliseconds: 280),
      () => _runSidebarUserSearch(clean),
    );
  }

  Future<void> _runSidebarUserSearch(String clean) async {
    final auth = context.read<AuthService>();
    final currentUserId = auth.currentUser?.id;
    final users = await _chatService().searchUsers(clean, limit: 12);
    if (!mounted || normalizeUserSearchInput(_searchController.text) != clean) {
      return;
    }
    setState(() {
      _sidebarUserResults = users
          .where((user) => user.id.isNotEmpty && user.id != currentUserId)
          .toList(growable: false);
      _sidebarUserSearchLoading = false;
      _sidebarUserSearchRan = true;
    });
  }

  List<Chat> get _filteredChats {
    final q = _normalizeWebLocalSearch(_query);
    final source = _showArchivedChats ? _archivedChats : _chats;
    if (q.isEmpty) return source;
    final tokens = q.split(' ').where((token) => token.isNotEmpty).toList();
    return source.where((chat) {
      final fields = _webChatSearchFields(
        chat,
      ).map(_normalizeWebLocalSearch).where((field) => field.isNotEmpty);
      return tokens.every(
        (token) => fields.any((field) => field.contains(token)),
      );
    }).toList();
  }

  List<String> _webChatSearchFields(Chat chat) {
    return [
      _webChatTitle(chat),
      chat.name,
      chat.description ?? '',
      chat.lastMessage ?? '',
      chat.type == 'personal' ? 'личный personal private диалог' : chat.type,
      ...chat.participants.expand(
        (p) => [
          p['display_name']?.toString() ?? '',
          p['displayName']?.toString() ?? '',
          p['username']?.toString() ?? '',
          p['email']?.toString() ?? '',
          p['id']?.toString() ?? '',
        ],
      ),
      ...chat.participantIds,
    ];
  }

  String _normalizeWebLocalSearch(String value) {
    return normalizeUserSearchInput(value)
        .replaceAll('@', '')
        .replaceAll('ё', 'е')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  int get _archivedUnreadCount =>
      _archivedChats.fold<int>(0, (sum, chat) => sum + chat.unreadCount);

  void _toggleArchivedChats() {
    setState(() {
      _clearSidebarSearch();
      _showArchivedChats = !_showArchivedChats;
      _selected = null;
      _messages = const [];
      _compactChatOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final isDark = baseTheme.brightness == Brightness.dark;
    final user = context.watch<AuthService>().currentUser;
    final media = MediaQuery.of(context);
    final viewportSize =
        _viewportSize == Size.zero ||
            _viewportSize.width < 240 ||
            _viewportSize.height < 320
        ? media.size
        : _viewportSize;
    final fixedMedia = media.copyWith(
      size: viewportSize,
      padding: media.padding.copyWith(bottom: 0),
      viewPadding: media.viewPadding.copyWith(bottom: 0),
    );

    return MediaQuery(
      data: fixedMedia,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: viewportSize.width,
          height: viewportSize.height,
          child: Theme(
            data: baseTheme.copyWith(
              hoverColor: _WebPalette.accentDeep.withValues(alpha: 0.08),
              splashColor: _WebPalette.accentDeep.withValues(alpha: 0.10),
              highlightColor: _WebPalette.accentDeep.withValues(alpha: 0.12),
              dividerColor: isDark
                  ? _WebPalette.darkBorder.withValues(alpha: 0.58)
                  : _WebPalette.lightBorder,
              textSelectionTheme: TextSelectionThemeData(
                cursorColor: _WebPalette.accent,
                selectionColor: _WebPalette.accent.withValues(alpha: 0.30),
                selectionHandleColor: _WebPalette.accentDeep,
              ),
              popupMenuTheme: PopupMenuThemeData(
                color: isDark ? _WebPalette.darkPanelSoft : Colors.white,
                surfaceTintColor: Colors.transparent,
                elevation: 18,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_WebRadius.lg),
                  side: BorderSide(
                    color: isDark
                        ? _WebPalette.darkBorder.withValues(alpha: 0.72)
                        : _WebPalette.lightBorder,
                  ),
                ),
                textStyle: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF17202B),
                  fontWeight: FontWeight.w700,
                ),
              ),
              tooltipTheme: TooltipThemeData(
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1A2430)
                      : const Color(0xFF17202B),
                  borderRadius: BorderRadius.circular(_WebRadius.sm),
                ),
                textStyle: const TextStyle(color: Colors.white, fontSize: 12),
              ),
              snackBarTheme: SnackBarThemeData(
                backgroundColor: isDark
                    ? _WebPalette.darkPanelSoft
                    : const Color(0xFF17202B),
                behavior: SnackBarBehavior.floating,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_WebRadius.md),
                ),
              ),
            ),
            child: Scaffold(
              resizeToAvoidBottomInset: true,
              backgroundColor: isDark
                  ? _WebPalette.darkCanvas
                  : _WebPalette.lightCanvas,
              body: SizedBox.expand(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final mode = _WebLayoutMode.fromWidth(
                      width,
                      mobile: _mobileBreakpoint,
                      tablet: _tabletBreakpoint,
                      desktop: _desktopBreakpoint,
                    );
                    final effectiveWsState = _effectiveWsState;
                    final compactShowingChat =
                        mode.isMobile && _compactChatOpen && _selected != null;
                    final showSidebarVoicePlayer =
                        mode.isMobile && !compactShowingChat;
                    final sidebar = _ChatSidebar(
                      user: user,
                      chats: _filteredChats,
                      storyGroups: _storyGroups,
                      userResults: _sidebarUserResults,
                      searchQuery: _query,
                      userSearchLoading: _sidebarUserSearchLoading,
                      userSearchRan: _sidebarUserSearchRan,
                      archivedCount: _archivedChats.length,
                      archivedUnreadCount: _archivedUnreadCount,
                      showingArchived: _showArchivedChats,
                      selected: _selected,
                      loading: _loadingChats,
                      storiesLoading: _storiesLoading || _storyPublishing,
                      searchController: _searchController,
                      wsState: effectiveWsState,
                      activeVoiceMessage: showSidebarVoicePlayer
                          ? _activeVoiceMessage
                          : null,
                      activeVoiceChatTitle: _activeVoiceChatTitle,
                      audioPlaying: _audioPlaying,
                      audioEnded: _audioEnded,
                      voicePlaybackSpeed: _voicePlaybackSpeed,
                      playPosition: _playPosition,
                      playDuration: _playDuration,
                      dense: !mode.isDesktop,
                      onToggleActiveVoice: _toggleActiveVoice,
                      onSeekActiveVoice: _seekActiveVoice,
                      onCycleVoiceSpeed: () => unawaited(_cycleVoiceSpeed()),
                      onCloseActiveVoice: _closeActiveVoice,
                      onSearchChanged: _onSidebarSearchChanged,
                      onUserSelected: _openOrCreatePersonalChat,
                      onNewChat: _openNewChat,
                      onRefresh: () => _refreshSidebarData(
                        showLoading: true,
                        includeSavedLookup: true,
                      ),
                      onCreateStory: _openCreateStoryMenu,
                      onOpenStory: _openStoryGroup,
                      onSettings: _openSettings,
                      onToggleArchived: _toggleArchivedChats,
                      onChatSelected: _selectChat,
                      onOpenProfile: _openChatProfile,
                      onToggleMute: _toggleChatMuted,
                      onTogglePin: _toggleChatPinned,
                      onMarkRead: _markChatReadFromMenu,
                      onMarkUnread: _markChatUnread,
                      onArchive: _archiveChat,
                      onClearHistory: _clearChatHistory,
                      onDeleteChat: _deleteChat,
                      onBlockPeer: _togglePeerBlockedFromMenu,
                    );
                    final pane = _ChatPane(
                      chat: _selected,
                      messages: _messages,
                      wsState: effectiveWsState,
                      loading: _loadingMessages,
                      sending: _sending || _uploading || _pickingWebAttachments,
                      deletingMessages: _deletingMessages,
                      selectedMessageIds: _selectedMessageIds,
                      recording: _recording,
                      playingMessageId: _playingMessageId,
                      audioPlaying: _audioPlaying,
                      audioEnded: _audioEnded,
                      completedVoiceDurations: _completedVoiceDurations,
                      voicePlaybackSpeed: _voicePlaybackSpeed,
                      playPosition: _playPosition,
                      playDuration: _playDuration,
                      activeVoiceMessage: _activeVoiceMessage,
                      activeVoiceChatId: _activeVoiceChatId,
                      activeVoiceChatTitle: _activeVoiceChatTitle,
                      peerTyping: _selectedPeerTyping,
                      controller: _messageController,
                      messageFocusNode: _messageFocusNode,
                      scrollController: _messageScrollController,
                      showBackButton: mode.isMobile,
                      canSendMessages:
                          _selected == null || _selected!.canSendMessages,
                      onBack: () => setState(() => _compactChatOpen = false),
                      onSend: _send,
                      onPickMedia: () => _pickAndSendFiles(mediaOnly: true),
                      onPickFile: () => _pickAndSendFiles(mediaOnly: false),
                      onToggleRecording: _toggleRecording,
                      onToggleAudio: _toggleAudio,
                      onSeekAudio: _seekAudio,
                      onCycleVoiceSpeed: () => unawaited(_cycleVoiceSpeed()),
                      onToggleActiveVoice: _toggleActiveVoice,
                      onSeekActiveVoice: _seekActiveVoice,
                      onCloseActiveVoice: _closeActiveVoice,
                      onToggleMessageSelection: _toggleMessageSelection,
                      onStartMessageSelection: _startMessageSelection,
                      onClearMessageSelection: _clearMessageSelection,
                      onDeleteSelectedMessages: _confirmDeleteSelectedMessages,
                      onDeleteMessage: _confirmDeleteMessage,
                      onRetryMessage: _retryWebMessage,
                      onSearch: () => _openChatSearch(_selected!),
                      onToggleMute: () => _toggleChatMuted(_selected!),
                      onOpenProfile: () => _openChatProfile(_selected!),
                      onStartCall: _openWebCallPicker,
                    );

                    final Widget messenger;
                    if (mode.isMobile) {
                      final showChat = _compactChatOpen && _selected != null;
                      messenger = AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeOutCubic,
                        child: SizedBox.expand(
                          key: ValueKey(showChat ? 'chat' : 'list'),
                          child: showChat ? pane : sidebar,
                        ),
                      );
                    } else {
                      final sidebarWidth = mode.sidebarWidth(width);
                      messenger = Row(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            width: sidebarWidth,
                            decoration: BoxDecoration(
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: isDark ? 0.24 : 0.08,
                                  ),
                                  blurRadius: 20,
                                  offset: const Offset(8, 0),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: sidebar,
                          ),
                          VerticalDivider(
                            width: 1,
                            color: isDark
                                ? _WebPalette.darkBorder.withValues(alpha: 0.64)
                                : _WebPalette.lightBorder,
                          ),
                          Expanded(child: pane),
                        ],
                      );
                    }

                    return ClipRect(
                      child: Stack(
                        children: [
                          Positioned.fill(child: messenger),
                          if (_draggingFiles && _selected != null)
                            const Positioned.fill(child: _DropFilesOverlay()),
                          if (_settingsOpen)
                            _SettingsOverlay(
                              width: width,
                              user: user,
                              notificationPermission:
                                  _browserNotificationPermission,
                              webPushStatusLabel: _webPushStatusLabel,
                              webPushServiceConfigured:
                                  _webPushServiceConfigured,
                              screenLockEnabled: _screenLockEnabled,
                              screenLockMinutes: _screenLockMinutes,
                              pwaInstallAvailable: _pwaInstallAvailable,
                              pwaInstalled: _pwaInstalled,
                              onClose: () =>
                                  setState(() => _settingsOpen = false),
                              onRefresh: () => _loadChats(
                                showLoading: true,
                                includeSavedLookup: true,
                              ),
                              onLogout: _logout,
                              onRequestNotifications:
                                  _requestBrowserNotifications,
                              onInstallPwa: _installPwa,
                              onOpenScreenLock: _openWebLockSettings,
                              onLockNow: _screenLockEnabled
                                  ? _lockWebScreen
                                  : null,
                            ),
                          if (_incomingCall != null && _activeCallChat == null)
                            Positioned.fill(
                              child: _WebIncomingCallOverlay(
                                call: _incomingCall!,
                                onAccept: (call) =>
                                    unawaited(_acceptWebIncomingCall(call)),
                                onReject: (call) =>
                                    unawaited(_rejectWebIncomingCall(call)),
                              ),
                            ),
                          if (_activeCallChat != null &&
                              _activeCallPeerId != null)
                            Positioned.fill(
                              child: _WebCallOverlay(
                                chat: _activeCallChat!,
                                peerId: _activeCallPeerId!,
                                isVideo: _activeCallVideo,
                                incoming: _activeCallIncoming,
                                callId: _activeCallId,
                                initialOffer: _activeCallInitialOffer,
                                initialRemoteIce: _activeCallInitialRemoteIce,
                                onClose: _closeWebCall,
                              ),
                            ),
                          if (_screenLocked)
                            Positioned.fill(
                              child: _WebScreenLockOverlay(
                                user: user,
                                onUnlock: _unlockWebScreen,
                                onLogout: _logout,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _WebLayoutMode {
  mobile,
  tablet,
  desktop,
  wide;

  bool get isMobile => this == _WebLayoutMode.mobile;
  bool get isTablet => this == _WebLayoutMode.tablet;
  bool get isDesktop =>
      this == _WebLayoutMode.desktop || this == _WebLayoutMode.wide;

  static _WebLayoutMode fromWidth(
    double width, {
    required double mobile,
    required double tablet,
    required double desktop,
  }) {
    if (width < mobile) return _WebLayoutMode.mobile;
    if (width < tablet) return _WebLayoutMode.tablet;
    if (width < desktop) return _WebLayoutMode.desktop;
    return _WebLayoutMode.wide;
  }

  double sidebarWidth(double width) {
    return switch (this) {
      _WebLayoutMode.mobile => 0,
      _WebLayoutMode.tablet =>
        (width * 0.38).clamp(300.0, _WebSizes.sidebarMedium + 20).toDouble(),
      _WebLayoutMode.desktop =>
        (width * 0.32).clamp(360.0, _WebSizes.sidebarDesktop + 40).toDouble(),
      _WebLayoutMode.wide =>
        (width * 0.27)
            .clamp(_WebSizes.sidebarDesktop, _WebSizes.sidebarDesktop + 40)
            .toDouble(),
    };
  }
}

String _webChatTitle(Chat chat) {
  return _isWebSavedChat(chat) ? 'Избранное' : chat.name;
}

bool _isWebSavedChat(Chat chat) {
  final name = chat.name.trim().toLowerCase();
  return chat.isSavedMessages ||
      name == 'saved messages' ||
      name == 'favorites' ||
      name == 'избранное' ||
      (chat.type == 'personal' &&
          (chat.participantIds.length <= 1 || chat.participants.length == 1));
}

bool _canCallWebChat(Chat chat, [String? currentUserId]) {
  return chat.canStartCall(currentUserId ?? '');
}

class _SettingsOverlay extends StatelessWidget {
  final double width;
  final User? user;
  final String notificationPermission;
  final String webPushStatusLabel;
  final bool webPushServiceConfigured;
  final bool screenLockEnabled;
  final int screenLockMinutes;
  final bool pwaInstallAvailable;
  final bool pwaInstalled;
  final VoidCallback onClose;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onLogout;
  final VoidCallback onRequestNotifications;
  final Future<void> Function() onInstallPwa;
  final VoidCallback onOpenScreenLock;
  final VoidCallback? onLockNow;

  const _SettingsOverlay({
    required this.width,
    required this.user,
    required this.notificationPermission,
    required this.webPushStatusLabel,
    required this.webPushServiceConfigured,
    required this.screenLockEnabled,
    required this.screenLockMinutes,
    required this.pwaInstallAvailable,
    required this.pwaInstalled,
    required this.onClose,
    required this.onRefresh,
    required this.onLogout,
    required this.onRequestNotifications,
    required this.onInstallPwa,
    required this.onOpenScreenLock,
    required this.onLockNow,
  });

  @override
  Widget build(BuildContext context) {
    final panelWidth = width < 520 ? width : 360.0;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: onClose,
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.28)),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: panelWidth,
            height: double.infinity,
            child: _WebSettingsPanel(
              user: user,
              notificationPermission: notificationPermission,
              webPushStatusLabel: webPushStatusLabel,
              webPushServiceConfigured: webPushServiceConfigured,
              screenLockEnabled: screenLockEnabled,
              screenLockMinutes: screenLockMinutes,
              pwaInstallAvailable: pwaInstallAvailable,
              pwaInstalled: pwaInstalled,
              onClose: onClose,
              onRefresh: onRefresh,
              onLogout: onLogout,
              onRequestNotifications: onRequestNotifications,
              onInstallPwa: onInstallPwa,
              onOpenScreenLock: onOpenScreenLock,
              onLockNow: onLockNow,
            ),
          ),
        ),
      ],
    );
  }
}

class _WebStoryActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _WebStoryActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : const Color(0xFFF3F7FC),
        borderRadius: BorderRadius.circular(_WebRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_WebRadius.md),
          hoverColor: _WebPalette.accentDeep.withValues(alpha: 0.10),
          child: Padding(
            padding: const EdgeInsets.all(_WebSpacing.md),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _WebPalette.accentDeep.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(_WebRadius.md),
                  ),
                  child: Icon(icon, color: _WebPalette.accentDeep),
                ),
                const SizedBox(width: _WebSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: _WebSpacing.sm),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebStoryArchiveDialog extends StatelessWidget {
  final User user;
  final List<StoryItem> stories;

  const _WebStoryArchiveDialog({required this.user, required this.stories});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width - 48).clamp(320.0, 560.0).toDouble();
    final maxHeight = (size.height - 96).clamp(360.0, 620.0).toDouble();
    final name = user.displayName.trim().isNotEmpty
        ? user.displayName.trim()
        : user.username.trim().isNotEmpty
        ? user.username.trim()
        : 'Мои статусы';

    return Dialog(
      backgroundColor: isDark ? _WebPalette.darkPanel : Colors.white,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_WebRadius.lg),
      ),
      child: SizedBox(
        width: width,
        height: maxHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 10, 10),
              child: Row(
                children: [
                  _WebAvatar(url: user.avatarUrl, name: name, radius: 20),
                  const SizedBox(width: _WebSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Архив статусов',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '$name · ${stories.length}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white54 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: isDark ? Colors.white10 : Colors.black12),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: stories.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: _WebSpacing.sm),
                itemBuilder: (context, index) {
                  final story = stories[index];
                  return _WebStoryArchiveTile(
                    story: story,
                    onTap: () => Navigator.of(context).pop(story),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WebStoryArchiveTile extends StatelessWidget {
  final StoryItem story;
  final VoidCallback onTap;

  const _WebStoryArchiveTile({required this.story, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final active = story.isActive;
    final statusLabel = active
        ? _storyArchiveTimeLeft(story.timeLeft)
        : 'Истек';
    final durationLabel = story.hasMedia
        ? _storyArchiveDuration(story.effectiveDurationSeconds)
        : null;
    final audienceLabel = _storyArchiveAudience(story);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.045)
            : const Color(0xFFF3F7FC),
        borderRadius: BorderRadius.circular(_WebRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_WebRadius.md),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final tight = constraints.maxWidth < 430;
                return Row(
                  children: [
                    _WebStoryArchivePreview(story: story),
                    const SizedBox(width: _WebSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _storyArchiveTitle(story),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              if (!tight) ...[
                                const SizedBox(width: _WebSpacing.sm),
                                _WebStoryArchivePill(
                                  icon: active
                                      ? Icons.bolt_rounded
                                      : Icons.history_rounded,
                                  label: statusLabel,
                                  active: active,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _formatStoryArchiveDate(story.createdAt),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _WebStoryArchivePill(
                                icon: story.isVideo
                                    ? Icons.videocam_rounded
                                    : story.isImage
                                    ? Icons.image_rounded
                                    : Icons.text_fields_rounded,
                                label: _storyArchiveType(story),
                              ),
                              _WebStoryArchivePill(
                                icon: Icons.visibility_rounded,
                                label: story.viewsCount.toString(),
                              ),
                              _WebStoryArchivePill(
                                icon: Icons.favorite_rounded,
                                label: story.reactionsCount.toString(),
                              ),
                              _WebStoryArchivePill(
                                icon: Icons.people_alt_rounded,
                                label: audienceLabel,
                              ),
                              if (durationLabel != null)
                                _WebStoryArchivePill(
                                  icon: Icons.timer_rounded,
                                  label: durationLabel,
                                ),
                              if (tight)
                                _WebStoryArchivePill(
                                  icon: active
                                      ? Icons.bolt_rounded
                                      : Icons.history_rounded,
                                  label: statusLabel,
                                  active: active,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 22,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _WebStoryArchivePill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;

  const _WebStoryArchivePill({
    required this.icon,
    required this.label,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = active
        ? const Color(0xFF64B5F6)
        : (isDark ? Colors.white60 : Colors.black54);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: active
            ? const Color(0xFF1E88E5).withValues(alpha: 0.18)
            : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
        borderRadius: BorderRadius.circular(_WebRadius.pill),
        border: Border.all(
          color: active
              ? const Color(0xFF64B5F6).withValues(alpha: 0.22)
              : (isDark ? Colors.white10 : Colors.black12),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WebStoryArchivePreview extends StatelessWidget {
  final StoryItem story;

  const _WebStoryArchivePreview({required this.story});

  @override
  Widget build(BuildContext context) {
    final background = story.backgroundColor != null
        ? _safeStoryColor(story.backgroundColor!)
        : const Color(0xFF1E88E5);
    final mediaUrl = story.mediaUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_WebRadius.sm),
      child: SizedBox(
        width: 54,
        height: 54,
        child: story.isImage && mediaUrl != null
            ? Image.network(mediaUrl, fit: BoxFit.cover)
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: story.isText ? background : const Color(0xFF101923),
                ),
                child: Center(
                  child: Icon(
                    story.isVideo
                        ? Icons.play_arrow_rounded
                        : story.isImage
                        ? Icons.image_rounded
                        : Icons.text_fields_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
      ),
    );
  }
}

String _storyArchiveTitle(StoryItem story) {
  final caption = story.caption?.trim();
  if (caption != null && caption.isNotEmpty) return caption;
  if (story.isVideo) return 'Видео-статус';
  if (story.isImage) return 'Фото-статус';
  return 'Текстовый статус';
}

String _storyArchiveType(StoryItem story) {
  if (story.isVideo) return 'Видео';
  if (story.isImage) return 'Фото';
  return 'Текст';
}

String? _storyArchiveDuration(int? seconds) {
  if (seconds == null || seconds <= 0) return null;
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '$minutes:${rest.toString().padLeft(2, '0')}';
}

String _storyArchiveTimeLeft(Duration duration) {
  if (duration <= Duration.zero) return 'Истек';
  if (duration.inHours >= 1) return 'ещё ${duration.inHours} ч';
  return 'ещё ${duration.inMinutes.clamp(1, 59)} мин';
}

String _storyArchiveAudience(StoryItem story) {
  return switch (story.normalizedAudience) {
    'global' => 'Канал Nexus',
    'public' => 'Все',
    'selected' =>
      story.includeUsersCount > 0
          ? 'Выбранные ${story.includeUsersCount}'
          : 'Выбранные',
    _ =>
      story.excludeUsersCount > 0
          ? 'Кроме ${story.excludeUsersCount}'
          : story.includeUsersCount > 0
          ? 'Контакты +${story.includeUsersCount}'
          : 'Контакты',
  };
}

String _formatStoryArchiveDate(DateTime value) {
  final local = value.toLocal();
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day.$month.${local.year} · $hour:$minute';
}

Color _safeStoryColor(String value) {
  try {
    final raw = value.trim().replaceFirst('#', '');
    return Color(int.parse('FF$raw', radix: 16));
  } catch (_) {
    return const Color(0xFF1E88E5);
  }
}

class _WebStoryMediaPublishResult {
  final String caption;
  final int? durationSeconds;

  const _WebStoryMediaPublishResult({
    required this.caption,
    required this.durationSeconds,
  });
}

class _WebStoryMediaPreviewDialog extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  final String mediaType;
  final String mimeType;

  const _WebStoryMediaPreviewDialog({
    required this.bytes,
    required this.fileName,
    required this.mediaType,
    required this.mimeType,
  });

  @override
  State<_WebStoryMediaPreviewDialog> createState() =>
      _WebStoryMediaPreviewDialogState();
}

class _WebStoryMediaPreviewDialogState
    extends State<_WebStoryMediaPreviewDialog> {
  final _captionController = TextEditingController();
  VideoPlayerController? _videoController;
  Future<void>? _videoInit;
  String? _blobUrl;

  bool get _isVideo => widget.mediaType == 'video';

  @override
  void initState() {
    super.initState();
    if (_isVideo) {
      final blob = html.Blob(<Object>[widget.bytes], widget.mimeType);
      final url = html.Url.createObjectUrlFromBlob(blob);
      _blobUrl = url;
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      _videoController = controller;
      _videoInit = controller.initialize().then((_) {
        controller.setLooping(true);
        controller.play();
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    _videoController?.dispose();
    final blobUrl = _blobUrl;
    if (blobUrl != null) {
      html.Url.revokeObjectUrl(blobUrl);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? _WebPalette.darkPanel : Colors.white;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = MediaQuery.sizeOf(context);
          final width = (viewport.width - 40).clamp(280.0, 680.0).toDouble();
          final height = (viewport.height - 40).clamp(420.0, 720.0).toDouble();
          return ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width, maxHeight: height),
            child: Material(
              color: surface,
              borderRadius: BorderRadius.circular(_WebRadius.lg),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: _WebPalette.accentDeep.withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(_WebRadius.md),
                          ),
                          child: Icon(
                            _isVideo
                                ? Icons.play_circle_outline_rounded
                                : Icons.image_outlined,
                            color: _WebPalette.accentDeep,
                          ),
                        ),
                        const SizedBox(width: _WebSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Предпросмотр статуса',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                widget.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Отмена',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(_WebRadius.lg),
                        child: ColoredBox(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : const Color(0xFFF3F7FC),
                          child: _isVideo ? _buildVideo() : _buildImage(),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _captionController,
                            minLines: 1,
                            maxLines: 3,
                            maxLength: 500,
                            decoration: InputDecoration(
                              counterText: '',
                              hintText: 'Подпись',
                              filled: true,
                              fillColor: isDark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : const Color(0xFFF3F7FC),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(
                                  _WebRadius.md,
                                ),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: _WebSpacing.md),
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.pop(
                              context,
                              _WebStoryMediaPublishResult(
                                caption: _captionController.text.trim(),
                                durationSeconds:
                                    _resolvedVideoDurationSeconds(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Опубликовать'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildImage() {
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: Image.memory(
          widget.bytes,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => _previewError(),
        ),
      ),
    );
  }

  int? _resolvedVideoDurationSeconds() {
    if (!_isVideo) return null;
    final duration = _videoController?.value.duration;
    if (duration == null || duration <= Duration.zero) return null;
    return (duration.inMilliseconds / 1000).ceil().clamp(3, 30).toInt();
  }

  Widget _buildVideo() {
    final controller = _videoController;
    if (controller == null) return _previewError();
    return FutureBuilder<void>(
      future: _videoInit,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!controller.value.isInitialized) return _previewError();
        return Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: controller.value.aspectRatio == 0
                    ? 9 / 16
                    : controller.value.aspectRatio,
                child: VideoPlayer(controller),
              ),
            ),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                return AnimatedOpacity(
                  opacity: value.isPlaying ? 0 : 1,
                  duration: const Duration(milliseconds: 160),
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(18),
                      backgroundColor: Colors.black.withValues(alpha: 0.46),
                    ),
                    onPressed: () {
                      value.isPlaying ? controller.pause() : controller.play();
                    },
                    child: Icon(
                      value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 34,
                    ),
                  ),
                );
              },
            ),
            Positioned(
              left: 14,
              right: 14,
              bottom: 14,
              child: VideoProgressIndicator(
                controller,
                allowScrubbing: true,
                colors: const VideoProgressColors(
                  playedColor: _WebPalette.accent,
                  bufferedColor: Colors.white38,
                  backgroundColor: Colors.white24,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _previewError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Text(
          'Не удалось открыть ${widget.fileName}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _WebNewChatDialog extends StatefulWidget {
  final AuthService auth;
  final List<Chat> existingChats;

  const _WebNewChatDialog({required this.auth, required this.existingChats});

  @override
  State<_WebNewChatDialog> createState() => _WebNewChatDialogState();
}

class _WebNewChatDialogState extends State<_WebNewChatDialog> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<User> _results = const [];
  bool _loading = false;
  bool _hasSearched = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 280),
      () => _runSearch(value),
    );
  }

  Future<void> _runSearch(String value) async {
    final clean = normalizeUserSearchInput(value);
    if (clean.length < 2) {
      if (mounted) {
        setState(() {
          _results = const [];
          _loading = false;
          _hasSearched = false;
        });
      }
      return;
    }

    setState(() {
      _loading = true;
      _hasSearched = true;
    });
    final found = await ChatService(
      authService: widget.auth,
    ).searchUsers(clean, limit: 12);
    if (!mounted || normalizeUserSearchInput(_controller.text) != clean) {
      return;
    }
    setState(() {
      _results = found;
      _loading = false;
    });
  }

  bool _hasExistingChat(User user) {
    return widget.existingChats.any((chat) {
      if (chat.type != 'personal') return false;
      if (chat.participantIds.contains(user.id)) return true;
      return chat.participants.any(
        (participant) => participant['id']?.toString() == user.id,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = MediaQuery.sizeOf(context);
          final width = viewport.width < 560 ? viewport.width - 28 : 520.0;
          final height = viewport.height < 720 ? viewport.height - 48 : 620.0;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width.clamp(280.0, 520.0),
              maxHeight: height.clamp(360.0, 620.0),
            ),
            child: Material(
              color: isDark ? const Color(0xFF111821) : Colors.white,
              borderRadius: BorderRadius.circular(_WebRadius.lg),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 10, 10),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF1E88E5,
                            ).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(_WebRadius.md),
                          ),
                          child: const Icon(
                            Icons.edit_square,
                            color: Color(0xFF1E88E5),
                          ),
                        ),
                        const SizedBox(width: _WebSpacing.md),
                        const Expanded(
                          child: Text(
                            'Новый чат',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Закрыть',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                    child: TextField(
                      controller: _controller,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: _onChanged,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Имя, username или email',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _loading
                            ? const Padding(
                                padding: EdgeInsets.all(13),
                                child: SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : null,
                        filled: true,
                        fillColor: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : const Color(0xFFF2F5F9),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(_WebRadius.md),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _loading && _results.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : _results.isEmpty
                        ? _NewChatEmptyState(hasSearched: _hasSearched)
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
                            itemCount: _results.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: _WebSpacing.xs),
                            itemBuilder: (context, index) {
                              final user = _results[index];
                              final title = user.displayName.isNotEmpty
                                  ? user.displayName
                                  : user.username;
                              final subtitle = user.username.isNotEmpty
                                  ? '@${user.username}'
                                  : (user.email.isNotEmpty
                                        ? user.email
                                        : 'Пользователь');
                              final existing = _hasExistingChat(user);
                              final disabled = user.isBlocked || user.blockedMe;
                              final disabledLabel = user.isBlocked
                                  ? 'Заблокирован'
                                  : 'Недоступен';
                              return MouseRegion(
                                cursor: disabled
                                    ? SystemMouseCursors.basic
                                    : SystemMouseCursors.click,
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(
                                      _WebRadius.md,
                                    ),
                                    onTap: disabled
                                        ? null
                                        : () => Navigator.of(context).pop(user),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: _WebSpacing.sm,
                                        vertical: _WebSpacing.sm,
                                      ),
                                      child: Row(
                                        children: [
                                          _WebAvatar(
                                            url: user.avatarUrl,
                                            name: title,
                                            radius: 22,
                                          ),
                                          const SizedBox(width: _WebSpacing.md),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                Text(
                                                  subtitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: isDark
                                                        ? Colors.white54
                                                        : Colors.black54,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (disabled)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: Colors.redAccent
                                                    .withValues(alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      _WebRadius.pill,
                                                    ),
                                              ),
                                              child: Text(
                                                disabledLabel,
                                                maxLines: 1,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.redAccent,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            )
                                          else if (existing)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(
                                                  0xFF1E88E5,
                                                ).withValues(alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      _WebRadius.pill,
                                                    ),
                                              ),
                                              child: const Text(
                                                'Уже есть',
                                                maxLines: 1,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Color(0xFF1E88E5),
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _NewChatEmptyState extends StatelessWidget {
  final bool hasSearched;

  const _NewChatEmptyState({required this.hasSearched});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(_WebSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasSearched ? Icons.person_search_rounded : Icons.search_rounded,
              size: 42,
              color: isDark ? Colors.white30 : Colors.black26,
            ),
            const SizedBox(height: _WebSpacing.md),
            Text(
              hasSearched ? 'Пользователь не найден' : 'Найдите пользователя',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: _WebSpacing.xs),
            Text(
              hasSearched
                  ? 'Проверьте имя, username или email'
                  : 'Введите минимум 2 символа',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AdaptiveIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final double width;
  final VoidCallback? onPressed;
  final Color? foregroundColor;

  const _AdaptiveIconButton({
    required this.icon,
    required this.tooltip,
    required this.width,
    required this.onPressed,
    this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolvedForeground =
        foregroundColor ?? (isDark ? Colors.white70 : const Color(0xFF314152));
    return MouseRegion(
      cursor: onPressed == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: SizedBox.square(
        dimension: _WebAdaptiveSizes.buttonSize(width),
        child: IconButton(
          tooltip: tooltip,
          padding: _WebAdaptiveSizes.buttonPadding(width),
          onPressed: onPressed,
          style: IconButton.styleFrom(
            foregroundColor: resolvedForeground,
            disabledForegroundColor: isDark ? Colors.white24 : Colors.black26,
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(_WebRadius.md),
            ),
            hoverColor: _WebPalette.accentDeep.withValues(
              alpha: isDark ? 0.16 : 0.10,
            ),
            highlightColor: _WebPalette.accentDeep.withValues(
              alpha: isDark ? 0.20 : 0.14,
            ),
          ),
          iconSize: _WebAdaptiveSizes.iconSize(width),
          icon: Icon(icon),
        ),
      ),
    );
  }
}

class _AdaptivePopupMenuButton<T> extends StatelessWidget {
  final double width;
  final String tooltip;
  final List<PopupMenuEntry<T>> Function(BuildContext context) itemBuilder;
  final PopupMenuItemSelected<T>? onSelected;
  final bool enabled;

  const _AdaptivePopupMenuButton({
    required this.width,
    required this.tooltip,
    required this.itemBuilder,
    this.onSelected,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: SizedBox.square(
        dimension: _WebAdaptiveSizes.buttonSize(width),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(_WebRadius.md),
          child: PopupMenuButton<T>(
            tooltip: tooltip,
            enabled: enabled,
            padding: EdgeInsets.zero,
            iconSize: _WebAdaptiveSizes.iconSize(width),
            itemBuilder: itemBuilder,
            onSelected: onSelected,
            icon: Icon(
              Icons.more_vert_rounded,
              color: isDark ? Colors.white70 : const Color(0xFF314152),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(_WebRadius.lg),
            ),
            color: isDark ? _WebPalette.darkPanelSoft : Colors.white,
            surfaceTintColor: Colors.transparent,
          ),
        ),
      ),
    );
  }
}

class _SidebarHeader extends StatelessWidget {
  final User? user;
  final WsConnectionState wsState;
  final Future<void> Function() onNewChat;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onSettings;

  const _SidebarHeader({
    required this.user,
    required this.wsState,
    required this.onNewChat,
    required this.onRefresh,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 360;
        final medium = width >= 360 && width < 430;
        final avatarRadius = _WebAdaptiveSizes.avatarRadius(width);
        final horizontal = width < 360 ? _WebSpacing.md : _WebSpacing.lg;
        final showNewChat = width >= 300;
        final showRefresh = !compact && !medium;

        return Padding(
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [
                        _WebPalette.darkPanelSoft.withValues(alpha: 0.92),
                        _WebPalette.darkPanel.withValues(alpha: 0.94),
                      ]
                    : const [Colors.white, _WebPalette.lightPanelAlt],
              ),
              borderRadius: BorderRadius.circular(_WebRadius.lg),
              border: Border.all(
                color: isDark
                    ? _WebPalette.darkBorder.withValues(alpha: 0.62)
                    : _WebPalette.lightBorder,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.05),
                  blurRadius: 18,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 6 : 8,
                vertical: 6,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: _WebSizes.headerHeight - 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () => unawaited(onSettings()),
                            borderRadius: BorderRadius.circular(_WebRadius.md),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 4,
                              ),
                              child: Row(
                                children: [
                                  _WebAvatar(
                                    url: user?.avatarUrl,
                                    name: user?.displayName ?? 'Nexus',
                                    radius: avatarRadius,
                                  ),
                                  SizedBox(
                                    width: width < 360
                                        ? _WebSpacing.sm
                                        : _WebSpacing.md,
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          user?.displayName ?? 'Nexus',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _ChatSidebar.wsLabel(wsState),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color:
                                                wsState ==
                                                    WsConnectionState.connected
                                                ? const Color(0xFF2E7D32)
                                                : (isDark
                                                      ? Colors.white54
                                                      : Colors.black45),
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
                    ),
                    SizedBox(
                      width: width < 360 ? _WebSpacing.xs : _WebSpacing.sm,
                    ),
                    if (showNewChat)
                      _AdaptiveIconButton(
                        width: width,
                        tooltip: 'Новый чат',
                        icon: Icons.edit_square,
                        onPressed: onNewChat,
                      ),
                    if (showRefresh)
                      _AdaptiveIconButton(
                        width: width,
                        tooltip: 'Обновить',
                        icon: Icons.refresh_rounded,
                        onPressed: onRefresh,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SidebarSearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _SidebarSearchField({
    required this.controller,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 360;
        final horizontal = compact ? _WebSpacing.md : _WebSpacing.lg;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            0,
            horizontal,
            _WebSpacing.md,
          ),
          child: TextField(
            controller: controller,
            onChanged: onChanged,
            maxLines: 1,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Поиск',
              prefixIcon: Icon(
                Icons.search_rounded,
                size: _WebAdaptiveSizes.iconSize(width),
              ),
              prefixIconConstraints: BoxConstraints(
                minWidth: compact ? 38 : 44,
                minHeight: compact ? 38 : 44,
              ),
              filled: true,
              fillColor: isDark
                  ? _WebPalette.darkInput.withValues(alpha: 0.86)
                  : _WebPalette.lightInput,
              contentPadding: EdgeInsets.symmetric(
                horizontal: compact ? _WebSpacing.sm : _WebSpacing.md,
                vertical: compact ? _WebSpacing.sm : _WebSpacing.md,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(_WebRadius.md),
                borderSide: BorderSide(
                  color: isDark ? Colors.white10 : const Color(0xFFE1E7F0),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(_WebRadius.md),
                borderSide: BorderSide(
                  color: isDark
                      ? _WebPalette.darkBorder.withValues(alpha: 0.60)
                      : _WebPalette.lightBorder,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(_WebRadius.md),
                borderSide: const BorderSide(
                  color: _WebPalette.accent,
                  width: 1.3,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ArchiveSwitchTile extends StatelessWidget {
  final int count;
  final int unreadCount;
  final bool showingArchived;
  final bool dense;
  final VoidCallback onTap;

  const _ArchiveSwitchTile({
    required this.count,
    required this.unreadCount,
    required this.showingArchived,
    required this.dense,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final horizontal = dense ? _WebSpacing.sm : _WebSpacing.md;
    final foreground = isDark ? Colors.white : const Color(0xFF17202B);
    final muted = isDark ? Colors.white54 : Colors.black54;
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, _WebSpacing.sm),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Material(
          color: showingArchived
              ? const Color(0xFF1E88E5).withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(_WebRadius.md),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(_WebRadius.md),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: dense ? _WebSpacing.sm : _WebSpacing.md,
                vertical: dense ? _WebSpacing.sm : 10,
              ),
              child: Row(
                children: [
                  Icon(
                    showingArchived
                        ? Icons.arrow_back_rounded
                        : Icons.archive_outlined,
                    size: dense ? 20 : 22,
                    color: showingArchived
                        ? const Color(0xFF1E88E5)
                        : foreground,
                  ),
                  const SizedBox(width: _WebSpacing.md),
                  Expanded(
                    child: Text(
                      showingArchived ? 'Все чаты' : 'Архив',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: foreground,
                      ),
                    ),
                  ),
                  if (!showingArchived && count > 0) ...[
                    Text(
                      count.toString(),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: muted,
                      ),
                    ),
                    const SizedBox(width: _WebSpacing.sm),
                  ],
                  if (unreadCount > 0)
                    _UnreadPill(count: unreadCount, muted: false),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatSidebar extends StatelessWidget {
  final User? user;
  final List<Chat> chats;
  final List<StoryGroup> storyGroups;
  final List<User> userResults;
  final String searchQuery;
  final bool userSearchLoading;
  final bool userSearchRan;
  final int archivedCount;
  final int archivedUnreadCount;
  final bool showingArchived;
  final Chat? selected;
  final bool loading;
  final bool storiesLoading;
  final bool dense;
  final TextEditingController searchController;
  final WsConnectionState wsState;
  final Message? activeVoiceMessage;
  final String? activeVoiceChatTitle;
  final bool audioPlaying;
  final bool audioEnded;
  final double voicePlaybackSpeed;
  final Duration playPosition;
  final Duration playDuration;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<User> onUserSelected;
  final Future<void> Function() onNewChat;
  final Future<void> Function() onRefresh;
  final VoidCallback onCreateStory;
  final ValueChanged<StoryGroup> onOpenStory;
  final Future<void> Function() onSettings;
  final VoidCallback onToggleActiveVoice;
  final ValueChanged<double> onSeekActiveVoice;
  final VoidCallback onCycleVoiceSpeed;
  final VoidCallback onCloseActiveVoice;
  final VoidCallback onToggleArchived;
  final ValueChanged<Chat> onChatSelected;
  final ValueChanged<Chat> onOpenProfile;
  final ValueChanged<Chat> onToggleMute;
  final ValueChanged<Chat> onTogglePin;
  final ValueChanged<Chat> onMarkRead;
  final ValueChanged<Chat> onMarkUnread;
  final ValueChanged<Chat> onArchive;
  final ValueChanged<Chat> onClearHistory;
  final ValueChanged<Chat> onDeleteChat;
  final ValueChanged<Chat> onBlockPeer;

  const _ChatSidebar({
    required this.user,
    required this.chats,
    required this.storyGroups,
    required this.userResults,
    required this.searchQuery,
    required this.userSearchLoading,
    required this.userSearchRan,
    required this.archivedCount,
    required this.archivedUnreadCount,
    required this.showingArchived,
    required this.selected,
    required this.loading,
    required this.storiesLoading,
    required this.dense,
    required this.searchController,
    required this.wsState,
    required this.activeVoiceMessage,
    required this.activeVoiceChatTitle,
    required this.audioPlaying,
    required this.audioEnded,
    required this.voicePlaybackSpeed,
    required this.playPosition,
    required this.playDuration,
    required this.onSearchChanged,
    required this.onUserSelected,
    required this.onNewChat,
    required this.onRefresh,
    required this.onCreateStory,
    required this.onOpenStory,
    required this.onSettings,
    required this.onToggleActiveVoice,
    required this.onSeekActiveVoice,
    required this.onCycleVoiceSpeed,
    required this.onCloseActiveVoice,
    required this.onToggleArchived,
    required this.onChatSelected,
    required this.onOpenProfile,
    required this.onToggleMute,
    required this.onTogglePin,
    required this.onMarkRead,
    required this.onMarkUnread,
    required this.onArchive,
    required this.onClearHistory,
    required this.onDeleteChat,
    required this.onBlockPeer,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final width = constraints.maxWidth;
        final localDense = dense || width < 360;
        final listPadding = localDense ? _WebSpacing.xs : _WebSpacing.sm;
        final userSearchActive =
            normalizeUserSearchInput(searchQuery).length >= 2;
        final showUserSection =
            userSearchActive &&
            (userSearchLoading || userSearchRan || userResults.isNotEmpty);
        final showEmptyState =
            !loading &&
            chats.isEmpty &&
            (!showUserSection ||
                (!userSearchLoading && userResults.isEmpty && userSearchRan));

        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? const [
                      Color(0xFF101923),
                      Color(0xFF0D151E),
                      Color(0xFF0B121A),
                    ]
                  : const [
                      Colors.white,
                      Color(0xFFFAFCFF),
                      _WebPalette.lightPanelAlt,
                    ],
            ),
          ),
          child: Column(
            children: [
              _SidebarHeader(
                user: user,
                wsState: wsState,
                onNewChat: onNewChat,
                onRefresh: onRefresh,
                onSettings: onSettings,
              ),
              _SidebarSearchField(
                controller: searchController,
                onChanged: onSearchChanged,
              ),
              if (!userSearchActive)
                StoryStatusTray(
                  currentUser: user,
                  groups: storyGroups,
                  loading: storiesLoading,
                  dense: localDense,
                  onCreateStory: onCreateStory,
                  onOpenStory: onOpenStory,
                ),
              if (activeVoiceMessage != null)
                _WebVoiceMiniPlayer(
                  message: activeVoiceMessage!,
                  chatTitle: activeVoiceChatTitle,
                  playing: audioPlaying,
                  ended: audioEnded,
                  speed: voicePlaybackSpeed,
                  position: playPosition,
                  duration: playDuration,
                  onToggle: onToggleActiveVoice,
                  onSeek: onSeekActiveVoice,
                  onCycleSpeed: onCycleVoiceSpeed,
                  onClose: onCloseActiveVoice,
                ),
              if (archivedCount > 0 || showingArchived)
                _ArchiveSwitchTile(
                  count: archivedCount,
                  unreadCount: archivedUnreadCount,
                  showingArchived: showingArchived,
                  dense: localDense,
                  onTap: onToggleArchived,
                ),
              Expanded(
                child: loading && chats.isEmpty && !showUserSection
                    ? const Center(child: CircularProgressIndicator())
                    : showEmptyState
                    ? Center(
                        child: Text(
                          userSearchActive ? 'Ничего не найдено' : 'Чатов нет',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      )
                    : Scrollbar(
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            listPadding,
                            0,
                            listPadding,
                            _WebSpacing.md,
                          ),
                          children: [
                            if (showUserSection) ...[
                              const _SidebarSectionLabel(label: 'Пользователи'),
                              if (userSearchLoading)
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(12, 2, 12, 10),
                                  child: LinearProgressIndicator(minHeight: 2),
                                )
                              else if (userResults.isEmpty)
                                const _SidebarEmptyLine(
                                  text: 'Пользователи не найдены',
                                )
                              else
                                for (final result in userResults)
                                  _UserSearchTile(
                                    user: result,
                                    dense: localDense,
                                    onTap: () => onUserSelected(result),
                                  ),
                              if (chats.isNotEmpty)
                                _SidebarSectionLabel(
                                  label: showingArchived ? 'Архив' : 'Чаты',
                                ),
                            ],
                            if (loading && chats.isNotEmpty)
                              const Padding(
                                padding: EdgeInsets.fromLTRB(12, 4, 12, 10),
                                child: LinearProgressIndicator(minHeight: 2),
                              ),
                            for (final chat in chats)
                              _ChatListTile(
                                chat: chat,
                                selected: selected?.id == chat.id,
                                dense: localDense,
                                onTap: () => onChatSelected(chat),
                                onOpenProfile: () => onOpenProfile(chat),
                                onToggleMute: () => onToggleMute(chat),
                                onTogglePin: () => onTogglePin(chat),
                                onMarkRead: () => onMarkRead(chat),
                                onMarkUnread: () => onMarkUnread(chat),
                                onArchive: () => onArchive(chat),
                                onClearHistory: () => onClearHistory(chat),
                                onDeleteChat: () => onDeleteChat(chat),
                                onBlockPeer: () => onBlockPeer(chat),
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String wsLabel(WsConnectionState state) {
    return switch (state) {
      WsConnectionState.connected => 'online',
      WsConnectionState.connecting => 'connecting',
      WsConnectionState.reconnecting => 'reconnecting',
      WsConnectionState.disconnected => 'offline',
    };
  }
}

class _SidebarSectionLabel extends StatelessWidget {
  final String label;

  const _SidebarSectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 7),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isDark ? Colors.white54 : Colors.black45,
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _SidebarEmptyLine extends StatelessWidget {
  final String text;

  const _SidebarEmptyLine({required this.text});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isDark ? Colors.white38 : Colors.black38,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _UserSearchTile extends StatelessWidget {
  final User user;
  final bool dense;
  final VoidCallback onTap;

  const _UserSearchTile({
    required this.user,
    required this.dense,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = user.displayName.trim().isNotEmpty
        ? user.displayName.trim()
        : user.username.trim().isNotEmpty
        ? user.username.trim()
        : 'Пользователь';
    final subtitle = user.username.trim().isNotEmpty
        ? '@${user.username.trim()}'
        : (user.status?.trim().isNotEmpty == true ? user.status!.trim() : '');
    final disabled = user.isBlocked || user.blockedMe;
    final disabledLabel = user.isBlocked ? 'Заблокирован' : 'Недоступен';

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 300;
        final avatarRadius = compact ? 19.0 : (dense ? 21.0 : 23.0);
        return Padding(
          padding: const EdgeInsets.only(bottom: _WebSpacing.xs),
          child: MouseRegion(
            cursor: disabled
                ? SystemMouseCursors.basic
                : SystemMouseCursors.click,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(_WebRadius.lg),
              child: InkWell(
                onTap: disabled ? null : onTap,
                borderRadius: BorderRadius.circular(_WebRadius.lg),
                hoverColor: _WebPalette.accentDeep.withValues(alpha: 0.08),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? _WebSpacing.sm : _WebSpacing.md,
                    vertical: dense ? _WebSpacing.sm : 10,
                  ),
                  child: Row(
                    children: [
                      _WebAvatar(
                        url: user.avatarUrl,
                        name: title,
                        radius: avatarRadius,
                      ),
                      SizedBox(
                        width: compact ? _WebSpacing.sm : _WebSpacing.md,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (subtitle.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: dense ? 12 : 13,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black54,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (width >= 280) ...[
                        const SizedBox(width: _WebSpacing.sm),
                        if (disabled)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(
                                _WebRadius.pill,
                              ),
                            ),
                            child: Text(
                              disabledLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          )
                        else
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 18,
                            color: isDark ? Colors.white38 : Colors.black38,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WebChatAvatar extends StatelessWidget {
  final Chat chat;
  final String name;
  final double radius;

  const _WebChatAvatar({
    required this.chat,
    required this.name,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF111821)
        : Colors.white;
    final saved = chat.isSavedMessages || name == 'Избранное';
    final avatar = saved
        ? Container(
            width: radius * 2,
            height: radius * 2,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [Color(0xFF26A69A), Color(0xFF1E88E5)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Icon(
              Icons.bookmark_rounded,
              color: Colors.white,
              size: radius * 1.08,
            ),
          )
        : _WebAvatar(url: chat.avatarUrl, name: name, radius: radius);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        if (chat.type == 'personal' && chat.isOnline)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: const Color(0xFF4CAF50),
                shape: BoxShape.circle,
                border: Border.all(color: bg, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}

class _UnreadPill extends StatelessWidget {
  final int count;
  final bool muted;

  const _UnreadPill({required this.count, required this.muted});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 21, minHeight: 21),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: muted ? Colors.blueGrey : const Color(0xFF1E88E5),
        borderRadius: BorderRadius.circular(_WebRadius.pill),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w900,
          height: 1,
        ),
      ),
    );
  }
}

class _ChatListTile extends StatelessWidget {
  final Chat chat;
  final bool selected;
  final bool dense;
  final VoidCallback onTap;
  final VoidCallback onOpenProfile;
  final VoidCallback onToggleMute;
  final VoidCallback onTogglePin;
  final VoidCallback onMarkRead;
  final VoidCallback onMarkUnread;
  final VoidCallback onArchive;
  final VoidCallback onClearHistory;
  final VoidCallback onDeleteChat;
  final VoidCallback onBlockPeer;

  const _ChatListTile({
    required this.chat,
    required this.selected,
    required this.dense,
    required this.onTap,
    required this.onOpenProfile,
    required this.onToggleMute,
    required this.onTogglePin,
    required this.onMarkRead,
    required this.onMarkUnread,
    required this.onArchive,
    required this.onClearHistory,
    required this.onDeleteChat,
    required this.onBlockPeer,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = _webChatTitle(chat);
    final hasUnread = chat.unreadCount > 0;
    final timeLabel = chat.lastMessageTime == null
        ? ''
        : _formatChatTime(chat.lastMessageTime!);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 300;
        final avatarRadius = compact ? 19.0 : (dense ? 21.0 : 23.0);
        final horizontal = compact ? _WebSpacing.sm : _WebSpacing.md;
        final vertical = dense ? _WebSpacing.sm : 10.0;
        final showMeta = width >= 260;
        final showTime = width >= 300 && timeLabel.isNotEmpty;

        return Padding(
          padding: const EdgeInsets.only(bottom: _WebSpacing.xs),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_WebRadius.lg),
                color: selected
                    ? (isDark
                          ? _WebPalette.accentDeep.withValues(alpha: 0.16)
                          : const Color(0xFFE8F4FF))
                    : Colors.transparent,
                border: Border.all(
                  color: selected
                      ? _WebPalette.accentDeep.withValues(
                          alpha: isDark ? 0.32 : 0.22,
                        )
                      : Colors.transparent,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: _WebPalette.accentDeep.withValues(
                            alpha: isDark ? 0.20 : 0.13,
                          ),
                          blurRadius: 18,
                          offset: const Offset(0, 10),
                        ),
                      ]
                    : null,
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(_WebRadius.md),
                child: InkWell(
                  onTap: onTap,
                  onSecondaryTapDown: (details) =>
                      _showChatContextMenu(context, details.globalPosition),
                  borderRadius: BorderRadius.circular(_WebRadius.lg),
                  hoverColor: _WebPalette.accentDeep.withValues(alpha: 0.08),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontal,
                      vertical: vertical,
                    ),
                    child: Row(
                      children: [
                        if (selected) ...[
                          Container(
                            width: 3,
                            height: avatarRadius * 1.7,
                            decoration: BoxDecoration(
                              color: _WebPalette.accent,
                              borderRadius: BorderRadius.circular(
                                _WebRadius.pill,
                              ),
                            ),
                          ),
                          SizedBox(width: compact ? 6 : 8),
                        ],
                        _WebChatAvatar(
                          chat: chat,
                          name: title,
                          radius: avatarRadius,
                        ),
                        SizedBox(
                          width: compact ? _WebSpacing.sm : _WebSpacing.md,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: hasUnread
                                      ? FontWeight.w800
                                      : FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                chat.lastMessage ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: dense ? 12 : 13,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (showMeta) ...[
                          const SizedBox(width: _WebSpacing.sm),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              minWidth: hasUnread ? 24 : 18,
                              maxWidth: showTime ? 58 : 44,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                if (showTime)
                                  Text(
                                    timeLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: hasUnread
                                          ? const Color(0xFF1E88E5)
                                          : (isDark
                                                ? Colors.white38
                                                : Colors.black38),
                                    ),
                                  ),
                                if (showTime) const SizedBox(height: 5),
                                if (hasUnread)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: _UnreadPill(
                                      count: chat.unreadCount,
                                      muted: chat.isMuted,
                                    ),
                                  )
                                else if (chat.isMuted)
                                  Icon(
                                    Icons.notifications_off_outlined,
                                    size: 15,
                                    color: isDark
                                        ? Colors.white38
                                        : Colors.black38,
                                  ),
                                if (!hasUnread && chat.isPinned)
                                  Icon(
                                    Icons.push_pin_rounded,
                                    size: 15,
                                    color: isDark
                                        ? Colors.white38
                                        : Colors.black38,
                                  ),
                              ],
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
      },
    );
  }

  Future<void> _showChatContextMenu(
    BuildContext context,
    Offset position,
  ) async {
    final type = chat.type.toLowerCase();
    final canOpenProfile =
        (type == 'personal' || type == 'private') && !_isWebSavedChat(chat);
    final selectedAction = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, 0),
      items: [
        if (canOpenProfile)
          const PopupMenuItem(
            value: 'profile',
            child: _WebContextMenuRow(
              icon: Icons.account_circle_rounded,
              label: 'Профиль',
            ),
          ),
        PopupMenuItem(
          value: 'pin',
          child: _WebContextMenuRow(
            icon: chat.isPinned
                ? Icons.push_pin_outlined
                : Icons.push_pin_rounded,
            label: chat.isPinned ? 'Открепить чат' : 'Закрепить чат',
          ),
        ),
        PopupMenuItem(
          value: 'archive',
          child: _WebContextMenuRow(
            icon: chat.isArchived
                ? Icons.unarchive_rounded
                : Icons.archive_rounded,
            label: chat.isArchived ? 'Вернуть из архива' : 'Архивировать чат',
          ),
        ),
        PopupMenuItem(
          value: chat.unreadCount > 0 ? 'mark_read' : 'mark_unread',
          child: _WebContextMenuRow(
            icon: chat.unreadCount > 0
                ? Icons.mark_email_read_rounded
                : Icons.mark_email_unread_rounded,
            label: chat.unreadCount > 0
                ? 'Пометить как прочитанное'
                : 'Пометить как непрочитанное',
          ),
        ),
        PopupMenuItem(
          value: 'mute',
          child: _WebContextMenuRow(
            icon: chat.isMuted
                ? Icons.notifications_active_rounded
                : Icons.notifications_off_rounded,
            label: chat.isMuted ? 'Включить звук' : 'Без звука',
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'clear',
          child: _WebContextMenuRow(
            icon: Icons.cleaning_services_rounded,
            label: 'Очистить чат',
          ),
        ),
        if (canOpenProfile)
          const PopupMenuItem(
            value: 'block',
            child: _WebContextMenuRow(
              icon: Icons.block_rounded,
              label: 'Блокировка',
              danger: true,
            ),
          ),
        const PopupMenuItem(
          value: 'delete',
          child: _WebContextMenuRow(
            icon: Icons.delete_rounded,
            label: 'Удалить чат',
            danger: true,
          ),
        ),
      ],
    );
    if (!context.mounted || selectedAction == null) return;
    switch (selectedAction) {
      case 'profile':
        onOpenProfile();
        break;
      case 'archive':
        onArchive();
        break;
      case 'pin':
        onTogglePin();
        break;
      case 'mark_read':
        onMarkRead();
        break;
      case 'mark_unread':
        onMarkUnread();
        break;
      case 'mute':
        onToggleMute();
        break;
      case 'clear':
        onClearHistory();
        break;
      case 'block':
        onBlockPeer();
        break;
      case 'delete':
        onDeleteChat();
        break;
    }
  }

  static String _formatChatTime(DateTime time) {
    final local = time.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final messageDay = DateTime(local.year, local.month, local.day);
    final diffDays = today.difference(messageDay).inDays;
    if (diffDays == 0) {
      return '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
    }
    if (diffDays == 1) return 'Вчера';
    if (diffDays < 7) {
      const days = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
      return days[local.weekday - 1];
    }
    return '${local.day.toString().padLeft(2, '0')}.'
        '${local.month.toString().padLeft(2, '0')}';
  }
}

class _WebContextMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool danger;

  const _WebContextMenuRow({
    required this.icon,
    required this.label,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? Colors.redAccent : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: (danger ? Colors.redAccent : _WebPalette.accentDeep)
                .withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(_WebRadius.sm),
          ),
          child: Icon(icon, size: 18, color: color ?? _WebPalette.accentDeep),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _ChatHeader extends StatelessWidget {
  final Chat chat;
  final String title;
  final bool peerTyping;
  final bool showBackButton;
  final VoidCallback onBack;
  final VoidCallback onSearch;
  final VoidCallback onOpenProfile;
  final VoidCallback? onCall;

  const _ChatHeader({
    required this.chat,
    required this.title,
    required this.peerTyping,
    required this.showBackButton,
    required this.onBack,
    required this.onSearch,
    required this.onOpenProfile,
    this.onCall,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 430;
        final medium = width >= 430 && width < 600;
        final horizontal = width < 480 ? _WebSpacing.md : _WebSpacing.lg;
        final avatarRadius = width < 430 ? 19.0 : 22.0;
        final showBack = showBackButton;
        final showSearch = !compact;
        final currentUserId = context.read<AuthService>().currentUser?.id ?? '';
        final canCall = _canCallWebChat(chat, currentUserId) && onCall != null;
        final showCall = canCall && !compact && !medium;
        final hasHiddenActions = !showSearch || (canCall && !showCall);

        return Container(
          height: double.infinity,
          padding: EdgeInsets.symmetric(horizontal: horizontal),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [_WebPalette.darkPanel, _WebPalette.darkPanelAlt]
                  : const [Colors.white, _WebPalette.lightPanelAlt],
            ),
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? _WebPalette.darkBorder.withValues(alpha: 0.62)
                    : _WebPalette.lightBorder,
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.05),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              if (showBack) ...[
                _AdaptiveIconButton(
                  width: width,
                  tooltip: 'Назад',
                  icon: Icons.arrow_back_rounded,
                  onPressed: onBack,
                ),
                const SizedBox(width: _WebSpacing.xs),
              ],
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: onOpenProfile,
                  child: _WebChatAvatar(
                    chat: chat,
                    name: title,
                    radius: avatarRadius,
                  ),
                ),
              ),
              SizedBox(width: compact ? _WebSpacing.sm : _WebSpacing.md),
              Expanded(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpenProfile,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 16 : 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: chat.type == 'personal' && chat.isOnline
                                    ? _WebPalette.success
                                    : (isDark
                                          ? Colors.white30
                                          : Colors.black26),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _chatStatusLabel(chat, isTyping: peerTyping),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: peerTyping
                                      ? _WebPalette.accent
                                      : chat.type == 'personal' && chat.isOnline
                                      ? _WebPalette.success
                                      : (isDark
                                            ? Colors.white54
                                            : Colors.black45),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: _WebSpacing.sm),
              if (showSearch)
                _AdaptiveIconButton(
                  width: width,
                  tooltip: 'Поиск в чате',
                  icon: Icons.search_rounded,
                  onPressed: onSearch,
                ),
              if (showCall)
                _AdaptiveIconButton(
                  width: width,
                  tooltip: 'Звонок',
                  icon: Icons.call_rounded,
                  onPressed: onCall,
                ),
              if (hasHiddenActions)
                _AdaptivePopupMenuButton<String>(
                  width: width,
                  tooltip: 'Действия чата',
                  onSelected: (value) {
                    if (value == 'call') onCall?.call();
                    if (value == 'search') onSearch();
                  },
                  itemBuilder: (context) => [
                    if (!showSearch)
                      const PopupMenuItem(
                        value: 'search',
                        child: Text('Поиск'),
                      ),
                    if (canCall && !showCall)
                      const PopupMenuItem(value: 'call', child: Text('Звонок')),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageSelectionHeader extends StatelessWidget {
  final int count;
  final bool deleting;
  final VoidCallback onClose;
  final VoidCallback onDelete;

  const _MessageSelectionHeader({
    required this.count,
    required this.deleting,
    required this.onClose,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111821) : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: width < 480 ? _WebSpacing.sm : _WebSpacing.lg,
            ),
            child: Row(
              children: [
                _AdaptiveIconButton(
                  width: width,
                  tooltip: 'Отмена',
                  icon: Icons.close_rounded,
                  onPressed: deleting ? null : onClose,
                ),
                const SizedBox(width: _WebSpacing.sm),
                Expanded(
                  child: Text(
                    'Выбрано: $count',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                _AdaptiveIconButton(
                  width: width,
                  tooltip: 'Удалить',
                  icon: Icons.delete_rounded,
                  onPressed: deleting ? null : onDelete,
                  foregroundColor: Colors.redAccent,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ChatPane extends StatelessWidget {
  final Chat? chat;
  final List<Message> messages;
  final WsConnectionState wsState;
  final bool loading;
  final bool sending;
  final bool deletingMessages;
  final Set<String> selectedMessageIds;
  final bool recording;
  final String? playingMessageId;
  final bool audioPlaying;
  final bool audioEnded;
  final Map<String, Duration> completedVoiceDurations;
  final double voicePlaybackSpeed;
  final Duration playPosition;
  final Duration playDuration;
  final Message? activeVoiceMessage;
  final String? activeVoiceChatId;
  final String? activeVoiceChatTitle;
  final bool peerTyping;
  final TextEditingController controller;
  final FocusNode messageFocusNode;
  final ScrollController scrollController;
  final bool showBackButton;
  final bool canSendMessages;
  final VoidCallback onBack;
  final VoidCallback onSend;
  final VoidCallback onPickMedia;
  final VoidCallback onPickFile;
  final VoidCallback onToggleRecording;
  final ValueChanged<Message> onToggleAudio;
  final Future<void> Function(Message message, double fraction) onSeekAudio;
  final VoidCallback onCycleVoiceSpeed;
  final VoidCallback onToggleActiveVoice;
  final ValueChanged<double> onSeekActiveVoice;
  final VoidCallback onCloseActiveVoice;
  final ValueChanged<Message> onToggleMessageSelection;
  final ValueChanged<Message> onStartMessageSelection;
  final VoidCallback onClearMessageSelection;
  final VoidCallback onDeleteSelectedMessages;
  final ValueChanged<Message> onDeleteMessage;
  final ValueChanged<Message> onRetryMessage;
  final VoidCallback onSearch;
  final VoidCallback onToggleMute;
  final VoidCallback onOpenProfile;
  final VoidCallback onStartCall;

  const _ChatPane({
    required this.chat,
    required this.messages,
    required this.wsState,
    required this.loading,
    required this.sending,
    required this.deletingMessages,
    required this.selectedMessageIds,
    required this.recording,
    required this.playingMessageId,
    required this.audioPlaying,
    required this.audioEnded,
    required this.completedVoiceDurations,
    required this.voicePlaybackSpeed,
    required this.playPosition,
    required this.playDuration,
    required this.activeVoiceMessage,
    required this.activeVoiceChatId,
    required this.activeVoiceChatTitle,
    required this.peerTyping,
    required this.controller,
    required this.messageFocusNode,
    required this.scrollController,
    required this.showBackButton,
    required this.canSendMessages,
    required this.onBack,
    required this.onSend,
    required this.onPickMedia,
    required this.onPickFile,
    required this.onToggleRecording,
    required this.onToggleAudio,
    required this.onSeekAudio,
    required this.onCycleVoiceSpeed,
    required this.onToggleActiveVoice,
    required this.onSeekActiveVoice,
    required this.onCloseActiveVoice,
    required this.onToggleMessageSelection,
    required this.onStartMessageSelection,
    required this.onClearMessageSelection,
    required this.onDeleteSelectedMessages,
    required this.onDeleteMessage,
    required this.onRetryMessage,
    required this.onSearch,
    required this.onToggleMute,
    required this.onOpenProfile,
    required this.onStartCall,
  });

  @override
  Widget build(BuildContext context) {
    final selected = chat;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (selected == null) {
      return Column(
        children: [
          if (wsState != WsConnectionState.connected)
            ConnectionStatusBanner(state: wsState),
          if (activeVoiceMessage != null)
            _WebVoiceMiniPlayer(
              message: activeVoiceMessage!,
              chatTitle: activeVoiceChatTitle,
              playing: audioPlaying,
              ended: audioEnded,
              speed: voicePlaybackSpeed,
              position: playPosition,
              duration: playDuration,
              onToggle: onToggleActiveVoice,
              onSeek: onSeekActiveVoice,
              onCycleSpeed: onCycleVoiceSpeed,
              onClose: onCloseActiveVoice,
            ),
          const Expanded(child: _WebEmptyChatState()),
        ],
      );
    }
    final selectedTitle = _webChatTitle(selected);
    return LayoutBuilder(
      builder: (context, constraints) {
        final mode = _WebLayoutMode.fromWidth(
          constraints.maxWidth,
          mobile: 768,
          tablet: 1024,
          desktop: 1280,
        );
        final headerHeight = mode.isMobile ? 62.0 : 68.0;
        final messagePadding = EdgeInsets.fromLTRB(
          mode.isMobile
              ? 10
              : mode.isTablet
              ? 16
              : 24,
          mode.isMobile ? 10 : 18,
          mode.isMobile
              ? 10
              : mode.isTablet
              ? 16
              : 24,
          mode.isMobile ? 12 : 20,
        );
        Widget contentFrame(Widget child, {required bool fillHeight}) {
          if (fillHeight) return SizedBox.expand(child: child);
          final inputMaxWidth = switch (mode) {
            _WebLayoutMode.mobile => constraints.maxWidth,
            _WebLayoutMode.tablet => constraints.maxWidth,
            _WebLayoutMode.desktop => 1040.0,
            _WebLayoutMode.wide => 1180.0,
          };
          return Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: inputMaxWidth),
              child: child,
            ),
          );
        }

        final selecting = selectedMessageIds.isNotEmpty;
        final mediaAttachments = _webMediaAttachments(messages);
        final showDetachedVoicePlayer =
            activeVoiceMessage != null &&
            (activeVoiceChatId != selected.id ||
                !messages.any(
                  (message) => message.id == activeVoiceMessage!.id,
                ));
        return SizedBox.expand(
          child: Column(
            children: [
              SizedBox(
                height: headerHeight,
                child: selecting
                    ? _MessageSelectionHeader(
                        count: selectedMessageIds.length,
                        deleting: deletingMessages,
                        onClose: onClearMessageSelection,
                        onDelete: onDeleteSelectedMessages,
                      )
                    : _ChatHeader(
                        chat: selected,
                        title: selectedTitle,
                        peerTyping: peerTyping,
                        showBackButton: showBackButton,
                        onBack: onBack,
                        onSearch: onSearch,
                        onOpenProfile: onOpenProfile,
                        onCall: onStartCall,
                      ),
              ),
              if (wsState != WsConnectionState.connected)
                ConnectionStatusBanner(state: wsState),
              if (showDetachedVoicePlayer)
                _WebVoiceMiniPlayer(
                  message: activeVoiceMessage!,
                  chatTitle: activeVoiceChatTitle,
                  playing: audioPlaying,
                  ended: audioEnded,
                  speed: voicePlaybackSpeed,
                  position: playPosition,
                  duration: playDuration,
                  onToggle: onToggleActiveVoice,
                  onSeek: onSeekActiveVoice,
                  onCycleSpeed: onCycleVoiceSpeed,
                  onClose: onCloseActiveVoice,
                ),
              Expanded(
                child: _ChatCanvas(
                  child: contentFrame(
                    loading
                        ? const Center(child: CircularProgressIndicator())
                        : messages.isEmpty
                        ? _EmptyMessagesState(isDark: isDark)
                        : Scrollbar(
                            controller: scrollController,
                            child: ListView.builder(
                              controller: scrollController,
                              reverse: true,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: messagePadding,
                              itemCount: messages.length,
                              itemBuilder: (context, index) {
                                final messageIndex =
                                    messages.length - 1 - index;
                                final message = messages[messageIndex];
                                final isSelected = selectedMessageIds.contains(
                                  message.id,
                                );
                                final showDate =
                                    messageIndex == 0 ||
                                    !_sameDay(
                                      messages[messageIndex - 1].timestamp,
                                      message.timestamp,
                                    );
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (showDate)
                                      _DateSeparator(date: message.timestamp),
                                    _MessageBubble(
                                      key: ValueKey<String>(
                                        'web-message-${message.id}',
                                      ),
                                      message: message,
                                      mediaAttachments: mediaAttachments,
                                      selected: isSelected,
                                      selectionMode: selecting,
                                      playingMessageId: playingMessageId,
                                      audioPlaying: audioPlaying,
                                      audioEnded: audioEnded,
                                      completedVoiceDurations:
                                          completedVoiceDurations,
                                      voicePlaybackSpeed: voicePlaybackSpeed,
                                      playPosition: playPosition,
                                      playDuration: playDuration,
                                      onToggleAudio: onToggleAudio,
                                      onSeekAudio: onSeekAudio,
                                      onCycleVoiceSpeed: onCycleVoiceSpeed,
                                      onTap: selecting
                                          ? () => onToggleMessageSelection(
                                              message,
                                            )
                                          : _isCallEventMessage(message)
                                          ? onStartCall
                                          : null,
                                      onLongPress: () =>
                                          onStartMessageSelection(message),
                                      onDelete: () => onDeleteMessage(message),
                                      onRetry: () => onRetryMessage(message),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                    fillHeight: true,
                  ),
                ),
              ),
              if (!selecting && canSendMessages)
                _WebBottomGlassPanel(
                  child: contentFrame(
                    _MessageInput(
                      controller: controller,
                      focusNode: messageFocusNode,
                      sending: sending,
                      recording: recording,
                      onSend: onSend,
                      onPickMedia: onPickMedia,
                      onPickFile: onPickFile,
                      onToggleRecording: onToggleRecording,
                    ),
                    fillHeight: false,
                  ),
                )
              else if (!selecting && selected.type == 'channel')
                _WebBottomGlassPanel(
                  child: contentFrame(
                    _ReadOnlyChannelBar(
                      chat: selected,
                      onToggleMute: onToggleMute,
                      onSearch: onSearch,
                    ),
                    fillHeight: false,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _WebVoiceMiniPlayer extends StatelessWidget {
  final Message message;
  final String? chatTitle;
  final bool playing;
  final bool ended;
  final double speed;
  final Duration position;
  final Duration duration;
  final VoidCallback onToggle;
  final ValueChanged<double> onSeek;
  final VoidCallback onCycleSpeed;
  final VoidCallback onClose;

  const _WebVoiceMiniPlayer({
    required this.message,
    required this.chatTitle,
    required this.playing,
    required this.ended,
    required this.speed,
    required this.position,
    required this.duration,
    required this.onToggle,
    required this.onSeek,
    required this.onCycleSpeed,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final effectiveDuration = duration > Duration.zero ? duration : position;
    final rawProgress = effectiveDuration.inMilliseconds <= 0
        ? 0.0
        : position.inMilliseconds / effectiveDuration.inMilliseconds;
    final progress = ended ? 1.0 : rawProgress.clamp(0.0, 1.0).toDouble();
    final title = message.isMe
        ? 'Вы'
        : (chatTitle?.trim().isNotEmpty == true
              ? chatTitle!.trim()
              : message.senderName.trim().isNotEmpty
              ? message.senderName.trim()
              : 'Голосовое сообщение');
    final timeText = effectiveDuration > Duration.zero
        ? '${_fmtDuration(position)} / ${_fmtDuration(effectiveDuration)}'
        : _fmtDuration(position);
    final surface = isDark
        ? _WebPalette.darkPanelSoft.withValues(alpha: 0.96)
        : Colors.white.withValues(alpha: 0.96);
    final border = isDark
        ? _WebPalette.darkBorder.withValues(alpha: 0.72)
        : _WebPalette.lightBorder;
    final foreground = isDark ? Colors.white : const Color(0xFF17202B);
    final muted = isDark ? Colors.white60 : Colors.black54;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact = width < 420;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? _WebSpacing.sm : _WebSpacing.md,
            6,
            compact ? _WebSpacing.sm : _WebSpacing.md,
            8,
          ),
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(_WebRadius.lg),
                  border: Border.all(color: border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.24 : 0.08,
                      ),
                      blurRadius: 18,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 8 : 10,
                    compact ? 7 : 8,
                    compact ? 6 : 8,
                    compact ? 7 : 8,
                  ),
                  child: Row(
                    children: [
                      _AdaptiveIconButton(
                        width: width,
                        tooltip: playing ? 'Пауза' : 'Воспроизвести',
                        icon: playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        onPressed: onToggle,
                        foregroundColor: _WebPalette.accentDeep,
                      ),
                      SizedBox(width: compact ? 6 : 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: foreground,
                                      fontWeight: FontWeight.w800,
                                      fontSize: compact ? 13 : 14,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  timeText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: muted,
                                    fontWeight: FontWeight.w700,
                                    fontSize: compact ? 11 : 12,
                                  ),
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: VoiceProgressBar(
                                progress: progress,
                                trackColor: isDark
                                    ? Colors.white.withValues(alpha: 0.14)
                                    : Colors.black.withValues(alpha: 0.10),
                                fillColor: _WebPalette.accentDeep,
                                enabled: effectiveDuration > Duration.zero,
                                onSeekTo: (value) async => onSeek(value),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!compact) ...[
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: onCycleSpeed,
                          style: TextButton.styleFrom(
                            foregroundColor: foreground,
                            minimumSize: const Size(44, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                _WebRadius.pill,
                              ),
                            ),
                          ),
                          child: Text(
                            _fmtSpeed(speed),
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                        ),
                      ],
                      _AdaptiveIconButton(
                        width: width,
                        tooltip: 'Закрыть',
                        icon: Icons.close_rounded,
                        onPressed: onClose,
                        foregroundColor: muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChatCanvas extends StatelessWidget {
  final Widget child;

  const _ChatCanvas({required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [
                  Color(0xFF070C12),
                  _WebPalette.darkCanvasAlt,
                  Color(0xFF09121B),
                ]
              : const [Color(0xFFF7FAFD), Color(0xFFF1F6FA), Color(0xFFEAF1F7)],
        ),
      ),
      child: CustomPaint(
        painter: _ChatCanvasPainter(isDark: isDark),
        child: child,
      ),
    );
  }
}

class _ChatCanvasPainter extends CustomPainter {
  final bool isDark;

  const _ChatCanvasPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = (isDark ? Colors.white : _WebPalette.accentDeep).withValues(
        alpha: isDark ? 0.012 : 0.018,
      )
      ..strokeWidth = 1;
    const lineStep = 34.0;
    for (var x = -size.height; x < size.width; x += lineStep) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height, size.height),
        linePaint,
      );
    }

    final dotPaint = Paint()
      ..color = (isDark ? Colors.white : _WebPalette.accentDeep).withValues(
        alpha: isDark ? 0.030 : 0.040,
      );
    const dotStep = 46.0;
    for (var y = 18.0; y < size.height; y += dotStep) {
      for (var x = 18.0; x < size.width; x += dotStep) {
        canvas.drawCircle(Offset(x, y), 0.8, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChatCanvasPainter oldDelegate) {
    return oldDelegate.isDark != isDark;
  }
}

class _WebBottomGlassPanel extends StatelessWidget {
  final Widget child;

  const _WebBottomGlassPanel({required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topBorder = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0xFFC9D5E2).withValues(alpha: 0.58);
    final shadow = Colors.black.withValues(alpha: isDark ? 0.30 : 0.10);

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? [
                        const Color(0xFF0B121A).withValues(alpha: 0.72),
                        const Color(0xFF101821).withValues(alpha: 0.66),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.74),
                        const Color(0xFFF3F7FB).withValues(alpha: 0.62),
                      ],
              ),
              border: Border(top: BorderSide(color: topBorder, width: 1)),
              boxShadow: [
                BoxShadow(
                  color: shadow,
                  blurRadius: 26,
                  offset: const Offset(0, -10),
                ),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _ReadOnlyChannelBar extends StatelessWidget {
  final Chat chat;
  final VoidCallback onToggleMute;
  final VoidCallback onSearch;

  const _ReadOnlyChannelBar({
    required this.chat,
    required this.onToggleMute,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 520;
        final tight = constraints.maxWidth < 360;
        final horizontal = tight
            ? _WebSpacing.sm
            : compact
            ? _WebSpacing.md
            : _WebSpacing.xl;
        final gap = tight ? _WebSpacing.xs : _WebSpacing.sm;
        return Padding(
          padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Канал только для чтения',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xFF475569),
                    fontSize: compact ? 12 : 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(width: gap),
              _ReadOnlyChannelAction(
                tooltip: chat.isMuted ? 'Включить звук' : 'Убрать звук',
                icon: chat.isMuted
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_off_rounded,
                label: chat.isMuted ? 'Включить звук' : 'Убрать звук',
                compact: compact,
                onPressed: onToggleMute,
              ),
              SizedBox(width: gap),
              _ReadOnlyChannelAction(
                tooltip: 'Поиск в канале',
                icon: Icons.search_rounded,
                label: 'Поиск',
                compact: true,
                onPressed: onSearch,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ReadOnlyChannelAction extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final String label;
  final bool compact;
  final VoidCallback onPressed;

  const _ReadOnlyChannelAction({
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.compact,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.white.withValues(alpha: 0.66);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.11)
        : const Color(0xFFD4E0EB).withValues(alpha: 0.88);
    final foreground = isDark
        ? Colors.white.withValues(alpha: 0.84)
        : _WebPalette.accentDeep;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(_WebRadius.pill),
          hoverColor: _WebPalette.accentDeep.withValues(
            alpha: isDark ? 0.14 : 0.08,
          ),
          highlightColor: _WebPalette.accentDeep.withValues(
            alpha: isDark ? 0.18 : 0.12,
          ),
          splashColor: _WebPalette.accentDeep.withValues(
            alpha: isDark ? 0.18 : 0.12,
          ),
          child: Container(
            constraints: BoxConstraints(
              minWidth: compact ? 40 : 112,
              minHeight: 40,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 14,
              vertical: 9,
            ),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(_WebRadius.pill),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 19, color: foreground),
                if (!compact) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: foreground,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageInput extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final bool recording;
  final VoidCallback onSend;
  final VoidCallback onPickMedia;
  final VoidCallback onPickFile;
  final VoidCallback onToggleRecording;

  const _MessageInput({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.recording,
    required this.onSend,
    required this.onPickMedia,
    required this.onPickFile,
    required this.onToggleRecording,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final tiny = width < 420;
        final compact = width >= 420 && width < 640;
        final iconBox = _WebAdaptiveSizes.buttonSize(width);
        final horizontal = tiny
            ? _WebSpacing.sm
            : compact
            ? _WebSpacing.md
            : _WebSpacing.lg;
        final gap = tiny ? _WebSpacing.xs : _WebSpacing.sm;
        final showInlineMedia = !tiny && !compact;
        final showInlineMic = !tiny;
        final panelRadius = BorderRadius.circular(_WebRadius.lg);
        final panelFill = recording
            ? _WebPalette.danger.withValues(alpha: isDark ? 0.12 : 0.08)
            : (isDark
                  ? Colors.white.withValues(alpha: 0.075)
                  : Colors.white.withValues(alpha: 0.70));
        final panelBorder = recording
            ? _WebPalette.danger.withValues(alpha: isDark ? 0.46 : 0.38)
            : (isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : const Color(0xFFD8E2EC).withValues(alpha: 0.82));
        final fieldFill = isDark
            ? const Color(0xFF0A1118).withValues(alpha: 0.38)
            : Colors.white.withValues(alpha: 0.72);
        final fieldBorder = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFDDE6EF).withValues(alpha: 0.92);
        final neutralIcon = isDark
            ? Colors.white.withValues(alpha: 0.78)
            : const Color(0xFF314152);
        const primaryAction = Color(0xFF1E88E5);

        return Padding(
          padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 10),
          child: ClipRRect(
            borderRadius: panelRadius,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: panelFill,
                  borderRadius: panelRadius,
                  border: Border.all(color: panelBorder),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.24 : 0.09,
                      ),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Padding(
                  padding: EdgeInsets.all(tiny ? 6 : 8),
                  child: Row(
                    children: [
                      if (showInlineMedia) ...[
                        _AdaptiveIconButton(
                          width: width,
                          tooltip: 'Медиа',
                          icon: Icons.photo_library_rounded,
                          onPressed: sending ? null : onPickMedia,
                        ),
                        _AdaptiveIconButton(
                          width: width,
                          tooltip: 'Файл',
                          icon: Icons.attach_file_rounded,
                          onPressed: sending ? null : onPickFile,
                        ),
                      ] else
                        MouseRegion(
                          cursor: sending
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.click,
                          child: SizedBox.square(
                            dimension: iconBox,
                            child: PopupMenuButton<String>(
                              tooltip: 'Действия',
                              enabled: !sending,
                              padding: EdgeInsets.zero,
                              iconSize: _WebAdaptiveSizes.iconSize(width),
                              icon: Icon(Icons.add_rounded, color: neutralIcon),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  _WebRadius.lg,
                                ),
                              ),
                              color: isDark
                                  ? _WebPalette.darkPanelSoft.withValues(
                                      alpha: 0.98,
                                    )
                                  : Colors.white,
                              surfaceTintColor: Colors.transparent,
                              onSelected: (value) {
                                switch (value) {
                                  case 'media':
                                    onPickMedia();
                                    break;
                                  case 'file':
                                    onPickFile();
                                    break;
                                  case 'voice':
                                    onToggleRecording();
                                    break;
                                }
                              },
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: 'media',
                                  child: Text('Медиа'),
                                ),
                                const PopupMenuItem(
                                  value: 'file',
                                  child: Text('Файл'),
                                ),
                                if (!showInlineMic)
                                  PopupMenuItem(
                                    value: 'voice',
                                    child: Text(
                                      recording ? 'Остановить' : 'Голосовое',
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      SizedBox(width: gap),
                      Expanded(
                        child: TextField(
                          controller: controller,
                          focusNode: focusNode,
                          minLines: 1,
                          maxLines: 5,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => onSend(),
                          style: TextStyle(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.92)
                                : const Color(0xFF172230),
                            fontWeight: FontWeight.w500,
                          ),
                          cursorColor: primaryAction,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Сообщение',
                            hintStyle: TextStyle(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.44)
                                  : const Color(0xFF64748B),
                              fontWeight: FontWeight.w500,
                            ),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: tiny
                                  ? _WebSpacing.md
                                  : _WebSpacing.lg,
                              vertical: tiny ? 10 : _WebSpacing.md,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                _WebRadius.lg,
                              ),
                              borderSide: BorderSide(color: fieldBorder),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                _WebRadius.lg,
                              ),
                              borderSide: BorderSide(color: fieldBorder),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                _WebRadius.lg,
                              ),
                              borderSide: BorderSide(
                                color: primaryAction.withValues(alpha: 0.62),
                              ),
                            ),
                            filled: true,
                            fillColor: fieldFill,
                          ),
                        ),
                      ),
                      SizedBox(width: gap),
                      if (showInlineMic || recording) ...[
                        MouseRegion(
                          cursor: sending
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.click,
                          child: SizedBox.square(
                            dimension: iconBox,
                            child: IconButton(
                              style: IconButton.styleFrom(
                                backgroundColor: recording
                                    ? _WebPalette.danger.withValues(alpha: 0.16)
                                    : (isDark
                                          ? Colors.white.withValues(alpha: 0.08)
                                          : Colors.white.withValues(
                                              alpha: 0.62,
                                            )),
                                foregroundColor: recording
                                    ? _WebPalette.danger
                                    : neutralIcon,
                                disabledBackgroundColor:
                                    (isDark ? Colors.white : Colors.black)
                                        .withValues(
                                          alpha: isDark ? 0.05 : 0.04,
                                        ),
                                disabledForegroundColor:
                                    (isDark ? Colors.white : Colors.black)
                                        .withValues(alpha: 0.24),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    _WebRadius.md,
                                  ),
                                ),
                                hoverColor:
                                    (recording
                                            ? _WebPalette.danger
                                            : primaryAction)
                                        .withValues(
                                          alpha: isDark ? 0.18 : 0.10,
                                        ),
                                highlightColor:
                                    (recording
                                            ? _WebPalette.danger
                                            : primaryAction)
                                        .withValues(
                                          alpha: isDark ? 0.22 : 0.14,
                                        ),
                              ),
                              tooltip: recording ? 'Остановить' : 'Голосовое',
                              padding: EdgeInsets.zero,
                              iconSize: _WebAdaptiveSizes.iconSize(width),
                              onPressed: sending ? null : onToggleRecording,
                              icon: Icon(
                                recording
                                    ? Icons.stop_rounded
                                    : Icons.mic_rounded,
                                color: recording
                                    ? _WebPalette.danger
                                    : neutralIcon,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: gap),
                      ],
                      MouseRegion(
                        cursor: sending
                            ? SystemMouseCursors.basic
                            : SystemMouseCursors.click,
                        child: SizedBox.square(
                          dimension: iconBox,
                          child: IconButton.filled(
                            style: IconButton.styleFrom(
                              backgroundColor: primaryAction,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor:
                                  (isDark ? Colors.white : Colors.black)
                                      .withValues(alpha: isDark ? 0.08 : 0.05),
                              disabledForegroundColor:
                                  (isDark ? Colors.white : Colors.black)
                                      .withValues(alpha: isDark ? 0.28 : 0.26),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  _WebRadius.md,
                                ),
                              ),
                              hoverColor: Colors.white.withValues(alpha: 0.14),
                              highlightColor: Colors.white.withValues(
                                alpha: 0.18,
                              ),
                            ),
                            tooltip: 'Отправить',
                            padding: EdgeInsets.zero,
                            iconSize: _WebAdaptiveSizes.iconSize(width),
                            onPressed: sending ? null : onSend,
                            icon: sending
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.send_rounded),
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
      },
    );
  }
}

class _WebEmptyChatState extends StatelessWidget {
  const _WebEmptyChatState();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return _ChatCanvas(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final compact = width < 520;
          final iconSize = compact ? 72.0 : 92.0;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: EdgeInsets.all(
                  compact ? _WebSpacing.lg : _WebSpacing.xl,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? _WebPalette.darkPanel.withValues(alpha: 0.64)
                      : Colors.white.withValues(alpha: 0.80),
                  borderRadius: BorderRadius.circular(_WebRadius.lg),
                  border: Border.all(
                    color: isDark
                        ? _WebPalette.darkBorder.withValues(alpha: 0.58)
                        : _WebPalette.lightBorder,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.26 : 0.08,
                      ),
                      blurRadius: 28,
                      offset: const Offset(0, 18),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: iconSize,
                      height: iconSize,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [_WebPalette.accent, _WebPalette.accentDeep],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: _WebPalette.accentDeep.withValues(
                              alpha: 0.28,
                            ),
                            blurRadius: 22,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.forum_rounded,
                        size: compact ? 34 : 44,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: _WebSpacing.lg),
                    Text(
                      'Nexus Chat Web',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: compact ? 20 : 22,
                        fontWeight: FontWeight.w900,
                        color: isDark ? Colors.white : const Color(0xFF1A1A2E),
                      ),
                    ),
                    const SizedBox(height: _WebSpacing.sm),
                    Text(
                      'Выберите чат, чтобы начать переписку',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EmptyMessagesState extends StatelessWidget {
  final bool isDark;

  const _EmptyMessagesState({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
        decoration: BoxDecoration(
          color: isDark
              ? _WebPalette.darkPanel.withValues(alpha: 0.58)
              : Colors.white.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(_WebRadius.lg),
          border: Border.all(
            color: isDark
                ? _WebPalette.darkBorder.withValues(alpha: 0.52)
                : _WebPalette.lightBorder,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline_rounded,
              size: 34,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
            const SizedBox(height: 10),
            Text(
              'Нет сообщений',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.black54,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateSeparator extends StatelessWidget {
  final DateTime date;

  const _DateSeparator({required this.date});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Divider(
              color: isDark
                  ? _WebPalette.darkBorder.withValues(alpha: 0.50)
                  : _WebPalette.lightBorder,
            ),
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: isDark
                  ? _WebPalette.darkPanelSoft.withValues(alpha: 0.88)
                  : Colors.white.withValues(alpha: 0.86),
              borderRadius: BorderRadius.circular(_WebRadius.pill),
              border: Border.all(
                color: isDark
                    ? _WebPalette.darkBorder.withValues(alpha: 0.58)
                    : _WebPalette.lightBorder,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Text(
              _formatDateSeparator(date),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Divider(
              color: isDark
                  ? _WebPalette.darkBorder.withValues(alpha: 0.50)
                  : _WebPalette.lightBorder,
            ),
          ),
        ],
      ),
    );
  }
}

String _chatStatusLabel(Chat chat, {bool isTyping = false}) {
  if (_webChatTitle(chat) == 'Избранное') return 'личное';
  if (chat.type == 'group') return 'группа';
  if (chat.type == 'channel') return 'канал';
  return telegramPresenceStatus(
    isOnline: chat.isOnline,
    lastSeen: chat.lastSeen,
    isTyping: isTyping,
    isRussian: true,
  );
}

bool _sameDay(DateTime a, DateTime b) {
  final aa = a.toLocal();
  final bb = b.toLocal();
  return aa.year == bb.year && aa.month == bb.month && aa.day == bb.day;
}

String _formatDateSeparator(DateTime date) {
  final local = date.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final messageDay = DateTime(local.year, local.month, local.day);
  final diffDays = today.difference(messageDay).inDays;
  if (diffDays == 0) return 'Сегодня';
  if (diffDays == 1) return 'Вчера';
  return '${local.day.toString().padLeft(2, '0')}.'
      '${local.month.toString().padLeft(2, '0')}.'
      '${local.year}';
}

class _MessageBubble extends StatelessWidget {
  final Message message;
  final List<MessageAttachment> mediaAttachments;
  final bool selected;
  final bool selectionMode;
  final String? playingMessageId;
  final bool audioPlaying;
  final bool audioEnded;
  final Map<String, Duration> completedVoiceDurations;
  final double voicePlaybackSpeed;
  final Duration playPosition;
  final Duration playDuration;
  final ValueChanged<Message> onToggleAudio;
  final Future<void> Function(Message message, double fraction) onSeekAudio;
  final VoidCallback onCycleVoiceSpeed;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onDelete;
  final VoidCallback onRetry;

  const _MessageBubble({
    super.key,
    required this.message,
    required this.mediaAttachments,
    required this.selected,
    required this.selectionMode,
    required this.playingMessageId,
    required this.audioPlaying,
    required this.audioEnded,
    required this.completedVoiceDurations,
    required this.voicePlaybackSpeed,
    required this.playPosition,
    required this.playDuration,
    required this.onToggleAudio,
    required this.onSeekAudio,
    required this.onCycleVoiceSpeed,
    required this.onDelete,
    required this.onRetry,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final isMe = message.isMe;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bubbleColor = isMe
        ? _WebPalette.accentDeep
        : (isDark ? _WebPalette.darkBubble : Colors.white);
    final textColor = isMe ? Colors.white : null;
    final canRetry =
        isMe &&
        message.status == MessageStatus.error &&
        message.id.startsWith('temp_') &&
        message.text.trim().isNotEmpty;
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth <= 0
            ? 1.0
            : constraints.maxWidth;
        if (_isCallEventMessage(message)) {
          final maxEventWidth = (availableWidth * 0.72)
              .clamp(180.0, availableWidth >= 1280 ? 520.0 : 420.0)
              .toDouble();
          return Align(
            alignment: Alignment.center,
            child: GestureDetector(
              onTap: onTap,
              onLongPress: onLongPress,
              onSecondaryTapDown: (details) =>
                  _showContextMenu(context, details.globalPosition),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxEventWidth),
                  child: _CallEventPill(
                    message: message,
                    selected: selected,
                    selectionMode: selectionMode,
                  ),
                ),
              ),
            ),
          );
        }
        final widthFactor = availableWidth < 520
            ? 0.92
            : availableWidth < 920
            ? 0.82
            : availableWidth < 1280
            ? 0.74
            : 0.70;
        final nonCallAttachments = message.attachments
            .where((attachment) => !_isCallAttachment(attachment))
            .toList(growable: false);
        final hasAudioAttachment = nonCallAttachments.any(
          (attachment) => _isAudioAttachment(attachment),
        );
        final hasVisualMediaAttachment = nonCallAttachments.any(
          (attachment) =>
              _isImageAttachment(attachment) || _isVideoAttachment(attachment),
        );
        final visibleText =
            (hasAudioAttachment &&
                    _isAudioPlaceholderText(
                      message.text,
                      nonCallAttachments,
                    )) ||
                (hasVisualMediaAttachment &&
                    _isVisualMediaPlaceholderText(
                      message.text,
                      nonCallAttachments,
                    )) ||
                _looksLikeVoiceFileName(message.text)
            ? ''
            : message.text;
        final hasText = visibleText.trim().isNotEmpty;
        final mediaOnly = !hasText && nonCallAttachments.isNotEmpty;
        final visualMediaOnly =
            mediaOnly &&
            nonCallAttachments.every(
              (attachment) =>
                  _isImageAttachment(attachment) ||
                  _isVideoAttachment(attachment),
            );
        final baseMaxLimit = availableWidth < 520
            ? (availableWidth > 16 ? availableWidth - 16 : availableWidth)
            : availableWidth < 920
            ? 560.0
            : availableWidth < 1280
            ? 680.0
            : 840.0;
        final mediaMaxLimit = availableWidth < 520
            ? baseMaxLimit
            : availableWidth < 920
            ? 480.0
            : availableWidth < 1280
            ? 560.0
            : 640.0;
        var maxLimit = mediaOnly && mediaMaxLimit < baseMaxLimit
            ? mediaMaxLimit
            : baseMaxLimit;
        final visualMediaBubbleWidth = hasVisualMediaAttachment
            ? _webVisualMediaBubbleWidth(availableWidth, nonCallAttachments)
            : null;
        if (visualMediaBubbleWidth != null &&
            visualMediaBubbleWidth < maxLimit) {
          maxLimit = visualMediaBubbleWidth;
        }
        final audioBubbleWidth = hasAudioAttachment
            ? _webAudioBubbleWidth(availableWidth)
            : null;
        if (audioBubbleWidth != null && audioBubbleWidth < maxLimit) {
          maxLimit = audioBubbleWidth;
        }
        final cappedMax = maxLimit < availableWidth ? maxLimit : availableWidth;
        final minLimit = cappedMax < 130 ? cappedMax : 130.0;
        final maxBubbleWidth = hasVisualMediaAttachment
            ? cappedMax
            : hasAudioAttachment
            ? cappedMax
            : (availableWidth * widthFactor)
                  .clamp(minLimit, cappedMax)
                  .toDouble();
        final minBubbleContentWidth = hasAudioAttachment
            ? (availableWidth < 380
                      ? (availableWidth > 32
                            ? availableWidth - 32
                            : availableWidth)
                      : availableWidth < 520
                      ? 260.0
                      : 300.0)
                  .clamp(0.0, maxBubbleWidth)
                  .toDouble()
            : 0.0;
        return Align(
          alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
          child: MouseRegion(
            cursor: (onTap != null || canRetry)
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            child: GestureDetector(
              onTap: onTap ?? (canRetry ? onRetry : null),
              onLongPress: onLongPress,
              onSecondaryTapDown: (details) =>
                  _showContextMenu(context, details.globalPosition),
              child: Padding(
                padding: EdgeInsets.only(
                  left: isMe ? 0 : 8,
                  right: isMe ? 8 : 0,
                  bottom: 10,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (selected)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF1E88E5,
                              ).withValues(alpha: isDark ? 0.22 : 0.16),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: _WebPalette.accentSoft.withValues(
                                  alpha: 0.38,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        bottom: 8,
                        left: isMe ? null : -4,
                        right: isMe ? -4 : null,
                        child: Transform.rotate(
                          angle: 0.785398,
                          child: Container(
                            width: 12,
                            height: 12,
                            color: bubbleColor,
                          ),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: minBubbleContentWidth,
                          maxWidth: maxBubbleWidth,
                        ),
                        child: Builder(
                          builder: (context) {
                            final body = Container(
                              width: hasVisualMediaAttachment
                                  ? maxBubbleWidth
                                  : null,
                              padding: visualMediaOnly
                                  ? const EdgeInsets.all(6)
                                  : const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                              decoration: BoxDecoration(
                                color: isMe || isDark ? null : bubbleColor,
                                gradient: isMe
                                    ? const LinearGradient(
                                        colors: [
                                          _WebPalette.accentSoft,
                                          _WebPalette.accentDeep,
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      )
                                    : isDark
                                    ? const LinearGradient(
                                        colors: [
                                          _WebPalette.darkPanelSoft,
                                          _WebPalette.darkBubble,
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      )
                                    : null,
                                borderRadius: BorderRadius.only(
                                  topLeft: const Radius.circular(16),
                                  topRight: const Radius.circular(16),
                                  bottomLeft: Radius.circular(isMe ? 16 : 6),
                                  bottomRight: Radius.circular(isMe ? 6 : 16),
                                ),
                                border: Border.all(
                                  color: isMe
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : (isDark
                                            ? _WebPalette.darkBorder.withValues(
                                                alpha: 0.68,
                                              )
                                            : _WebPalette.lightBorder),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                      alpha: isDark ? 0.24 : 0.07,
                                    ),
                                    blurRadius: 16,
                                    offset: const Offset(0, 9),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (selectionMode)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 4,
                                        ),
                                        child: Icon(
                                          selected
                                              ? Icons.check_circle_rounded
                                              : Icons
                                                    .radio_button_unchecked_rounded,
                                          size: 18,
                                          color: isMe
                                              ? Colors.white
                                              : const Color(0xFF1E88E5),
                                        ),
                                      ),
                                    ),
                                  if (!isMe && message.senderName.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text(
                                        message.senderName,
                                        style: const TextStyle(
                                          color: Color(0xFF1E88E5),
                                          fontWeight: FontWeight.w800,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  if (message.replyTo != null)
                                    _ReplyPreview(
                                      reply: message.replyTo!,
                                      isMine: isMe,
                                      expand: !mediaOnly,
                                    ),
                                  if (visibleText.isNotEmpty)
                                    ClickableMessageText(
                                      visibleText,
                                      selectable: true,
                                      style: TextStyle(
                                        color: textColor,
                                        fontSize: 14.2,
                                        height: 1.32,
                                      ),
                                    ),
                                  if (!_isCallEventMessage(message))
                                    for (
                                      var i = 0;
                                      i < message.attachments.length;
                                      i++
                                    )
                                      _AttachmentPreview(
                                        key: ValueKey<String>(
                                          'web-attachment-${message.id}-$i-'
                                          '${_attachmentGalleryKey(message.attachments[i])}-'
                                          '${message.attachments[i].type}',
                                        ),
                                        attachment: message.attachments[i],
                                        mediaAttachments: mediaAttachments,
                                        isMine: isMe,
                                        topPadding: visualMediaOnly
                                            ? (i == 0 ? 0 : 6)
                                            : 8,
                                        isPlaying:
                                            playingMessageId == message.id &&
                                            audioPlaying,
                                        isEnded:
                                            _voiceEndedForCurrentAttachment(
                                              message.attachments[i],
                                            ),
                                        playbackSpeed: voicePlaybackSpeed,
                                        position:
                                            _voicePositionForCurrentAttachment(
                                              message.attachments[i],
                                            ),
                                        duration:
                                            _voiceDurationForCurrentAttachment(
                                              message.attachments[i],
                                            ),
                                        onToggleAudio: () =>
                                            onToggleAudio(message),
                                        onSeekAudio: (fraction) =>
                                            onSeekAudio(message, fraction),
                                        onCycleSpeed: onCycleVoiceSpeed,
                                      ),
                                  SizedBox(height: visualMediaOnly ? 3 : 5),
                                  Align(
                                    widthFactor: 1,
                                    alignment: Alignment.centerRight,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _formatTime(message.timestamp),
                                          style: TextStyle(
                                            color: isMe
                                                ? Colors.white70
                                                : (isDark
                                                      ? Colors.white38
                                                      : Colors.black38),
                                            fontSize: 11,
                                          ),
                                        ),
                                        if (isMe) ...[
                                          const SizedBox(width: 4),
                                          _MessageStatusIcon(
                                            status: message.status,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                            if (hasVisualMediaAttachment) {
                              return body;
                            }
                            return IntrinsicWidth(child: body);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  bool _isActiveVoiceMessage() => playingMessageId == message.id;

  Duration _fallbackVoiceDuration(MessageAttachment attachment) {
    return Duration(seconds: attachment.duration ?? 0);
  }

  Duration _rememberedVoiceDuration(MessageAttachment attachment) {
    final remembered = completedVoiceDurations[message.id];
    if (remembered != null && remembered > Duration.zero) {
      return remembered;
    }
    return _fallbackVoiceDuration(attachment);
  }

  bool _voiceEndedForCurrentAttachment(MessageAttachment attachment) {
    if (!_isAudioAttachment(attachment)) return false;
    if (_isActiveVoiceMessage()) {
      return audioEnded ||
          (!audioPlaying && completedVoiceDurations.containsKey(message.id));
    }
    final remembered = completedVoiceDurations[message.id];
    return remembered != null && remembered > Duration.zero;
  }

  Duration _voicePositionForCurrentAttachment(MessageAttachment attachment) {
    if (!_isAudioAttachment(attachment)) return Duration.zero;
    if (_isActiveVoiceMessage()) {
      final remembered = completedVoiceDurations[message.id];
      if (!audioPlaying && remembered != null && remembered > Duration.zero) {
        return remembered;
      }
      return playPosition;
    }
    return _voiceEndedForCurrentAttachment(attachment)
        ? _rememberedVoiceDuration(attachment)
        : Duration.zero;
  }

  Duration _voiceDurationForCurrentAttachment(MessageAttachment attachment) {
    if (!_isAudioAttachment(attachment)) {
      return _fallbackVoiceDuration(attachment);
    }
    if (_isActiveVoiceMessage() && playDuration > Duration.zero) {
      return playDuration;
    }
    final remembered = completedVoiceDurations[message.id];
    if (remembered != null && remembered > Duration.zero) {
      return remembered;
    }
    return _rememberedVoiceDuration(attachment);
  }

  Future<void> _showContextMenu(BuildContext context, Offset position) async {
    final attachment = _firstAttachment();
    final links = extractClickableMessageUrls(message.text);
    final firstLink = links.isEmpty ? null : links.first;
    final canRetry =
        message.isMe &&
        message.status == MessageStatus.error &&
        message.id.startsWith('temp_') &&
        message.text.trim().isNotEmpty;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, 0),
      items: [
        if (canRetry)
          const PopupMenuItem(
            value: 'retry',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.refresh_rounded),
              title: Text('Повторить отправку'),
            ),
          ),
        const PopupMenuItem(
          value: 'select',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.check_circle_outline_rounded),
            title: Text('Выбрать'),
          ),
        ),
        const PopupMenuItem(
          value: 'delete',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.delete_rounded, color: Colors.redAccent),
            title: Text('Удалить', style: TextStyle(color: Colors.redAccent)),
          ),
        ),
        if (message.text.trim().isNotEmpty)
          const PopupMenuItem(
            value: 'copy',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.copy_rounded),
              title: Text('Копировать текст'),
            ),
          ),
        if (firstLink != null)
          const PopupMenuItem(
            value: 'open_link',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.open_in_new_rounded),
              title: Text('Открыть ссылку'),
            ),
          ),
        if (firstLink != null)
          const PopupMenuItem(
            value: 'copy_link',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.link_rounded),
              title: Text('Копировать ссылку'),
            ),
          ),
        if (attachment != null)
          const PopupMenuItem(
            value: 'open',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.open_in_new_rounded),
              title: Text('Открыть'),
            ),
          ),
        if (attachment != null)
          const PopupMenuItem(
            value: 'download',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.download_rounded),
              title: Text('Скачать'),
            ),
          ),
      ],
    );
    if (!context.mounted || selected == null) return;
    switch (selected) {
      case 'retry':
        onRetry();
        break;
      case 'select':
        onLongPress?.call();
        break;
      case 'delete':
        onDelete();
        break;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: message.text));
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        }
        break;
      case 'open_link':
        if (firstLink != null) {
          await openClickableMessageUrl(firstLink);
        }
        break;
      case 'copy_link':
        if (firstLink != null) {
          final normalized =
              normalizeClickableMessageUrl(firstLink) ?? firstLink;
          await Clipboard.setData(ClipboardData(text: normalized));
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Ссылка скопирована')));
          }
        }
        break;
      case 'open':
        if (attachment != null) {
          _openWebAttachment(context, attachment, gallery: mediaAttachments);
        }
        break;
      case 'download':
        if (attachment != null) {
          _downloadWebAttachment(attachment);
        }
        break;
    }
  }

  MessageAttachment? _firstAttachment() {
    if (_isCallEventMessage(message)) return null;
    for (final attachment in message.attachments) {
      if (_isCallAttachment(attachment)) continue;
      if (attachment.url.trim().isNotEmpty) return attachment;
    }
    return null;
  }

  static String _formatTime(DateTime time) {
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

class _MessageStatusIcon extends StatelessWidget {
  final MessageStatus status;

  const _MessageStatusIcon({required this.status});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (status) {
      MessageStatus.sending => (Icons.access_time_rounded, Colors.white60),
      MessageStatus.sent => (Icons.check_rounded, Colors.white70),
      MessageStatus.delivered => (Icons.done_all_rounded, Colors.white70),
      MessageStatus.read => (Icons.done_all_rounded, const Color(0xFF80D8FF)),
      MessageStatus.error => (Icons.error_outline_rounded, Colors.redAccent),
    };
    return Icon(icon, size: 14, color: color);
  }
}

class _CallEventPill extends StatelessWidget {
  final Message message;
  final bool selected;
  final bool selectionMode;

  const _CallEventPill({
    required this.message,
    required this.selected,
    required this.selectionMode,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final text = _callEventLabel(message);
    final icon = _callEventIcon(message);
    final fg = isDark ? Colors.white70 : const Color(0xFF45515E);
    final bg = selected
        ? _WebPalette.accentDeep.withValues(alpha: isDark ? 0.28 : 0.16)
        : (isDark
              ? Colors.white.withValues(alpha: 0.07)
              : const Color(0xFFEFF4F8));
    final border = selected
        ? _WebPalette.accentSoft.withValues(alpha: 0.42)
        : (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFDCE5ED));

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selectionMode) ...[
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 16,
                color: selected ? _WebPalette.accentSoft : fg,
              ),
              const SizedBox(width: 8),
            ],
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _MessageBubble._formatTime(message.timestamp),
              style: TextStyle(
                color: isDark ? Colors.white38 : Colors.black38,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReplyPreview extends StatelessWidget {
  final MessageReply reply;
  final bool isMine;
  final bool expand;

  const _ReplyPreview({
    required this.reply,
    required this.isMine,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final attachmentType = reply.attachmentType?.trim().toLowerCase() ?? '';
    final isVoice =
        _isAudioType(attachmentType) || _looksLikeVoiceFileName(reply.text);
    final text = _replyPreviewText(reply);
    final icon = isVoice
        ? Icons.mic_rounded
        : attachmentType.contains('image') || attachmentType == 'photo'
        ? Icons.image_rounded
        : attachmentType.contains('video')
        ? Icons.videocam_rounded
        : Icons.reply_rounded;
    final bg = isMine
        ? Colors.white.withValues(alpha: 0.12)
        : (isDark
              ? Colors.white.withValues(alpha: 0.06)
              : const Color(0xFFEAF3FF));
    final border = isMine
        ? Colors.white.withValues(alpha: 0.22)
        : const Color(0xFF1E88E5).withValues(alpha: 0.28);
    final primary = isMine ? Colors.white : const Color(0xFF1E88E5);
    final secondary = isMine
        ? Colors.white.withValues(alpha: 0.76)
        : (isDark ? Colors.white70 : const Color(0xFF364152));

    return Container(
      width: expand ? double.infinity : null,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(_WebRadius.sm),
        border: Border(left: BorderSide(color: border, width: 3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: primary),
          const SizedBox(width: 8),
          Flexible(
            fit: expand ? FlexFit.tight : FlexFit.loose,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  reply.senderName.trim().isEmpty
                      ? 'Сообщение'
                      : reply.senderName.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: secondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentPreview extends StatelessWidget {
  final MessageAttachment attachment;
  final List<MessageAttachment> mediaAttachments;
  final bool isMine;
  final bool isPlaying;
  final bool isEnded;
  final double topPadding;
  final double playbackSpeed;
  final Duration position;
  final Duration duration;
  final VoidCallback onToggleAudio;
  final Future<void> Function(double fraction) onSeekAudio;
  final VoidCallback onCycleSpeed;

  const _AttachmentPreview({
    super.key,
    required this.attachment,
    required this.mediaAttachments,
    required this.isMine,
    required this.isPlaying,
    required this.isEnded,
    this.topPadding = 8,
    required this.playbackSpeed,
    required this.position,
    required this.duration,
    required this.onToggleAudio,
    required this.onSeekAudio,
    required this.onCycleSpeed,
  });

  @override
  Widget build(BuildContext context) {
    if (_isCallAttachment(attachment)) return const SizedBox.shrink();
    final isImage = _isImageAttachment(attachment);
    final isVideo = _isVideoAttachment(attachment);
    final isAudio = _isAudioAttachment(attachment);
    final label = isAudio
        ? 'Голосовое сообщение'
        : attachment.name?.isNotEmpty == true
        ? attachment.name!
        : (isImage ? 'Фото' : (isVideo ? 'Видео' : 'Файл'));
    if (isAudio && attachment.url.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: topPadding),
        child: _AudioAttachment(
          progressIdentity: _attachmentGalleryKey(attachment),
          isMine: isMine,
          isPlaying: isPlaying,
          isEnded: isEnded,
          playbackSpeed: playbackSpeed,
          position: position,
          duration: duration,
          onTap: onToggleAudio,
          onSeek: onSeekAudio,
          onCycleSpeed: onCycleSpeed,
        ),
      );
    }
    if (isImage && attachment.url.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: topPadding),
        child: _ResolvedImageAttachmentPreview(
          attachment: attachment,
          mediaAttachments: mediaAttachments,
          isMine: isMine,
          fallbackLabel: label,
        ),
      );
    }
    if (isVideo && attachment.url.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: topPadding),
        child: _ResolvedVideoAttachmentPreview(
          attachment: attachment,
          mediaAttachments: mediaAttachments,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: _FileChip(
        label: label,
        isMine: isMine,
        url: attachment.url,
        onDownload: attachment.url.isEmpty
            ? null
            : () => _downloadWebAttachment(attachment),
      ),
    );
  }
}

class _WebMediaTile extends StatefulWidget {
  final Size size;
  final Widget child;
  final Widget? centerOverlay;
  final VoidCallback onOpen;
  final VoidCallback onDownload;

  const _WebMediaTile({
    required this.size,
    required this.child,
    required this.onOpen,
    required this.onDownload,
    this.centerOverlay,
  });

  @override
  State<_WebMediaTile> createState() => _WebMediaTileState();
}

class _WebMediaTileState extends State<_WebMediaTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final alwaysShowDownload = viewportWidth < 768;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onOpen,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_WebRadius.sm),
          child: SizedBox(
            width: widget.size.width,
            height: widget.size.height,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(child: widget.child),
                if (widget.centerOverlay != null) widget.centerOverlay!,
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: IgnorePointer(
                    ignoring: !alwaysShowDownload && !_hovered,
                    child: AnimatedOpacity(
                      opacity: alwaysShowDownload || _hovered ? 1 : 0,
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      child: _AttachmentDownloadButton(
                        compact: widget.size.width < 220,
                        onPressed: widget.onDownload,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ResolvedImageAttachmentPreview extends StatefulWidget {
  final MessageAttachment attachment;
  final List<MessageAttachment> mediaAttachments;
  final bool isMine;
  final String fallbackLabel;

  const _ResolvedImageAttachmentPreview({
    required this.attachment,
    required this.mediaAttachments,
    required this.isMine,
    required this.fallbackLabel,
  });

  @override
  State<_ResolvedImageAttachmentPreview> createState() =>
      _ResolvedImageAttachmentPreviewState();
}

class _ResolvedImageAttachmentPreviewState
    extends State<_ResolvedImageAttachmentPreview> {
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  MessageAttachment? _displayAttachment;
  _WebImageDimensions? _resolvedDimensions;

  @override
  void initState() {
    super.initState();
    _displayAttachment = widget.attachment;
    unawaited(_refreshForDisplay());
    _resolveImageDimensions();
  }

  @override
  void didUpdateWidget(covariant _ResolvedImageAttachmentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.url != widget.attachment.url ||
        oldWidget.attachment.thumbnail != widget.attachment.thumbnail ||
        oldWidget.attachment.width != widget.attachment.width ||
        oldWidget.attachment.height != widget.attachment.height) {
      _displayAttachment = widget.attachment;
      _resolvedDimensions = null;
      unawaited(_refreshForDisplay());
      _resolveImageDimensions();
    }
  }

  @override
  void dispose() {
    _removeImageListener();
    super.dispose();
  }

  void _removeImageListener() {
    final stream = _imageStream;
    final listener = _imageListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _imageListener = null;
  }

  Future<void> _refreshForDisplay() async {
    final source = widget.attachment;
    try {
      final refreshed = await MediaUrlRefreshService.instance.refreshAttachment(
        source,
      );
      if (!mounted) return;
      if (refreshed.url == (_displayAttachment?.url ?? source.url) &&
          refreshed.thumbnail ==
              (_displayAttachment?.thumbnail ?? source.thumbnail)) {
        return;
      }
      setState(() {
        _displayAttachment = refreshed;
        _resolvedDimensions = null;
      });
      _resolveImageDimensions();
    } catch (_) {}
  }

  void _resolveImageDimensions() {
    _removeImageListener();
    final attachment = _displayAttachment ?? widget.attachment;
    final width = attachment.width ?? 0;
    final height = attachment.height ?? 0;
    if (width > 0 && height > 0) return;

    final imageUrl = ApiConfig.absoluteUrl(attachment.url) ?? attachment.url;
    if (imageUrl.trim().isEmpty) return;
    final provider = NetworkImage(imageUrl);
    final stream = provider.resolve(const ImageConfiguration());
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final image = info.image;
        if (!mounted || image.width <= 0 || image.height <= 0) return;
        setState(() {
          _resolvedDimensions = _WebImageDimensions(image.width, image.height);
        });
      },
      onError: (_, _) {
        _removeImageListener();
      },
    );
    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final attachment = _displayAttachment ?? widget.attachment;
    final effectiveAttachment = _resolvedDimensions == null
        ? attachment
        : attachment.copyWith(
            width: _resolvedDimensions!.width,
            height: _resolvedDimensions!.height,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final tileSize = _webMediaTileSize(
          constraints.maxWidth,
          effectiveAttachment,
          fallbackAspectRatio: 4 / 3,
        );
        final imageUrl =
            ApiConfig.absoluteUrl(attachment.url) ?? attachment.url;
        return _WebMediaTile(
          size: tileSize,
          onOpen: () => _openWebAttachment(
            context,
            attachment,
            gallery: widget.mediaAttachments,
          ),
          onDownload: () => _downloadWebAttachment(attachment),
          child: Image.network(
            imageUrl,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) =>
                _MediaFallbackTile(kind: _MediaKind.image),
          ),
        );
      },
    );
  }
}

class _ResolvedVideoAttachmentPreview extends StatefulWidget {
  final MessageAttachment attachment;
  final List<MessageAttachment> mediaAttachments;

  const _ResolvedVideoAttachmentPreview({
    required this.attachment,
    required this.mediaAttachments,
  });

  @override
  State<_ResolvedVideoAttachmentPreview> createState() =>
      _ResolvedVideoAttachmentPreviewState();
}

class _ResolvedVideoAttachmentPreviewState
    extends State<_ResolvedVideoAttachmentPreview> {
  MessageAttachment? _displayAttachment;

  @override
  void initState() {
    super.initState();
    _displayAttachment = widget.attachment;
    unawaited(_refreshForDisplay());
  }

  @override
  void didUpdateWidget(covariant _ResolvedVideoAttachmentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.url != widget.attachment.url ||
        oldWidget.attachment.thumbnail != widget.attachment.thumbnail ||
        oldWidget.attachment.width != widget.attachment.width ||
        oldWidget.attachment.height != widget.attachment.height) {
      _displayAttachment = widget.attachment;
      unawaited(_refreshForDisplay());
    }
  }

  Future<void> _refreshForDisplay() async {
    final source = widget.attachment;
    try {
      final refreshed = await MediaUrlRefreshService.instance.refreshAttachment(
        source,
      );
      if (!mounted) return;
      if (refreshed.url == (_displayAttachment?.url ?? source.url) &&
          refreshed.thumbnail ==
              (_displayAttachment?.thumbnail ?? source.thumbnail)) {
        return;
      }
      setState(() => _displayAttachment = refreshed);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final attachment = _displayAttachment ?? widget.attachment;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileSize = _webMediaTileSize(
          constraints.maxWidth,
          attachment,
          fallbackAspectRatio: 16 / 9,
        );
        final thumbnailUrl = attachment.thumbnail?.trim();
        return _WebMediaTile(
          size: tileSize,
          onOpen: () => _openWebAttachment(
            context,
            attachment,
            gallery: widget.mediaAttachments,
          ),
          onDownload: () => _downloadWebAttachment(attachment),
          centerOverlay: Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.54),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 36,
            ),
          ),
          child: thumbnailUrl != null && thumbnailUrl.isNotEmpty
              ? Image.network(
                  ApiConfig.absoluteUrl(thumbnailUrl) ?? thumbnailUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      const _MediaFallbackTile(kind: _MediaKind.video),
                )
              : const _MediaFallbackTile(kind: _MediaKind.video),
        );
      },
    );
  }
}

enum _MediaKind { image, video }

class _MediaFallbackTile extends StatelessWidget {
  final _MediaKind kind;

  const _MediaFallbackTile({required this.kind});

  @override
  Widget build(BuildContext context) {
    final isVideo = kind == _MediaKind.video;
    return DecoratedBox(
      decoration: const BoxDecoration(color: Color(0xFF101820)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _MediaFallbackPatternPainter()),
          Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.36),
                borderRadius: BorderRadius.circular(_WebRadius.pill),
                border: Border.all(color: Colors.white12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isVideo
                          ? Icons.videocam_rounded
                          : Icons.image_not_supported_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      isVideo ? 'Видео' : 'Фото',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MediaFallbackPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.055)
      ..strokeWidth = 1.2;
    const step = 18.0;
    for (var x = -size.height; x < size.width; x += step) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _AudioAttachment extends StatelessWidget {
  final String progressIdentity;
  final bool isMine;
  final bool isPlaying;
  final bool isEnded;
  final double playbackSpeed;
  final Duration position;
  final Duration duration;
  final VoidCallback onTap;
  final Future<void> Function(double fraction) onSeek;
  final VoidCallback onCycleSpeed;

  const _AudioAttachment({
    required this.progressIdentity,
    required this.isMine,
    required this.isPlaying,
    required this.isEnded,
    required this.playbackSpeed,
    required this.position,
    required this.duration,
    required this.onTap,
    required this.onSeek,
    required this.onCycleSpeed,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isMine ? Colors.white : null;
    final muted = isMine
        ? Colors.white.withValues(alpha: 0.76)
        : (isDark ? Colors.white54 : Colors.black54);
    final accent = isMine ? Colors.white : const Color(0xFF1E88E5);
    final trackColor = isMine
        ? Colors.white.withValues(alpha: 0.24)
        : (isDark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.black.withValues(alpha: 0.12));
    final progress = isEnded
        ? 1.0
        : duration.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    final shownDuration = duration.inMilliseconds > 0 ? duration : position;
    final timeLabel = isEnded && duration.inMilliseconds > 0
        ? _fmtDuration(duration)
        : duration.inMilliseconds > 0 && position.inMilliseconds > 0
        ? '${_fmtDuration(position)} / ${_fmtDuration(duration)}'
        : _fmtDuration(shownDuration);
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        final boundedWidth = availableWidth <= 0 ? 1.0 : availableWidth;
        final targetWidth = boundedWidth < 260
            ? boundedWidth
            : boundedWidth.clamp(260.0, 340.0).toDouble();
        final compact = targetWidth < 320;
        final dense = targetWidth < 180;
        final buttonSize = dense ? 30.0 : 34.0;
        final contentPadding = dense ? 8.0 : 10.0;
        final showSpeedInline = !compact;
        final showSpeedFooter = compact && targetWidth >= 150;

        return SizedBox(
          width: targetWidth,
          child: Container(
            padding: EdgeInsets.all(contentPadding),
            decoration: BoxDecoration(
              color: isMine
                  ? Colors.white.withValues(alpha: 0.16)
                  : (isDark
                        ? _WebPalette.darkInput.withValues(alpha: 0.78)
                        : _WebPalette.lightInput),
              borderRadius: BorderRadius.circular(_WebRadius.sm),
              border: Border.all(
                color: isMine
                    ? Colors.white.withValues(alpha: 0.16)
                    : (isDark
                          ? _WebPalette.darkBorder.withValues(alpha: 0.48)
                          : _WebPalette.lightBorder),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: SizedBox(
                        width: buttonSize,
                        height: buttonSize,
                        child: IconButton(
                          tooltip: isPlaying ? 'Пауза' : 'Воспроизвести',
                          onPressed: onTap,
                          padding: EdgeInsets.zero,
                          splashRadius: 20,
                          color: foreground,
                          icon: Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: VoiceProgressBar(
                        key: ValueKey('voice-progress-$progressIdentity'),
                        progress: progress,
                        trackColor: trackColor,
                        fillColor: accent,
                        enabled: duration.inMilliseconds > 0,
                        onSeekTo: onSeek,
                      ),
                    ),
                    if (showSpeedInline) ...[
                      const SizedBox(width: 10),
                      _VoiceSpeedButton(
                        speed: playbackSpeed,
                        isMine: isMine,
                        onPressed: onCycleSpeed,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        timeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                    if (showSpeedFooter)
                      _VoiceSpeedButton(
                        speed: playbackSpeed,
                        isMine: isMine,
                        onPressed: onCycleSpeed,
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _VoiceSpeedButton extends StatelessWidget {
  final double speed;
  final bool isMine;
  final VoidCallback onPressed;

  const _VoiceSpeedButton({
    required this.speed,
    required this.isMine,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = isMine ? Colors.white : const Color(0xFF1E88E5);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: 'Скорость воспроизведения',
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(_WebRadius.pill),
          child: Container(
            constraints: const BoxConstraints(minWidth: 42, minHeight: 28),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: isMine
                  ? Colors.white.withValues(alpha: 0.16)
                  : (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : const Color(0xFFEAF3FF)),
              borderRadius: BorderRadius.circular(_WebRadius.pill),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Text(
              _fmtSpeed(speed),
              textAlign: TextAlign.center,
              maxLines: 1,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileChip extends StatelessWidget {
  final String label;
  final bool isMine;
  final String url;
  final VoidCallback? onDownload;

  const _FileChip({
    required this.label,
    required this.isMine,
    this.url = '',
    this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: url.isEmpty ? null : () => html.window.open(url, '_blank'),
      borderRadius: BorderRadius.circular(_WebRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isMine
              ? Colors.white.withValues(alpha: 0.16)
              : (isDark
                    ? _WebPalette.darkInput.withValues(alpha: 0.78)
                    : _WebPalette.lightInput),
          borderRadius: BorderRadius.circular(_WebRadius.sm),
          border: Border.all(
            color: isMine
                ? Colors.white.withValues(alpha: 0.16)
                : (isDark
                      ? _WebPalette.darkBorder.withValues(alpha: 0.48)
                      : _WebPalette.lightBorder),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.attach_file_rounded, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (onDownload != null) ...[
              const SizedBox(width: 8),
              _AttachmentDownloadButton(compact: true, onPressed: onDownload!),
            ],
          ],
        ),
      ),
    );
  }
}

class _AttachmentDownloadButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool compact;

  const _AttachmentDownloadButton({
    required this.onPressed,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = compact ? 28.0 : 34.0;
    return Material(
      color: Colors.black.withValues(alpha: 0.48),
      borderRadius: BorderRadius.circular(_WebRadius.pill),
      clipBehavior: Clip.antiAlias,
      child: Tooltip(
        message: 'Скачать',
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              Icons.download_rounded,
              size: compact ? 16 : 18,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _DropFilesOverlay extends StatelessWidget {
  const _DropFilesOverlay();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.42)),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF17202B) : Colors.white,
            borderRadius: BorderRadius.circular(_WebRadius.lg),
            border: Border.all(color: const Color(0xFF1E88E5), width: 1.4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 26,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_upload_rounded,
                color: Color(0xFF1E88E5),
                size: 42,
              ),
              const SizedBox(height: 12),
              Text(
                'Отпустите файлы здесь',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF111827),
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Можно отправить несколько изображений или файлов сразу',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingWebAttachment {
  final Uint8List bytes;
  final String fileName;
  final String type;
  final String mimeType;
  final int sizeBytes;
  final int? width;
  final int? height;

  const _PendingWebAttachment({
    required this.bytes,
    required this.fileName,
    required this.type,
    required this.mimeType,
    required this.sizeBytes,
    this.width,
    this.height,
  });

  bool get isImage =>
      type == 'image' || mimeType.toLowerCase().startsWith('image/');

  bool get isVideo =>
      type == 'video' || mimeType.toLowerCase().startsWith('video/');

  bool get isAudio =>
      type == 'audio' ||
      type == 'voice' ||
      mimeType.toLowerCase().startsWith('audio/') ||
      _looksLikeVoiceFileName(fileName);

  String get fingerprint {
    final sampleLength = bytes.length < 24 ? bytes.length : 24;
    final sample = sampleLength == 0
        ? ''
        : bytes.take(sampleLength).map((byte) => byte.toRadixString(16)).join();
    return '${fileName.toLowerCase()}|$mimeType|$sizeBytes|$sample';
  }
}

class _WebImageDimensions {
  final int width;
  final int height;

  const _WebImageDimensions(this.width, this.height);
}

class _AttachmentSendDraft {
  final List<_PendingWebAttachment> attachments;
  final String caption;

  const _AttachmentSendDraft({
    required this.attachments,
    required this.caption,
  });
}

class _AttachmentPreviewDialog extends StatefulWidget {
  final List<_PendingWebAttachment> attachments;
  final String initialCaption;

  const _AttachmentPreviewDialog({
    super.key,
    required this.attachments,
    required this.initialCaption,
  });

  @override
  State<_AttachmentPreviewDialog> createState() =>
      _AttachmentPreviewDialogState();
}

class _AttachmentPreviewDialogState extends State<_AttachmentPreviewDialog> {
  late final TextEditingController _captionController;
  late List<_PendingWebAttachment> _items;
  bool _pickingMoreAttachments = false;

  @override
  void initState() {
    super.initState();
    _captionController = TextEditingController(text: widget.initialCaption);
    _items = List<_PendingWebAttachment>.of(widget.attachments);
  }

  void addAttachments(List<_PendingWebAttachment> attachments) {
    if (attachments.isEmpty || !mounted) return;
    final known = _items.map((item) => item.fingerprint).toSet();
    final unique = attachments
        .where((item) => known.add(item.fingerprint))
        .toList(growable: false);
    if (unique.isEmpty) return;
    setState(() => _items = [..._items, ...unique]);
  }

  Future<void> _pickMoreAttachments({required bool mediaOnly}) async {
    if (_pickingMoreAttachments) return;
    setState(() => _pickingMoreAttachments = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: mediaOnly ? FileType.media : FileType.any,
        allowMultiple: true,
        withData: true,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final added = <_PendingWebAttachment>[];
      final rejected = <String>[];
      for (final file in result.files) {
        if (UploadLimits.exceedsMediaLimit(file.size)) {
          rejected.add('${file.name}: слишком большой файл');
          continue;
        }
        final bytes = file.bytes;
        if (bytes == null || bytes.isEmpty) continue;
        final mimeType = _mimeFromName(file.name, file.extension);
        final dimensions = await _readWebMediaDimensions(
          bytes,
          mimeType: mimeType,
          fileName: file.name,
        );
        if (!mounted) return;
        added.add(
          _PendingWebAttachment(
            bytes: bytes,
            fileName: file.name,
            type: _attachmentTypeFromMime(
              file.name,
              mimeType,
              mediaOnly: mediaOnly,
            ),
            mimeType: mimeType,
            sizeBytes: file.size,
            width: dimensions?.width,
            height: dimensions?.height,
          ),
        );
      }
      addAttachments(added);
      if (rejected.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(rejected.join('\n')),
            backgroundColor: _WebPalette.danger,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _pickingMoreAttachments = false);
      }
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    final maxWidth = size.width < 760 ? size.width - 24 : 720.0;
    final maxHeight = size.height < 680 ? size.height - 24 : 620.0;

    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111821) : Colors.white,
            borderRadius: BorderRadius.circular(_WebRadius.lg),
            border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _items.length == 1
                            ? 'Предпросмотр файла'
                            : 'Предпросмотр файлов (${_items.length})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Добавить файлы',
                      enabled: !_pickingMoreAttachments,
                      icon: _pickingMoreAttachments
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_rounded),
                      onSelected: (value) => unawaited(
                        _pickMoreAttachments(mediaOnly: value == 'media'),
                      ),
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'media',
                          child: Text('Фото или видео'),
                        ),
                        PopupMenuItem(value: 'file', child: Text('Файл')),
                      ],
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
              ),
              Expanded(
                child: _items.isEmpty
                    ? const Center(child: Text('Файлы не выбраны'))
                    : GridView.builder(
                        padding: const EdgeInsets.all(14),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: maxWidth < 520 ? 2 : 3,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.92,
                        ),
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          return _PendingAttachmentTile(
                            item: item,
                            onRemove: () {
                              setState(() => _items.removeAt(index));
                            },
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _captionController,
                        minLines: 1,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText: 'Добавить подпись',
                          isDense: true,
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFF2F5F9),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(_WebRadius.lg),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filled(
                      tooltip: 'Отправить',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF1E88E5),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _items.isEmpty
                          ? null
                          : () => Navigator.of(context).pop(
                              _AttachmentSendDraft(
                                attachments:
                                    List<_PendingWebAttachment>.unmodifiable(
                                      _items,
                                    ),
                                caption: _captionController.text,
                              ),
                            ),
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingAttachmentTile extends StatelessWidget {
  final _PendingWebAttachment item;
  final VoidCallback onRemove;

  const _PendingAttachmentTile({required this.item, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayName = item.isAudio ? 'Голосовое сообщение' : item.fileName;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : const Color(0xFFF5F7FB),
        borderRadius: BorderRadius.circular(_WebRadius.md),
        border: Border.all(
          color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(_WebRadius.sm),
                      child: item.isImage
                          ? Image.memory(
                              item.bytes,
                              width: double.infinity,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.broken_image_rounded),
                            )
                          : item.isVideo
                          ? _PendingVideoTilePreview(item: item)
                          : Container(
                              width: double.infinity,
                              color: isDark
                                  ? Colors.black.withValues(alpha: 0.18)
                                  : Colors.white,
                              child: Icon(
                                item.isAudio
                                    ? Icons.mic_rounded
                                    : Icons.insert_drive_file_rounded,
                                size: 42,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatBytes(item.sizeBytes),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton.filledTonal(
              tooltip: 'Убрать',
              style: IconButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: 0.54),
                foregroundColor: Colors.white,
                minimumSize: const Size(30, 30),
                fixedSize: const Size(30, 30),
                padding: EdgeInsets.zero,
              ),
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ),
        ],
      ),
    );
  }
}

class _PendingVideoTilePreview extends StatelessWidget {
  final _PendingWebAttachment item;

  const _PendingVideoTilePreview({required this.item});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF111C27), Color(0xFF071019)]
              : const [Color(0xFFEAF3FF), Color(0xFFF8FBFF)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: _PendingVideoPatternPainter(isDark: isDark)),
          Center(
            child: Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: _WebPalette.accentDeep.withValues(alpha: 0.92),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.24),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 36,
              ),
            ),
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.46),
                borderRadius: BorderRadius.circular(_WebRadius.pill),
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.videocam_rounded, color: Colors.white, size: 14),
                    SizedBox(width: 5),
                    Text(
                      'Видео',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PendingVideoPatternPainter extends CustomPainter {
  final bool isDark;

  const _PendingVideoPatternPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final stripePaint = Paint()
      ..color = (isDark ? Colors.white : _WebPalette.accentDeep).withValues(
        alpha: isDark ? 0.055 : 0.075,
      )
      ..strokeWidth = 1.4;
    const step = 18.0;
    for (var x = -size.height; x < size.width; x += step) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        stripePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PendingVideoPatternPainter oldDelegate) {
    return oldDelegate.isDark != isDark;
  }
}

class _WebMediaViewer extends StatefulWidget {
  final List<MessageAttachment> attachments;
  final int initialIndex;

  const _WebMediaViewer({
    required this.attachments,
    required this.initialIndex,
  });

  @override
  State<_WebMediaViewer> createState() => _WebMediaViewerState();
}

class _WebMediaViewerState extends State<_WebMediaViewer> {
  late final PageController _controller;
  late final ScrollController _railController;
  late List<MessageAttachment> _attachments;
  late int _index;
  bool _imageZoomed = false;

  static const double _railThumbSize = 58;
  static const double _railGap = 8;

  @override
  void initState() {
    super.initState();
    _attachments = List<MessageAttachment>.of(widget.attachments);
    _index = widget.initialIndex.clamp(0, widget.attachments.length - 1);
    _controller = PageController(initialPage: _index);
    _railController = ScrollController();
    unawaited(_refreshAttachmentAt(_index));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _centerRailOn(_index, jump: true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _railController.dispose();
    super.dispose();
  }

  void _go(int delta) {
    if (_attachments.length <= 1) return;
    final next = (_index + delta).clamp(0, _attachments.length - 1);
    if (next == _index) return;
    _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    _centerRailOn(next);
  }

  void _handlePageChanged(int value) {
    setState(() {
      _index = value;
      _imageZoomed = false;
    });
    unawaited(_refreshAttachmentAt(value));
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerRailOn(value));
  }

  void _centerRailOn(int index, {bool jump = false}) {
    if (!_railController.hasClients) return;
    final position = _railController.position;
    final itemExtent = _railThumbSize + _railGap;
    final target =
        index * itemExtent -
        position.viewportDimension / 2 +
        _railThumbSize / 2;
    final offset = target
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (jump) {
      position.jumpTo(offset);
      return;
    }
    _railController.animateTo(
      offset,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _selectAttachment(int index) {
    if (index < 0 || index >= _attachments.length || index == _index) return;
    _controller.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    _centerRailOn(index);
  }

  Future<void> _refreshAttachmentAt(int index) async {
    if (index < 0 || index >= _attachments.length) return;
    final current = _attachments[index];
    final refreshed = await MediaUrlRefreshService.instance.refreshAttachment(
      current,
    );
    if (!mounted ||
        (refreshed.url == current.url &&
            refreshed.thumbnail == current.thumbnail)) {
      return;
    }
    setState(() => _attachments[index] = refreshed);
  }

  @override
  Widget build(BuildContext context) {
    final attachment = _attachments[_index];
    final hasMany = _attachments.length > 1;
    return Dialog.fullscreen(
      backgroundColor: Colors.black.withValues(alpha: 0.94),
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _go(-1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _go(1);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: PageView.builder(
                controller: _controller,
                physics: _imageZoomed
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
                itemCount: _attachments.length,
                onPageChanged: _handlePageChanged,
                itemBuilder: (context, index) {
                  final item = _attachments[index];
                  if (_isVideoAttachment(item)) {
                    return _WebVideoViewer(
                      attachment: item,
                      bottomControlsInset: hasMany ? 112 : 24,
                    );
                  }
                  return _WebZoomableImage(
                    url: item.url,
                    onZoomChanged: (zoomed) {
                      if (!mounted ||
                          index != _index ||
                          _imageZoomed == zoomed) {
                        return;
                      }
                      setState(() => _imageZoomed = zoomed);
                    },
                  );
                },
              ),
            ),
            if (hasMany && _index > 0)
              _MediaArrowButton(
                alignment: Alignment.centerLeft,
                icon: Icons.chevron_left_rounded,
                onPressed: () => _go(-1),
              ),
            if (hasMany && _index < _attachments.length - 1)
              _MediaArrowButton(
                alignment: Alignment.centerRight,
                icon: Icons.chevron_right_rounded,
                onPressed: () => _go(1),
              ),
            if (hasMany)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: _WebMediaThumbnailRail(
                    controller: _railController,
                    attachments: _attachments,
                    selectedIndex: _index,
                    thumbSize: _railThumbSize,
                    gap: _railGap,
                    onSelect: _selectAttachment,
                  ),
                ),
              ),
            Positioned(
              left: 18,
              top: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.42),
                  borderRadius: BorderRadius.circular(_WebRadius.pill),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Text(
                    '${_index + 1} / ${widget.attachments.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 16,
              right: 16,
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Скачать',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _downloadWebAttachment(attachment),
                    icon: const Icon(Icons.download_rounded),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Открыть в новой вкладке',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => html.window.open(attachment.url, '_blank'),
                    icon: const Icon(Icons.open_in_new_rounded),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Закрыть',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WebMediaThumbnailRail extends StatelessWidget {
  final ScrollController controller;
  final List<MessageAttachment> attachments;
  final int selectedIndex;
  final double thumbSize;
  final double gap;
  final ValueChanged<int> onSelect;

  const _WebMediaThumbnailRail({
    required this.controller,
    required this.attachments,
    required this.selectedIndex,
    required this.thumbSize,
    required this.gap,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = constraints.maxWidth < 520 ? 10.0 : 18.0;
        final maxRailWidth = (constraints.maxWidth - horizontal * 2)
            .clamp(220.0, 780.0)
            .toDouble();
        return Padding(
          padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxRailWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.46),
                  borderRadius: BorderRadius.circular(_WebRadius.lg),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: SizedBox(
                  height: thumbSize + 20,
                  child: ListView.separated(
                    controller: controller,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    itemCount: attachments.length,
                    separatorBuilder: (_, _) => SizedBox(width: gap),
                    itemBuilder: (context, index) {
                      return _WebMediaThumbnailTile(
                        attachment: attachments[index],
                        selected: index == selectedIndex,
                        size: thumbSize,
                        onTap: () => onSelect(index),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WebMediaThumbnailTile extends StatelessWidget {
  final MessageAttachment attachment;
  final bool selected;
  final double size;
  final VoidCallback onTap;

  const _WebMediaThumbnailTile({
    required this.attachment,
    required this.selected,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final video = _isVideoAttachment(attachment);
    final image = _isImageAttachment(attachment);
    final thumbCandidate = video
        ? (attachment.thumbnail?.trim().isNotEmpty == true
              ? attachment.thumbnail!.trim()
              : attachment.url)
        : attachment.url;
    final thumbUrl = ApiConfig.absoluteUrl(thumbCandidate) ?? thumbCandidate;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          width: size,
          height: size,
          padding: EdgeInsets.all(selected ? 2 : 1),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: selected ? 0.20 : 0.08),
            borderRadius: BorderRadius.circular(_WebRadius.md),
            border: Border.all(
              color: selected
                  ? _WebPalette.accentSoft
                  : Colors.white.withValues(alpha: 0.14),
              width: selected ? 2 : 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_WebRadius.sm),
            child: Stack(
              fit: StackFit.expand,
              alignment: Alignment.center,
              children: [
                if ((image || video) && thumbUrl.trim().isNotEmpty)
                  Image.network(
                    thumbUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        _WebMediaThumbnailFallback(video: video),
                  )
                else
                  _WebMediaThumbnailFallback(video: video),
                if (video)
                  Container(
                    color: Colors.black.withValues(alpha: 0.18),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                if (selected)
                  Positioned(
                    right: 4,
                    top: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _WebPalette.accentDeep,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.26),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.check_rounded,
                          color: Colors.white,
                          size: 13,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebMediaThumbnailFallback extends StatelessWidget {
  final bool video;

  const _WebMediaThumbnailFallback({required this.video});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_WebPalette.darkPanelSoft, _WebPalette.darkCanvasAlt],
        ),
      ),
      child: Icon(
        video ? Icons.videocam_rounded : Icons.image_rounded,
        color: Colors.white70,
        size: 24,
      ),
    );
  }
}

class _WebZoomableImage extends StatefulWidget {
  final String url;
  final ValueChanged<bool> onZoomChanged;

  const _WebZoomableImage({required this.url, required this.onZoomChanged});

  @override
  State<_WebZoomableImage> createState() => _WebZoomableImageState();
}

class _WebZoomableImageState extends State<_WebZoomableImage> {
  late final TransformationController _controller;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _controller = TransformationController();
    _controller.addListener(_handleTransformChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTransformChanged);
    _controller.dispose();
    super.dispose();
  }

  void _handleTransformChanged() {
    final zoomed = _controller.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed == _zoomed) return;
    if (mounted) {
      setState(() => _zoomed = zoomed);
    } else {
      _zoomed = zoomed;
    }
    widget.onZoomChanged(zoomed);
  }

  void _toggleZoom() {
    final zoomed = _controller.value.getMaxScaleOnAxis() > 1.02;
    final next = Matrix4.identity();
    if (!zoomed) next.scaleByDouble(2.0, 2.0, 1.0, 1.0);
    _controller.value = next;
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleZoom,
        onDoubleTap: _toggleZoom,
        child: InteractiveViewer(
          transformationController: _controller,
          minScale: 0.8,
          maxScale: 5,
          boundaryMargin: const EdgeInsets.all(96),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Center(
                child: Image.network(
                  widget.url,
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_rounded,
                    color: Colors.white,
                    size: 48,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MediaArrowButton extends StatelessWidget {
  final Alignment alignment;
  final IconData icon;
  final VoidCallback onPressed;

  const _MediaArrowButton({
    required this.alignment,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final isLeft = alignment == Alignment.centerLeft;
    return Align(
      alignment: alignment,
      child: Padding(
        padding: EdgeInsets.only(left: isLeft ? 18 : 0, right: isLeft ? 0 : 18),
        child: IconButton.filledTonal(
          tooltip: isLeft ? 'Предыдущее' : 'Следующее',
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.16),
            foregroundColor: Colors.white,
            minimumSize: const Size(48, 48),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 34),
        ),
      ),
    );
  }
}

class _WebVideoViewer extends StatefulWidget {
  final MessageAttachment attachment;
  final double bottomControlsInset;

  const _WebVideoViewer({
    required this.attachment,
    this.bottomControlsInset = 24,
  });

  @override
  State<_WebVideoViewer> createState() => _WebVideoViewerState();
}

class _WebVideoViewerState extends State<_WebVideoViewer> {
  VideoPlayerController? _controller;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    try {
      final attachment = await MediaUrlRefreshService.instance
          .refreshAttachment(widget.attachment);
      final controller =
          VideoPlayerController.networkUrl(Uri.parse(attachment.url))
            ..addListener(() {
              if (mounted) setState(() {});
            });
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _ready = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return const Center(
        child: Icon(Icons.videocam_off_rounded, color: Colors.white, size: 54),
      );
    }
    final controller = _controller;
    if (!_ready || controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: controller.value.aspectRatio == 0
                ? 16 / 9
                : controller.value.aspectRatio,
            child: VideoPlayer(controller),
          ),
          if (!controller.value.isPlaying)
            IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: 0.54),
                foregroundColor: Colors.white,
                minimumSize: const Size(72, 72),
              ),
              onPressed: () {
                setState(() {});
                controller.play();
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 46),
            ),
          Positioned(
            left: 24,
            right: 24,
            bottom: widget.bottomControlsInset,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.54),
                borderRadius: BorderRadius.circular(_WebRadius.pill),
              ),
              child: Row(
                children: [
                  IconButton(
                    color: Colors.white,
                    onPressed: () {
                      setState(() {});
                      controller.value.isPlaying
                          ? controller.pause()
                          : controller.play();
                    },
                    icon: Icon(
                      controller.value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  Expanded(
                    child: VideoProgressIndicator(
                      controller,
                      allowScrubbing: true,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      colors: const VideoProgressColors(
                        playedColor: Color(0xFF1E88E5),
                        bufferedColor: Colors.white38,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WebIncomingCall {
  final String callId;
  final String peerId;
  final String peerName;
  final String? peerAvatar;
  final bool isVideo;
  final Map<String, dynamic>? initialOffer;
  final List<Map<dynamic, dynamic>> initialRemoteIce;

  const _WebIncomingCall({
    required this.callId,
    required this.peerId,
    required this.peerName,
    required this.peerAvatar,
    required this.isVideo,
    this.initialOffer,
    this.initialRemoteIce = const [],
  });
}

class _WebIncomingSetup {
  final Map<String, dynamic>? offer;
  final List<Map<dynamic, dynamic>> ice;

  const _WebIncomingSetup({this.offer, this.ice = const []});
}

class _WebCallTypeDialog extends StatelessWidget {
  const _WebCallTypeDialog();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? _WebPalette.darkPanelSoft : Colors.white;
    final border = isDark
        ? _WebPalette.darkBorder.withValues(alpha: 0.72)
        : _WebPalette.lightBorder;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: surface,
          borderRadius: BorderRadius.circular(_WebRadius.lg),
          clipBehavior: Clip.antiAlias,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: border),
              borderRadius: BorderRadius.circular(_WebRadius.lg),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
                  blurRadius: 26,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: _WebPalette.accentDeep.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(_WebRadius.md),
                        ),
                        child: const Icon(
                          Icons.call_rounded,
                          color: _WebPalette.accentDeep,
                        ),
                      ),
                      const SizedBox(width: _WebSpacing.md),
                      const Expanded(
                        child: Text(
                          'Начать звонок',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: _WebSpacing.lg),
                  _WebCallTypeTile(
                    icon: Icons.call_rounded,
                    title: 'Аудиозвонок',
                    subtitle: 'Позвонить без камеры',
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                  const SizedBox(height: _WebSpacing.sm),
                  _WebCallTypeTile(
                    icon: Icons.videocam_rounded,
                    title: 'Видеозвонок',
                    subtitle: 'Камеру можно выключить во время звонка',
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WebCallTypeTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _WebCallTypeTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : const Color(0xFFF3F7FB),
        borderRadius: BorderRadius.circular(_WebRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_WebRadius.md),
          hoverColor: _WebPalette.accentDeep.withValues(alpha: 0.10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: _WebPalette.accentDeep.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: _WebPalette.accentDeep),
                ),
                const SizedBox(width: _WebSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: _WebSpacing.sm),
                Icon(
                  Icons.chevron_right_rounded,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebIncomingCallOverlay extends StatelessWidget {
  final _WebIncomingCall call;
  final ValueChanged<_WebIncomingCall> onAccept;
  final ValueChanged<_WebIncomingCall> onReject;

  const _WebIncomingCallOverlay({
    required this.call,
    required this.onAccept,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.38)),
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 560;
            final widthCap = compact ? constraints.maxWidth - 24 : 420.0;
            final minWidth = constraints.maxWidth < 280
                ? constraints.maxWidth
                : 280.0;
            final maxWidth = widthCap < minWidth ? minWidth : widthCap;
            final panelWidth = constraints.maxWidth
                .clamp(minWidth, maxWidth)
                .toDouble();
            return Material(
              color: isDark ? const Color(0xFF101820) : Colors.white,
              elevation: 24,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: panelWidth,
                child: Padding(
                  padding: EdgeInsets.all(compact ? 18 : 22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 74,
                        height: 74,
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFF1E88E5,
                          ).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Center(
                          child: _WebAvatar(
                            url: call.peerAvatar,
                            name: call.peerName,
                            radius: 28,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        call.peerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        call.isVideo
                            ? 'Входящий видеозвонок'
                            : 'Входящий звонок',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: isDark ? Colors.white60 : Colors.black54,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => onReject(call),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.redAccent,
                                side: const BorderSide(color: Colors.redAccent),
                                minimumSize: const Size.fromHeight(48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: const Icon(Icons.call_end_rounded),
                              label: const Text('Отклонить'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => onAccept(call),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF2E7D32),
                                foregroundColor: Colors.white,
                                minimumSize: const Size.fromHeight(48),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: const Icon(Icons.call_rounded),
                              label: const Text('Ответить'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _WebCallOverlay extends StatefulWidget {
  final Chat chat;
  final String peerId;
  final bool isVideo;
  final bool incoming;
  final String? callId;
  final Map<String, dynamic>? initialOffer;
  final List<Map<dynamic, dynamic>> initialRemoteIce;
  final VoidCallback onClose;

  const _WebCallOverlay({
    required this.chat,
    required this.peerId,
    required this.isVideo,
    required this.incoming,
    this.callId,
    this.initialOffer,
    this.initialRemoteIce = const [],
    required this.onClose,
  });

  @override
  State<_WebCallOverlay> createState() => _WebCallOverlayState();
}

class _WebCallOverlayState extends State<_WebCallOverlay> {
  StreamSubscription<CallSnapshot>? _sub;
  CallSnapshot _snap = const CallSnapshot(state: CallState.idle);
  bool _starting = true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final service = CallService.instance;
    _sub = service.stream.listen((snapshot) {
      if (!mounted) return;
      setState(() => _snap = snapshot);
      if (snapshot.state == CallState.idle ||
          snapshot.state == CallState.ended) {
        widget.onClose();
      }
    });
    setState(() => _snap = service.snapshot);
    try {
      await service.initRenderers();
      if (widget.incoming) {
        await _acceptIncoming(service);
      } else {
        await service.startCall(
          chatId: widget.chat.id,
          peerId: widget.peerId,
          peerName: _webChatTitle(widget.chat),
          peerAvatar: widget.chat.avatarUrl,
          video: widget.isVideo,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.redAccent,
          ),
        );
        await _endServiceCallIfActive(
          notifyPeer: service.snapshot.callId != null,
        );
        widget.onClose();
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  bool _isLiveCallState(CallState state) {
    return state != CallState.idle && state != CallState.ended;
  }

  Future<void> _endServiceCallIfActive({required bool notifyPeer}) async {
    final service = CallService.instance;
    if (!_isLiveCallState(service.snapshot.state)) return;
    try {
      await service.end(notifyPeer: notifyPeer);
    } catch (e) {
      debugPrint('web call cleanup failed: $e');
    }
  }

  Future<void> _acceptIncoming(CallService service) async {
    final callId = widget.callId;
    if (callId == null || callId.isEmpty) {
      throw Exception('Не найден входящий звонок');
    }

    final remoteIce = List<Map<dynamic, dynamic>>.from(widget.initialRemoteIce);
    var offer = widget.initialOffer;
    final started = DateTime.now();
    while (mounted &&
        offer == null &&
        DateTime.now().difference(started).inSeconds < 20) {
      final setup = await _fetchIncomingSetup(callId);
      if (setup.offer != null) offer = setup.offer;
      remoteIce.addAll(setup.ice);
      if (offer != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    if (offer == null) {
      throw Exception('Не дождались сигнала от звонящего');
    }

    await service.acceptIncoming(
      callId: callId,
      peerId: widget.peerId,
      peerName: _webChatTitle(widget.chat),
      peerAvatar: widget.chat.avatarUrl,
      video: widget.isVideo,
      offerSdp: offer,
      initialRemoteIce: remoteIce,
    );
  }

  Future<_WebIncomingSetup> _fetchIncomingSetup(String callId) async {
    try {
      final response = await ApiClient.I.dio.get<dynamic>(
        '/calls/$callId/setup',
      );
      final data = response.data;
      if (data is! Map) return const _WebIncomingSetup();

      Map<String, dynamic>? offer;
      final rawOffer = data['offer'];
      if (rawOffer is Map && rawOffer['sdp'] != null) {
        offer = rawOffer.map((key, value) => MapEntry(key.toString(), value));
      } else {
        final offerSdp = data['offer_sdp']?.toString() ?? '';
        if (offerSdp.isNotEmpty) {
          offer = {
            'sdp': offerSdp,
            'type': data['offer_type']?.toString() ?? 'offer',
          };
        }
      }

      final ice = <Map<dynamic, dynamic>>[];
      final rawIce = data['ice'];
      if (rawIce is List) {
        for (final item in rawIce) {
          if (item is Map) ice.add(Map<dynamic, dynamic>.from(item));
        }
      }
      return _WebIncomingSetup(offer: offer, ice: ice);
    } catch (_) {
      return const _WebIncomingSetup();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String _stateText() {
    return switch (_snap.state) {
      CallState.outgoing => 'Звоним...',
      CallState.incoming => 'Входящий звонок',
      CallState.connecting => 'Подключение...',
      CallState.active => _fmtDuration(_snap.elapsed),
      CallState.ended => 'Звонок завершен',
      CallState.idle => _starting ? 'Запуск звонка...' : '',
    };
  }

  String _networkText() {
    return switch (_snap.networkQuality) {
      CallNetworkQuality.excellent => 'Отличная сеть',
      CallNetworkQuality.good => 'Хорошая сеть',
      CallNetworkQuality.weak => 'Слабая сеть',
      CallNetworkQuality.poor => 'Плохая сеть',
      CallNetworkQuality.unknown => 'Проверяем сеть',
    };
  }

  Future<void> _endCall() async {
    await CallService.instance.end();
    widget.onClose();
  }

  void _consumeOutsideTap() {
    // The call window must not close when the user clicks outside the panel.
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final service = CallService.instance;
    final title = _webChatTitle(widget.chat);
    return PopScope(
      canPop: false,
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _consumeOutsideTap,
          onSecondaryTap: _consumeOutsideTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.46),
            ),
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 760;
                  final widthCap = compact ? constraints.maxWidth - 20 : 920.0;
                  final minWidth = constraints.maxWidth < 320
                      ? constraints.maxWidth
                      : 320.0;
                  final maxWidth = widthCap < minWidth ? minWidth : widthCap;
                  final panelWidth = constraints.maxWidth
                      .clamp(minWidth, maxWidth)
                      .toDouble();
                  final heightCap = compact
                      ? constraints.maxHeight - 20
                      : 680.0;
                  final minHeight = constraints.maxHeight < 420
                      ? constraints.maxHeight
                      : 420.0;
                  final maxHeight = heightCap < minHeight
                      ? minHeight
                      : heightCap;
                  final panelHeight = constraints.maxHeight
                      .clamp(minHeight, maxHeight)
                      .toDouble();
                  return Material(
                    color: isDark ? const Color(0xFF0F1722) : Colors.white,
                    elevation: 28,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: panelWidth,
                      height: panelHeight,
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
                            child: Row(
                              children: [
                                _WebAvatar(
                                  url: widget.chat.avatarUrl,
                                  name: title,
                                  radius: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 17,
                                        ),
                                      ),
                                      Text(
                                        '${_stateText()} · ${_networkText()}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white60
                                              : Colors.black54,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Visibility(
                                  visible: false,
                                  maintainSize: true,
                                  maintainAnimation: true,
                                  maintainState: true,
                                  child: IconButton(
                                    tooltip: 'Закрыть',
                                    onPressed: null,
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF080C12)
                                      : const Color(0xFFF2F5F9),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.white10
                                        : const Color(0xFFE3E8F0),
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(18),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (_snap.isVideo &&
                                          service.remoteRenderer?.srcObject !=
                                              null)
                                        RTCVideoView(
                                          service.remoteRenderer!,
                                          objectFit: RTCVideoViewObjectFit
                                              .RTCVideoViewObjectFitCover,
                                        )
                                      else
                                        _WebCallAudioStage(
                                          title: title,
                                          avatarUrl: widget.chat.avatarUrl,
                                          stateText: _stateText(),
                                        ),
                                      if (_snap.isVideo &&
                                          service.localRenderer?.srcObject !=
                                              null)
                                        Positioned(
                                          right: 16,
                                          bottom: 16,
                                          child: Container(
                                            width: compact ? 120 : 170,
                                            height: compact ? 86 : 120,
                                            decoration: BoxDecoration(
                                              color: Colors.black,
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: Colors.white24,
                                              ),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: _snap.isCameraOff
                                                ? const Icon(
                                                    Icons.videocam_off_rounded,
                                                    color: Colors.white70,
                                                  )
                                                : RTCVideoView(
                                                    service.localRenderer!,
                                                    mirror: true,
                                                    objectFit: RTCVideoViewObjectFit
                                                        .RTCVideoViewObjectFitCover,
                                                  ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                _WebCallControlButton(
                                  icon: _snap.isMuted
                                      ? Icons.mic_off_rounded
                                      : Icons.mic_rounded,
                                  label: _snap.isMuted
                                      ? 'Микрофон выкл.'
                                      : 'Микрофон',
                                  active: !_snap.isMuted,
                                  onTap: () =>
                                      CallService.instance.toggleMute(),
                                ),
                                if (_snap.isVideo)
                                  _WebCallControlButton(
                                    icon: _snap.isCameraOff
                                        ? Icons.videocam_off_rounded
                                        : Icons.videocam_rounded,
                                    label: _snap.isCameraOff
                                        ? 'Камера выкл.'
                                        : 'Камера',
                                    active: !_snap.isCameraOff,
                                    onTap: () =>
                                        CallService.instance.toggleCamera(),
                                  ),
                                if (_snap.isVideo)
                                  _WebCallControlButton(
                                    icon: Icons.cameraswitch_rounded,
                                    label: 'Сменить',
                                    active: true,
                                    onTap: () =>
                                        CallService.instance.switchCamera(),
                                  ),
                                _WebCallControlButton(
                                  icon: _snap.isSpeakerOn
                                      ? Icons.volume_up_rounded
                                      : Icons.volume_off_rounded,
                                  label: 'Звук',
                                  active: _snap.isSpeakerOn,
                                  onTap: () =>
                                      CallService.instance.toggleSpeaker(),
                                ),
                                _WebCallControlButton(
                                  icon: Icons.call_end_rounded,
                                  label: 'Завершить',
                                  danger: true,
                                  active: false,
                                  onTap: _endCall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WebCallAudioStage extends StatelessWidget {
  final String title;
  final String? avatarUrl;
  final String stateText;

  const _WebCallAudioStage({
    required this.title,
    required this.avatarUrl,
    required this.stateText,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WebAvatar(url: avatarUrl, name: title, radius: 54),
          const SizedBox(height: 18),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Text(stateText, style: const TextStyle(color: Colors.white70)),
        ],
      ),
    );
  }
}

class _WebCallControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final bool danger;
  final VoidCallback onTap;

  const _WebCallControlButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = danger
        ? Colors.redAccent
        : active
        ? const Color(0xFF1E88E5)
        : Colors.white.withValues(alpha: 0.10);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebUserProfileDialog extends StatefulWidget {
  final Future<User?> userFuture;
  final String fallbackName;
  final String? fallbackAvatarUrl;
  final bool isOnline;
  final String? lastSeen;
  final Future<bool> Function(bool blocked) onSetBlocked;
  final VoidCallback onDeleteChat;

  const _WebUserProfileDialog({
    required this.userFuture,
    required this.fallbackName,
    required this.fallbackAvatarUrl,
    required this.isOnline,
    this.lastSeen,
    required this.onSetBlocked,
    required this.onDeleteChat,
  });

  @override
  State<_WebUserProfileDialog> createState() => _WebUserProfileDialogState();
}

class _WebUserProfileDialogState extends State<_WebUserProfileDialog> {
  bool? _blockedOverride;
  bool _blockBusy = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111821) : Colors.white,
            borderRadius: BorderRadius.circular(_WebRadius.lg),
            border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
            ),
          ),
          child: FutureBuilder<User?>(
            future: widget.userFuture,
            builder: (context, snapshot) {
              final user = snapshot.data;
              final name = user?.displayName.trim().isNotEmpty == true
                  ? user!.displayName
                  : widget.fallbackName;
              final username = user?.username.trim() ?? '';
              final avatar = user?.avatarUrl ?? widget.fallbackAvatarUrl;
              final status = user?.status?.trim();
              final bio = user?.bio?.trim();
              final isOnline = widget.isOnline || (user?.isOnline == true);
              final presence = telegramPresenceStatus(
                isOnline: isOnline,
                lastSeen: user?.lastSeen ?? widget.lastSeen,
                isRussian: true,
              );
              final isBlocked = _blockedOverride ?? user?.isBlocked ?? false;
              final blockedMe = user?.blockedMe == true;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 10, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Профиль',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Закрыть',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
                    child: Column(
                      children: [
                        _WebAvatar(url: avatar, name: name, radius: 42),
                        const SizedBox(height: 14),
                        Text(
                          name,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (username.isNotEmpty) ...[
                          Text(
                            '@$username',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 3),
                        ],
                        Text(
                          presence,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isOnline
                                ? const Color(0xFF2E7D32)
                                : (isDark ? Colors.white54 : Colors.black54),
                          ),
                        ),
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) ...[
                          const SizedBox(height: 18),
                          const LinearProgressIndicator(minHeight: 2),
                        ],
                        if (status != null && status.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          _WebProfileInfoBlock(
                            icon: Icons.info_outline_rounded,
                            title: 'Статус',
                            text: status,
                          ),
                        ],
                        if (bio != null && bio.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          _WebProfileInfoBlock(
                            icon: Icons.notes_rounded,
                            title: 'О себе',
                            text: bio,
                          ),
                        ],
                        if (blockedMe) ...[
                          const SizedBox(height: 10),
                          const _WebProfileInfoBlock(
                            icon: Icons.lock_outline_rounded,
                            title: 'Ограничение',
                            text:
                                'Пользователь ограничил взаимодействие с вами.',
                          ),
                        ],
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: widget.onDeleteChat,
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: const Text('Удалить чат'),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _blockBusy
                              ? null
                              : () async {
                                  final next = !isBlocked;
                                  setState(() => _blockBusy = true);
                                  final ok = await widget.onSetBlocked(next);
                                  if (!mounted) return;
                                  setState(() {
                                    _blockBusy = false;
                                    if (ok) _blockedOverride = next;
                                  });
                                },
                          icon: _blockBusy
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  isBlocked
                                      ? Icons.lock_open_rounded
                                      : Icons.block_rounded,
                                ),
                          label: Text(
                            isBlocked ? 'Разблокировать' : 'Заблокировать',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: isBlocked
                                ? const Color(0xFF1F8F5F)
                                : Colors.redAccent,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _WebChatInfoDialog extends StatelessWidget {
  final Chat chat;

  const _WebChatInfoDialog({required this.chat});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = _webChatTitle(chat);
    final description = chat.description?.trim();
    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111821) : Colors.white,
            borderRadius: BorderRadius.circular(_WebRadius.lg),
            border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        chat.type == 'channel' ? 'Канал' : 'Информация',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _WebChatAvatar(chat: chat, name: title, radius: 42),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _chatStatusLabel(chat),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
                if (description != null && description.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  _WebProfileInfoBlock(
                    icon: Icons.notes_rounded,
                    title: 'Описание',
                    text: description,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebProfileInfoBlock extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;

  const _WebProfileInfoBlock({
    required this.icon,
    required this.title,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF2F5F9),
        borderRadius: BorderRadius.circular(_WebRadius.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: const Color(0xFF1E88E5)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: isDark ? Colors.white60 : Colors.black54,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(text, softWrap: true),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WebMessageSearchDialog extends StatefulWidget {
  final String chatTitle;
  final Future<List<Message>> Function(String query) onSearch;

  const _WebMessageSearchDialog({
    required this.chatTitle,
    required this.onSearch,
  });

  @override
  State<_WebMessageSearchDialog> createState() =>
      _WebMessageSearchDialogState();
}

class _WebMessageSearchDialogState extends State<_WebMessageSearchDialog> {
  final _controller = TextEditingController();
  List<Message> _results = const [];
  bool _loading = false;
  bool _searched = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _searched = true;
    });
    final results = await widget.onSearch(query);
    if (!mounted) return;
    setState(() {
      _results = results;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111821) : Colors.white,
            borderRadius: BorderRadius.circular(_WebRadius.lg),
            border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Поиск в ${widget.chatTitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _search(),
                        decoration: InputDecoration(
                          hintText: 'Текст сообщения',
                          prefixIcon: const Icon(Icons.search_rounded),
                          filled: true,
                          fillColor: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFF2F5F9),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(_WebRadius.md),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: _loading ? null : _search,
                      child: _loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Найти'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : !_searched
                    ? Center(
                        child: Text(
                          'Введите запрос',
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      )
                    : _results.isEmpty
                    ? Center(
                        child: Text(
                          'Ничего не найдено',
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        itemCount: _results.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: isDark
                              ? Colors.white10
                              : const Color(0xFFE3E8F0),
                        ),
                        itemBuilder: (context, index) {
                          final message = _results[index];
                          final text = message.text.trim().isNotEmpty
                              ? message.text.trim()
                              : (message.attachments.isEmpty
                                    ? 'Сообщение'
                                    : _messageAttachmentLabel(message));
                          return ListTile(
                            dense: true,
                            title: Text(
                              text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(_messageDateTimeLabel(message)),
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

  String _messageAttachmentLabel(Message message) {
    final attachment = message.attachments.first;
    if (_isCallEventMessage(message)) return _callEventLabel(message);
    if (_isCallAttachment(attachment)) return _callEventFallbackLabel(message);
    if (_isImageAttachment(attachment)) return 'Фото';
    if (_isAudioAttachment(attachment)) return 'Голосовое';
    if (_isVideoAttachment(attachment)) return 'Видео';
    return attachment.name?.trim().isNotEmpty == true
        ? attachment.name!.trim()
        : 'Файл';
  }

  String _messageDateTimeLabel(Message message) {
    final local = message.timestamp.toLocal();
    return '${local.day.toString().padLeft(2, '0')}.'
        '${local.month.toString().padLeft(2, '0')}.'
        '${local.year} ${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
}

class _WebLockSettingsResult {
  final bool disabled;
  final int minutes;
  final String? newPassword;

  const _WebLockSettingsResult({
    required this.disabled,
    required this.minutes,
    this.newPassword,
  });
}

class _WebLockSettingsDialog extends StatefulWidget {
  final bool enabled;
  final int minutes;
  final bool Function(String password) verifyPassword;

  const _WebLockSettingsDialog({
    required this.enabled,
    required this.minutes,
    required this.verifyPassword,
  });

  @override
  State<_WebLockSettingsDialog> createState() => _WebLockSettingsDialogState();
}

class _WebLockSettingsDialogState extends State<_WebLockSettingsDialog> {
  final _currentController = TextEditingController();
  final _passwordController = TextEditingController();
  final _repeatController = TextEditingController();
  late bool _enabled;
  late int _minutes;
  String? _error;

  @override
  void initState() {
    super.initState();
    _enabled = widget.enabled;
    _minutes = widget.minutes;
  }

  @override
  void dispose() {
    _currentController.dispose();
    _passwordController.dispose();
    _repeatController.dispose();
    super.dispose();
  }

  void _save() {
    setState(() => _error = null);
    if (!_enabled) {
      if (widget.enabled &&
          !widget.verifyPassword(_currentController.text.trim())) {
        setState(() => _error = 'Введите текущий пароль');
        return;
      }
      Navigator.of(
        context,
      ).pop(_WebLockSettingsResult(disabled: true, minutes: _minutes));
      return;
    }

    final current = _currentController.text.trim();
    if (widget.enabled && !widget.verifyPassword(current)) {
      setState(() => _error = 'Текущий пароль неверный');
      return;
    }

    final password = _passwordController.text;
    final repeat = _repeatController.text;
    final changingPassword = password.isNotEmpty || !widget.enabled;
    if (changingPassword) {
      if (password.length < 4) {
        setState(() => _error = 'Пароль должен быть минимум 4 символа');
        return;
      }
      if (password != repeat) {
        setState(() => _error = 'Пароли не совпадают');
        return;
      }
    }

    Navigator.of(context).pop(
      _WebLockSettingsResult(
        disabled: false,
        minutes: _minutes,
        newPassword: changingPassword ? password : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      insetPadding: const EdgeInsets.all(18),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111821) : Colors.white,
            borderRadius: BorderRadius.circular(_WebRadius.lg),
            border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE3E8F0),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.lock_rounded, color: Color(0xFF1E88E5)),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Блокировка экрана',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Запрашивать пароль'),
                  subtitle: const Text(
                    'Пароль действует только в этой web-версии и не меняет PIN мобильного приложения',
                  ),
                  value: _enabled,
                  onChanged: (value) => setState(() => _enabled = value),
                ),
                if (widget.enabled)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: _currentController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Текущий пароль',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                if (_enabled) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: _minutes,
                    decoration: const InputDecoration(
                      labelText: 'Автоблокировка',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 1, child: Text('Через 1 минуту')),
                      DropdownMenuItem(
                        value: 15,
                        child: Text('Через 15 минут'),
                      ),
                      DropdownMenuItem(value: 60, child: Text('Через 1 час')),
                    ],
                    onChanged: (value) =>
                        setState(() => _minutes = value ?? 15),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: widget.enabled
                          ? 'Новый пароль (если нужно сменить)'
                          : 'Новый пароль',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _repeatController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Повторите пароль',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _save(),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Отмена'),
                    ),
                    FilledButton(
                      onPressed: _save,
                      child: const Text('Сохранить'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebScreenLockOverlay extends StatefulWidget {
  final User? user;
  final bool Function(String password) onUnlock;
  final Future<void> Function() onLogout;

  const _WebScreenLockOverlay({
    required this.user,
    required this.onUnlock,
    required this.onLogout,
  });

  @override
  State<_WebScreenLockOverlay> createState() => _WebScreenLockOverlayState();
}

class _WebScreenLockOverlayState extends State<_WebScreenLockOverlay> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _unlock() {
    final ok = widget.onUnlock(_controller.text.trim());
    if (!ok) {
      setState(() => _error = 'Неверный web-пароль');
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.user?.displayName.trim().isNotEmpty == true
        ? widget.user!.displayName
        : 'Nexus Chat';
    return Material(
      color: const Color(0xFF0D1117),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _WebAvatar(url: widget.user?.avatarUrl, name: name, radius: 42),
                const SizedBox(height: 16),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Web-версия заблокирована',
                  style: TextStyle(color: Colors.white60),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Введите пароль, заданный в web-настройках. PIN телефона здесь не используется.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, height: 1.35),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _controller,
                  autofocus: true,
                  obscureText: true,
                  onSubmitted: (_) => _unlock(),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Web-пароль',
                    hintStyle: const TextStyle(color: Colors.white38),
                    errorText: _error,
                    prefixIcon: const Icon(
                      Icons.lock_rounded,
                      color: Colors.white54,
                    ),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.08),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(_WebRadius.md),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _unlock,
                    child: const Text('Разблокировать'),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(widget.onLogout()),
                  child: const Text('Выйти из аккаунта'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _lockTimeoutLabel(int minutes) {
  if (minutes == 1) return 'через 1 минуту';
  if (minutes == 60) return 'через 1 час';
  return 'через $minutes минут';
}

String _notificationPermissionLabel(String permission) {
  return switch (permission) {
    'granted' => 'Включены для этой вкладки',
    'denied' => 'Заблокированы в настройках браузера',
    'unsupported' => 'Не поддерживаются этим браузером',
    _ => 'Нажмите, чтобы включить',
  };
}

String _pwaInstallSubtitle({required bool available, required bool installed}) {
  if (installed) return 'Уже установлено как приложение';
  if (available) return 'Откроется системное окно установки';
  return 'Если кнопка недоступна, используйте меню браузера';
}

class _WebSettingsPanel extends StatelessWidget {
  final User? user;
  final String notificationPermission;
  final String webPushStatusLabel;
  final bool webPushServiceConfigured;
  final bool screenLockEnabled;
  final int screenLockMinutes;
  final bool pwaInstallAvailable;
  final bool pwaInstalled;
  final VoidCallback onClose;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onLogout;
  final VoidCallback onRequestNotifications;
  final Future<void> Function() onInstallPwa;
  final VoidCallback onOpenScreenLock;
  final VoidCallback? onLockNow;

  const _WebSettingsPanel({
    required this.user,
    required this.notificationPermission,
    required this.webPushStatusLabel,
    required this.webPushServiceConfigured,
    required this.screenLockEnabled,
    required this.screenLockMinutes,
    required this.pwaInstallAvailable,
    required this.pwaInstalled,
    required this.onClose,
    required this.onRefresh,
    required this.onLogout,
    required this.onRequestNotifications,
    required this.onInstallPwa,
    required this.onOpenScreenLock,
    required this.onLockNow,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = context.watch<ThemeProvider>();
    return Material(
      color: isDark ? const Color(0xFF111821) : Colors.white,
      elevation: 18,
      child: SafeArea(
        left: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _WebAvatar(
                    url: user?.avatarUrl,
                    name: user?.displayName ?? 'Nexus',
                    radius: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user?.displayName ?? 'Nexus',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          (user?.username.isNotEmpty ?? false)
                              ? '@${user!.username}'
                              : 'Web',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.dark_mode_rounded),
                title: const Text('Тёмная тема'),
                value: theme.isDark,
                onChanged: (_) => theme.toggleTheme(),
              ),
              if (webPushServiceConfigured)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.notifications_active_rounded),
                  title: const Text('Уведомления браузера'),
                  subtitle: Text(
                    webPushStatusLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap:
                      notificationPermission == 'default' ||
                          notificationPermission == 'granted'
                      ? onRequestNotifications
                      : null,
                ),
              if (pwaInstalled || pwaInstallAvailable)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.install_desktop_rounded),
                  title: const Text('Установить приложение'),
                  subtitle: Text(
                    _pwaInstallSubtitle(
                      available: pwaInstallAvailable,
                      installed: pwaInstalled,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: pwaInstalled
                      ? null
                      : () async {
                          onClose();
                          await onInstallPwa();
                        },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_rounded),
                title: const Text('Блокировка экрана'),
                subtitle: Text(
                  screenLockEnabled
                      ? 'Включена · ${_lockTimeoutLabel(screenLockMinutes)}'
                      : 'Выключена',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: onOpenScreenLock,
              ),
              if (screenLockEnabled && onLockNow != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.lock_clock_rounded),
                  title: const Text('Заблокировать сейчас'),
                  onTap: () {
                    onClose();
                    onLockNow?.call();
                  },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sync_rounded),
                title: const Text('Обновить чаты'),
                onTap: () async {
                  onClose();
                  await onRefresh();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.logout_rounded),
                title: const Text('Выйти'),
                textColor: Colors.redAccent,
                iconColor: Colors.redAccent,
                onTap: () async {
                  onClose();
                  await onLogout();
                },
              ),
              const Spacer(),
              Text(
                'Nexus Chat Web',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _attachmentType(String? extension, String name, bool mediaOnly) {
  final ext = (extension ?? _extFromName(name)).toLowerCase();
  if (_looksLikeVoiceFileName(name)) return 'audio';
  if (_isImageExt(ext)) return 'image';
  if (_isVideoExt(ext)) return 'video';
  if (_isAudioExt(ext)) return 'audio';
  return mediaOnly ? 'image' : 'file';
}

String _attachmentTypeFromMime(
  String name,
  String mimeType, {
  required bool mediaOnly,
}) {
  final mime = mimeType.toLowerCase();
  if (_looksLikeVoiceFileName(name)) return 'audio';
  if (mime.startsWith('image/')) return 'image';
  if (mime.startsWith('video/')) return 'video';
  if (mime.startsWith('audio/')) return 'audio';
  return _attachmentType(null, name, mediaOnly);
}

String _mimeFromName(String name, String? extension) {
  final ext = (extension ?? _extFromName(name)).toLowerCase();
  if (_looksLikeVoiceFileName(name) && ext == 'webm') return 'audio/webm';
  switch (ext) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'webm':
      return 'video/webm';
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'm4a':
      return 'audio/mp4';
    case 'ogg':
    case 'opus':
      return 'audio/ogg';
    case 'pdf':
      return 'application/pdf';
    case 'txt':
      return 'text/plain';
    case 'zip':
      return 'application/zip';
    default:
      return 'application/octet-stream';
  }
}

Future<_WebImageDimensions?> _readWebMediaDimensions(
  Uint8List bytes, {
  required String mimeType,
  required String fileName,
}) async {
  final normalizedMime = mimeType.toLowerCase();
  final ext = _extensionFromPathOrUrl(fileName);
  if (normalizedMime.startsWith('image/') || _isImageExt(ext)) {
    return _readWebImageDimensions(
      bytes,
      mimeType: mimeType,
      fileName: fileName,
    );
  }
  if (normalizedMime.startsWith('video/') || _isVideoExt(ext)) {
    return _readWebVideoDimensions(
      bytes,
      mimeType: mimeType,
      fileName: fileName,
    );
  }
  return null;
}

Future<_WebImageDimensions?> _readWebImageDimensions(
  Uint8List bytes, {
  required String mimeType,
  required String fileName,
}) async {
  final ext = _extensionFromPathOrUrl(fileName);
  if (!mimeType.toLowerCase().startsWith('image/') && !_isImageExt(ext)) {
    return null;
  }
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final width = image.width;
    final height = image.height;
    image.dispose();
    codec.dispose();
    if (width <= 0 || height <= 0) return null;
    return _WebImageDimensions(width, height);
  } catch (_) {
    return null;
  }
}

Future<_WebImageDimensions?> _readWebVideoDimensions(
  Uint8List bytes, {
  required String mimeType,
  required String fileName,
}) async {
  final ext = _extensionFromPathOrUrl(fileName);
  final normalizedMime = mimeType.toLowerCase();
  if (!normalizedMime.startsWith('video/') && !_isVideoExt(ext)) {
    return null;
  }

  final completer = Completer<_WebImageDimensions?>();
  html.VideoElement? video;
  String? objectUrl;
  StreamSubscription<html.Event>? loadedSub;
  StreamSubscription<html.Event>? errorSub;
  Timer? timeout;

  void finish(_WebImageDimensions? dimensions) {
    if (completer.isCompleted) return;
    unawaited(loadedSub?.cancel());
    unawaited(errorSub?.cancel());
    timeout?.cancel();
    try {
      video?.removeAttribute('src');
      video?.load();
    } catch (_) {}
    if (objectUrl != null) {
      html.Url.revokeObjectUrl(objectUrl);
    }
    completer.complete(dimensions);
  }

  try {
    final contentType = normalizedMime.startsWith('video/')
        ? mimeType
        : _mimeFromName(fileName, ext);
    final blob = html.Blob([bytes], contentType);
    objectUrl = html.Url.createObjectUrlFromBlob(blob);
    video = html.VideoElement()
      ..preload = 'metadata'
      ..muted = true
      ..src = objectUrl;

    loadedSub = video.onLoadedMetadata.listen((_) {
      final width = video?.videoWidth ?? 0;
      final height = video?.videoHeight ?? 0;
      if (width <= 0 || height <= 0) {
        finish(null);
        return;
      }
      finish(_WebImageDimensions(width, height));
    });
    errorSub = video.onError.listen((_) => finish(null));
    timeout = Timer(const Duration(seconds: 3), () => finish(null));
    video.load();
  } catch (_) {
    finish(null);
  }

  return completer.future;
}

String _extFromName(String name) {
  if (!name.contains('.')) return '';
  return name.split('.').last;
}

bool _isImageExt(String ext) =>
    {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif'}.contains(ext);

bool _isVideoExt(String ext) =>
    {'mp4', 'm4v', 'mov', 'webm', 'avi', 'mkv'}.contains(ext);

bool _isAudioExt(String ext) =>
    {'mp3', 'wav', 'm4a', 'ogg', 'opus', 'webm'}.contains(ext);

bool _isAudioType(String type) =>
    type == 'voice' ||
    type == 'audio' ||
    type.contains('voice') ||
    type.contains('audio');

bool _isCallAttachmentType(String type) {
  final normalized = type.trim().toLowerCase();
  return normalized == 'call' ||
      normalized == 'voice_call' ||
      normalized == 'video_call' ||
      normalized.contains('call');
}

bool _isKnownCallStatus(String status) {
  final normalized = status.trim().toLowerCase();
  return normalized == 'missed' ||
      normalized == 'canceled' ||
      normalized == 'cancelled' ||
      normalized == 'declined' ||
      normalized == 'rejected' ||
      normalized == 'completed' ||
      normalized == 'ended';
}

bool _isCallAttachment(MessageAttachment attachment) {
  if (_isCallAttachmentType(attachment.type)) return true;
  if (attachment.callId?.trim().isNotEmpty == true) return true;
  final callType = attachment.callType?.trim().toLowerCase() ?? '';
  final callStatus = attachment.callStatus?.trim().toLowerCase() ?? '';
  final looksLikeCallMetadata =
      (callType == 'audio' || callType == 'video') ||
      _isKnownCallStatus(callStatus);
  if (!looksLikeCallMetadata) return false;
  final type = attachment.type.trim().toLowerCase();
  if (type == 'file' ||
      type == 'document' ||
      type == 'application/octet-stream') {
    return attachment.url.trim().isEmpty || _isKnownCallStatus(callStatus);
  }
  return attachment.url.trim().isEmpty;
}

double _clampDouble(double value, double min, double max) {
  if (max < min) return max;
  return value.clamp(min, max).toDouble();
}

String _fileNameFromUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  try {
    final path = Uri.parse(trimmed).path;
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    if (parts.isNotEmpty) return Uri.decodeComponent(parts.last);
  } catch (_) {
    // Fall back to simple parsing below.
  }
  final clean = trimmed.split('?').first.split('#').first;
  final parts = clean.split('/').where((part) => part.isNotEmpty).toList();
  return parts.isEmpty ? clean : parts.last;
}

String _participantUserId(Map<String, dynamic> participant) {
  String? firstNonEmpty(Iterable<dynamic> values) {
    for (final value in values) {
      final text = value?.toString().trim();
      if (text != null && text.isNotEmpty && text != 'null') return text;
    }
    return null;
  }

  final direct = firstNonEmpty([
    participant['id'],
    participant['user_id'],
    participant['userId'],
    participant['participant_id'],
    participant['participantId'],
    participant['member_id'],
    participant['memberId'],
  ]);
  if (direct != null) return direct;

  for (final key in const ['user', 'profile', 'member', 'participant']) {
    final nested = participant[key];
    if (nested is Map) {
      final nestedId = firstNonEmpty([
        nested['id'],
        nested['user_id'],
        nested['userId'],
      ]);
      if (nestedId != null) return nestedId;
    }
  }
  return '';
}

String _extensionFromPathOrUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  try {
    final path = Uri.parse(trimmed).path;
    final ext = _extFromName(path).toLowerCase();
    if (ext.isNotEmpty) return ext;
  } catch (_) {
    // Fall back to simple parsing below.
  }
  final clean = trimmed.split('?').first.split('#').first;
  return _extFromName(clean).toLowerCase();
}

String _attachmentExtension(MessageAttachment attachment) {
  final name = attachment.name?.trim();
  if (name != null && name.isNotEmpty) {
    final ext = _extensionFromPathOrUrl(name);
    if (ext.isNotEmpty) return ext;
  }
  return _extensionFromPathOrUrl(attachment.url);
}

bool _isAudioAttachment(MessageAttachment attachment) {
  final type = attachment.type.trim().toLowerCase();
  if (_isAudioType(type)) return true;

  final name = attachment.name?.trim() ?? '';
  final urlName = _fileNameFromUrl(attachment.url);
  if (_looksLikeVoiceFileName(name) || _looksLikeVoiceFileName(urlName)) {
    return true;
  }

  if (type.contains('video')) return false;

  final ext = _attachmentExtension(attachment);
  if (ext.isEmpty) return false;
  if (ext == 'webm') return false;
  return _isAudioExt(ext);
}

bool _isAudioPlaceholderText(
  String value,
  Iterable<MessageAttachment> attachments,
) {
  final text = value.trim();
  if (text.isEmpty) return false;
  if (_looksLikeVoiceFileName(text)) return true;

  final normalized = text.toLowerCase();
  for (final attachment in attachments) {
    if (!_isAudioAttachment(attachment)) continue;
    final name = attachment.name?.trim().toLowerCase();
    if (name != null && name.isNotEmpty && normalized == name) {
      return true;
    }
    final urlName = _fileNameFromUrl(attachment.url).toLowerCase();
    if (urlName.isNotEmpty && normalized == urlName) return true;
  }
  return false;
}

bool _isVisualMediaPlaceholderText(
  String value,
  Iterable<MessageAttachment> attachments,
) {
  final text = value.trim();
  if (text.isEmpty) return false;
  final normalized = text.toLowerCase().replaceAll('ё', 'е');
  const imagePlaceholders = {
    'фото',
    'изображение',
    'картинка',
    'photo',
    'image',
    'picture',
  };
  const videoPlaceholders = {'видео', 'video'};

  var hasVisualMedia = false;
  var hasImage = false;
  var hasVideo = false;
  for (final attachment in attachments) {
    final isImage = _isImageAttachment(attachment);
    final isVideo = _isVideoAttachment(attachment);
    if (!isImage && !isVideo) continue;
    hasVisualMedia = true;
    hasImage = hasImage || isImage;
    hasVideo = hasVideo || isVideo;

    final attachmentName = attachment.name?.trim().toLowerCase();
    if (attachmentName != null &&
        attachmentName.isNotEmpty &&
        normalized == attachmentName) {
      return true;
    }
    final urlName = _fileNameFromUrl(attachment.url).trim().toLowerCase();
    if (urlName.isNotEmpty && normalized == urlName) return true;
  }
  if (!hasVisualMedia) return false;
  if (hasImage && imagePlaceholders.contains(normalized)) return true;
  if (hasVideo && videoPlaceholders.contains(normalized)) return true;
  if (hasImage && normalized.startsWith('photo_')) return true;
  if (hasImage && normalized.startsWith('image_')) return true;
  if (hasVideo && normalized.startsWith('video_')) return true;
  return false;
}

double _webMediaTileMaxWidth(double availableWidth) {
  final safeWidth = availableWidth.isFinite && availableWidth > 0
      ? availableWidth
      : 340.0;
  if (safeWidth < 240) return safeWidth;
  if (safeWidth < 920) return safeWidth;
  if (safeWidth < 1280) return 560.0;
  return 620.0;
}

double _webAudioBubbleWidth(double availableWidth) {
  final safeWidth = availableWidth.isFinite && availableWidth > 0
      ? availableWidth
      : 340.0;
  final outerLimit = safeWidth < 520 ? safeWidth - 16 : safeWidth;
  final target = safeWidth < 380
      ? outerLimit
      : safeWidth < 520
      ? 340.0
      : 386.0;
  return _clampDouble(target, 220.0, outerLimit);
}

double _webVisualMediaBubbleWidth(
  double availableWidth,
  Iterable<MessageAttachment> attachments,
) {
  final safeWidth = availableWidth.isFinite && availableWidth > 0
      ? availableWidth
      : 340.0;
  final outerLimit = safeWidth < 520 ? safeWidth - 16 : safeWidth;
  var widestTile = 0.0;
  for (final attachment in attachments) {
    if (!_isImageAttachment(attachment) && !_isVideoAttachment(attachment)) {
      continue;
    }
    final size = _webMediaTileSize(
      safeWidth,
      attachment,
      fallbackAspectRatio: _isVideoAttachment(attachment) ? 16 / 9 : 4 / 3,
    );
    if (size.width > widestTile) widestTile = size.width;
  }
  if (widestTile <= 0) widestTile = _webMediaTileMaxWidth(safeWidth);
  final minVisualWidth = safeWidth < 360
      ? _clampDouble(safeWidth * 0.74, 180.0, outerLimit)
      : safeWidth < 520
      ? _clampDouble(240.0, 180.0, outerLimit)
      : _clampDouble(320.0, 220.0, outerLimit);
  final targetWidth = widestTile + 12;
  return _clampDouble(targetWidth.toDouble(), minVisualWidth, outerLimit);
}

double _attachmentAspectRatio(
  MessageAttachment attachment,
  double fallbackAspectRatio,
) {
  final width = attachment.width ?? 0;
  final height = attachment.height ?? 0;
  final raw = width > 0 && height > 0 ? width / height : fallbackAspectRatio;
  return _clampDouble(raw, 0.75, 2.2);
}

Size _webMediaTileSize(
  double availableWidth,
  MessageAttachment attachment, {
  required double fallbackAspectRatio,
}) {
  final safeWidth = availableWidth.isFinite && availableWidth >= 180
      ? availableWidth
      : 340.0;
  final maxWidth = _clampDouble(
    _webMediaTileMaxWidth(safeWidth),
    120.0,
    safeWidth,
  );
  final aspectRatio = _attachmentAspectRatio(attachment, fallbackAspectRatio);
  final isPortrait = aspectRatio < 0.82;
  final minWidth = safeWidth < 360
      ? _clampDouble(
          isPortrait ? safeWidth * 0.82 : safeWidth - 16,
          170.0,
          maxWidth,
        )
      : safeWidth < 520
      ? _clampDouble(isPortrait ? safeWidth * 0.80 : 280.0, 240.0, maxWidth)
      : _clampDouble(isPortrait ? 360.0 : 320.0, 260.0, maxWidth);
  var width = _clampDouble(maxWidth, minWidth, maxWidth);
  var height = width / aspectRatio;
  final maxHeight = isPortrait
      ? safeWidth < 360
            ? 420.0
            : safeWidth < 520
            ? 480.0
            : safeWidth < 920
            ? 540.0
            : 580.0
      : safeWidth < 360
      ? 360.0
      : safeWidth < 520
      ? 420.0
      : safeWidth < 920
      ? 540.0
      : 620.0;
  if (height > maxHeight) {
    height = maxHeight;
  }
  height = _clampDouble(height, 118.0, maxHeight);
  return Size(width, height);
}

MessageAttachment? _callAttachmentOf(Message message) {
  for (final attachment in message.attachments) {
    if (_isCallAttachment(attachment)) return attachment;
  }
  return null;
}

bool _isCallEventMessage(Message message) {
  if (_callAttachmentOf(message) != null) return true;

  return _isSystemCallEventText(message.text);
}

bool _isSystemCallEventText(String value) {
  final text = value
      .trim()
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceFirst(RegExp(r'^[\s☎📞📹]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty) return false;
  return text.startsWith('звонок отмен') ||
      text.startsWith('звонок отклон') ||
      text.startsWith('звонок заверш') ||
      text.startsWith('пропущенный звонок') ||
      text.startsWith('аудиозвонок ') ||
      text == 'аудиозвонок' ||
      text.startsWith('видеозвонок ') ||
      text == 'видеозвонок' ||
      text.startsWith('call cancelled') ||
      text.startsWith('call canceled') ||
      text.startsWith('call declined') ||
      text.startsWith('call rejected') ||
      text.startsWith('call ended') ||
      text.startsWith('call completed') ||
      text.startsWith('missed call');
}

String _callEventLabel(Message message) {
  var text = message.text.trim();
  if (text.isEmpty) {
    text = _callEventFallbackLabel(message);
  }
  if (text.isEmpty) return 'Звонок';
  text = text
      .replaceFirst(RegExp(r'^[\s☎📞📹]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty) return 'Звонок';
  return text;
}

String _callEventFallbackLabel(Message message) {
  final attachment = _callAttachmentOf(message);
  final status = attachment?.callStatus?.trim().toLowerCase() ?? '';
  final seconds = attachment?.callDurationSeconds ?? 0;
  if (status == 'completed') {
    return seconds > 0 ? 'Звонок завершен · $seconds сек.' : 'Звонок завершен';
  }
  if (status == 'declined' || status == 'rejected') return 'Звонок отклонен';
  if (status == 'canceled' || status == 'cancelled') return 'Звонок отменен';
  if (status == 'missed') return 'Пропущенный звонок';
  return 'Звонок';
}

IconData _callEventIcon(Message message) {
  final text = message.text.toLowerCase();
  final type = message.attachments
      .map((attachment) => attachment.type.toLowerCase())
      .join(' ');
  final callAttachment = _callAttachmentOf(message);
  final callType = callAttachment?.callType?.toLowerCase() ?? '';
  final callStatus = callAttachment?.callStatus?.toLowerCase() ?? '';
  if (callType.contains('video')) return Icons.videocam_rounded;
  if (callStatus == 'missed') return Icons.call_missed_rounded;
  if (callStatus == 'canceled' || callStatus == 'declined') {
    return Icons.call_end_rounded;
  }
  if (text.contains('видео') || type.contains('video')) {
    return Icons.videocam_rounded;
  }
  if (text.contains('пропущ') || text.contains('missed')) {
    return Icons.call_missed_rounded;
  }
  if (text.contains('отмен') ||
      text.contains('отклон') ||
      text.contains('cancel') ||
      text.contains('declin')) {
    return Icons.call_end_rounded;
  }
  return Icons.call_rounded;
}

bool _isImageAttachment(MessageAttachment attachment) {
  final type = attachment.type.toLowerCase();
  return type.contains('image') ||
      type == 'photo' ||
      _isImageExt(_attachmentExtension(attachment));
}

bool _isVideoAttachment(MessageAttachment attachment) {
  final type = attachment.type.toLowerCase();
  return !_isAudioAttachment(attachment) &&
      (type.contains('video') || _isVideoExt(_attachmentExtension(attachment)));
}

List<MessageAttachment> _webMediaAttachments(List<Message> messages) {
  final result = <MessageAttachment>[];
  final seen = <String>{};
  for (final message in messages) {
    if (_isCallEventMessage(message)) continue;
    for (final attachment in message.attachments) {
      final key = _attachmentGalleryKey(attachment);
      if (key.isEmpty || seen.contains(key)) continue;
      if (!_isImageAttachment(attachment) && !_isVideoAttachment(attachment)) {
        continue;
      }
      seen.add(key);
      result.add(attachment);
    }
  }
  return result;
}

String _attachmentGalleryKey(MessageAttachment attachment) {
  final candidates = <String?>[
    attachment.url,
    attachment.thumbnail,
    attachment.name,
    _fileNameFromUrl(attachment.url),
    _fileNameFromUrl(attachment.thumbnail ?? ''),
  ];
  for (final candidate in candidates) {
    final value = candidate?.trim();
    if (value != null && value.isNotEmpty) return value.toLowerCase();
  }
  return '';
}

String _replyPreviewText(MessageReply reply) {
  final attachmentType = reply.attachmentType?.trim().toLowerCase() ?? '';
  if (_isCallAttachmentType(attachmentType)) return 'Звонок';
  if (_isAudioType(attachmentType) || _looksLikeVoiceFileName(reply.text)) {
    return 'Голосовое сообщение';
  }
  if (attachmentType.contains('image') || attachmentType == 'photo') {
    return 'Фото';
  }
  if (attachmentType.contains('video')) return 'Видео';
  final text = reply.text.trim();
  if (text.isNotEmpty) return text;
  if (attachmentType.contains('file') || attachmentType.contains('document')) {
    return 'Файл';
  }
  return 'Сообщение';
}

bool _looksLikeVoiceFileName(String value) {
  final text = value.trim().toLowerCase();
  final voicePrefix =
      text.startsWith('voice_') ||
      text.startsWith('voice-') ||
      text.startsWith('audio_') ||
      text.startsWith('audio-') ||
      text.startsWith('recording_') ||
      text.startsWith('recording-');
  return voicePrefix &&
      (text.endsWith('.webm') ||
          text.endsWith('.ogg') ||
          text.endsWith('.opus') ||
          text.endsWith('.m4a') ||
          text.endsWith('.mp3') ||
          text.endsWith('.wav'));
}

void _openWebAttachment(
  BuildContext context,
  MessageAttachment attachment, {
  List<MessageAttachment> gallery = const [],
}) {
  unawaited(_openWebAttachmentAsync(context, attachment, gallery: gallery));
}

Future<void> _openWebAttachmentAsync(
  BuildContext context,
  MessageAttachment attachment, {
  List<MessageAttachment> gallery = const [],
}) async {
  if (attachment.url.trim().isEmpty) return;
  final refreshed = await MediaUrlRefreshService.instance.refreshAttachment(
    attachment,
  );
  if (!context.mounted || refreshed.url.trim().isEmpty) return;
  if (_isImageAttachment(refreshed) || _isVideoAttachment(refreshed)) {
    final attachmentKey = _attachmentGalleryKey(attachment);
    final refreshedKey = _attachmentGalleryKey(refreshed);
    final rawSource =
        gallery.any((item) => _attachmentGalleryKey(item) == attachmentKey)
        ? gallery
        : [refreshed];
    final source = rawSource
        .map(
          (item) =>
              _attachmentGalleryKey(item) == attachmentKey ? refreshed : item,
        )
        .toList(growable: false);
    final initialIndex = source.indexWhere((item) {
      final key = _attachmentGalleryKey(item);
      return key == refreshedKey || key == attachmentKey;
    });
    showDialog<void>(
      context: context,
      builder: (context) => _WebMediaViewer(
        attachments: source,
        initialIndex: initialIndex < 0 ? 0 : initialIndex,
      ),
    );
    return;
  }
  html.window.open(refreshed.url, '_blank');
}

void _downloadWebAttachment(MessageAttachment attachment) {
  unawaited(_downloadWebAttachmentAsync(attachment));
}

Future<void> _downloadWebAttachmentAsync(MessageAttachment attachment) async {
  attachment = await MediaUrlRefreshService.instance.refreshAttachment(
    attachment,
  );
  final url = attachment.url.trim();
  if (url.isEmpty) return;
  final fileName = _safeWebAttachmentFileName(attachment);
  final anchor = html.AnchorElement(href: url)
    ..download = fileName
    ..target = '_blank'
    ..style.display = 'none';
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
}

String _safeWebAttachmentFileName(MessageAttachment attachment) {
  final url = attachment.url.trim();
  final rawName = attachment.name?.trim().isNotEmpty == true
      ? attachment.name!.trim()
      : _fileNameFromUrl(url);
  return safeDownloadFileName(
    rawName,
    fallbackStem: 'nexus-attachment',
    fallbackExtension: _attachmentExtFromUrl(url),
  );
}

String _attachmentExtFromUrl(String url) {
  final ext = safeFileExtensionFromText(url);
  return ext.isEmpty ? 'bin' : ext;
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 1 : 0)} GB';
}

String _fmtDuration(Duration duration) {
  final seconds = duration.inSeconds;
  final mm = (seconds ~/ 60).toString().padLeft(2, '0');
  final ss = (seconds % 60).toString().padLeft(2, '0');
  return '$mm:$ss';
}

String _fmtSpeed(double speed) {
  final normalized = (speed * 10).round() / 10;
  final whole = normalized.roundToDouble() == normalized;
  return '${normalized.toStringAsFixed(whole ? 0 : 1)}x';
}

class _WebAvatar extends StatelessWidget {
  final String? url;
  final String name;
  final double radius;

  const _WebAvatar({this.url, required this.name, required this.radius});

  @override
  Widget build(BuildContext context) {
    final cleanUrl = url?.trim();
    final initial = name.trim().isEmpty
        ? 'N'
        : String.fromCharCode(name.trim().runes.first).toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFF1E88E5).withValues(alpha: 0.14),
      backgroundImage: cleanUrl == null || cleanUrl.isEmpty
          ? null
          : NetworkImage(cleanUrl),
      child: cleanUrl == null || cleanUrl.isEmpty
          ? Text(
              initial,
              style: const TextStyle(
                color: Color(0xFF1E88E5),
                fontWeight: FontWeight.w900,
              ),
            )
          : null,
    );
  }
}
