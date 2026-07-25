import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/io.dart';
import 'api_config.dart';
import 'secure_storage_service.dart';

// ═══════════════════════════════════════════════════════════════
// 📊 Состояние подключения
// ═══════════════════════════════════════════════════════════════
enum WsConnectionState { disconnected, connecting, connected, reconnecting }

// ═══════════════════════════════════════════════════════════════
// 📦 Входящее WS-событие
// ═══════════════════════════════════════════════════════════════
class WsEvent {
  final String event;
  final Map<String, dynamic> data;
  final DateTime receivedAt;

  const WsEvent({
    required this.event,
    required this.data,
    required this.receivedAt,
  });

  String? get chatId => data['chat_id']?.toString();
  String? get messageId =>
      data['message_id']?.toString() ?? data['id']?.toString();
  String? get userId => data['user_id']?.toString();

  @override
  String toString() => 'WsEvent($event, chatId: $chatId, msgId: $messageId)';
}

// ═══════════════════════════════════════════════════════════════
// 🔌 WebSocketService
// ═══════════════════════════════════════════════════════════════
class WebSocketService {
  WebSocketService._();
  static final WebSocketService _instance = WebSocketService._();
  static WebSocketService get instance => _instance;

  // ── Каналы ────────────────────────────────────────────────
  static IOWebSocketChannel? _channel;
  static StreamSubscription<dynamic>? _channelSub;

  // ── Стримы ────────────────────────────────────────────────
  static final _messageController =
      StreamController<Map<String, dynamic>>.broadcast();
  static Stream<Map<String, dynamic>> get messagesStream =>
      _messageController.stream;

  static final _eventController = StreamController<WsEvent>.broadcast();
  static Stream<WsEvent> get eventStream => _eventController.stream;

  static final _stateController =
      StreamController<WsConnectionState>.broadcast();
  static Stream<WsConnectionState> get connectionStateStream =>
      _stateController.stream;

  // ── Состояние ─────────────────────────────────────────────
  static WsConnectionState _state = WsConnectionState.disconnected;
  static WsConnectionState get connectionState => _state;
  static bool get isConnected => _state == WsConnectionState.connected;

  static bool _isConnecting = false;
  static bool _manualDisconnect = false;

  // ── Статистика ────────────────────────────────────────────
  static int _totalReceived = 0;
  static int _totalSent = 0;
  static DateTime? _connectedAt;

  static int get totalReceived => _totalReceived;
  static int get totalSent => _totalSent;
  static DateTime? get connectedAt => _connectedAt;
  static Duration get uptime => _connectedAt != null
      ? DateTime.now().difference(_connectedAt!)
      : Duration.zero;

  // ── Оффлайн-очередь ───────────────────────────────────────
  static final List<Map<String, dynamic>> _pendingQueue = [];
  static int get pendingCount => _pendingQueue.length;
  static const int _maxPendingQueue = 200;

  // ── Реконнект ─────────────────────────────────────────────
  static int _reconnectAttempt = 0;
  static const int _maxReconnectDelay = 60;
  static const int _maxReconnectTries = 20;
  static Timer? _reconnectTimer;

  // ── Ping/Pong ─────────────────────────────────────────────
  static Timer? _pingTimer;
  static const Duration _pingInterval = Duration(seconds: 25);
  static const Duration _pongTimeout = Duration(seconds: 55);
  static DateTime? _lastPong;
  static DateTime? _lastPing;

  // ── Дедупликация ──────────────────────────────────────────
  static final Set<String> _processedIds = {};
  static const int _maxProcessedIds = 500;

  // ═══════════════════════════════════════════════════════════
  // 🔄 Алиасы событий
  // ⚠️  ВАЖНО: 'message_delivered' НЕ переименовываем —
  //            бэкенд шлёт именно это имя, UI слушает его же
  // ═══════════════════════════════════════════════════════════
  static const Map<String, String> _eventAliases = {
    // Сообщения
    'new_message': 'message',
    'msg': 'message',
    'chat_message': 'message',
    'message_new': 'message',
    'incoming_message': 'message',
    'receive_message': 'message',
    // Подтверждение отправки
    'message_confirmed': 'message_sent',
    'msg_sent': 'message_sent',
    'send_ack': 'message_sent',
    'ack': 'message_sent',
    // Прочитано
    'message_read': 'read',
    'msg_read': 'read',
    'read_receipt': 'read',
    'seen': 'read',
    // Редактирование
    'message_updated': 'message_edited',
    'msg_edited': 'message_edited',
    'edit_message': 'message_edited',
    // Удаление
    'message_removed': 'message_deleted',
    'msg_deleted': 'message_deleted',
    'delete_message': 'message_deleted',
    'remove_message': 'message_deleted',
    // ✅ ИСПРАВЛЕНО: убрали 'message_delivered' → 'delivered'
    //    Бэкенд шлёт "message_delivered" — оставляем как есть
    'msg_delivered': 'message_delivered',
    'delivery_receipt': 'message_delivered',
    // Печатает
    'user_typing': 'typing',
    'is_typing': 'typing',
    'typing_indicator': 'typing',
    'start_typing': 'typing',
    // Онлайн статус
    'status': 'online_status',
    'user_status': 'online_status',
    'presence': 'online_status',
    'online': 'online_status',
    'user_online': 'online_status',
    // Реакции
    'add_reaction': 'reaction',
    'remove_reaction': 'reaction',
    'emoji_reaction': 'reaction',
    // Системные
    'heartbeat': 'pong',
    'keep_alive': 'pong',
    'ping_ack': 'pong',
  };

  // ═══════════════════════════════════════════════════════════
  // 🔌 CONNECT
  // ═══════════════════════════════════════════════════════════
  static Future<void> connect({bool force = false}) async {
    if (force) {
      _manualDisconnect = false;
      _reconnectAttempt = 0;
      _reconnectTimer?.cancel();
    }
    if (_isConnecting || _state == WsConnectionState.connected) return;
    if (_manualDisconnect) return;

    if (_reconnectAttempt >= _maxReconnectTries) {
      debugPrint('🛑 WS: превышен лимит попыток ($_maxReconnectTries)');
      _setState(WsConnectionState.disconnected);
      return;
    }

    _isConnecting = true;
    _setState(
      _reconnectAttempt > 0
          ? WsConnectionState.reconnecting
          : WsConnectionState.connecting,
    );

    try {
      final token = await SecureStorageService.getAccessToken();
      if (token == null || token.isEmpty) {
        debugPrint('❌ WS: нет токена — подключение отменено');
        _isConnecting = false;
        _setState(WsConnectionState.disconnected);
        return;
      }

      final hasInternet = await _checkInternet();
      if (!hasInternet) {
        debugPrint('📡 WS: нет интернета — откладываем реконнект');
        _isConnecting = false;
        _setState(WsConnectionState.disconnected);
        _scheduleReconnect();
        return;
      }

      final uri = Uri.parse('${ApiConfig.wsUrl}?token=$token');
      debugPrint(
        '🔌 WS: подключение → ${ApiConfig.wsUrl} '
        '(попытка ${_reconnectAttempt + 1}/$_maxReconnectTries)',
      );

      _channel = IOWebSocketChannel.connect(
        uri,
        pingInterval: const Duration(seconds: 20),
        connectTimeout: const Duration(seconds: 10),
      );

      await _channel!.ready.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw TimeoutException('WS ready timeout'),
      );

      _isConnecting = false;
      _reconnectAttempt = 0;
      _connectedAt = DateTime.now();
      _setState(WsConnectionState.connected);
      debugPrint('✅ WS: подключён в ${_connectedAt!.toLocal()}');

      _flushPendingQueue();
      _startPing();

      _channelSub?.cancel();
      _channelSub = _channel!.stream.listen(
        _onData,
        onError: _onError,
        onDone: _onDone,
        cancelOnError: false,
      );
    } on TimeoutException catch (e) {
      _isConnecting = false;
      debugPrint('⏰ WS: таймаут подключения: $e');
      unawaited(_closeChannel());
      _setState(WsConnectionState.disconnected);
      _scheduleReconnect();
    } on SocketException catch (e) {
      _isConnecting = false;
      debugPrint('🔌 WS: ошибка сокета: $e');
      unawaited(_closeChannel());
      _setState(WsConnectionState.disconnected);
      _scheduleReconnect();
    } catch (e) {
      _isConnecting = false;
      debugPrint('❌ WS: ошибка подключения: $e');
      unawaited(_closeChannel());
      _setState(WsConnectionState.disconnected);
      _scheduleReconnect();
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 📨 Входящие данные
  // ═══════════════════════════════════════════════════════════
  static void _onData(dynamic raw) {
    try {
      final String rawStr;
      if (raw is String) {
        rawStr = raw;
      } else if (raw is List<int>) {
        rawStr = utf8.decode(raw);
      } else {
        debugPrint('⚠️ WS: неизвестный тип: ${raw.runtimeType}');
        return;
      }

      final decoded = jsonDecode(rawStr);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map<String, dynamic>) _processEvent(item);
        }
        return;
      }
      if (decoded is Map<String, dynamic>) _processEvent(decoded);
    } catch (e) {
      debugPrint('❌ WS: ошибка парсинга: $e | raw: $raw');
    }
  }

  static void _processEvent(Map<String, dynamic> data) {
    _totalReceived++;

    var event =
        data['event']?.toString() ??
        data['type']?.toString() ??
        data['action']?.toString() ??
        '';

    debugPrint('📨 WS ← raw event="$event" | ${_shortLog(data)}');

    // Нормализация алиасов
    if (_eventAliases.containsKey(event)) {
      final alias = _eventAliases[event]!;
      debugPrint('🔄 WS: "$event" → "$alias"');
      event = alias;
    }

    // Pong
    if (event == 'pong') {
      _lastPong = DateTime.now();
      final latency = _lastPing != null
          ? _lastPong!.difference(_lastPing!).inMilliseconds
          : 0;
      debugPrint('🏓 WS: pong ← (latency: ${latency}ms)');
      return;
    }

    // Kicked
    if (event == 'kicked') {
      debugPrint('⚠️ WS: kicked — другое устройство подключилось');
      _manualDisconnect = true;
      _emit({...data, 'event': event});
      return;
    }

    // Error
    if (event == 'error') {
      final detail =
          data['detail']?.toString() ?? data['message']?.toString() ?? '';
      debugPrint('🔴 WS: ошибка от сервера: $detail');
      _emit({...data, 'event': event});
      return;
    }

    // ✅ Дедупликация только для "message" (не для message_sent!)
    if (event == 'message') {
      final eventId = data['id']?.toString();
      if (eventId != null) {
        if (_processedIds.contains(eventId)) {
          debugPrint('♻️ WS: дубликат id=$eventId — пропущен');
          return;
        }
        _addProcessedId(eventId);
      }
    }

    _emit({...data, 'event': event});
  }

  static void _emit(Map<String, dynamic> data) {
    final wsEvent = WsEvent(
      event: data['event']?.toString() ?? '',
      data: data,
      receivedAt: DateTime.now(),
    );
    if (!_messageController.isClosed) _messageController.add(data);
    if (!_eventController.isClosed) _eventController.add(wsEvent);
  }

  static void _addProcessedId(String id) {
    if (_processedIds.length >= _maxProcessedIds) {
      final toRemove = _processedIds.take(100).toList();
      _processedIds.removeAll(toRemove);
    }
    _processedIds.add(id);
  }

  // ═══════════════════════════════════════════════════════════
  // ❌ Ошибки и закрытие
  // ═══════════════════════════════════════════════════════════
  static void _onError(Object error) {
    debugPrint('❌ WS: ошибка стрима: $error');
    _isConnecting = false;
    _connectedAt = null;
    _setState(WsConnectionState.disconnected);
    _stopPing();
    if (!_manualDisconnect) _scheduleReconnect();
  }

  static void _onDone() {
    final wasConnected = _state == WsConnectionState.connected;
    debugPrint(
      '🔌 WS: соединение закрыто '
      '(uptime: ${uptime.inSeconds}s, rx: $_totalReceived, tx: $_totalSent)',
    );
    _isConnecting = false;
    _connectedAt = null;
    _setState(WsConnectionState.disconnected);
    _stopPing();
    if (!_manualDisconnect && wasConnected) {
      debugPrint('🔄 WS: планируем реконнект...');
      _scheduleReconnect();
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ⏱️ Exponential Backoff
  // ═══════════════════════════════════════════════════════════
  static void _scheduleReconnect() {
    if (_reconnectAttempt >= _maxReconnectTries) return;
    _reconnectTimer?.cancel();
    final delay = _calcDelay();
    debugPrint(
      '⏳ WS: реконнект через ${delay}s '
      '(попытка ${_reconnectAttempt + 1}/$_maxReconnectTries)',
    );
    _reconnectTimer = Timer(Duration(seconds: delay), () {
      _reconnectAttempt++;
      connect();
    });
  }

  static int _calcDelay() {
    final base = 3 * (1 << _reconnectAttempt.clamp(0, 4));
    final jitter = (base * 0.2).round();
    final delay =
        base +
        (jitter > 0
            ? (DateTime.now().millisecondsSinceEpoch % (jitter * 2)) - jitter
            : 0);
    return delay.clamp(3, _maxReconnectDelay);
  }

  // ═══════════════════════════════════════════════════════════
  // 🏓 Ping/Pong
  // ═══════════════════════════════════════════════════════════
  static void _startPing() {
    _pingTimer?.cancel();
    _lastPong = DateTime.now();
    _pingTimer = Timer.periodic(_pingInterval, (_) {
      if (!isConnected) {
        _stopPing();
        return;
      }
      if (_lastPong != null) {
        final elapsed = DateTime.now().difference(_lastPong!);
        if (elapsed > _pongTimeout) {
          debugPrint('💀 WS: pong timeout (${elapsed.inSeconds}s) — реконнект');
          _forceReconnect();
          return;
        }
      }
      _lastPing = DateTime.now();
      _sendNow({'event': 'ping', 'ts': _lastPing!.millisecondsSinceEpoch});
      debugPrint('🏓 WS: ping →');
    });
  }

  static void _stopPing() {
    _pingTimer?.cancel();
    _pingTimer = null;
  }

  static void _forceReconnect() {
    _stopPing();
    _channelSub?.cancel();
    _channel?.sink.close();
    _channel = null;
    _isConnecting = false;
    _connectedAt = null;
    _setState(WsConnectionState.disconnected);
    _scheduleReconnect();
  }

  // ═══════════════════════════════════════════════════════════
  // 📤 Отправка
  // ═══════════════════════════════════════════════════════════
  static void _send(Map<String, dynamic> payload) {
    if (!isConnected || _channel == null) {
      final event = payload['event']?.toString() ?? '';
      if (!_isQueueable(event)) {
        debugPrint('⚠️ WS: "$event" не ставится в очередь');
        return;
      }
      final isDuplicate = _pendingQueue.any(
        (p) =>
            p['event'] == payload['event'] &&
            p['chat_id'] == payload['chat_id'] &&
            p['text'] == payload['text'],
      );
      if (!isDuplicate) {
        debugPrint(
          '⏳ WS: в очередь → $payload (всего: ${_pendingQueue.length + 1})',
        );
        _queuePending(payload);
      }
      if (!_isConnecting) connect();
      return;
    }
    _sendNow(payload);
  }

  static bool _isQueueable(String event) {
    const queueable = {
      'message',
      'read',
      'message_edit',
      'message_delete',
      'reaction',
    };
    return queueable.contains(event);
  }

  static void _sendNow(Map<String, dynamic> payload) {
    final ch = _channel;
    if (ch == null) {
      // Канал не готов — складываем в очередь и не падаем с null-check.
      final event = payload['event']?.toString() ?? '';
      if (_isQueueable(event)) _queuePending(payload);
      return;
    }
    try {
      final withTs = {...payload, '_ts': DateTime.now().millisecondsSinceEpoch};
      final encoded = jsonEncode(withTs);
      ch.sink.add(encoded);
      _totalSent++;
      debugPrint(
        '📤 WS → ${payload['event']} (tx: $_totalSent): ${_shortLog(payload)}',
      );
    } catch (e) {
      debugPrint('❌ WS: ошибка отправки: $e');
      final event = payload['event']?.toString() ?? '';
      if (_isQueueable(event)) _queuePending(payload);
    }
  }

  static void _queuePending(Map<String, dynamic> payload) {
    if (_pendingQueue.length >= _maxPendingQueue) {
      _pendingQueue.removeAt(0);
    }
    _pendingQueue.add(payload);
  }

  static void _flushPendingQueue() {
    if (_pendingQueue.isEmpty) return;
    debugPrint('📬 WS: сброс очереди (${_pendingQueue.length} сообщений)');
    final copy = List<Map<String, dynamic>>.from(_pendingQueue);
    _pendingQueue.clear();
    for (final msg in copy) {
      _sendNow(msg);
    }
  }

  static void _setState(WsConnectionState newState) {
    if (_state == newState) return;
    _state = newState;
    if (!_stateController.isClosed) _stateController.add(newState);
    debugPrint('📶 WS state: $newState');
  }

  // ═══════════════════════════════════════════════════════════
  // 🌐 Проверка интернета
  // ═══════════════════════════════════════════════════════════
  static Future<bool> _checkInternet() async {
    try {
      final wsHost = Uri.tryParse(ApiConfig.wsUrl)?.host;
      final apiHost = Uri.tryParse(ApiConfig.baseUrl)?.host;
      final host = (wsHost != null && wsHost.isNotEmpty)
          ? wsHost
          : (apiHost ?? '');
      if (host.isEmpty) return true;
      if (host == 'localhost' || host == '127.0.0.1' || host == '10.0.2.2') {
        return true;
      }
      if (InternetAddress.tryParse(host) != null) return true;
      final result = await InternetAddress.lookup(
        host,
      ).timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static String _shortLog(Map<String, dynamic> data) {
    final copy = Map<String, dynamic>.from(data)..remove('_ts');
    final str = jsonEncode(copy);
    return str.length > 200 ? '${str.substring(0, 200)}...' : str;
  }

  // ═══════════════════════════════════════════════════════════
  // 📡 PUBLIC API
  // ═══════════════════════════════════════════════════════════
  static void sendMessage({
    required String chatId,
    required String text,
    String? replyToId,
    String? tempId,
  }) {
    if (chatId.isEmpty || text.trim().isEmpty) return;
    _send({
      'event': 'message',
      'chat_id': chatId,
      'text': text.trim(),
      if (replyToId != null && replyToId.isNotEmpty) 'reply_to': replyToId,
      if (tempId != null && tempId.isNotEmpty) 'temp_id': tempId,
    });
  }

  static void sendTyping({required String chatId, required bool isTyping}) {
    if (chatId.isEmpty) return;
    _send({'event': 'typing', 'chat_id': chatId, 'is_typing': isTyping});
  }

  static void sendRead({required String chatId, required String messageId}) {
    if (chatId.isEmpty || messageId.isEmpty) return;
    _send({'event': 'read', 'chat_id': chatId, 'message_id': messageId});
  }

  static void sendEdit({required String messageId, required String newText}) {
    if (messageId.isEmpty || newText.trim().isEmpty) return;
    _send({
      'event': 'message_edit',
      'message_id': messageId,
      'text': newText.trim(),
    });
  }

  static void sendDelete({
    required String messageId,
    required String chatId,
    bool forEveryone = false,
  }) {
    if (messageId.isEmpty || chatId.isEmpty) return;
    _send({
      'event': 'message_delete',
      'message_id': messageId,
      'chat_id': chatId,
      'for': forEveryone ? 'all' : 'me',
    });
  }

  static void sendReaction({
    required String messageId,
    required String chatId,
    required String emoji,
    bool remove = false,
  }) {
    if (messageId.isEmpty || chatId.isEmpty || emoji.isEmpty) return;
    _send({
      'event': 'reaction',
      'message_id': messageId,
      'chat_id': chatId,
      'emoji': emoji,
      'remove': remove,
      'action': remove ? 'remove' : 'add',
    });
  }

  static void sendForward({
    required String messageId,
    required String toChatId,
  }) {
    if (messageId.isEmpty || toChatId.isEmpty) return;
    _send({
      'event': 'forward',
      'message_id': messageId,
      'to_chat_id': toChatId,
    });
  }

  static void sendPin({
    required String messageId,
    required String chatId,
    bool unpin = false,
  }) {
    if (messageId.isEmpty || chatId.isEmpty) return;
    _send({
      'event': unpin ? 'message_unpin' : 'message_pin',
      'message_id': messageId,
      'chat_id': chatId,
    });
  }

  static void requestOnlineStatus(String userId) {
    if (userId.isEmpty) return;
    _send({'event': 'get_online_status', 'user_id': userId});
  }

  /// Подписка на конкретный тип события
  static StreamSubscription<WsEvent> on(
    String eventName,
    void Function(WsEvent) handler,
  ) => eventStream.where((e) => e.event == eventName).listen(handler);

  /// Подписка на события конкретного чата
  static StreamSubscription<WsEvent> onChat(
    String chatId,
    void Function(WsEvent) handler,
  ) => eventStream.where((e) => e.chatId == chatId).listen(handler);

  static void sendRaw(Map<String, dynamic> payload) => _send(payload);

  // ═══════════════════════════════════════════════════════════
  // 📊 DEBUG INFO
  // ═══════════════════════════════════════════════════════════
  static Map<String, dynamic> get debugInfo => {
    'state': _state.name,
    'isConnected': isConnected,
    'uptime': '${uptime.inSeconds}s',
    'totalReceived': _totalReceived,
    'totalSent': _totalSent,
    'pendingQueue': _pendingQueue.length,
    'reconnectTry': _reconnectAttempt,
    'processedIds': _processedIds.length,
    'connectedAt': _connectedAt?.toIso8601String(),
  };

  // ═══════════════════════════════════════════════════════════
  // 🔄 RECONNECT / 🔒 DISCONNECT / 🧹 DISPOSE
  // ═══════════════════════════════════════════════════════════
  static Future<void> reconnect() async {
    debugPrint('🔄 WS: принудительный реконнект');
    _manualDisconnect = false;
    _reconnectAttempt = 0;
    _reconnectTimer?.cancel();
    await _closeChannel();
    await Future.delayed(const Duration(milliseconds: 300));
    await connect(force: true);
  }

  static void disconnect() {
    debugPrint(
      '🔌 WS: отключение | '
      'uptime: ${uptime.inSeconds}s, rx: $_totalReceived, tx: $_totalSent',
    );
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _stopPing();
    _pendingQueue.clear();
    _processedIds.clear();
    _totalReceived = 0;
    _totalSent = 0;
    _connectedAt = null;
    unawaited(_closeChannel());
    _setState(WsConnectionState.disconnected);
  }

  static Future<void> _closeChannel() async {
    _channelSub?.cancel();
    _channelSub = null;
    try {
      await _channel?.sink.close().timeout(
        const Duration(seconds: 3),
        onTimeout: () {},
      );
    } catch (_) {}
    _channel = null;
    _isConnecting = false;
  }

  static void dispose() {
    disconnect();
    if (!_messageController.isClosed) _messageController.close();
    if (!_eventController.isClosed) _eventController.close();
    if (!_stateController.isClosed) _stateController.close();
  }
}
