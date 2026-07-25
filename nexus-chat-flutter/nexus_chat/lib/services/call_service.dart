import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'secure_storage_service.dart';

enum CallState {
  idle,
  outgoing, // мы инициатор, ждём accept
  incoming, // нам звонят
  connecting, // ICE/SDP exchange
  active, // соединение установлено
  ended,
}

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
    );
  }
}

/// Singleton: отвечает за один (1) активный звонок одновременно — это нормально
/// для мобильных мессенджеров. Внутри держит PeerConnection, signaling WS,
/// локальный/удалённый MediaStream и широковещает [CallSnapshot] в [stream].
class CallService {
  CallService._();
  static final CallService instance = CallService._();

  // Дефолт на случай, если бэк не доступен в момент звонка. Без TURN
  // звонок отвалится за симметричным NAT, но хотя бы попытается.
  static const Map<String, dynamic> _fallbackIceServers = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
  };

  // Кэшируем выданный конфиг до истечения TTL, чтобы не дёргать бэк
  // на каждый звонок и не тратить трафик в роуминге.
  Map<String, dynamic>? _iceCache;
  DateTime? _iceCacheExpires;

  Future<Map<String, dynamic>> _fetchIceServers() async {
    final now = DateTime.now();
    if (_iceCache != null &&
        _iceCacheExpires != null &&
        _iceCacheExpires!.isAfter(now)) {
      return _iceCache!;
    }
    try {
      final r = await ApiClient.I.dio.get<dynamic>('/calls/ice-servers');
      if (r.statusCode == 200 && r.data is Map) {
        final m = (r.data as Map).cast<String, dynamic>();
        final ttl = (m['ttl'] as num?)?.toInt() ?? 3600;
        _iceCache = {'iceServers': m['iceServers']};
        // Обновим за минуту до фактического истечения.
        _iceCacheExpires = now.add(
          Duration(seconds: ttl > 60 ? ttl - 60 : ttl),
        );
        return _iceCache!;
      }
    } catch (e) {
      // Сеть может лежать прямо перед звонком — fallback'имся на STUN.
    }
    return _fallbackIceServers;
  }

  final _stateCtrl = StreamController<CallSnapshot>.broadcast();
  CallSnapshot _snapshot = const CallSnapshot(state: CallState.idle);

  Stream<CallSnapshot> get stream => _stateCtrl.stream;
  CallSnapshot get snapshot => _snapshot;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  WebSocketChannel? _signal;
  StreamSubscription? _signalSub;

  RTCVideoRenderer? localRenderer;
  RTCVideoRenderer? remoteRenderer;

  Timer? _ticker;
  Timer? _ringTimeoutTimer;
  DateTime? _connectedAt;

  /// Таймаут «без ответа» для исходящего звонка.
  static const Duration ringTimeout = Duration(seconds: 75);

  // Кэш ICE-кандидатов до получения remoteDescription
  final List<RTCIceCandidate> _pendingRemoteIce = [];

  void _emit(CallSnapshot s) {
    _snapshot = s;
    _stateCtrl.add(s);
  }

  // ─────────────────────────────────────────────
  // 🌐 Signaling
  // ─────────────────────────────────────────────
  Future<void> _openSignaling() async {
    final token = await SecureStorageService.getAccessToken();
    if (token == null) {
      throw Exception('Нет токена авторизации');
    }
    final base = ApiConfig.baseUrl
        .replaceFirst('https://', 'wss://')
        .replaceFirst('http://', 'ws://');
    final uri = Uri.parse('$base/calls/signal?token=$token');
    _signal = WebSocketChannel.connect(uri);
    _signalSub = _signal!.stream.listen(
      _onSignal,
      onError: (e) => debugPrint('❌ signaling error: $e'),
      onDone: () => debugPrint('⛓ signaling closed'),
    );
  }

  void _send(Map<String, dynamic> data) {
    final s = _signal;
    if (s == null) return;
    try {
      final payload = Map<String, dynamic>.from(data);
      payload['call_id'] ??= _snapshot.callId;
      s.sink.add(jsonEncode(payload));
    } catch (e) {
      debugPrint('❌ signal send: $e');
    }
  }

  bool _isForCurrentCall(Map data) {
    final incomingCallId = data['call_id']?.toString();
    final currentCallId = _snapshot.callId;
    return incomingCallId == null ||
        incomingCallId.isEmpty ||
        currentCallId == null ||
        incomingCallId == currentCallId;
  }

  Future<void> _onSignal(dynamic raw) async {
    try {
      final data = (raw is String) ? jsonDecode(raw) : raw;
      if (data is! Map) return;
      if (!_isForCurrentCall(data)) return;
      final event = data['event']?.toString() ?? '';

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
  Future<RTCPeerConnection> _createPeerConnection() async {
    final ice = await _fetchIceServers();
    final pc = await createPeerConnection(ice);

    pc.onIceCandidate = (cand) {
      if (cand.candidate == null) return;
      _send({
        'event': 'ice',
        'to': _snapshot.peerId,
        'candidate': cand.toMap(),
      });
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

    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
        remoteRenderer?.srcObject = _remoteStream;
        _emit(_snapshot);
      }
    };

    return pc;
  }

  Future<void> _setupLocalMedia({required bool video}) async {
    final mediaConstraints = <String, dynamic>{
      'audio': true,
      'video': video
          ? {
              'facingMode': _snapshot.isFrontCamera ? 'user' : 'environment',
              'width': {'ideal': 1280},
              'height': {'ideal': 720},
              'frameRate': {'ideal': 30},
            }
          : false,
    };
    _localStream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
    localRenderer?.srcObject = _localStream;

    for (final track in _localStream!.getTracks()) {
      await _pc!.addTrack(track, _localStream!);
    }
  }

  // ─────────────────────────────────────────────
  // 📞 Public API
  // ─────────────────────────────────────────────
  Future<void> initRenderers() async {
    localRenderer ??= RTCVideoRenderer();
    remoteRenderer ??= RTCVideoRenderer();
    await localRenderer!.initialize();
    await remoteRenderer!.initialize();
  }

  Future<bool> _ensurePermissions({required bool video}) async {
    final list = <Permission>[Permission.microphone];
    if (video) list.add(Permission.camera);
    final results = await list.request();
    return results.values.every((s) => s.isGranted);
  }

  /// Инициатор звонка — создаёт offer, ждёт answer.
  Future<void> startCall({
    String? callId,
    required String peerId,
    required String peerName,
    String? peerAvatar,
    required bool video,
  }) async {
    if (_snapshot.state != CallState.idle &&
        _snapshot.state != CallState.ended) {
      throw Exception('Уже идёт другой звонок');
    }
    final ok = await _ensurePermissions(video: video);
    if (!ok) {
      _setError(
        video
            ? 'Нужны разрешения на камеру и микрофон'
            : 'Нужно разрешение на микрофон',
      );
      return;
    }

    _emit(
      CallSnapshot(
        state: CallState.outgoing,
        callId: callId,
        peerId: peerId,
        peerName: peerName,
        peerAvatar: peerAvatar,
        isVideo: video,
      ),
    );

    await initRenderers();
    await _openSignaling();
    _pc = await _createPeerConnection();
    await _setupLocalMedia(video: video);

    final offer = await _pc!.createOffer({
      'offerToReceiveAudio': 1,
      'offerToReceiveVideo': video ? 1 : 0,
    });
    await _pc!.setLocalDescription(offer);

    _send({
      'event': 'offer',
      'to': peerId,
      'call_id': callId,
      'sdp': offer.sdp,
      'type': offer.type,
      'video': video,
    });
    _emit(_snapshot.copyWith(state: CallState.connecting));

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
    final ok = await _ensurePermissions(video: video);
    if (!ok) {
      _setError(
        video
            ? 'Нужны разрешения на камеру и микрофон'
            : 'Нужно разрешение на микрофон',
      );
      return;
    }

    _emit(
      CallSnapshot(
        state: CallState.connecting,
        callId: callId,
        peerId: peerId,
        peerName: peerName,
        peerAvatar: peerAvatar,
        isVideo: video,
      ),
    );

    await initRenderers();
    await _openSignaling();
    _pc = await _createPeerConnection();
    await _setupLocalMedia(video: video);

    await _pc!.setRemoteDescription(
      RTCSessionDescription(
        offerSdp['sdp'] as String?,
        offerSdp['type'] as String?,
      ),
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

    final answer = await _pc!.createAnswer();
    await _pc!.setLocalDescription(answer);

    _send({
      'event': 'answer',
      'to': peerId,
      'call_id': callId,
      'sdp': answer.sdp,
      'type': answer.type,
    });
  }

  /// Отклонить входящий — посылается peer'у через signaling.
  Future<void> rejectIncoming({required String peerId, String? callId}) async {
    await _openSignaling();
    _send({
      'event': 'reject',
      'to': peerId,
      'call_id': callId ?? _snapshot.callId,
    });
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await _signal?.sink.close();
    _signal = null;
    _emit(const CallSnapshot(state: CallState.idle));
  }

  Future<void> end({bool notifyPeer = true}) async {
    if (notifyPeer && _snapshot.peerId != null) {
      _send({
        'event': 'hangup',
        'to': _snapshot.peerId,
        'call_id': _snapshot.callId,
      });
    }
    _ticker?.cancel();
    _ticker = null;
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    _connectedAt = null;
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
    try {
      _localStream?.getTracks().forEach((t) => t.stop());
      await _localStream?.dispose();
    } catch (_) {}
    _localStream = null;
    try {
      await _remoteStream?.dispose();
    } catch (_) {}
    _remoteStream = null;
    localRenderer?.srcObject = null;
    remoteRenderer?.srcObject = null;
    try {
      await _signalSub?.cancel();
    } catch (_) {}
    _signalSub = null;
    try {
      await _signal?.sink.close();
    } catch (_) {}
    _signal = null;
    _pendingRemoteIce.clear();

    _emit(
      _snapshot.copyWith(state: CallState.ended, elapsed: _snapshot.elapsed),
    );
    // через секунду возвращаемся в idle, чтобы UI успел показать «Завершён»
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (_snapshot.state == CallState.ended) {
        _emit(const CallSnapshot(state: CallState.idle));
      }
    });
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
    final enabled = tracks.isNotEmpty ? tracks.first.enabled : true;
    for (final t in tracks) {
      t.enabled = !enabled;
    }
    _emit(_snapshot.copyWith(isCameraOff: enabled));
  }

  Future<void> switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
      _emit(_snapshot.copyWith(isFrontCamera: !_snapshot.isFrontCamera));
    } catch (e) {
      debugPrint('❌ switchCamera: $e');
    }
  }

  Future<void> toggleSpeaker() async {
    final next = !_snapshot.isSpeakerOn;
    try {
      await Helper.setSpeakerphoneOn(next);
      _emit(_snapshot.copyWith(isSpeakerOn: next));
    } catch (e) {
      debugPrint('❌ toggleSpeaker: $e');
    }
  }

  // ─────────────────────────────────────────────
  // 🛠 Internal handlers
  // ─────────────────────────────────────────────
  Future<void> _handleRemoteOffer(Map data) async {
    // Получаем offer, когда приняли incoming через accept().
    // Для caller'а offer не приходит.
    if (_pc == null) return;
    await _pc!.setRemoteDescription(
      RTCSessionDescription(data['sdp'] as String?, data['type'] as String?),
    );
    for (final c in _pendingRemoteIce) {
      try {
        await _pc!.addCandidate(c);
      } catch (_) {}
    }
    _pendingRemoteIce.clear();
  }

  Future<void> _handleRemoteAnswer(Map data) async {
    if (_pc == null) return;
    await _pc!.setRemoteDescription(
      RTCSessionDescription(data['sdp'] as String?, data['type'] as String?),
    );
    for (final c in _pendingRemoteIce) {
      try {
        await _pc!.addCandidate(c);
      } catch (_) {}
    }
    _pendingRemoteIce.clear();
  }

  Future<void> _handleRemoteIce(Map data) async {
    final c = data['candidate'];
    if (c is! Map) return;
    final cand = RTCIceCandidate(
      c['candidate'] as String?,
      c['sdpMid'] as String?,
      (c['sdpMLineIndex'] is num) ? (c['sdpMLineIndex'] as num).toInt() : null,
    );
    final desc = await _pc?.getRemoteDescription();
    if (desc == null) {
      _pendingRemoteIce.add(cand);
    } else {
      try {
        await _pc!.addCandidate(cand);
      } catch (_) {}
    }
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
    _emit(_snapshot.copyWith(state: CallState.active));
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
}
