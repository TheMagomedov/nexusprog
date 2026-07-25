import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import '../widgets/chat/voice_progress_bar.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:video_player/video_player.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../services/api_config.dart';
import '../services/chat_service.dart';
import '../services/chat_cache_service.dart';
import '../services/double_tap_reaction.dart';
import '../services/auth_service.dart';
import '../services/file_service.dart';
import '../services/secure_storage_service.dart';
import '../services/user_scoped_prefs.dart';
import '../services/websocket_service.dart';
import '../services/message_cache_service.dart';
import '../services/pending_message_service.dart';
import '../providers/chat_theme_provider.dart';
import '../providers/locale_provider.dart';
import '../widgets/avatar.dart';
import '../widgets/chat_actions_sheet.dart';
import '../widgets/reaction_pill.dart';
import '../widgets/video_circle.dart';
import 'call_screen.dart';
import 'channel_admin_screen.dart';
import 'channel_settings_screen.dart';
import 'group_info_screen.dart';
import 'user_profile_screen.dart';
import 'video_circle_record_screen.dart';
import 'package:dio/dio.dart';

part 'chat_screen_menus.dart';
part 'chat_screen_media_actions.dart';
part 'chat_screen_message_ui.dart';
part 'chat_screen_media_preview.dart';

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

// ═══════════════════════════════════════════════════════════════
// 💬 ChatScreen
// ═══════════════════════════════════════════════════════════════
class ChatScreen extends StatefulWidget {
  final Chat chat;
  const ChatScreen({super.key, required this.chat});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();

  late final ChatService _chatService;
  late final AuthService _authService;
  String get _currentUserId => _authService.currentUser?.id ?? '';

  List<Message> _messages = [];
  final Set<String> _messageIds = {};

  StreamSubscription<Map<String, dynamic>>? _wsSub;
  StreamSubscription<WsConnectionState>? _wsConnStateSub;

  bool _peerIsTyping = false;
  Timer? _typingTimer;
  Timer? _myTypingTimer;

  bool _isPeerOnline = false;
  String? _peerLastSeen;
  Timer? _onlineTimer;

  bool _isPeerBlocked = false;
  bool _isSending = false;
  bool _isLoadingFromServer = false;
  bool _showScrollToBottom = false;
  late bool _isMuted = widget.chat.isMuted;

  Message? _editingMessage;
  Message? _replyingMessage;

  final Map<String, double> _swipeOffsets = {};
  final Map<String, double> _uploadProgress = {};
  // Ключи рендеренных сообщений — нужны для скролла к оригиналу
  // при тапе на превью ответа.
  final Map<String, GlobalKey> _messageKeys = {};
  String? _highlightedMessageId;

  // ─── Запись голоса ───────────────────────────────────────
  bool _isRecording = false;
  AudioRecorder? _recorder;
  Timer? _recordingTimer;
  int _recordingSeconds = 0;

  // ─── Воспроизведение голосовых ───────────────────────────
  AudioPlayer? _audioPlayer;
  String? _playingMessageId;
  bool _isAudioPlaying = false;
  Duration _playPosition = Duration.zero;
  Duration _playDuration = Duration.zero;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _playerStateSub;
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
    WidgetsBinding.instance.addObserver(this);
    _authService = Provider.of<AuthService>(context, listen: false);
    _chatService = ChatService(authService: _authService);

    debugPrint('╔══════════════════════════════════╗');
    debugPrint('║  ChatScreen OPEN                 ║');
    debugPrint('║  chat.id   = "${widget.chat.id}"');
    debugPrint('║  chat.name = "${widget.chat.name}"');
    debugPrint('║  userId    = "$_currentUserId"');
    debugPrint('╚══════════════════════════════════╝');

    _loadMessages();
    _subscribeWebSocket();
    _subscribeConnectionState();
    _checkIfBlocked();
    _requestOnlineStatus();
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _requestOnlineStatus(),
    );
    _scrollController.addListener(_onScroll);
  }

  void _shareChannel() {
    final invite =
        'Подпишись на канал «${widget.chat.name}» в Nexus Chat\n'
        'ID: ${widget.chat.id}';
    Clipboard.setData(ClipboardData(text: invite));
    _showSnackBar('Ссылка на канал скопирована');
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
    if (state == AppLifecycleState.resumed) {
      _requestOnlineStatus();
      _loadMessages().then((_) {
        if (mounted) _processPendingMessages();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    try {
      WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: false);
    } catch (_) {}
    _wsSub?.cancel();
    _wsConnStateSub?.cancel();
    _typingTimer?.cancel();
    _myTypingTimer?.cancel();
    _onlineTimer?.cancel();
    _recordingTimer?.cancel();
    // Голосовой плеер: сначала stop, потом dispose — иначе на Android
    // запись может «застрять» в фоновом аудио-потоке после выхода
    // из чата.
    unawaited(_disposeAudioPlayer());
    _recorder?.dispose();
    _scrollController.removeListener(_onScroll);
    _controller.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    unawaited(MessageCacheService.flushNow());
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final dist =
        _scrollController.position.maxScrollExtent - _scrollController.offset;
    final show = dist > 300;
    if (show != _showScrollToBottom) setState(() => _showScrollToBottom = show);
  }

  // ═══════════════════════════════════════════════════════════
  // 🟢 ONLINE
  // ═══════════════════════════════════════════════════════════
  void _requestOnlineStatus() {
    final id = _getPeerId();
    if (id.isNotEmpty) WebSocketService.requestOnlineStatus(id);
  }

  String _getPeerId() => widget.chat.participantIds.firstWhere(
    (id) => id != _currentUserId,
    orElse: () => '',
  );

  String _formatLastSeen(String? iso, bool isRu) {
    if (iso == null) return isRu ? 'давно' : 'long ago';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return isRu ? 'давно' : 'long ago';
    final d = DateTime.now().difference(dt);
    if (d.inMinutes < 1) return isRu ? 'только что' : 'just now';
    if (d.inMinutes < 60) {
      return isRu ? '${d.inMinutes} мин назад' : '${d.inMinutes}m ago';
    }
    if (d.inHours < 24) {
      return isRu ? '${d.inHours} ч назад' : '${d.inHours}h ago';
    }
    if (d.inDays == 1) return isRu ? 'вчера' : 'yesterday';
    return isRu ? '${d.inDays} дн назад' : '${d.inDays}d ago';
  }

  // ═══════════════════════════════════════════════════════════
  // 🔒 BLOCK
  // ═══════════════════════════════════════════════════════════
  Future<void> _checkIfBlocked() async {
    try {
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

  bool get _isRu =>
      Provider.of<LocaleProvider>(context, listen: false).locale.languageCode ==
      'ru';

  // ═══════════════════════════════════════════════════════════
  // 📂 LOAD MESSAGES
  // ═══════════════════════════════════════════════════════════
  Future<void> _loadMessages() async {
    final cached = await MessageCacheService.loadMessages(widget.chat.id);
    if (cached.isNotEmpty && mounted) {
      setState(() {
        _messages = _applyGrouping(cached);
        _messageIds
          ..clear()
          ..addAll(cached.map((m) => m.id));
      });
      _scrollToBottom(animated: false);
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
      final fresh = await _chatService.getMessages(
        widget.chat.id,
        currentUserId: _currentUserId,
      );
      debugPrint('📥 _loadMessages: получено ${fresh.length} сообщений');
      if (!mounted) return;

      if (fresh.isNotEmpty) {
        final fixed = fresh.map(_fixIsMe).toList()
          ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
        final grouped = _applyGrouping(fixed);
        setState(() {
          _messages = grouped;
          _messageIds
            ..clear()
            ..addAll(grouped.map((m) => m.id));
        });
        await MessageCacheService.saveMessages(widget.chat.id, grouped);
        _scrollToBottom();
        final lastId = _messages.last.id;
        WebSocketService.sendRead(chatId: widget.chat.id, messageId: lastId);
        _chatService.markAsRead(widget.chat.id, lastId);
      }
    } catch (e) {
      debugPrint('❌ _loadMessages: $e');
    } finally {
      if (mounted) setState(() => _isLoadingFromServer = false);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 👥 ГРУППИРОВКА
  // ═══════════════════════════════════════════════════════════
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
      if (state == WsConnectionState.connected && mounted) {
        _processPendingMessages();
      }
    });
  }

  /// Загружает неотправленные сообщения из очереди и, если есть связь, отправляет их.
  Future<void> _processPendingMessages() async {
    final pending = await PendingMessagesQueue.getPending(widget.chat.id);
    if (pending.isEmpty || !mounted) return;

    // Добавляем в UI те, которых ещё нет (после перезапуска приложения)
    final toAdd = <Message>[];
    for (final pm in pending) {
      if (!_messageIds.contains(pm.tempId)) {
        toAdd.add(
          Message(
            id: pm.tempId,
            chatId: widget.chat.id,
            text: pm.text,
            senderId: _currentUserId,
            timestamp: DateTime.fromMillisecondsSinceEpoch(pm.queuedAt),
            isMe: true,
            status: MessageStatus.sending,
            replyToId: pm.replyToId,
          ),
        );
        _messageIds.add(pm.tempId);
      }
    }
    if (toAdd.isNotEmpty && mounted) {
      setState(() {
        _messages = _applyGrouping([..._messages, ...toAdd]);
      });
    }

    if (!WebSocketService.isConnected) return;

    // Отправляем по одному
    for (final pm in pending) {
      if (!mounted) return;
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
      _isSending = false;
      await _sendViaHttp(pm.tempId, pm.text, replyToId: pm.replyToId);
    }
  }

  void _subscribeWebSocket() {
    _wsSub = WebSocketService.messagesStream.listen((data) {
      if (!mounted) return;
      final event = data['event']?.toString() ?? '';
      final cid = _extractChatId(data);
      final tid = widget.chat.id;

      debugPrint('📨 WS → event="$event" cid="$cid" tid="$tid"');

      final isForThisChat = cid == tid || (cid.isEmpty && event == 'message');

      switch (event) {
        case 'message':
          if (isForThisChat) _handleIncomingMessage(data);
        case 'message_sent':
          if (isForThisChat) _handleMessageSent(data);
        case 'message_delivered':
          if (isForThisChat) _handleDelivered(data);
        case 'read':
          if (isForThisChat && data['user_id']?.toString() != _currentUserId) {
            _handleRead(data);
          }
        case 'message_edited':
          if (isForThisChat) _handleEdited(data);
        case 'message_deleted':
          if (isForThisChat) _handleDeleted(data);
        case 'message_pinned':
        case 'message_unpinned':
          if (isForThisChat) _handlePinned(data);
        case 'reaction':
        case 'reaction_update':
          if (isForThisChat) _handleReaction(data);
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

  // ─────────────────────────────────────────────
  // 📩 Входящее сообщение
  // ─────────────────────────────────────────────
  void _handleIncomingMessage(Map<String, dynamic> data) {
    final msgData = (data['message'] is Map<String, dynamic>)
        ? data['message'] as Map<String, dynamic>
        : data;
    final msg = _fixIsMe(
      Message.fromJson(msgData, currentUserId: _currentUserId),
    );

    if (msg.id.isEmpty) return;
    if (_messageIds.contains(msg.id)) {
      debugPrint('♻️ Дубликат id=${msg.id}');
      return;
    }

    if (msg.isMe) {
      final tempIdx = _messages.indexWhere(
        (m) => m.isTemp && m.text == msg.text && m.senderId == _currentUserId,
      );
      if (tempIdx != -1) {
        if (!mounted) return;
        setState(() {
          _messageIds.remove(_messages[tempIdx].id);
          _messages[tempIdx] = msg.copyWith(status: MessageStatus.sent);
          _messageIds.add(msg.id);
          _messages = _applyGrouping(_messages);
        });
        unawaited(MessageCacheService.addMessage(widget.chat.id, msg));
        return;
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _messages = _applyGrouping([..._messages, msg]);
      _messageIds.add(msg.id);
    });
    if (!_showScrollToBottom) _scrollToBottom();
    WebSocketService.sendRead(chatId: widget.chat.id, messageId: msg.id);
    _chatService.markAsRead(widget.chat.id, msg.id);
    unawaited(MessageCacheService.addMessage(widget.chat.id, msg));
  }

  // ─────────────────────────────────────────────
  // ✅ Подтверждение отправки
  // ─────────────────────────────────────────────
  void _handleMessageSent(Map<String, dynamic> data) {
    final msgData = (data['message'] is Map<String, dynamic>)
        ? data['message'] as Map<String, dynamic>
        : data;
    final confirmed = _fixIsMe(
      Message.fromJson(msgData, currentUserId: _currentUserId),
    ).copyWith(status: MessageStatus.sent);

    if (!mounted) return;
    setState(() {
      final tempId = data['temp_id']?.toString();
      int idx = -1;
      if (tempId != null && tempId.isNotEmpty) {
        idx = _messages.indexWhere((m) => m.id == tempId);
      }
      if (idx == -1) {
        idx = _messages.indexWhere(
          (m) =>
              m.isTemp &&
              m.text == confirmed.text &&
              m.senderId == _currentUserId,
        );
      }
      if (idx != -1) {
        _messageIds.remove(_messages[idx].id);
        _messages[idx] = confirmed;
        _messageIds.add(confirmed.id);
      } else if (!_messageIds.contains(confirmed.id)) {
        _messages.add(confirmed);
        _messageIds.add(confirmed.id);
      }
      _messages = _applyGrouping(_messages);
    });
    unawaited(MessageCacheService.addMessage(widget.chat.id, confirmed));
  }

  // ─────────────────────────────────────────────
  // 📬 Доставлено
  // ─────────────────────────────────────────────
  void _handleDelivered(Map<String, dynamic> data) {
    final msgId = data['message_id']?.toString() ?? data['id']?.toString();
    if (!mounted || msgId == null || msgId.isEmpty) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msgId);
      if (idx != -1 && _messages[idx].status != MessageStatus.read) {
        _messages[idx] = _messages[idx].copyWith(
          status: MessageStatus.delivered,
        );
      }
    });
    unawaited(
      MessageCacheService.updateStatus(
        widget.chat.id,
        msgId,
        MessageStatus.delivered,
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
    final readMsg = _messages.firstWhere(
      (m) => m.id == readMsgId,
      orElse: () => _messages.last,
    );
    setState(() {
      _messages = _messages.map((m) {
        if (m.isMe &&
            !m.timestamp.isAfter(readMsg.timestamp) &&
            m.status != MessageStatus.read) {
          return m.copyWith(status: MessageStatus.read, readAt: readAt);
        }
        return m;
      }).toList();
    });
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
    if (!mounted) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == edited.id);
      if (idx != -1) _messages[idx] = edited;
    });
    unawaited(MessageCacheService.updateMessage(widget.chat.id, edited));
  }

  // ─────────────────────────────────────────────
  // 🗑️ Удаление
  // ─────────────────────────────────────────────
  void _handleDeleted(Map<String, dynamic> data) {
    final deletedId = data['message_id']?.toString();
    if (!mounted || deletedId == null) return;
    setState(() {
      _messages.removeWhere((m) => m.id == deletedId);
      _messageIds.remove(deletedId);
      _messages = _applyGrouping(_messages);
    });
    unawaited(MessageCacheService.removeMessage(widget.chat.id, deletedId));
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
        MessageCacheService.updateMessage(widget.chat.id, _messages[idx]),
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
      MessageCacheService.updateReactions(widget.chat.id, msgId, reactions),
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

  // ═══════════════════════════════════════════════════════════
  // 📤 SEND
  // ═══════════════════════════════════════════════════════════
  void _sendOrEditMessage() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _editingMessage != null ? _submitEdit(text) : _sendMessage(text);
  }

  void _sendMessage(String text) {
    if (_isSending) return;
    _isSending = true;
    _myTypingTimer?.cancel();
    WebSocketService.sendTyping(chatId: widget.chat.id, isTyping: false);

    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}';
    final reply = _replyingMessage;

    final tempMsg = Message(
      id: tempId,
      chatId: widget.chat.id,
      text: text,
      senderId: _currentUserId,
      timestamp: DateTime.now(),
      isMe: true,
      status: MessageStatus.sending,
      replyToId: reply?.id,
      replyTo: reply != null
          ? MessageReply(
              messageId: reply.id,
              senderName: reply.senderName,
              text: reply.text,
            )
          : null,
    );

    setState(() {
      _messages = _applyGrouping([..._messages, tempMsg]);
      _messageIds.add(tempId);
      _replyingMessage = null;
    });
    _controller.clear();
    _scrollToBottom();
    _sendViaHttp(tempId, text, replyToId: reply?.id);
  }

  Future<void> _sendViaHttp(
    String tempId,
    String text, {
    String? replyToId,
  }) async {
    try {
      final sent = await _chatService.sendMessageHttp(
        widget.chat.id,
        text,
        currentUserId: _currentUserId,
        replyToMessageId: replyToId,
      );
      if (!mounted) return;
      if (sent != null) {
        // Успешно отправлено — убираем из очереди если было там
        await PendingMessagesQueue.remove(widget.chat.id, tempId);
        final fixed = _fixIsMe(sent).copyWith(status: MessageStatus.sent);
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == tempId);
          if (idx != -1) {
            _messageIds.remove(tempId);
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
        await MessageCacheService.addMessage(widget.chat.id, fixed);
      } else {
        _markError(tempId);
      }
    } on DioException catch (e) {
      // Нет сети — добавляем в очередь, не помечаем ошибкой
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.connectionTimeout) {
        debugPrint('📴 Нет сети — сообщение $tempId добавлено в очередь');
        await PendingMessagesQueue.enqueue(
          PendingMessage(
            chatId: widget.chat.id,
            tempId: tempId,
            text: text,
            replyToId: replyToId,
            queuedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        // Оставляем статус sending (иконка часов = ожидает отправки)
      } else {
        _markError(tempId);
      }
    } catch (e) {
      debugPrint('❌ _sendViaHttp: $e');
      _markError(tempId);
    } finally {
      _isSending = false;
    }
  }

  void _markError(String tempId) {
    if (!mounted) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == tempId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(status: MessageStatus.error);
      }
      _uploadProgress.remove(tempId);
    });
  }

  void _retryMessage(Message msg) {
    if (!msg.isTemp) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msg.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(status: MessageStatus.sending);
      }
    });
    _isSending = false;
    _sendViaHttp(msg.id, msg.text, replyToId: msg.replyToId);
  }

  // ═══════════════════════════════════════════════════════════
  // ✏️ EDIT
  // ═══════════════════════════════════════════════════════════
  Future<void> _submitEdit(String newText) async {
    final msg = _editingMessage!;
    _cancelEdit();
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msg.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(text: newText, isEdited: true);
      }
    });
    final ok = await _chatService.editMessage(msg.id, newText);
    if (!ok && mounted) {
      setState(() {
        final idx = _messages.indexWhere((m) => m.id == msg.id);
        if (idx != -1) _messages[idx] = msg;
      });
      _showSnackBar(
        _isRu ? 'Не удалось изменить сообщение' : 'Failed to edit message',
        isError: true,
      );
    } else if (ok) {
      await MessageCacheService.updateMessage(
        widget.chat.id,
        msg.copyWith(text: newText, isEdited: true),
      );
    }
  }

  void _startEdit(Message message) {
    setState(() => _editingMessage = message);
    _controller.text = message.text;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: _controller.text.length),
    );
    _focusNode.requestFocus();
  }

  void _cancelEdit() {
    setState(() => _editingMessage = null);
    _controller.clear();
  }

  // ═══════════════════════════════════════════════════════════
  // ↩️ REPLY
  // ═══════════════════════════════════════════════════════════
  void _startReply(Message message) {
    setState(() => _replyingMessage = message);
    _focusNode.requestFocus();
    HapticFeedback.selectionClick();
  }

  void _cancelReply() => setState(() => _replyingMessage = null);

  Future<void> _togglePin(Message message) async {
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
    unawaited(MessageCacheService.updateMessage(widget.chat.id, fixed));
  }

  Future<List<Chat>> _loadForwardTargets() async {
    ChatCacheService.setCurrentUser(_currentUserId);
    final cached = await ChatCacheService.loadCachedChats();
    final fresh = await _chatService.getChats();
    final source = fresh.isNotEmpty ? fresh : cached;
    if (fresh.isNotEmpty) {
      unawaited(ChatCacheService.saveChats(fresh));
    }
    return source.where((c) => c.id != widget.chat.id).toList();
  }

  Future<void> _forwardMessage(Message message) async {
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

    final target = await showModalBottomSheet<Chat>(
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
                    TextField(
                      controller: search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: _isRu ? 'Поиск чата' : 'Search chat',
                        filled: true,
                        fillColor: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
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

  /// Кнопка-строка в меню сообщения: цветной круглый significato + текст.
  // Меню, медиа-действия и построение UI вынесены в part-файлы.
  // 🏗️ BUILD
  // ═══════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final isRu =
        Provider.of<LocaleProvider>(context).locale.languageCode == 'ru';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chatTheme = context.watch<ChatThemeProvider>().theme;
    final bgColors = isDark
        ? chatTheme.backgroundDark
        : chatTheme.backgroundLight;
    return Scaffold(
      appBar: _buildAppBar(isRu, isDark),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: bgColors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(child: _buildMessageList(isRu, isDark)),
                if (widget.chat.type != 'channel' ||
                    widget.chat.myRole != 'member') ...[
                  if (_replyingMessage != null) _buildReplyBanner(isRu, isDark),
                  if (_editingMessage != null) _buildEditBanner(isRu, isDark),
                ],
                if (widget.chat.type == 'channel' &&
                    widget.chat.myRole == 'member')
                  _buildChannelReadOnlyBanner(isRu, isDark)
                else if (_isPeerBlocked)
                  _buildUnblockBanner(isRu, isDark)
                else
                  _buildInputField(isRu, isDark),
              ],
            ),
            if (_showScrollToBottom)
              Positioned(
                bottom: 80,
                right: 16,
                child: _buildScrollToBottomBtn(isDark),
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
