import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../models/chat.dart';
import '../services/call_service.dart';
import '../widgets/avatar.dart';

class CallScreen extends StatefulWidget {
  final Chat chat;
  final bool isVideo;

  /// Если задан — это входящий звонок: внутри ничего не инициирует, только
  /// слушает state и рисует UI. Принять/отклонить — снаружи.
  final bool isIncoming;

  /// Чтобы не звонить себе самому — peerId передаётся явно (для personal чата
  /// это собеседник, для группового мы пока не поддерживаем — UI всё равно сработает).
  final String peerId;
  final String? callId;

  const CallScreen({
    super.key,
    required this.chat,
    required this.peerId,
    required this.isVideo,
    this.callId,
    this.isIncoming = false,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  StreamSubscription<CallSnapshot>? _sub;
  CallSnapshot _snap = const CallSnapshot(state: CallState.idle);
  bool _initialized = false;

  // ── Авто-скрытие контролов в видео-режиме ──
  bool _controlsVisible = true;
  Timer? _controlsHideTimer;

  // ── Draggable PiP ──
  Offset _pipOffset = const Offset(0, 0); // относительно правого верхнего угла

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  void _scheduleHideControls() {
    _controlsHideTimer?.cancel();
    if (_snap.state != CallState.active || !_snap.isVideo) return;
    _controlsHideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _onTapScreen() {
    if (_snap.state != CallState.active || !_snap.isVideo) return;
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHideControls();
  }

  Future<void> _bootstrap() async {
    final svc = CallService.instance;
    await svc.initRenderers();
    _sub = svc.stream.listen((s) {
      if (!mounted) return;
      final wasActive = _snap.state == CallState.active;
      setState(() => _snap = s);
      if (s.state == CallState.active && !wasActive) {
        _scheduleHideControls();
      }
      if (s.state == CallState.idle) {
        if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      }
    });
    setState(() => _snap = svc.snapshot);

    if (!widget.isIncoming) {
      try {
        await svc.startCall(
          callId: widget.callId,
          peerId: widget.peerId,
          peerName: widget.chat.name,
          peerAvatar: widget.chat.avatarUrl,
          video: widget.isVideo,
        );
      } catch (e) {
        if (mounted) {
          _showSnackBar('Не удалось начать звонок: $e');
          Navigator.pop(context);
        }
      }
    }
    _initialized = true;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _controlsHideTimer?.cancel();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String _stateLabel() {
    switch (_snap.state) {
      case CallState.outgoing:
        return 'Вызов...';
      case CallState.incoming:
        return widget.isVideo ? 'Входящий видеозвонок' : 'Входящий звонок';
      case CallState.connecting:
        return 'Соединение...';
      case CallState.active:
        return _formatDuration(_snap.elapsed);
      case CallState.ended:
        return 'Звонок завершён';
      case CallState.idle:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = CallService.instance;
    final hasRemoteVideo =
        svc.remoteRenderer?.srcObject != null && _snap.isVideo;
    final hasLocalVideo =
        svc.localRenderer?.srcObject != null &&
        _snap.isVideo &&
        !_snap.isCameraOff;
    final isActive = _snap.state == CallState.active;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _onTapScreen,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Фон: удалённое видео либо градиент с аватаром ──
            if (hasRemoteVideo)
              RTCVideoView(
                svc.remoteRenderer!,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else
              _buildBackgroundWithAvatar(),

            // ── Затемнение поверх видео ──
            if (hasRemoteVideo)
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x80000000),
                      Color(0x00000000),
                      Color(0x00000000),
                      Color(0x99000000),
                    ],
                    stops: [0, 0.25, 0.6, 1],
                  ),
                ),
              ),

            // ── Аватар по центру, если нет видео ──
            if (!hasRemoteVideo) Center(child: _buildCenterAvatar()),

            // ── Top bar (анимированно прячется в видео-режиме) ──
            AnimatedSlide(
              duration: const Duration(milliseconds: 220),
              offset: _controlsVisible ? Offset.zero : const Offset(0, -1),
              curve: Curves.easeOut,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: _controlsVisible ? 1 : 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(
                            Icons.expand_more_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                          onPressed: _minimize,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.chat.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _stateLabel(),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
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

            // ── PiP с локальным видео — Draggable ──
            if (hasLocalVideo && _initialized)
              _DraggablePip(
                offset: _pipOffset,
                onMoved: (o) => setState(() => _pipOffset = o),
                child: _LocalVideoPip(svc: svc),
              ),

            // ── Bottom controls (анимированно прячутся) ──
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 220),
                offset: _controlsVisible ? Offset.zero : const Offset(0, 1),
                curve: Curves.easeOut,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: _controlsVisible ? 1 : 0,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      child: _buildControls(isActive),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackgroundWithAvatar() {
    return Container(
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
    );
  }

  Widget _buildCenterAvatar() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Avatar(url: widget.chat.avatarUrl, name: widget.chat.name, radius: 64),
        const SizedBox(height: 24),
        Text(
          widget.chat.name,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _stateLabel(),
          style: const TextStyle(color: Colors.white70, fontSize: 15),
        ),
        if (_snap.errorText != null) ...[
          const SizedBox(height: 8),
          Text(
            _snap.errorText!,
            style: TextStyle(color: Colors.red.shade300, fontSize: 13),
          ),
        ],
      ],
    );
  }

  Widget _buildControls(bool isActive) {
    if (widget.isIncoming && _snap.state == CallState.incoming) {
      return _buildIncomingControls();
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _CallButton(
          icon: _snap.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          label: _snap.isMuted ? 'Микрофон выкл' : 'Микрофон',
          color: _snap.isMuted ? Colors.red.shade400 : Colors.white24,
          onTap: () => CallService.instance.toggleMute(),
        ),
        if (_snap.isVideo) ...[
          _CallButton(
            icon: _snap.isCameraOff
                ? Icons.videocam_off_rounded
                : Icons.videocam_rounded,
            label: _snap.isCameraOff ? 'Камера выкл' : 'Камера',
            color: _snap.isCameraOff ? Colors.red.shade400 : Colors.white24,
            onTap: () => CallService.instance.toggleCamera(),
          ),
          _CallButton(
            icon: Icons.cameraswitch_rounded,
            label: 'Переключить',
            color: Colors.white24,
            onTap: () => CallService.instance.switchCamera(),
          ),
        ] else
          _CallButton(
            icon: _snap.isSpeakerOn
                ? Icons.volume_up_rounded
                : Icons.hearing_rounded,
            label: _snap.isSpeakerOn ? 'Динамик' : 'Через ухо',
            color: Colors.white24,
            onTap: () => CallService.instance.toggleSpeaker(),
          ),
        _CallButton(
          icon: Icons.call_end_rounded,
          label: 'Завершить',
          color: Colors.red.shade600,
          big: true,
          onTap: _endCall,
        ),
      ],
    );
  }

  Widget _buildIncomingControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _CallButton(
          icon: Icons.call_end_rounded,
          label: 'Отклонить',
          color: Colors.red.shade600,
          big: true,
          onTap: _rejectCall,
        ),
        _CallButton(
          icon: Icons.call_rounded,
          label: 'Принять',
          color: Colors.green.shade600,
          big: true,
          onTap: _acceptCall,
        ),
      ],
    );
  }

  Future<void> _endCall() async {
    HapticFeedback.lightImpact();
    await CallService.instance.end();
  }

  Future<void> _rejectCall() async {
    HapticFeedback.mediumImpact();
    final pid = CallService.instance.snapshot.peerId ?? widget.peerId;
    await CallService.instance.rejectIncoming(
      peerId: pid,
      callId: CallService.instance.snapshot.callId ?? widget.callId,
    );
    if (mounted) Navigator.pop(context);
  }

  Future<void> _acceptCall() async {
    HapticFeedback.lightImpact();
    // Принятие происходит снаружи (при показе экрана приёма мы передаём
    // параметры и offer). Здесь просто переключаем UI — фактический accept
    // должен был произойти до открытия CallScreen.
  }

  void _showSnackBar(String message) {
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

  void _minimize() => Navigator.pop(context);
}

class _LocalVideoPip extends StatelessWidget {
  final CallService svc;
  const _LocalVideoPip({required this.svc});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 108,
        height: 156,
        decoration: BoxDecoration(
          color: Colors.black,
          border: Border.all(color: Colors.white24),
          borderRadius: BorderRadius.circular(14),
        ),
        child: RTCVideoView(
          svc.localRenderer!,
          mirror: svc.snapshot.isFrontCamera,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
        ),
      ),
    );
  }
}

/// Перетаскиваемый Picture-in-Picture с привязкой к одному из 4 углов экрана.
/// Двойной тап сбрасывает позицию в правый верхний угол.
class _DraggablePip extends StatefulWidget {
  final Widget child;
  final Offset offset;
  final ValueChanged<Offset> onMoved;

  const _DraggablePip({
    required this.child,
    required this.offset,
    required this.onMoved,
  });

  @override
  State<_DraggablePip> createState() => _DraggablePipState();
}

class _DraggablePipState extends State<_DraggablePip> {
  static const _pipW = 108.0;
  static const _pipH = 156.0;
  static const _topMin = 80.0; // под app bar
  static const _bottomMin = 140.0; // над контролами
  static const _sidePad = 16.0;

  late Offset _drag = widget.offset;

  Offset _snapToCorner(Offset o, Size screen) {
    // Прилипаем к ближайшему углу.
    final cx = o.dx + _pipW / 2;
    final cy = o.dy + _pipH / 2;
    final right = cx > screen.width / 2;
    final bottom = cy > screen.height / 2;
    final dx = right ? screen.width - _pipW - _sidePad : _sidePad;
    final dy = bottom ? screen.height - _pipH - _bottomMin : _topMin;
    return Offset(dx, dy);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    // Стартовая позиция: правый верхний угол.
    if (_drag == Offset.zero) {
      _drag = Offset(screen.width - _pipW - _sidePad, _topMin);
    }
    return Positioned(
      left: _drag.dx,
      top: _drag.dy,
      child: GestureDetector(
        onPanUpdate: (d) {
          setState(() {
            _drag = Offset(
              (_drag.dx + d.delta.dx).clamp(
                _sidePad,
                screen.width - _pipW - _sidePad,
              ),
              (_drag.dy + d.delta.dy).clamp(
                _topMin,
                screen.height - _pipH - _bottomMin,
              ),
            );
          });
        },
        onPanEnd: (_) {
          final snapped = _snapToCorner(_drag, screen);
          setState(() => _drag = snapped);
          widget.onMoved(snapped);
        },
        onDoubleTap: () {
          final reset = Offset(screen.width - _pipW - _sidePad, _topMin);
          setState(() => _drag = reset);
          widget.onMoved(reset);
        },
        child: AnimatedScale(
          scale: 1,
          duration: const Duration(milliseconds: 180),
          child: widget.child,
        ),
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool big;
  final VoidCallback onTap;

  const _CallButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.big = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = big ? 70.0 : 56.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          elevation: big ? 6 : 0,
          shadowColor: color.withValues(alpha: 0.6),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, color: Colors.white, size: size * 0.45),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 11),
        ),
      ],
    );
  }
}
