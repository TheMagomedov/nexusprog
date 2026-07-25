import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../services/api_config.dart';
import '../services/call_service.dart';
import '../services/secure_storage_service.dart';
import '../widgets/avatar.dart';
import 'call_screen.dart';
import '../models/chat.dart';

/// Экран входящего звонка с пульсирующим аватаром.
/// Слушает signaling-сокет напрямую, чтобы поймать `offer` от инициатора
/// и передать его в [CallService.acceptIncoming] при принятии.
class IncomingCallScreen extends StatefulWidget {
  final String callId;
  final String peerId;
  final String peerName;
  final String? peerAvatar;
  final bool isVideo;
  final bool autoAccept;

  const IncomingCallScreen({
    super.key,
    required this.callId,
    required this.peerId,
    required this.peerName,
    this.peerAvatar,
    required this.isVideo,
    this.autoAccept = false,
  });

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen> {
  WebSocketChannel? _signal;
  StreamSubscription? _sub;
  Map? _bufferedOffer;
  final List<Map<dynamic, dynamic>> _bufferedIce = [];
  bool _accepting = false;

  @override
  void initState() {
    super.initState();
    _openSignaling();
    if (widget.autoAccept) {
      unawaited(_acceptAfterSystemAnswer());
    }
  }

  Future<void> _acceptAfterSystemAnswer() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (mounted) await _accept();
  }

  Future<void> _openSignaling() async {
    final token = await SecureStorageService.getAccessToken();
    if (token == null) return;
    final base = ApiConfig.baseUrl
        .replaceFirst('https://', 'wss://')
        .replaceFirst('http://', 'ws://');
    final uri = Uri.parse('$base/calls/signal?token=$token');
    _signal = WebSocketChannel.connect(uri);
    _sub = _signal!.stream.listen((raw) {
      try {
        final data = (raw is String) ? jsonDecode(raw) : raw;
        if (data is! Map) return;
        final incomingCallId = data['call_id']?.toString();
        if (incomingCallId != null &&
            incomingCallId.isNotEmpty &&
            incomingCallId != widget.callId) {
          return;
        }
        final event = data['event']?.toString() ?? '';
        if (event == 'offer') {
          _bufferedOffer = data;
        } else if (event == 'ice') {
          _bufferedIce.add(Map<dynamic, dynamic>.from(data));
        } else if (event == 'hangup') {
          _hangupByPeer();
        }
      } catch (_) {}
    });
  }

  Future<void> _accept() async {
    if (_accepting) return;
    setState(() => _accepting = true);
    HapticFeedback.lightImpact();

    // Ждём offer до 5 секунд (если ещё не пришёл)
    final waited = DateTime.now();
    while (_bufferedOffer == null &&
        DateTime.now().difference(waited).inSeconds < 5) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    if (_bufferedOffer == null) {
      if (mounted) {
        _showSnackBar('Не дождались сигнала от звонящего');
      }
      await _close();
      return;
    }

    final offer = _bufferedOffer!;
    // Закрываем локальный signaling — CallService откроет свой.
    await _sub?.cancel();
    await _signal?.sink.close();
    _signal = null;

    try {
      await CallService.instance.acceptIncoming(
        callId: widget.callId,
        peerId: widget.peerId,
        peerName: widget.peerName,
        peerAvatar: widget.peerAvatar,
        video: widget.isVideo,
        offerSdp: {'sdp': offer['sdp'], 'type': offer['type']},
        initialRemoteIce: List<Map<dynamic, dynamic>>.from(_bufferedIce),
      );
    } catch (e) {
      if (mounted) {
        _showSnackBar('Не удалось принять: $e');
      }
      await _close();
      return;
    }

    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen(
          chat: Chat(
            id: 'incoming_${widget.callId}',
            type: 'personal',
            name: widget.peerName,
            avatarUrl: widget.peerAvatar,
            participantIds: [widget.peerId],
          ),
          peerId: widget.peerId,
          isVideo: widget.isVideo,
          callId: widget.callId,
          isIncoming: true,
        ),
      ),
    );
  }

  Future<void> _reject() async {
    HapticFeedback.mediumImpact();
    try {
      await CallService.instance.rejectIncoming(
        peerId: widget.peerId,
        callId: widget.callId,
      );
    } catch (_) {}
    await _close();
  }

  Future<void> _hangupByPeer() async {
    if (mounted) {
      _showSnackBar('Звонящий отменил вызов');
    }
    await _close();
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _close() async {
    try {
      await _sub?.cancel();
    } catch (_) {}
    try {
      await _signal?.sink.close();
    } catch (_) {}
    _sub = null;
    _signal = null;
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _signal?.sink.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.indigo.shade900,
              Colors.purple.shade800,
              Colors.deepPurple.shade900,
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const Spacer(flex: 2),
              Text(
                widget.isVideo ? 'Видеозвонок' : 'Аудиозвонок',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 16,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 24),
              Stack(
                alignment: Alignment.center,
                children: [
                  // Пульсирующие кольца
                  for (var i = 0; i < 3; i++)
                    Container(
                          width: 180.0 + i * 40,
                          height: 180.0 + i * 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(
                                alpha: 0.18 - i * 0.05,
                              ),
                              width: 2,
                            ),
                          ),
                        )
                        .animate(onPlay: (c) => c.repeat())
                        .scaleXY(
                          duration: (1400 + i * 200).ms,
                          begin: 0.9,
                          end: 1.15,
                          curve: Curves.easeInOut,
                        )
                        .fadeIn(duration: 400.ms),
                  Avatar(
                    url: widget.peerAvatar,
                    name: widget.peerName,
                    radius: 80,
                  ),
                ],
              ),
              const SizedBox(height: 28),
              Text(
                widget.peerName,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Входящий звонок...',
                style: TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const Spacer(flex: 3),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 24,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _RingButton(
                      icon: Icons.call_end_rounded,
                      label: 'Отклонить',
                      color: Colors.red.shade600,
                      onTap: _accepting ? null : _reject,
                    ),
                    _RingButton(
                      icon: widget.isVideo
                          ? Icons.videocam_rounded
                          : Icons.call_rounded,
                      label: 'Принять',
                      color: Colors.green.shade600,
                      onTap: _accepting ? null : _accept,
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

class _RingButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _RingButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
              color: color,
              shape: const CircleBorder(),
              elevation: 8,
              shadowColor: color.withValues(alpha: 0.7),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 76,
                  height: 76,
                  child: Icon(icon, color: Colors.white, size: 32),
                ),
              ),
            )
            .animate(onPlay: (c) => c.repeat(reverse: true))
            .scaleXY(
              duration: 900.ms,
              begin: 1.0,
              end: 1.06,
              curve: Curves.easeInOut,
            ),
        const SizedBox(height: 10),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    );
  }
}
