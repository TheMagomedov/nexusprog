import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'secure_storage_service.dart';
import 'websocket_channel_connector.dart';

enum CallState {
  idle,
  outgoing, // мы инициатор, ждём accept
  incoming, // нам звонят
  connecting, // ICE/SDP exchange
  active, // соединение установлено
  ended,
}

enum CallNetworkQuality { unknown, excellent, good, weak, poor }

class CallSnapshot {
  final CallState state;
  final String? callId;
  final String? peerId;
  final String? peerName;
  final String? peerAvatar;
  final bool isVideo;
  final bool isMuted;
  final bool isCameraOff;
  final bool isSpeakerOn;
  final bool isFrontCamera;
  final Duration elapsed;
  final String? errorText;
  final CallNetworkQuality networkQuality;
  final int networkRttMs;
  final int networkLossPercent;
  final int networkBitrateKbps;

  const CallSnapshot({
    required this.state,
    this.callId,
    this.peerId,
    this.peerName,
    this.peerAvatar,
    this.isVideo = false,
    this.isMuted = false,
    this.isCameraOff = false,
    this.isSpeakerOn = true,
    this.isFrontCamera = true,
    this.elapsed = Duration.zero,
    this.errorText,
    this.networkQuality = CallNetworkQuality.unknown,
    this.networkRttMs = 0,
    this.networkLossPercent = 0,
    this.networkBitrateKbps = 0,
  });

  CallSnapshot copyWith({
    CallState? state,
    String? callId,
    String? peerId,
    String? peerName,
    String? peerAvatar,
    bool? isVideo,
    bool? isMuted,
    bool? isCameraOff,
    bool? isSpeakerOn,
    bool? isFrontCamera,
    Duration? elapsed,
    String? errorText,
    CallNetworkQuality? networkQuality,
    int? networkRttMs,
    int? networkLossPercent,
    int? networkBitrateKbps,
  }) {
    return CallSnapshot(
      state: state ?? this.state,
      callId: callId ?? this.callId,
      peerId: peerId ?? this.peerId,
      peerName: peerName ?? this.peerName,
      peerAvatar: peerAvatar ?? this.peerAvatar,
      isVideo: isVideo ?? this.isVideo,
      isMuted: isMuted ?? this.isMuted,
      isCameraOff: isCameraOff ?? this.isCameraOff,
      isSpeakerOn: isSpeakerOn ?? this.isSpeakerOn,
      isFrontCamera: isFrontCamera ?? this.isFrontCamera,
      elapsed: elapsed ?? this.elapsed,
      errorText: errorText,
      networkQuality: networkQuality ?? this.networkQuality,
      networkRttMs: networkRttMs ?? this.networkRttMs,
      networkLossPercent: networkLossPercent ?? this.networkLossPercent,
      networkBitrateKbps: networkBitrateKbps ?? this.networkBitrateKbps,
    );
  }
}

/// Stable failure contract for the native CallKit answer handoff.
///
/// The platform bridge should use [code] for control flow and may display
/// [message]. [cause] is deliberately stringified by [toMap] so the result is
/// safe to pass through a MethodChannel.
class ServerCallAcceptException implements Exception {
  const ServerCallAcceptException({
    required this.code,
    required this.message,
    required this.callId,
    this.cause,
  });

  final String code;
  final String message;
  final String callId;
  final Object? cause;

  Map<String, Object?> toMap() => <String, Object?>{
    'ok': false,
    'code': code,
    'message': message,
    'call_id': callId,
    if (cause != null) 'cause': cause.toString(),
  };

  @override
  String toString() => 'ServerCallAcceptException($code): $message';
}

/// Singleton: отвечает за один (1) активный звонок одновременно — это нормально
/// для мобильных мессенджеров. Внутри держит PeerConnection, signaling WS,
/// локальный/удалённый MediaStream и широковещает [CallSnapshot] в [stream].
class CallService {
  CallService._();
  static final CallService instance = CallService._();
  static const String _updateRequiredMessage =
      'Обновите приложение, чтобы пользоваться звонками';

  // Кэшируем выданный конфиг до истечения TTL, чтобы не дёргать бэк
  // на каждый звонок и не тратить трафик в роуминге.
  Map<String, dynamic>? _iceCache;
  DateTime? _iceCacheExpires;

  bool _hasTurnServer(Map<String, dynamic>? config) {
    final servers = config?['iceServers'];
    if (servers is! List) return false;
    for (final server in servers) {
      if (server is! Map) continue;
      final urls = server['urls'];
      if (urls is String) {
        final url = urls.trim().toLowerCase();
        if (url.startsWith('turn:') || url.startsWith('turns:')) return true;
      }
      if (urls is List) {
        for (final url in urls) {
          if (url is! String) continue;
          final normalized = url.trim().toLowerCase();
          if (normalized.startsWith('turn:') ||
              normalized.startsWith('turns:')) {
            return true;
          }
        }
      }
    }
    return false;
  }

  Map<String, dynamic>? _normalizeIceConfiguration(Object? rawData) {
    if (rawData is! Map) return null;
    final data = rawData.map((key, value) => MapEntry(key.toString(), value));
    final rawServers =
        data['iceServers'] ??
        data['ice_servers'] ??
        (data['data'] is Map
            ? (data['data'] as Map)['iceServers'] ??
                  (data['data'] as Map)['ice_servers']
            : null);
    if (rawServers is! List) return null;

    final servers = <Map<String, dynamic>>[];
    for (final rawServer in rawServers) {
      if (rawServer is! Map) continue;
      final server = rawServer.map(
        (key, value) => MapEntry(key.toString(), value),
      );
      final urls = server['urls'] ?? server['url'] ?? server['uri'];
      final validUrls = urls is String
          ? urls.trim().isNotEmpty
          : urls is List &&
                urls.any(
                  (value) => value?.toString().trim().isNotEmpty == true,
                );
      if (!validUrls) continue;

      // Preserve every server field returned by the backend (including
      // credentialType and provider-specific metadata), while normalizing the
      // aliases understood by flutter_webrtc.
      server['urls'] = urls;
      server.remove('url');
      server.remove('uri');
      if (server['username'] == null && server['user'] != null) {
        server['username'] = server['user'];
      }
      if (server['credential'] == null && server['password'] != null) {
        server['credential'] = server['password'];
      }
      if (server['credentialType'] == null &&
          server['credential_type'] != null) {
        server['credentialType'] = server['credential_type'];
      }
      server.remove('user');
      server.remove('password');
      server.remove('credential_type');
      servers.add(server);
    }
    if (servers.isEmpty) return null;
    return <String, dynamic>{'iceServers': servers};
  }

  bool _isUpdateRequiredPayload(Object? data) {
    if (data is! Map) return false;
    final values = <String>[
      data['code']?.toString() ?? '',
      data['error']?.toString() ?? '',
      data['detail']?.toString() ?? '',
      data['message']?.toString() ?? '',
    ].map((value) => value.toLowerCase()).join(' ');
    return values.contains('update_required') ||
        values.contains('update required') ||
        values.contains('обнов');
  }

  bool _isUpdateRequiredError(Object error) {
    if (error is DioException) {
      return _isUpdateRequiredPayload(error.response?.data);
    }
    return error.toString().toLowerCase().contains('update_required');
  }

  Future<Map<String, dynamic>> _fetchIceServers({
    bool forceRefresh = false,
    bool allowCachedOnFailure = true,
  }) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _iceCache != null &&
        _iceCacheExpires != null &&
        _iceCacheExpires!.isAfter(now) &&
        _hasTurnServer(_iceCache)) {
      return _iceCache!;
    }
    Object? failure;
    try {
      final r = await ApiClient.I.dio.get<dynamic>('/calls/ice-servers');
      if (_isUpdateRequiredPayload(r.data)) {
        throw const ServerCallAcceptException(
          code: 'update_required',
          message: _updateRequiredMessage,
          callId: '',
        );
      }
      if (r.statusCode == 200) {
        final normalized = _normalizeIceConfiguration(r.data);
        if (normalized == null) {
          throw StateError('Call server returned an empty ICE configuration');
        }
        final m = (r.data as Map).cast<String, dynamic>();
        final ttl = (m['ttl'] as num?)?.toInt() ?? 3600;
        _iceCache = normalized;
        final hasTurn = _hasTurnServer(_iceCache);
        final effectiveTtl = hasTurn ? ttl : 30;
        // Обновим за минуту до фактического истечения.
        _iceCacheExpires = now.add(
          Duration(
            seconds: effectiveTtl > 60 ? effectiveTtl - 60 : effectiveTtl,
          ),
        );
        return _iceCache!;
      }
      failure = StateError(
        'ICE server request failed with HTTP ${r.statusCode}',
      );
    } catch (e) {
      failure = e;
      if (allowCachedOnFailure && _hasTurnServer(_iceCache)) return _iceCache!;
    }
    if (failure is ServerCallAcceptException) throw failure;
    throw StateError('Call server ICE configuration unavailable: $failure');
  }

  final _stateCtrl = StreamController<CallSnapshot>.broadcast();
  final _incomingCallCtrl = StreamController<Map<String, dynamic>>.broadcast();
  CallSnapshot _snapshot = const CallSnapshot(state: CallState.idle);

  Stream<CallSnapshot> get stream => _stateCtrl.stream;
  Stream<Map<String, dynamic>> get incomingCalls => _incomingCallCtrl.stream;
  CallSnapshot get snapshot => _snapshot;
  bool get incomingSignalingConnected => _signalConnected && _signal != null;
  bool get incomingSignalingHealthy {
    if (!incomingSignalingConnected) return false;
    final lastPong = _lastSignalPongAt;
    if (lastPong == null) return true;
    return DateTime.now().difference(lastPong) <= _signalHeartbeatTimeout;
  }

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _videoUpgradeStream;
  MediaStream? _remoteStream;
  WebSocketChannel? _signal;
  StreamSubscription? _signalSub;
  bool _signalConnected = false;
  bool _signalConnecting = false;
  bool _signalManualClose = false;
  bool _signalAuthRecoveryInFlight = false;
  bool _keepSignalingAlive = false;
  bool _ending = false;
  int _callLifecycleEpoch = 0;
  int _signalReconnectAttempt = 0;
  Timer? _signalReconnectTimer;
  final List<Map<String, dynamic>> _pendingSignalQueue = [];
  static const int _maxSignalReconnectAttempts = 8;
  static const int _maxPendingSignals = 40;
  static const List<Duration> _deliveryAckRetryDelays = [
    Duration.zero,
    Duration(milliseconds: 600),
    Duration(seconds: 2),
  ];

  RTCVideoRenderer? localRenderer;
  RTCVideoRenderer? remoteRenderer;

  Timer? _ticker;
  Timer? _statsTimer;
  Timer? _ringTimeoutTimer;
  Timer? _signalHeartbeatTimer;
  DateTime? _connectedAt;
  DateTime? _lastSignalPongAt;
  DateTime? _lastSignalPingAt;

  /// Таймаут «без ответа» для исходящего звонка.
  static const Duration ringTimeout = Duration(seconds: 75);
  static const Duration _signalHeartbeatInterval = Duration(seconds: 15);
  static const Duration _signalHeartbeatTimeout = Duration(seconds: 45);

  // Кэш ICE-кандидатов до получения remoteDescription
  final List<RTCIceCandidate> _pendingRemoteIce = [];
  final List<RTCIceCandidate> _pendingLocalIce = [];
  Future<Map<String, Object?>>? _serverAcceptInFlight;
  String? _serverAcceptInFlightCallId;
  String? _serverRestIceCallId;
  bool _serverAnswerPublished = false;
  final Set<String> _serverRestIceCandidates = <String>{};

  void _emit(CallSnapshot s) {
    _snapshot = s;
    _stateCtrl.add(s);
  }

  // ─────────────────────────────────────────────
  // 🌐 Signaling
  // ─────────────────────────────────────────────
  Future<void> _openSignaling({bool force = false}) async {
    if (_signalConnecting) {
      final startedAt = DateTime.now();
      while (_signalConnecting &&
          !_signalConnected &&
          DateTime.now().difference(startedAt) < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (_signalConnected && _signal != null) return;
      if (_signalConnecting) {
        debugPrint('call signaling connect watchdog reset');
        _signalConnecting = false;
        if (!force) {
          _scheduleSignalReconnect();
          return;
        }
      }
    }

    if (_signalConnected && _signal != null) {
      if (_signalHeartbeatTimer == null) {
        _startSignalHeartbeat();
      } else {
        _checkSignalHeartbeatTimeout();
      }
      if (!force || incomingSignalingHealthy) return;
    }

    if (!force && _signalConnected && _signal != null) {
      return;
    }

    if (force) {
      await _closeSignaling(manual: false);
    }

    _signalManualClose = false;
    _signalConnecting = true;
    var canReconnectAfterFailure = false;
    WebSocketChannel? channel;
    try {
      final token = await SecureStorageService.getAccessToken();
      if (token == null) {
        _signalConnecting = false;
        throw Exception('Нет токена авторизации');
      }
      canReconnectAfterFailure = true;

      var accessToken = token;
      if (_tokenExpiresSoon(accessToken)) {
        final refreshed = await ApiClient.I.ensureRefresh();
        if (refreshed) {
          accessToken =
              await SecureStorageService.getAccessToken() ?? accessToken;
        }
      }
      final packageInfo = await PackageInfo.fromPlatform();
      final uri = Uri.parse(ApiConfig.callSignalingUrl).replace(
        queryParameters: {
          'build': packageInfo.buildNumber,
          'version': packageInfo.version,
          'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
        },
      );
      channel = connectNexusWebSocket(
        uri,
        protocols: ['nexus.auth', accessToken],
        pingInterval: const Duration(seconds: 20),
      );
      _signal = channel;
      await channel.ready.timeout(const Duration(seconds: 10));
    } catch (e) {
      try {
        await channel?.sink.close();
      } catch (_) {}
      if (_signal == channel) _signal = null;
      _signalConnected = false;
      _signalConnecting = false;
      if (canReconnectAfterFailure && !_signalManualClose) {
        _scheduleSignalReconnect();
      }
      rethrow;
    }
    if (_signal != channel) {
      try {
        await channel.sink.close();
      } catch (_) {}
      _signalConnecting = false;
      _scheduleSignalReconnect();
      return;
    }
    _signalConnected = true;
    _signalConnecting = false;
    _signalReconnectAttempt = 0;
    _lastSignalPongAt = DateTime.now();
    _signalSub = channel.stream.listen(
      _onSignal,
      onError: _onSignalError,
      onDone: _onSignalDone,
      cancelOnError: false,
    );
    _startSignalHeartbeat();
    _flushSignalQueue();
    unawaited(_recoverCallSetupAfterReconnect());
  }

  void _startSignalHeartbeat() {
    _signalHeartbeatTimer?.cancel();
    _sendSignalHeartbeat();
    _signalHeartbeatTimer = Timer.periodic(_signalHeartbeatInterval, (_) {
      _sendSignalHeartbeat();
    });
  }

  void _stopSignalHeartbeat() {
    _signalHeartbeatTimer?.cancel();
    _signalHeartbeatTimer = null;
  }

  void _sendSignalHeartbeat() {
    final s = _signal;
    if (!_signalConnected || s == null) return;
    if (_checkSignalHeartbeatTimeout()) return;
    try {
      _lastSignalPingAt = DateTime.now();
      s.sink.add(
        jsonEncode({
          'event': 'ping',
          'ts': DateTime.now().toUtc().toIso8601String(),
        }),
      );
    } catch (e) {
      debugPrint('call signaling heartbeat failed: $e');
      _signalConnected = false;
      _scheduleSignalReconnect();
    }
  }

  bool _checkSignalHeartbeatTimeout() {
    final lastPong = _lastSignalPongAt;
    if (lastPong == null) return false;
    final silence = DateTime.now().difference(lastPong);
    if (silence <= _signalHeartbeatTimeout) return false;
    final lastPing = _lastSignalPingAt;
    final pingAgeMs = lastPing == null
        ? 'unknown'
        : DateTime.now().difference(lastPing).inMilliseconds.toString();
    debugPrint(
      'call signaling heartbeat stale; reconnecting '
      'silence_ms=${silence.inMilliseconds} last_ping_age_ms=$pingAgeMs',
    );
    _signalConnected = false;
    unawaited(_closeSignaling(manual: false));
    _scheduleSignalReconnect();
    return true;
  }

  void _sendSignalPong(Object? ts) {
    final s = _signal;
    if (!_signalConnected || s == null) return;
    try {
      s.sink.add(
        jsonEncode({
          'event': 'pong',
          'ts': ts ?? DateTime.now().toUtc().toIso8601String(),
        }),
      );
    } catch (e) {
      debugPrint('call signaling pong failed: $e');
      _signalConnected = false;
      _scheduleSignalReconnect();
    }
  }

  void _send(Map<String, dynamic> data) {
    final s = _signal;
    if (s == null || !_signalConnected) {
      _queueSignal(data);
      unawaited(
        _openSignaling().catchError((Object e) {
          debugPrint('signaling open failed: $e');
          _signalConnected = false;
          _signalConnecting = false;
          _scheduleSignalReconnect();
        }),
      );
      return;
    }
    try {
      final payload = Map<String, dynamic>.from(data);
      payload['call_id'] ??= _snapshot.callId;
      s.sink.add(jsonEncode(payload));
    } catch (e) {
      debugPrint('❌ signal send: $e');
      _queueSignal(data);
      _signalConnected = false;
      _scheduleSignalReconnect();
    }
  }

  /// Writes a control/SDP event only after the authenticated signaling socket
  /// is ready. Completion means the payload was accepted by the ready socket's
  /// sink (the protocol currently has no per-message server ACK).
  Future<void> _sendSignalOnReady(Map<String, dynamic> data) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await _openSignaling(force: attempt > 0);
        final signal = _signal;
        if (!_signalConnected || signal == null) {
          throw StateError('Call signaling is not connected');
        }
        final payload = Map<String, dynamic>.from(data);
        payload['call_id'] ??= _snapshot.callId;
        signal.sink.add(jsonEncode(payload));
        return;
      } catch (e) {
        lastError = e;
        _signalConnected = false;
        await _closeSignaling(manual: false);
        if (attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 200 * (attempt + 1)),
          );
        }
      }
    }
    throw StateError('Call signaling send failed: $lastError');
  }

  void _queueSignal(Map<String, dynamic> data) {
    final payload = Map<String, dynamic>.from(data);
    payload['call_id'] ??= _snapshot.callId;
    final event = payload['event']?.toString();
    final discriminator = event == 'ice'
        ? jsonEncode(payload['candidate'])
        : payload['sdp']?.toString();
    final isDuplicate = _pendingSignalQueue.any(
      (p) =>
          p['event'] == payload['event'] &&
          p['call_id'] == payload['call_id'] &&
          p['to'] == payload['to'] &&
          (event == 'ice'
              ? jsonEncode(p['candidate']) == discriminator
              : p['sdp']?.toString() == discriminator),
    );
    if (isDuplicate) return;
    if (_pendingSignalQueue.length >= _maxPendingSignals) {
      _pendingSignalQueue.removeAt(0);
    }
    _pendingSignalQueue.add(payload);
  }

  void _flushSignalQueue() {
    if (!_signalConnected || _pendingSignalQueue.isEmpty) return;
    final copy = List<Map<String, dynamic>>.from(_pendingSignalQueue);
    _pendingSignalQueue.clear();
    for (final payload in copy) {
      _send(payload);
    }
  }

  bool get _hasRecoverableCall =>
      _keepSignalingAlive ||
      _snapshot.callId != null &&
          _snapshot.peerId != null &&
          _snapshot.state != CallState.idle &&
          _snapshot.state != CallState.ended;

  void _onSignalError(Object error) {
    _stopSignalHeartbeat();
    debugPrint('❌ signaling error: $error');
    _signalConnected = false;
    _signalConnecting = false;
    _scheduleSignalReconnect();
  }

  void _onSignalDone() {
    _stopSignalHeartbeat();
    debugPrint('⛓ signaling closed');
    _signalConnected = false;
    _signalConnecting = false;
    _scheduleSignalReconnect();
  }

  void _scheduleSignalReconnect() {
    if (_signalManualClose || !_hasRecoverableCall) return;
    if (!_keepSignalingAlive &&
        _signalReconnectAttempt >= _maxSignalReconnectAttempts) {
      debugPrint('signaling reconnect limit reached');
      return;
    }
    _signalReconnectTimer?.cancel();
    final exponent = _signalReconnectAttempt.clamp(0, 4);
    final delaySeconds = (1 << exponent).clamp(1, 20).toInt();
    _signalReconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (_signalReconnectAttempt < 1000000) {
        _signalReconnectAttempt++;
      }
      _openSignaling(force: true).catchError((Object e) {
        debugPrint('signaling reconnect failed: $e');
        _signalConnected = false;
        _signalConnecting = false;
        _scheduleSignalReconnect();
      });
    });
  }

  Future<void> _closeSignaling({bool manual = true}) async {
    if (manual) _signalManualClose = true;
    _signalReconnectTimer?.cancel();
    _signalReconnectTimer = null;
    _stopSignalHeartbeat();
    try {
      await _signalSub?.cancel();
    } catch (_) {}
    _signalSub = null;
    try {
      await _signal?.sink.close();
    } catch (_) {}
    _signal = null;
    _signalConnected = false;
    _signalConnecting = false;
    _lastSignalPongAt = null;
    _lastSignalPingAt = null;
  }

  static bool _tokenExpiresSoon(String token) {
    final exp = _jwtExp(token);
    if (exp == null) return false;
    final expiresAt = DateTime.fromMillisecondsSinceEpoch(
      exp * 1000,
      isUtc: true,
    );
    return expiresAt
        .subtract(const Duration(seconds: 90))
        .isBefore(DateTime.now().toUtc());
  }

  static Map<String, dynamic>? _jwtPayload(String token) {
    try {
      final parts = token.split('.');
      if (parts.length < 2) return null;
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, dynamic>) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static int? _jwtExp(String token) {
    final decoded = _jwtPayload(token);
    if (decoded == null) return null;
    try {
      final exp = decoded['exp'];
      if (exp is int) return exp;
      if (exp is num) return exp.toInt();
      return int.tryParse(exp?.toString() ?? '');
    } catch (_) {
      return null;
    }
  }

  static String _jwtUserId(String token) {
    final decoded = _jwtPayload(token);
    if (decoded == null) return '';
    for (final key in const ['user_id', 'userId', 'sub', 'id']) {
      final value = decoded[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  Future<String> _currentUserId() async {
    final activeAccountId =
        (await SecureStorageService.getActiveAccountId())?.trim() ?? '';
    if (activeAccountId.isNotEmpty) return activeAccountId;

    final token = await SecureStorageService.getAccessToken();
    if (token == null || token.trim().isEmpty) return '';
    return _jwtUserId(token).trim();
  }

  Future<String> _validatedPeerId(String peerId) async {
    final normalizedPeerId = peerId.trim();
    if (normalizedPeerId.isEmpty) {
      throw Exception('Звонок недоступен');
    }
    final currentUserId = await _currentUserId();
    if (currentUserId.isNotEmpty && normalizedPeerId == currentUserId) {
      throw Exception('Нельзя звонить самому себе');
    }
    return normalizedPeerId;
  }

  Future<void> _recoverSignalAuthFailure() async {
    if (_signalAuthRecoveryInFlight) return;
    _signalAuthRecoveryInFlight = true;
    try {
      final refreshed = await ApiClient.I.ensureRefresh();
      if (!refreshed) {
        ApiClient.I.onRefreshFailed?.call();
        return;
      }
      await _openSignaling(force: true);
    } catch (e) {
      debugPrint('signaling auth recovery failed: $e');
      ApiClient.I.onRefreshFailed?.call();
    } finally {
      _signalAuthRecoveryInFlight = false;
    }
  }

  Future<void> _recoverCallSetupAfterReconnect() async {
    final callId = _snapshot.callId;
    final peerId = _snapshot.peerId;
    final pc = _pc;
    if (callId == null || callId.isEmpty || peerId == null || pc == null) {
      return;
    }
    try {
      final response = await ApiClient.I.dio.get<dynamic>(
        '/calls/$callId/setup',
      );
      if (response.statusCode != 200 || response.data is! Map) return;
      final data = (response.data as Map).cast<String, dynamic>();
      final status = data['status']?.toString() ?? '';
      if (status == 'missed' ||
          status == 'canceled' ||
          status == 'declined' ||
          status == 'completed') {
        await end(notifyPeer: false);
        return;
      }

      final offer = data['offer'];
      final offerFrom = data['offer_from_user_id']?.toString();
      if (offer is Map && offerFrom == peerId) {
        await _handleRemoteOffer({
          'event': 'offer',
          'call_id': callId,
          'from': offerFrom,
          ...offer.cast<String, dynamic>(),
        });
      }

      final answer = data['answer'];
      final answerFrom = data['answer_from_user_id']?.toString();
      if (answer is Map && answerFrom == peerId) {
        await _handleRemoteAnswer({
          'event': 'answer',
          'call_id': callId,
          'from': answerFrom,
          ...answer.cast<String, dynamic>(),
        });
      }

      final ice = data['ice'];
      if (ice is List) {
        for (final item in ice) {
          if (item is Map) {
            await _handleRemoteIce(item.cast<String, dynamic>());
          }
        }
      }

      await _resendLocalDescription();
      _flushLocalIce();
    } catch (e) {
      if (_isUpdateRequiredError(e)) {
        _setError(_updateRequiredMessage);
        await end(notifyPeer: false);
        return;
      }
      debugPrint('call setup recovery failed: $e');
    }
  }

  Future<void> _resendLocalDescription() async {
    final peerId = _snapshot.peerId;
    final callId = _snapshot.callId;
    final desc = await _pc?.getLocalDescription();
    if (peerId == null || callId == null || desc == null) return;
    final type = desc.type;
    final event = type == 'answer'
        ? 'answer'
        : type == 'offer'
        ? 'offer'
        : null;
    if (event == null) return;
    _send({
      'event': event,
      'to': peerId,
      'call_id': callId,
      'sdp': desc.sdp,
      'type': type,
      'video': _snapshot.isVideo,
    });
  }

  void _sendIceCandidate(RTCIceCandidate cand) {
    final peerId = _snapshot.peerId;
    final callId = _snapshot.callId;
    if (peerId == null || peerId.isEmpty || callId == null || callId.isEmpty) {
      _pendingLocalIce.add(cand);
      return;
    }
    final publishToServer = _serverRestIceCallId == callId;
    if (publishToServer && !_serverAnswerPublished) {
      _pendingLocalIce.add(cand);
      return;
    }
    _send({
      'event': 'ice',
      'to': peerId,
      'call_id': callId,
      'candidate': cand.toMap(),
    });
    if (publishToServer) {
      unawaited(_postServerLocalIce(callId, cand));
    }
  }

  Future<void> _postServerLocalIce(
    String callId,
    RTCIceCandidate candidate,
  ) async {
    final value = candidate.candidate?.trim() ?? '';
    if (value.isEmpty || _serverRestIceCallId != callId) return;
    final key =
        '$value\u0000${candidate.sdpMid ?? ''}\u0000'
        '${candidate.sdpMLineIndex ?? -1}';
    if (!_serverRestIceCandidates.add(key)) return;

    Object? lastError;
    for (final delay in const <Duration>[
      Duration.zero,
      Duration(milliseconds: 350),
      Duration(seconds: 1),
    ]) {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (_serverRestIceCallId != callId) return;
      try {
        final response = await ApiClient.I.dio.post<dynamic>(
          '/calls/$callId/ice',
          data: <String, Object?>{
            'candidate': <String, Object?>{
              'candidate': value,
              'sdpMid': candidate.sdpMid,
              'sdpMLineIndex': candidate.sdpMLineIndex,
            },
          },
        );
        final status = response.statusCode ?? 0;
        if (status >= 200 && status < 300) return;
        lastError = StateError('HTTP $status: ${response.data}');
      } catch (e) {
        lastError = e;
      }
    }
    _serverRestIceCandidates.remove(key);
    debugPrint(
      'call local ICE REST publish failed call_id=$callId error=$lastError',
    );
  }

  void _flushLocalIce() {
    if (_pendingLocalIce.isEmpty) return;
    final copy = List<RTCIceCandidate>.from(_pendingLocalIce);
    _pendingLocalIce.clear();
    for (final cand in copy) {
      _sendIceCandidate(cand);
    }
  }

  Future<String> _createServerCall({
    String? chatId,
    required String peerId,
    required bool video,
    RTCSessionDescription? offer,
  }) async {
    final payload = <String, dynamic>{
      'to_user_id': peerId,
      'call_type': video ? 'video' : 'audio',
    };
    if (chatId != null && chatId.trim().isNotEmpty) {
      payload['chat_id'] = chatId.trim();
    }
    if (offer != null) {
      payload['offer_sdp'] = offer.sdp;
      payload['offer_type'] = offer.type ?? 'offer';
    }
    final response = await ApiClient.I.dio.post<dynamic>(
      '/calls/start',
      data: payload,
    );
    final data = response.data;
    if (data is! Map) {
      throw Exception('Call server returned bad response');
    }
    final callId = data['call_id']?.toString() ?? '';
    if (callId.isEmpty) {
      throw Exception('Call server did not return call id');
    }
    return callId;
  }

  bool _isForCurrentCall(Map data) {
    final incomingCallId = data['call_id']?.toString();
    final currentCallId = _snapshot.callId;
    return incomingCallId == null ||
        incomingCallId.isEmpty ||
        currentCallId == null ||
        incomingCallId == currentCallId;
  }

  String _rawSignalEvent(Map data) {
    return data['event']?.toString() ??
        data['type']?.toString() ??
        data['action']?.toString() ??
        data['signal']?.toString() ??
        '';
  }

  String _normalizeSignalEvent(String rawEvent) {
    final event = rawEvent.trim().toLowerCase();
    return switch (event) {
      'incomingcall' ||
      'incoming_call' ||
      'incoming_call_event' ||
      'call_incoming' ||
      'call_invite' ||
      'call_invitation' ||
      'call_request' ||
      'call_started' ||
      'call_ringing' => 'incoming_call',
      'call_offer' ||
      'offer' ||
      'sdp_offer' ||
      'session_offer' ||
      'offer_sdp' ||
      'webrtc_offer' => 'offer',
      'call_answer' || 'answer_sdp' || 'webrtc_answer' => 'answer',
      'candidate' || 'icecandidate' || 'ice_candidate' || 'webrtc_ice' => 'ice',
      'call_reject' ||
      'call_rejected' ||
      'rejected' ||
      'decline' ||
      'declined' => 'reject',
      'call_hangup' ||
      'call_end' ||
      'call_ended' ||
      'ended' ||
      'leave' => 'hangup',
      'call_handled_elsewhere' => 'call_handled_elsewhere',
      _ => event,
    };
  }

  String _firstSignalValue(Map data, List<String> keys) {
    for (final key in keys) {
      final value = data[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  bool _canSurfaceOfferAsIncomingCall(String event, Map data) {
    final normalizedEvent = _normalizeSignalEvent(event);
    if (normalizedEvent != 'offer') {
      return false;
    }
    final callId = _firstSignalValue(data, const ['call_id', 'callId', 'id']);
    final from = _firstSignalValue(data, const [
      'from',
      'from_user_id',
      'fromUserId',
      'caller_id',
      'callerId',
      'caller_user_id',
      'sender_id',
      'senderId',
      'user_id',
    ]);
    final sdp =
        data['offer_sdp']?.toString().trim() ??
        data['sdp']?.toString().trim() ??
        '';
    if (callId.isEmpty || from.isEmpty || sdp.isEmpty) return false;

    final state = _snapshot.state;
    return state == CallState.idle ||
        state == CallState.ended ||
        (state == CallState.incoming && _snapshot.callId == callId);
  }

  void _surfaceOfferAsIncomingCall(Map data) {
    if (_incomingCallCtrl.isClosed) return;
    final payload = data.map((key, value) => MapEntry(key.toString(), value));
    final callId = _firstSignalValue(payload, const [
      'call_id',
      'callId',
      'id',
    ]);
    final from = _firstSignalValue(payload, const [
      'from',
      'from_user_id',
      'fromUserId',
      'caller_id',
      'callerId',
      'caller_user_id',
      'sender_id',
      'senderId',
      'user_id',
    ]);
    final sdp =
        payload['offer_sdp']?.toString() ?? payload['sdp']?.toString() ?? '';
    final rawOfferType =
        payload['offer_type']?.toString() ??
        payload['sdp_type']?.toString() ??
        payload['type']?.toString() ??
        'offer';
    final normalizedOfferType = _normalizeSignalEvent(rawOfferType) == 'offer'
        ? 'offer'
        : rawOfferType;
    if (callId.isEmpty || from.isEmpty || sdp.isEmpty) return;

    payload['event'] = 'incoming_call';
    payload['type'] = 'incoming_call';
    payload['call_id'] = callId;
    payload['from'] = from;
    payload['from_user_id'] = from;
    payload['caller_id'] = from;
    payload['offer_sdp'] = sdp;
    payload['offer_type'] = normalizedOfferType == 'incoming_call'
        ? 'offer'
        : normalizedOfferType;
    if (!payload.containsKey('call_type') && payload.containsKey('video')) {
      final isVideo =
          payload['video'] == true ||
          payload['video']?.toString().toLowerCase() == 'true';
      payload['call_type'] = isVideo ? 'video' : 'audio';
    }
    _incomingCallCtrl.add(payload);
  }

  Future<void> _onSignal(dynamic raw) async {
    try {
      final data = (raw is String) ? jsonDecode(raw) : raw;
      if (data is! Map) return;
      final rawEvent = _rawSignalEvent(data);
      final event = _normalizeSignalEvent(rawEvent);
      if (event.isNotEmpty) {
        data['event'] = event;
      }
      if (event == 'pong') {
        _lastSignalPongAt = DateTime.now();
        return;
      }
      if (event == 'ping') {
        _lastSignalPongAt = DateTime.now();
        _sendSignalPong(data['ts']);
        return;
      }
      if (event == 'session_revoked') {
        ApiClient.I.onRefreshFailed?.call();
        return;
      }
      if (event == 'error') {
        final detail = data['detail']?.toString().toLowerCase() ?? '';
        if (_isUpdateRequiredPayload(data)) {
          _setError(_updateRequiredMessage);
          await end(notifyPeer: false);
          return;
        }
        if (detail.contains('unauthorized') ||
            detail.contains('session revoked') ||
            detail.contains('session required')) {
          unawaited(_recoverSignalAuthFailure());
        }
        return;
      }
      if (event == 'incoming_call') {
        if (!_incomingCallCtrl.isClosed) {
          _incomingCallCtrl.add(
            data.map((key, value) => MapEntry(key.toString(), value)),
          );
        }
        return;
      }
      if (_canSurfaceOfferAsIncomingCall(event, data)) {
        _surfaceOfferAsIncomingCall(data);
        return;
      }
      if (event == 'call_handled_elsewhere') {
        await handleCallHandledElsewhere(
          data['call_id']?.toString() ?? data['callId']?.toString() ?? '',
        );
        return;
      }
      if (!_isForCurrentCall(data)) return;

      switch (event) {
        case 'offer':
          await _handleRemoteOffer(data);
        case 'answer':
          await _handleRemoteAnswer(data);
        case 'ice':
          await _handleRemoteIce(data);
        case 'reject':
          _setError('Звонок отклонён');
          await end(notifyPeer: false);
        case 'hangup':
          await end(notifyPeer: false);
        case 'user_unavailable':
          _setError('Собеседник не в сети');
          await end(notifyPeer: false);
      }
    } catch (e, st) {
      debugPrint('❌ _onSignal: $e\n$st');
    }
  }

  // ─────────────────────────────────────────────
  // 🎥 PeerConnection
  // ─────────────────────────────────────────────
  Future<RTCPeerConnection> _createPeerConnection({
    required bool video,
    Map<String, dynamic>? iceConfiguration,
  }) async {
    final ice = iceConfiguration ?? await _fetchIceServers(forceRefresh: video);
    final config = Map<String, dynamic>.from(ice);
    config.putIfAbsent('sdpSemantics', () => 'unified-plan');
    final pc = await createPeerConnection(config);

    pc.onIceCandidate = (cand) {
      if (cand.candidate == null) return;
      final callId = _snapshot.callId;
      if (callId == null || callId.isEmpty) {
        _pendingLocalIce.add(cand);
        return;
      }
      _sendIceCandidate(cand);
    };

    pc.onConnectionState = (state) {
      debugPrint('🔗 PC state: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _onConnected();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        // Не закрываем сразу при первом disconnect — может реконнектиться.
        // Failed — точно конец.
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          _setError('Соединение прервано');
          end(notifyPeer: false);
        }
      }
    };

    pc.onIceConnectionState = (state) {
      debugPrint('ICE state: $state');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _onConnected();
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _setError('Не удалось соединить звонок');
        end(notifyPeer: false);
      }
    };

    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
        remoteRenderer?.srcObject = _remoteStream;
        _emit(_snapshot);
      }
    };

    return pc;
  }

  Future<MediaStream> _openLocalMedia({required bool video}) async {
    final attempts = video
        ? <Map<String, dynamic>>[
            {
              'audio': true,
              'video': {
                'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
                'width': {'ideal': 1280},
                'height': {'ideal': 720},
                'frameRate': {'ideal': 30},
              },
            },
            {
              'audio': true,
              'video': {
                'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
                'width': {'ideal': 640},
                'height': {'ideal': 480},
                'frameRate': {'ideal': 24},
              },
            },
            {
              'audio': true,
              'video': {
                'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
              },
            },
            {'audio': true, 'video': true},
          ]
        : <Map<String, dynamic>>[
            {'audio': true, 'video': false},
          ];

    Object? lastError;
    for (final constraints in attempts) {
      try {
        final stream = await navigator.mediaDevices.getUserMedia(constraints);
        if (!video || stream.getVideoTracks().isNotEmpty) {
          return stream;
        }
        for (final track in stream.getTracks()) {
          track.stop();
        }
        await stream.dispose();
        lastError = 'camera track missing';
      } catch (e) {
        lastError = e;
        debugPrint('local media failed: $e');
      }
    }

    throw Exception(
      video
          ? 'Не удалось открыть камеру: $lastError'
          : 'Не удалось открыть микрофон: $lastError',
    );
  }

  Future<MediaStream> _openVideoOnlyMedia() async {
    final attempts = <Map<String, dynamic>>[
      {
        'audio': false,
        'video': {
          'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
          'frameRate': {'ideal': 30},
        },
      },
      {
        'audio': false,
        'video': {
          'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
          'width': {'ideal': 640},
          'height': {'ideal': 480},
          'frameRate': {'ideal': 24},
        },
      },
      {
        'audio': false,
        'video': {
          'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
        },
      },
      {'audio': false, 'video': true},
    ];

    Object? lastError;
    for (final constraints in attempts) {
      try {
        final stream = await navigator.mediaDevices.getUserMedia(constraints);
        if (stream.getVideoTracks().isNotEmpty) return stream;
        for (final track in stream.getTracks()) {
          track.stop();
        }
        await stream.dispose();
        lastError = 'camera track missing';
      } catch (e) {
        lastError = e;
        debugPrint('video-only media failed: $e');
      }
    }

    throw Exception('Не удалось открыть камеру: $lastError');
  }

  Future<void> _setupLocalMedia({required bool video}) async {
    _localStream = await _openLocalMedia(video: video);
    localRenderer?.srcObject = _localStream;

    for (final track in _localStream!.getTracks()) {
      await _pc!.addTrack(track, _localStream!);
    }
    try {
      await Helper.setSpeakerphoneOn(video || _snapshot.isSpeakerOn);
    } catch (e) {
      debugPrint('set speaker failed: $e');
    }
  }

  // ─────────────────────────────────────────────
  // 📞 Public API
  // ─────────────────────────────────────────────
  Future<void> _stopLocalMedia() async {
    final pc = _pc;
    if (pc != null) {
      try {
        final senders = await pc.getSenders();
        for (final sender in senders) {
          final track = sender.track;
          if (track != null) {
            track.enabled = false;
            track.stop();
          }
          try {
            await sender.replaceTrack(null);
          } catch (_) {}
        }
      } catch (e) {
        debugPrint('stop local senders failed: $e');
      }
    }

    final stream = _localStream;
    _localStream = null;
    if (stream != null) {
      try {
        for (final track in stream.getTracks()) {
          track.enabled = false;
          track.stop();
        }
        await stream.dispose();
      } catch (e) {
        debugPrint('stop local stream failed: $e');
      }
    }
    final videoUpgradeStream = _videoUpgradeStream;
    _videoUpgradeStream = null;
    if (videoUpgradeStream != null) {
      try {
        await videoUpgradeStream.dispose();
      } catch (e) {
        debugPrint('dispose upgraded video stream failed: $e');
      }
    }
    localRenderer?.srcObject = null;
  }

  Future<void> _resetAudioRoute() async {
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (e) {
      debugPrint('reset audio route failed: $e');
    }
  }

  Future<void> initRenderers() async {
    localRenderer ??= RTCVideoRenderer();
    remoteRenderer ??= RTCVideoRenderer();
    await localRenderer!.initialize();
    await remoteRenderer!.initialize();
  }

  Future<bool> _ensurePermissions({required bool video}) async {
    if (kIsWeb) return true;
    final list = <Permission>[Permission.microphone];
    if (video) list.add(Permission.camera);
    final results = await list.request();
    return results.values.every((s) => s.isGranted);
  }

  /// Accepts a CallKit/native incoming action using the backend call id as the
  /// source of truth. Unlike [acceptIncoming], this method owns the complete
  /// server recovery path and never requires SDP to be present in the push.
  ///
  /// On success the returned map is MethodChannel-safe. Failures are reported
  /// as [ServerCallAcceptException], whose [ServerCallAcceptException.toMap]
  /// provides the stable bridge error payload.
  Future<Map<String, Object?>> acceptIncomingByServerCallId({
    required String callId,
    String? peerId,
    String? peerName,
    String? peerAvatar,
    bool? video,
  }) async {
    final cleanCallId = callId.trim();
    if (cleanCallId.isEmpty) {
      throw const ServerCallAcceptException(
        code: 'invalid_call_id',
        message: 'Не указан идентификатор звонка',
        callId: '',
      );
    }
    if (_ending) {
      throw ServerCallAcceptException(
        code: 'ending',
        message: 'Предыдущий звонок ещё завершается',
        callId: cleanCallId,
      );
    }

    final currentInFlight = _serverAcceptInFlight;
    if (currentInFlight != null) {
      if (_serverAcceptInFlightCallId == cleanCallId) return currentInFlight;
      throw ServerCallAcceptException(
        code: 'busy',
        message: 'Уже принимается другой звонок',
        callId: cleanCallId,
      );
    }

    final alreadyAccepted =
        _snapshot.callId == cleanCallId &&
        _pc != null &&
        (_snapshot.state == CallState.connecting ||
            _snapshot.state == CallState.active);
    if (alreadyAccepted) return _serverAcceptResult(cleanCallId);

    final hasAnotherCall =
        _snapshot.callId != null &&
        _snapshot.callId != cleanCallId &&
        _snapshot.state != CallState.idle &&
        _snapshot.state != CallState.ended;
    if (hasAnotherCall) {
      throw ServerCallAcceptException(
        code: 'busy',
        message: 'Уже идёт другой звонок',
        callId: cleanCallId,
      );
    }

    final future = _acceptIncomingByServerCallId(
      callId: cleanCallId,
      peerId: peerId,
      peerName: peerName,
      peerAvatar: peerAvatar,
      video: video,
    );
    _serverAcceptInFlightCallId = cleanCallId;
    _serverAcceptInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_serverAcceptInFlight, future)) {
        _serverAcceptInFlight = null;
        _serverAcceptInFlightCallId = null;
      }
    }
  }

  Future<Map<String, Object?>> _acceptIncomingByServerCallId({
    required String callId,
    String? peerId,
    String? peerName,
    String? peerAvatar,
    bool? video,
  }) async {
    final lifecycleEpoch = _callLifecycleEpoch;
    var failureCode = 'setup_failed';
    try {
      final setup = await _waitForServerCallSetup(callId);
      final offer = _extractServerOffer(setup);
      if (offer == null) {
        throw ServerCallAcceptException(
          code: 'invalid_setup',
          message: 'Сервер не вернул предложение звонка',
          callId: callId,
        );
      }
      final offerSdp = offer['sdp']?.toString().trim() ?? '';
      if (offerSdp.isEmpty) {
        throw ServerCallAcceptException(
          code: 'invalid_setup',
          message: 'Сервер вернул пустое предложение звонка',
          callId: callId,
        );
      }

      final setupPeerId = _findServerSetupString(setup, const [
        'offer_from_user_id',
        'from_user_id',
        'caller_user_id',
        'caller_id',
        'peer_id',
        'from',
      ]);
      final cleanPeerId = setupPeerId.isNotEmpty
          ? setupPeerId
          : (peerId?.trim().isNotEmpty == true
                ? peerId!.trim()
                : _snapshot.peerId?.trim() ?? '');
      String normalizedPeerId;
      try {
        normalizedPeerId = await _validatedPeerId(cleanPeerId);
      } catch (e) {
        throw ServerCallAcceptException(
          code: 'invalid_setup',
          message: 'Сервер не вернул собеседника звонка',
          callId: callId,
          cause: e,
        );
      }

      final setupVideo = _findServerSetupVideo(setup);
      final isVideo = setupVideo ?? video ?? _snapshot.isVideo;
      final resolvedPeerName = _findServerSetupString(setup, const [
        'caller_name',
        'peer_name',
        'from_name',
      ]);
      final resolvedPeerAvatar = _findServerSetupString(setup, const [
        'caller_avatar',
        'peer_avatar',
        'from_avatar',
        'avatar_url',
      ]);

      failureCode = 'ice_configuration';
      final iceConfiguration = await _fetchIceServers(
        forceRefresh: true,
        allowCachedOnFailure: false,
      );

      failureCode = 'permission_denied';
      final hasPermission = await _ensurePermissions(video: false);
      if (!hasPermission) {
        throw ServerCallAcceptException(
          code: 'permission_denied',
          message: 'Нужно разрешение на микрофон',
          callId: callId,
        );
      }
      _ensureAcceptEpoch(lifecycleEpoch, callId);

      _serverRestIceCallId = callId;
      _serverAnswerPublished = false;
      _serverRestIceCandidates.clear();
      _pendingLocalIce.clear();
      // The legacy queue does not carry call identity. Drop anything collected
      // before this call becomes current; the post-WSS setup refresh below is
      // the authoritative replay for candidates generated earlier.
      _pendingRemoteIce.clear();
      _emit(
        CallSnapshot(
          state: CallState.connecting,
          callId: callId,
          peerId: normalizedPeerId,
          peerName: resolvedPeerName.isNotEmpty
              ? resolvedPeerName
              : (peerName?.trim().isNotEmpty == true
                    ? peerName!.trim()
                    : _snapshot.peerName),
          peerAvatar: resolvedPeerAvatar.isNotEmpty
              ? resolvedPeerAvatar
              : (peerAvatar?.trim().isNotEmpty == true
                    ? peerAvatar!.trim()
                    : _snapshot.peerAvatar),
          isVideo: isVideo,
        ),
      );

      failureCode = 'webrtc_setup';
      await initRenderers();
      failureCode = 'signaling_auth';
      await _openSignaling(force: true);
      _ensureCallLifecycle(lifecycleEpoch, callId);

      // Re-read setup only after WSS is ready. Candidates created between the
      // initial setup response and socket subscription are now present in this
      // second server snapshot; newer candidates arrive through WSS.
      failureCode = 'setup_refresh';
      final refreshedSetup = await _waitForServerCallSetup(callId);
      _ensureCallLifecycle(lifecycleEpoch, callId);
      final refreshedOffer = _extractServerOffer(refreshedSetup) ?? offer;
      final refreshedOfferSdp =
          refreshedOffer['sdp']?.toString().trim() ?? offerSdp;
      final remoteIce = _extractServerIce(<String, Object>{
        'ice': <Object>[
          ..._extractServerIce(setup),
          ..._extractServerIce(refreshedSetup),
        ],
      });

      failureCode = 'webrtc_setup';
      _pc = await _createPeerConnection(
        video: false,
        iceConfiguration: iceConfiguration,
      );
      // Native/CallKit answer starts audio-only even for a video invitation;
      // receiving remote video remains negotiated by the remote offer.
      await _setupLocalMedia(video: false);
      _ensureCallLifecycle(lifecycleEpoch, callId);
      final offerType = _normalizeSdpType(
        refreshedOffer['type'],
        fallback: 'offer',
      );
      await _pc!.setRemoteDescription(
        RTCSessionDescription(refreshedOfferSdp, offerType),
      );

      final pendingIce = List<RTCIceCandidate>.from(_pendingRemoteIce);
      _pendingRemoteIce.clear();
      final appliedRemoteIce = <String>{};
      for (final candidate in pendingIce) {
        final key = _rtcIceCandidateKey(candidate);
        if (key.isNotEmpty && appliedRemoteIce.add(key)) {
          await _pc!.addCandidate(candidate);
        }
      }
      for (final candidate in remoteIce) {
        final key = _serverIceCandidateKey(candidate);
        if (key.isNotEmpty && appliedRemoteIce.add(key)) {
          await _handleRemoteIce(candidate, rethrowErrors: true);
        }
      }

      final answer = await _pc!.createAnswer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': isVideo ? 1 : 0,
      });
      await _pc!.setLocalDescription(answer);
      _ensureCallLifecycle(lifecycleEpoch, callId);
      final answerSdp = answer.sdp?.trim() ?? '';
      if (answerSdp.isEmpty) {
        throw StateError('WebRTC created an empty answer');
      }

      failureCode = 'answer_publish';
      final answerResponse = await ApiClient.I.dio.post<dynamic>(
        '/calls/$callId/answer',
        data: <String, Object>{
          'sdp': answerSdp,
          'type': 'answer',
          'video': isVideo,
        },
      );
      final answerStatus = answerResponse.statusCode ?? 0;
      if (_isUpdateRequiredPayload(answerResponse.data)) {
        throw ServerCallAcceptException(
          code: 'update_required',
          message: _updateRequiredMessage,
          callId: callId,
        );
      }
      if (answerStatus < 200 || answerStatus >= 300) {
        throw StateError(
          'Answer publish failed with HTTP $answerStatus: '
          '${answerResponse.data}',
        );
      }
      _ensureCallLifecycle(lifecycleEpoch, callId);

      failureCode = 'signaling_send';
      await _sendSignalOnReady({
        'event': 'answer',
        'to': normalizedPeerId,
        'call_id': callId,
        'sdp': answerSdp,
        'type': 'answer',
        'video': isVideo,
      });
      _ensureCallLifecycle(lifecycleEpoch, callId);
      _serverAnswerPublished = true;
      _flushLocalIce();
      return _serverAcceptResult(callId);
    } catch (error) {
      final failure = error is ServerCallAcceptException
          ? (error.callId.isEmpty
                ? ServerCallAcceptException(
                    code: error.code,
                    message: error.message,
                    callId: callId,
                    cause: error.cause,
                  )
                : error)
          : ServerCallAcceptException(
              code: failureCode,
              message: _serverAcceptFailureMessage(failureCode),
              callId: callId,
              cause: error,
            );
      _setError(failure.message);
      if (!_ending &&
          _snapshot.callId == callId &&
          _snapshot.state != CallState.idle &&
          _snapshot.state != CallState.ended) {
        await end(notifyPeer: false);
      }
      throw failure;
    }
  }

  Map<String, Object?> _serverAcceptResult(String callId) => <String, Object?>{
    'ok': true,
    'call_id': callId,
    'peer_id': _snapshot.peerId,
    'video': _snapshot.isVideo,
    'state': _snapshot.state.name,
  };

  void _ensureCallLifecycle(int expectedEpoch, String callId) {
    _ensureAcceptEpoch(expectedEpoch, callId);
    if (_snapshot.callId != callId ||
        _snapshot.state == CallState.ended ||
        _snapshot.state == CallState.idle) {
      throw ServerCallAcceptException(
        code: 'call_ended',
        message: 'Звонок уже завершён',
        callId: callId,
      );
    }
  }

  void _ensureAcceptEpoch(int expectedEpoch, String callId) {
    if (_ending || _callLifecycleEpoch != expectedEpoch) {
      throw ServerCallAcceptException(
        code: 'call_ended',
        message: 'Звонок уже завершён',
        callId: callId,
      );
    }
  }

  String _serverAcceptFailureMessage(String code) {
    return switch (code) {
      'ice_configuration' => 'Не удалось получить настройки соединения',
      'permission_denied' => 'Нужно разрешение на микрофон',
      'signaling_auth' => 'Не удалось подключить сигналинг звонка',
      'signaling_send' => 'Не удалось отправить ответ в сигналинг',
      'webrtc_setup' => 'Не удалось подготовить аудиосоединение',
      'answer_publish' => 'Не удалось отправить ответ на звонок',
      'setup_refresh' => 'Не удалось обновить данные звонка',
      _ => 'Не удалось получить данные звонка',
    };
  }

  Future<Map<String, dynamic>> _waitForServerCallSetup(String callId) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    Object? lastError;
    while (DateTime.now().isBefore(deadline)) {
      try {
        final response = await ApiClient.I.dio.get<dynamic>(
          '/calls/$callId/setup',
        );
        if (_isUpdateRequiredPayload(response.data)) {
          throw ServerCallAcceptException(
            code: 'update_required',
            message: _updateRequiredMessage,
            callId: callId,
          );
        }
        final statusCode = response.statusCode ?? 0;
        if (statusCode == 404 || statusCode == 410) {
          throw ServerCallAcceptException(
            code: 'call_unavailable',
            message: 'Звонок больше недоступен',
            callId: callId,
          );
        }
        if (statusCode == 200 && response.data is Map) {
          final setup = (response.data as Map).map(
            (key, value) => MapEntry(key.toString(), value),
          );
          final status = _findServerSetupString(setup, const [
            'status',
          ]).toLowerCase();
          if (const {
            'missed',
            'canceled',
            'cancelled',
            'declined',
            'completed',
            'ended',
          }.contains(status)) {
            throw ServerCallAcceptException(
              code: 'call_unavailable',
              message: 'Звонок больше недоступен',
              callId: callId,
            );
          }
          if (_extractServerOffer(setup) != null) return setup;
        } else if (statusCode < 200 || statusCode >= 500) {
          lastError = StateError('Setup request failed with HTTP $statusCode');
        } else if (statusCode >= 400) {
          throw ServerCallAcceptException(
            code: 'setup_failed',
            message: 'Сервер отклонил получение данных звонка',
            callId: callId,
            cause: response.data,
          );
        }
      } on ServerCallAcceptException {
        rethrow;
      } catch (e) {
        lastError = e;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw ServerCallAcceptException(
      code: 'setup_timeout',
      message: 'Не дождались сигнала от звонящего',
      callId: callId,
      cause: lastError,
    );
  }

  Map<String, dynamic>? _extractServerOffer(Map data, [int depth = 0]) {
    if (depth > 8) return null;
    for (final key in const [
      'offer',
      'caller_offer',
      'latest_offer',
      'remote_offer',
    ]) {
      final value = data[key];
      if (value is Map) {
        final sdp =
            value['sdp']?.toString().trim() ??
            value['offer_sdp']?.toString().trim() ??
            '';
        if (sdp.isNotEmpty) {
          return <String, dynamic>{
            'sdp': sdp,
            'type':
                value['type']?.toString() ??
                value['offer_type']?.toString() ??
                value['sdp_type']?.toString() ??
                'offer',
          };
        }
      } else if (value is String && value.trim().isNotEmpty) {
        return <String, dynamic>{'sdp': value.trim(), 'type': 'offer'};
      }
    }

    final directSdp =
        data['offer_sdp']?.toString().trim() ??
        data['sdp']?.toString().trim() ??
        '';
    final event = (data['event'] ?? data['action'] ?? data['type'])
        ?.toString()
        .trim()
        .toLowerCase();
    if (directSdp.isNotEmpty &&
        (data.containsKey('offer_sdp') ||
            event == null ||
            event.isEmpty ||
            event.contains('offer') ||
            event == 'incoming_call')) {
      return <String, dynamic>{
        'sdp': directSdp,
        'type': data['offer_type'] ?? data['sdp_type'] ?? 'offer',
      };
    }

    for (final key in const [
      'call',
      'setup',
      'payload',
      'data',
      'signal',
      'latest_signal',
    ]) {
      final value = data[key];
      if (value is Map) {
        final offer = _extractServerOffer(value, depth + 1);
        if (offer != null) return offer;
      }
    }
    final signals = data['signals'] ?? data['events'] ?? data['items'];
    if (signals is List) {
      for (final value in signals.reversed) {
        if (value is Map) {
          final offer = _extractServerOffer(value, depth + 1);
          if (offer != null) return offer;
        }
      }
    }
    return null;
  }

  String _rtcIceCandidateKey(RTCIceCandidate candidate) {
    final value = candidate.candidate?.trim() ?? '';
    if (value.isEmpty) return '';
    return '$value\u0000${candidate.sdpMid ?? ''}\u0000'
        '${candidate.sdpMLineIndex ?? -1}';
  }

  String _serverIceCandidateKey(Map value) {
    final nestedCandidate = value['candidate'];
    final candidateMap = nestedCandidate is Map ? nestedCandidate : value;
    final candidate = candidateMap['candidate']?.toString().trim() ?? '';
    if (candidate.isEmpty) return '';
    final mid =
        candidateMap['sdpMid']?.toString() ??
        candidateMap['sdp_mid']?.toString() ??
        '';
    final line = _intValue(
      candidateMap['sdpMLineIndex'] ?? candidateMap['sdp_m_line_index'],
    );
    return '$candidate\u0000$mid\u0000${line ?? -1}';
  }

  List<Map<dynamic, dynamic>> _extractServerIce(Map data) {
    final result = <Map<dynamic, dynamic>>[];
    final keys = <String>{};

    void collect(Object? value, [int depth = 0]) {
      if (depth > 10) return;
      if (value is List) {
        for (final item in value) {
          collect(item, depth + 1);
        }
        return;
      }
      if (value is! Map) return;
      final candidateKey = _serverIceCandidateKey(value);
      if (candidateKey.isNotEmpty) {
        if (keys.add(candidateKey)) {
          result.add(Map<dynamic, dynamic>.from(value));
        }
        return;
      }
      for (final key in const [
        'ice',
        'candidates',
        'ice_candidates',
        'remote_ice',
        'items',
        'call',
        'setup',
        'payload',
        'data',
      ]) {
        collect(value[key], depth + 1);
      }
    }

    collect(data);
    return result;
  }

  String _findServerSetupString(Map data, List<String> keys, [int depth = 0]) {
    if (depth > 8) return '';
    for (final key in keys) {
      final value = data[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    for (final value in data.values) {
      if (value is Map) {
        final found = _findServerSetupString(value, keys, depth + 1);
        if (found.isNotEmpty) return found;
      }
    }
    return '';
  }

  bool? _findServerSetupVideo(Map data, [int depth = 0]) {
    if (depth > 8) return null;
    for (final key in const ['video', 'is_video', 'call_type', 'media_type']) {
      if (!data.containsKey(key)) continue;
      final value = data[key];
      if (value is bool) return value;
      if (value is num) return value != 0;
      final normalized = value?.toString().trim().toLowerCase() ?? '';
      if (normalized == 'video' ||
          normalized == 'camera' ||
          normalized == 'true') {
        return true;
      }
      if (normalized == 'audio' ||
          normalized == 'voice' ||
          normalized == 'false') {
        return false;
      }
    }
    for (final value in data.values) {
      if (value is Map) {
        final found = _findServerSetupVideo(value, depth + 1);
        if (found != null) return found;
      }
    }
    return null;
  }

  /// Инициатор звонка — создаёт offer, ждёт answer.
  Future<void> startCall({
    String? callId,
    String? chatId,
    required String peerId,
    required String peerName,
    String? peerAvatar,
    required bool video,
  }) async {
    final normalizedPeerId = await _validatedPeerId(peerId);
    if (_snapshot.state != CallState.idle &&
        _snapshot.state != CallState.ended) {
      throw Exception('Уже идёт другой звонок');
    }
    final ok = await _ensurePermissions(video: video);
    if (!ok) {
      final message = video
          ? 'Нужны разрешения на камеру и микрофон'
          : 'Нужно разрешение на микрофон';
      _setError(message);
      throw Exception(message);
    }

    _emit(
      CallSnapshot(
        state: CallState.outgoing,
        callId: callId,
        peerId: normalizedPeerId,
        peerName: peerName,
        peerAvatar: peerAvatar,
        isVideo: video,
      ),
    );

    try {
      await initRenderers();
      await _openSignaling(force: true);
      _pc = await _createPeerConnection(video: video);
      await _setupLocalMedia(video: video);

      final offer = await _pc!.createOffer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': video ? 1 : 0,
      });
      await _pc!.setLocalDescription(offer);

      final activeCallId =
          callId ??
          await _createServerCall(
            chatId: chatId,
            peerId: normalizedPeerId,
            video: video,
            offer: offer,
          );
      _emit(_snapshot.copyWith(callId: activeCallId));

      _send({
        'event': 'offer',
        'to': normalizedPeerId,
        'call_id': activeCallId,
        'sdp': offer.sdp,
        'type': offer.type,
        'video': video,
      });
      _flushLocalIce();
      _emit(_snapshot.copyWith(state: CallState.connecting));
    } catch (e) {
      _setError(
        _isUpdateRequiredError(e)
            ? _updateRequiredMessage
            : 'Не удалось подготовить звонок',
      );
      await end(notifyPeer: _snapshot.callId != null);
      rethrow;
    }

    // Авто-завершение, если за 45 секунд никто не принял.
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = Timer(ringTimeout, () {
      if (_snapshot.state == CallState.outgoing ||
          _snapshot.state == CallState.connecting) {
        _setError('Не отвечает');
        end(notifyPeer: true);
      }
    });
  }

  /// Принимающая сторона: вошла в экран входящего звонка.
  /// Готовит peer connection, открывает signaling, шлёт answer на пришедший offer.
  Future<void> acceptIncoming({
    required String callId,
    required String peerId,
    required String peerName,
    String? peerAvatar,
    required bool video,
    required Map offerSdp, // {sdp, type}
    List<Map<dynamic, dynamic>> initialRemoteIce = const [],
  }) async {
    final normalizedPeerId = await _validatedPeerId(peerId);
    final ok = await _ensurePermissions(video: video);
    if (!ok) {
      final message = video
          ? 'Нужны разрешения на камеру и микрофон'
          : 'Нужно разрешение на микрофон';
      _setError(message);
      throw Exception(message);
    }

    _emit(
      CallSnapshot(
        state: CallState.connecting,
        callId: callId,
        peerId: normalizedPeerId,
        peerName: peerName,
        peerAvatar: peerAvatar,
        isVideo: video,
      ),
    );

    try {
      await initRenderers();
      await _openSignaling(force: true);
      _pc = await _createPeerConnection(video: video);
      await _setupLocalMedia(video: video);

      final offerType = _normalizeSdpType(offerSdp['type'], fallback: 'offer');
      await _pc!.setRemoteDescription(
        RTCSessionDescription(offerSdp['sdp']?.toString(), offerType),
      );
      // Применяем накопленные ICE
      for (final c in _pendingRemoteIce) {
        try {
          await _pc!.addCandidate(c);
        } catch (_) {}
      }
      _pendingRemoteIce.clear();
      for (final ice in initialRemoteIce) {
        await _handleRemoteIce(ice);
      }

      final answer = await _pc!.createAnswer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': video ? 1 : 0,
      });
      await _pc!.setLocalDescription(answer);

      _send({
        'event': 'answer',
        'to': normalizedPeerId,
        'call_id': callId,
        'sdp': answer.sdp,
        'type': answer.type,
      });
    } catch (e) {
      _setError(
        _isUpdateRequiredError(e)
            ? _updateRequiredMessage
            : 'Не удалось принять звонок',
      );
      await end(notifyPeer: true);
      rethrow;
    }
  }

  /// Sends the CallKit terminal action by the backend call id even when this
  /// isolate has not reconstructed a [CallSnapshot]. There are no REST
  /// reject/hangup routes, so completion means the control event was accepted
  /// by an authenticated ready WSS sink.
  Future<Map<String, Object?>> handleNativeEndByServerCallId({
    required String callId,
    String? peerId,
    required bool accepted,
  }) async {
    final cleanCallId = callId.trim();
    if (cleanCallId.isEmpty) {
      throw const ServerCallAcceptException(
        code: 'invalid_call_id',
        message: 'Не указан идентификатор звонка',
        callId: '',
      );
    }
    final sameCall = _snapshot.callId == cleanCallId;
    final sameInFlight = _serverAcceptInFlightCallId == cleanCallId;
    if (sameCall || sameInFlight) _callLifecycleEpoch++;
    final targetPeer = peerId?.trim().isNotEmpty == true
        ? peerId!.trim()
        : (sameCall ? _snapshot.peerId?.trim() ?? '' : '');
    final event = accepted ? 'hangup' : 'reject';

    Object? sendError;
    try {
      await _sendSignalOnReady(<String, dynamic>{
        'event': event,
        'call_id': cleanCallId,
        if (targetPeer.isNotEmpty) 'to': targetPeer,
      });
    } catch (e) {
      sendError = e;
    } finally {
      if (sameCall &&
          _snapshot.state != CallState.idle &&
          _snapshot.state != CallState.ended) {
        await end(notifyPeer: false);
      }
    }
    if (sendError != null) {
      throw ServerCallAcceptException(
        code: 'control_signal',
        message: accepted
            ? 'Не удалось завершить звонок на сервере'
            : 'Не удалось отклонить звонок на сервере',
        callId: cleanCallId,
        cause: sendError,
      );
    }
    return <String, Object?>{
      'ok': true,
      'call_id': cleanCallId,
      'event': event,
      'accepted': accepted,
    };
  }

  /// Отклонить входящий — посылается peer'у через signaling.
  Future<void> rejectIncoming({required String peerId, String? callId}) async {
    final normalizedPeerId = peerId.trim();
    if (normalizedPeerId.isEmpty) return;
    final rejectedCallId = callId ?? _snapshot.callId;
    final sameCall =
        rejectedCallId != null && _snapshot.callId == rejectedCallId;
    if (sameCall) _callLifecycleEpoch++;
    await _sendSignalOnReady({
      'event': 'reject',
      'to': normalizedPeerId,
      'call_id': rejectedCallId,
    });
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (_keepSignalingAlive) {
      await _closeSignaling(manual: false);
      unawaited(
        _openSignaling(force: true).catchError((Object e) {
          debugPrint('signaling keepalive reopen failed: $e');
        }),
      );
    } else {
      await _closeSignaling();
    }
    if (sameCall && _pc != null) {
      await end(notifyPeer: false);
    } else {
      _emit(const CallSnapshot(state: CallState.idle));
    }
  }

  Future<void> end({bool notifyPeer = true}) async {
    if (_ending) return;
    _ending = true;
    _callLifecycleEpoch++;
    final previous = _snapshot;
    try {
      if (notifyPeer && previous.peerId != null) {
        try {
          await _sendSignalOnReady({
            'event': 'hangup',
            'to': previous.peerId,
            'call_id': previous.callId,
          });
          await Future<void>.delayed(const Duration(milliseconds: 200));
        } catch (e) {
          debugPrint('call hangup signal failed: $e');
        }
      }
      _ticker?.cancel();
      _ticker = null;
      _statsTimer?.cancel();
      _statsTimer = null;
      _ringTimeoutTimer?.cancel();
      _ringTimeoutTimer = null;
      _connectedAt = null;
      await _stopLocalMedia();
      await _resetAudioRoute();
      try {
        await _pc?.close();
      } catch (_) {}
      _pc = null;
      try {
        _remoteStream?.getTracks().forEach((t) => t.stop());
        await _remoteStream?.dispose();
      } catch (_) {}
      _remoteStream = null;
      remoteRenderer?.srcObject = null;
      await _closeSignaling();
      _pendingRemoteIce.clear();
      _pendingLocalIce.clear();
      _pendingSignalQueue.clear();
      _serverRestIceCallId = null;
      _serverAnswerPublished = false;
      _serverRestIceCandidates.clear();

      if (_keepSignalingAlive) {
        unawaited(
          _openSignaling(force: true).catchError((Object e) {
            debugPrint('signaling keepalive reopen failed: $e');
          }),
        );
      }

      if (previous.state != CallState.idle &&
          previous.state != CallState.ended) {
        _emit(
          previous.copyWith(state: CallState.ended, elapsed: previous.elapsed),
        );
        // через секунду возвращаемся в idle, чтобы UI успел показать «Завершён»
        Future<void>.delayed(const Duration(milliseconds: 1200), () {
          if (_snapshot.state == CallState.ended) {
            _emit(const CallSnapshot(state: CallState.idle));
          }
        });
      } else {
        _emit(const CallSnapshot(state: CallState.idle));
      }
    } finally {
      _ending = false;
    }
  }

  Future<void> disposeRenderers() async {
    try {
      await localRenderer?.dispose();
    } catch (_) {}
    try {
      await remoteRenderer?.dispose();
    } catch (_) {}
    localRenderer = null;
    remoteRenderer = null;
  }

  Future<void> ensureIncomingSignaling({bool force = false}) async {
    _keepSignalingAlive = true;
    await _openSignaling(force: force);
  }

  Future<void> acknowledgeIncomingCall(
    String callId, {
    String source = 'app',
    Object? deliveryRetry,
    bool displayed = false,
    String? surface,
  }) async {
    if (callId.isEmpty) return;
    for (var attempt = 0; attempt < _deliveryAckRetryDelays.length; attempt++) {
      final delay = _deliveryAckRetryDelays[attempt];
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      try {
        final payload = <String, dynamic>{'source': source};
        if (deliveryRetry != null) {
          payload['delivery_retry'] = deliveryRetry;
        }
        if (displayed) {
          payload['displayed'] = true;
        }
        final cleanSurface = surface?.trim();
        if (cleanSurface != null && cleanSurface.isNotEmpty) {
          payload['surface'] = cleanSurface;
        }
        await ApiClient.I.dio.post<dynamic>(
          '/calls/$callId/delivered',
          data: payload,
        );
        if (attempt > 0) {
          debugPrint(
            'call delivery ack recovered call_id=$callId attempt=${attempt + 1}',
          );
        }
        return;
      } catch (e) {
        if (_isUpdateRequiredError(e)) {
          debugPrint('call delivery ack skipped: update required');
          return;
        }
        final nextAttempt = attempt + 1;
        if (nextAttempt >= _deliveryAckRetryDelays.length) {
          debugPrint('call delivery ack failed call_id=$callId error=$e');
        } else {
          debugPrint(
            'call delivery ack retry call_id=$callId attempt=$nextAttempt '
            'error=$e',
          );
        }
      }
    }
  }

  Future<void> stopIncomingSignaling() async {
    _keepSignalingAlive = false;
    _pendingSignalQueue.clear();
    await _closeSignaling();
  }

  // ─────────────────────────────────────────────
  // ▶️ Управление
  // ─────────────────────────────────────────────
  Future<void> toggleMute() async {
    final tracks = _localStream?.getAudioTracks() ?? [];
    final enabled = tracks.isNotEmpty ? tracks.first.enabled : true;
    for (final t in tracks) {
      t.enabled = !enabled;
    }
    _emit(_snapshot.copyWith(isMuted: enabled));
  }

  Future<void> toggleCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) {
      await enableVideo();
      return;
    }
    final enabled = tracks.first.enabled;
    for (final t in tracks) {
      t.enabled = !enabled;
    }
    _emit(_snapshot.copyWith(isVideo: true, isCameraOff: enabled));
  }

  Future<void> switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) {
      await enableVideo();
      return;
    }
    try {
      await Helper.switchCamera(tracks.first);
      _emit(_snapshot.copyWith(isFrontCamera: !_snapshot.isFrontCamera));
    } catch (e) {
      debugPrint('❌ switchCamera: $e');
    }
  }

  Future<void> enableVideo() async {
    final pc = _pc;
    if (pc == null) return;

    final ok = await _ensurePermissions(video: true);
    if (!ok) {
      final message = 'Нужны разрешения на камеру и микрофон';
      _setError(message);
      throw Exception(message);
    }

    final existingVideoTracks = _localStream?.getVideoTracks() ?? [];
    if (existingVideoTracks.isNotEmpty) {
      for (final track in existingVideoTracks) {
        track.enabled = true;
      }
      await _setLocalSpeaker(true);
      final shouldRenegotiate = !_snapshot.isVideo;
      _emit(
        _snapshot.copyWith(
          isVideo: true,
          isCameraOff: false,
          isSpeakerOn: true,
        ),
      );
      if (shouldRenegotiate) {
        await _renegotiateMedia(offerVideo: true);
      }
      return;
    }

    final videoStream = await _openVideoOnlyMedia();
    _videoUpgradeStream = videoStream;
    final localStream = _localStream ?? videoStream;
    _localStream ??= localStream;

    for (final track in videoStream.getVideoTracks()) {
      if (localStream != videoStream) {
        await localStream.addTrack(track);
      }
      await pc.addTrack(track, localStream);
    }
    localRenderer?.srcObject = localStream;

    await _setLocalSpeaker(true);
    _emit(
      _snapshot.copyWith(isVideo: true, isCameraOff: false, isSpeakerOn: true),
    );
    await _renegotiateMedia(offerVideo: true);
  }

  Future<void> toggleSpeaker() async {
    final next = !_snapshot.isSpeakerOn;
    await _setLocalSpeaker(next);
    _emit(_snapshot.copyWith(isSpeakerOn: next));
  }

  Future<void> _setLocalSpeaker(bool enabled) async {
    try {
      await Helper.setSpeakerphoneOn(enabled);
    } catch (e) {
      debugPrint('❌ set local speaker: $e');
    }
  }

  bool _signalWantsVideo(Map data) {
    final values = [
      data['video'],
      data['is_video'],
      data['camera'],
      data['call_type'],
      data['media_type'],
    ];
    return values.any((value) {
      final normalized = value?.toString().trim().toLowerCase() ?? '';
      return normalized == 'true' ||
          normalized == '1' ||
          normalized == 'video' ||
          normalized == 'camera';
    });
  }

  Future<void> _renegotiateMedia({required bool offerVideo}) async {
    final pc = _pc;
    final peerId = _snapshot.peerId;
    final callId = _snapshot.callId;
    if (pc == null || peerId == null || peerId.isEmpty || callId == null) {
      return;
    }
    try {
      final offer = await pc.createOffer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': offerVideo ? 1 : 0,
      });
      await pc.setLocalDescription(offer);
      _send({
        'event': 'offer',
        'to': peerId,
        'call_id': callId,
        'sdp': offer.sdp,
        'type': offer.type,
        'video': offerVideo,
      });
      _flushLocalIce();
    } catch (e) {
      debugPrint('❌ call renegotiation failed: $e');
      _setError('Не удалось переключить видео');
    }
  }

  // ─────────────────────────────────────────────
  // 🛠 Internal handlers
  // ─────────────────────────────────────────────
  Future<void> _handleRemoteOffer(Map data) async {
    final pc = _pc;
    if (pc == null) return;
    final sdp = data['sdp']?.toString() ?? data['offer_sdp']?.toString() ?? '';
    if (sdp.isEmpty) return;
    final type = _normalizeSdpType(
      data['type'] ?? data['offer_type'] ?? data['sdp_type'],
      fallback: 'offer',
    );
    final existing = await pc.getRemoteDescription();
    if (existing?.sdp == sdp) return;
    final state = await _safeSignalingState(pc);
    if (state == RTCSignalingState.RTCSignalingStateClosed) return;
    if (state == RTCSignalingState.RTCSignalingStateHaveRemoteOffer) {
      debugPrint('📞 duplicate remote offer ignored while answer is pending');
      return;
    }
    if (state == RTCSignalingState.RTCSignalingStateHaveLocalOffer ||
        state == RTCSignalingState.RTCSignalingStateHaveLocalPrAnswer) {
      final rolledBack = await _rollbackLocalOffer(pc);
      if (!rolledBack) {
        debugPrint('📞 remote offer ignored: cannot rollback local offer');
        return;
      }
    }
    final remoteWantsVideo = _signalWantsVideo(data);
    if (remoteWantsVideo && !_snapshot.isVideo) {
      _emit(_snapshot.copyWith(isVideo: true, isCameraOff: true));
    }
    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    for (final c in _pendingRemoteIce) {
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
    _pendingRemoteIce.clear();
    final answer = await pc.createAnswer({
      'offerToReceiveAudio': 1,
      'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(answer);
    final targetPeer = data['from']?.toString().trim().isNotEmpty == true
        ? data['from']?.toString().trim()
        : _snapshot.peerId;
    _send({
      'event': 'answer',
      if (targetPeer != null && targetPeer.isNotEmpty) 'to': targetPeer,
      'call_id': data['call_id']?.toString() ?? _snapshot.callId,
      'sdp': answer.sdp,
      'type': answer.type,
      'video': _snapshot.isVideo,
    });
  }

  Future<void> _handleRemoteAnswer(Map data) async {
    final pc = _pc;
    if (pc == null) return;
    final sdp = data['sdp']?.toString() ?? data['answer_sdp']?.toString() ?? '';
    if (sdp.isEmpty) return;
    final type = _normalizeSdpType(
      data['type'] ?? data['answer_type'] ?? data['sdp_type'],
      fallback: 'answer',
    );
    final existing = await pc.getRemoteDescription();
    if (existing?.sdp == sdp) return;
    final state = await _safeSignalingState(pc);
    if (state != null &&
        state != RTCSignalingState.RTCSignalingStateHaveLocalOffer &&
        state != RTCSignalingState.RTCSignalingStateHaveLocalPrAnswer) {
      debugPrint('📞 remote answer ignored in signaling state $state');
      return;
    }
    if (_signalWantsVideo(data) && !_snapshot.isVideo) {
      _emit(_snapshot.copyWith(isVideo: true));
    }
    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    for (final c in _pendingRemoteIce) {
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
    _pendingRemoteIce.clear();
  }

  String _normalizeSdpType(Object? value, {required String fallback}) {
    final normalized = value?.toString().trim().toLowerCase() ?? '';
    return switch (normalized) {
      'offer' => 'offer',
      'answer' => 'answer',
      'pranswer' => 'pranswer',
      _ => fallback,
    };
  }

  Future<RTCSignalingState?> _safeSignalingState(RTCPeerConnection pc) async {
    try {
      return await pc.getSignalingState();
    } catch (e) {
      debugPrint('📞 get signaling state failed: $e');
      return null;
    }
  }

  Future<bool> _rollbackLocalOffer(RTCPeerConnection pc) async {
    try {
      await pc.setLocalDescription(RTCSessionDescription('', 'rollback'));
      return true;
    } catch (e) {
      debugPrint('📞 rollback local offer failed: $e');
      return false;
    }
  }

  Future<void> _handleRemoteIce(Map data, {bool rethrowErrors = false}) async {
    final from =
        data['from']?.toString() ??
        data['from_user_id']?.toString() ??
        data['sender_id']?.toString();
    final peerId = _snapshot.peerId;
    if (from != null && from.isNotEmpty && peerId != null && from != peerId) {
      return;
    }
    final rawCandidate = data['candidate'];
    final c = rawCandidate is Map ? rawCandidate : data;
    final cand = RTCIceCandidate(
      c['candidate']?.toString(),
      c['sdpMid']?.toString() ?? c['sdp_mid']?.toString(),
      _intValue(c['sdpMLineIndex'] ?? c['sdp_m_line_index']),
    );
    if (cand.candidate == null || cand.candidate!.trim().isEmpty) return;
    final desc = await _pc?.getRemoteDescription();
    if (desc == null) {
      _pendingRemoteIce.add(cand);
    } else {
      try {
        await _pc!.addCandidate(cand);
      } catch (e) {
        if (rethrowErrors) rethrow;
        debugPrint('remote ICE candidate failed: $e');
      }
    }
  }

  int? _intValue(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  void _onConnected() {
    if (_snapshot.state == CallState.active) return;
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    _connectedAt = DateTime.now();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_connectedAt == null) return;
      final elapsed = DateTime.now().difference(_connectedAt!);
      _emit(_snapshot.copyWith(elapsed: elapsed));
    });
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pollNetworkStats());
    });
    unawaited(_pollNetworkStats());
    _emit(_snapshot.copyWith(state: CallState.active));
  }

  Future<void> _pollNetworkStats() async {
    final pc = _pc;
    if (pc == null || _snapshot.state != CallState.active) return;
    try {
      final reports = await pc.getStats();
      double? rttSeconds;
      double? bitrateBps;
      var packetsLost = 0;
      var packetsReceived = 0;

      for (final report in reports) {
        final values = report.values;
        if (report.type == 'candidate-pair') {
          final state = values['state']?.toString();
          final nominated =
              values['nominated'] == true || values['selected'] == true;
          if (state == 'succeeded' && (nominated || rttSeconds == null)) {
            rttSeconds =
                _statDouble(values, 'currentRoundTripTime') ??
                _statDouble(values, 'totalRoundTripTime') ??
                rttSeconds;
            bitrateBps =
                _statDouble(values, 'availableOutgoingBitrate') ??
                _statDouble(values, 'availableIncomingBitrate') ??
                bitrateBps;
          }
        } else if (report.type == 'inbound-rtp') {
          packetsLost += _statInt(values, 'packetsLost');
          packetsReceived += _statInt(values, 'packetsReceived');
        }
      }

      final rttMs = rttSeconds == null ? 0 : (rttSeconds * 1000).round();
      final totalPackets = packetsLost + packetsReceived;
      final lossPercent = totalPackets <= 0
          ? 0
          : ((packetsLost * 100) / totalPackets).round().clamp(0, 100).toInt();
      final bitrateKbps = bitrateBps == null ? 0 : (bitrateBps / 1000).round();
      final quality = _qualityFromStats(
        rttMs: rttMs,
        lossPercent: lossPercent,
        bitrateKbps: bitrateKbps,
        video: _snapshot.isVideo,
      );

      _emit(
        _snapshot.copyWith(
          networkQuality: quality,
          networkRttMs: rttMs,
          networkLossPercent: lossPercent,
          networkBitrateKbps: bitrateKbps,
        ),
      );
    } catch (e) {
      debugPrint('call stats failed: $e');
    }
  }

  double? _statDouble(Map<dynamic, dynamic> values, String key) {
    final value = values[key];
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }

  int _statInt(Map<dynamic, dynamic> values, String key) {
    final value = values[key];
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  CallNetworkQuality _qualityFromStats({
    required int rttMs,
    required int lossPercent,
    required int bitrateKbps,
    required bool video,
  }) {
    if (rttMs <= 0 && lossPercent <= 0 && bitrateKbps <= 0) {
      return CallNetworkQuality.unknown;
    }
    if (lossPercent >= 12 ||
        rttMs >= 700 ||
        (video && bitrateKbps > 0 && bitrateKbps < 150)) {
      return CallNetworkQuality.poor;
    }
    if (lossPercent >= 5 ||
        rttMs >= 350 ||
        (video && bitrateKbps > 0 && bitrateKbps < 350)) {
      return CallNetworkQuality.weak;
    }
    if (lossPercent >= 2 || rttMs >= 180) {
      return CallNetworkQuality.good;
    }
    return CallNetworkQuality.excellent;
  }

  void _setError(String msg) {
    _emit(_snapshot.copyWith(errorText: msg));
  }

  /// Установить «входящий» снапшот (когда пришёл WS event `incoming_call`,
  /// но пользователь ещё не открыл экран приёма).
  void setIncoming({
    required String callId,
    required String peerId,
    required String peerName,
    String? peerAvatar,
    required bool video,
  }) {
    _emit(
      CallSnapshot(
        state: CallState.incoming,
        callId: callId,
        peerId: peerId,
        peerName: peerName,
        peerAvatar: peerAvatar,
        isVideo: video,
      ),
    );
  }

  void clearIncoming() {
    if (_snapshot.state == CallState.incoming) {
      _emit(const CallSnapshot(state: CallState.idle));
    }
  }

  Future<void> handleCallHandledElsewhere(String callId) async {
    final cleanCallId = callId.trim();
    if (cleanCallId.isEmpty || _snapshot.callId != cleanCallId) return;
    if (_snapshot.state == CallState.active) return;
    if (_snapshot.state == CallState.incoming) {
      clearIncoming();
      return;
    }
    if (_snapshot.state != CallState.idle &&
        _snapshot.state != CallState.ended) {
      await end(notifyPeer: false);
    }
  }
}
