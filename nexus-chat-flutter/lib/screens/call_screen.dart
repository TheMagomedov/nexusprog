import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:dio/dio.dart';

import '../models/chat.dart';
import '../services/api_client.dart';
import '../services/app_lock_service.dart';
import '../services/call_service.dart';
import '../services/native_call_service.dart';
import '../services/ringback_audio_service.dart';
import '../utils/locale_utils.dart';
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
  bool _ringbackActive = false;
  bool _localVideoIsPrimary = false;
  bool _secondaryVideoHidden = false;
  bool _callUiPinned = false;
  bool _acceptingIncoming = false;

  // ── Draggable PiP ──
  Offset _pipOffset = const Offset(0, 0); // относительно правого верхнего угла

  @override
  void initState() {
    super.initState();
    _pinCallUi();
    _bootstrap();
  }

  void _pinCallUi() {
    if (_callUiPinned) return;
    _callUiPinned = true;
    AppLockService.pushCallUiVisible();
  }

  void _unpinCallUi() {
    if (!_callUiPinned) return;
    _callUiPinned = false;
    AppLockService.popCallUiVisible();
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

  void _swapVideoWindows({
    required bool hasLocalVideo,
    required bool hasRemoteVideo,
  }) {
    if (!hasLocalVideo || !hasRemoteVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _localVideoIsPrimary = !_localVideoIsPrimary;
      _secondaryVideoHidden = false;
      _controlsVisible = true;
    });
    _scheduleHideControls();
  }

  void _toggleSecondaryVideo() {
    HapticFeedback.selectionClick();
    setState(() {
      _secondaryVideoHidden = !_secondaryVideoHidden;
      _controlsVisible = true;
    });
    _scheduleHideControls();
  }

  Future<void> _bootstrap() async {
    final svc = CallService.instance;
    try {
      await svc.initRenderers();
    } catch (e) {
      if (!mounted) return;
      _showSnackBar(
        '${tr(context, 'Не удалось открыть звонок', 'Could not open call')}: $e',
      );
      Navigator.pop(context);
      return;
    }
    _sub = svc.stream.listen((s) {
      if (!mounted) return;
      final wasActive = _snap.state == CallState.active;
      setState(() => _snap = s);
      _syncRingback(s);
      if (s.state == CallState.active && !wasActive) {
        _scheduleHideControls();
      }
      if (s.state == CallState.idle) {
        if (mounted && Navigator.canPop(context)) Navigator.pop(context);
      }
    });
    setState(() => _snap = svc.snapshot);
    _syncRingback(svc.snapshot);

    if (!widget.isIncoming) {
      try {
        await svc.startCall(
          callId: widget.callId,
          chatId: widget.chat.id,
          peerId: widget.peerId,
          peerName: widget.chat.name,
          peerAvatar: widget.chat.avatarUrl,
          video: widget.isVideo,
        );
      } catch (e) {
        if (mounted) {
          _showSnackBar(
            '${tr(context, 'Не удалось начать звонок', 'Could not start call')}: $e',
          );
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
    _stopRingback();
    final snapshot = CallService.instance.snapshot;
    final systemCallId = snapshot.callId ?? widget.callId;
    if (snapshot.state != CallState.idle && snapshot.state != CallState.ended) {
      unawaited(CallService.instance.end(notifyPeer: snapshot.callId != null));
    }
    if (systemCallId != null && systemCallId.isNotEmpty) {
      unawaited(NativeCallService.endSystemCall(systemCallId));
    }
    _unpinCallUi();
    super.dispose();
  }

  bool _shouldPlayRingback(CallSnapshot s) {
    return !widget.isIncoming &&
        (s.state == CallState.outgoing || s.state == CallState.connecting);
  }

  void _syncRingback(CallSnapshot s) {
    if (_shouldPlayRingback(s)) {
      _startRingback();
    } else {
      _stopRingback();
    }
  }

  void _startRingback() {
    if (_ringbackActive) return;
    _ringbackActive = true;
    unawaited(RingbackAudioService.instance.start());
  }

  void _stopRingback() {
    _ringbackActive = false;
    unawaited(RingbackAudioService.instance.stop());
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
        return tr(context, 'Звоним...', 'Calling...');
      case CallState.incoming:
        return widget.isVideo
            ? tr(context, 'Входящий видеозвонок', 'Incoming video call')
            : tr(context, 'Входящий звонок', 'Incoming call');
      case CallState.connecting:
        return widget.isIncoming
            ? tr(context, 'Подключаем звонок...', 'Connecting the call...')
            : tr(
                context,
                'Ждем ответа собеседника...',
                'Waiting for answer...',
              );
      case CallState.active:
        return _formatDuration(_snap.elapsed);
      case CallState.ended:
        return tr(context, 'Звонок завершен', 'Call ended');
      case CallState.idle:
        return '';
    }
  }

  String _networkLabel() {
    switch (_snap.networkQuality) {
      case CallNetworkQuality.excellent:
        return tr(context, 'Отличная сеть', 'Excellent network');
      case CallNetworkQuality.good:
        return tr(context, 'Хорошая сеть', 'Good network');
      case CallNetworkQuality.weak:
        return tr(context, 'Слабая сеть', 'Weak network');
      case CallNetworkQuality.poor:
        return tr(context, 'Плохая сеть', 'Poor network');
      case CallNetworkQuality.unknown:
        return tr(context, 'Проверяем сеть', 'Checking network');
    }
  }

  Color _networkColor() {
    switch (_snap.networkQuality) {
      case CallNetworkQuality.excellent:
        return const Color(0xFF22C55E);
      case CallNetworkQuality.good:
        return const Color(0xFF84CC16);
      case CallNetworkQuality.weak:
        return const Color(0xFFF59E0B);
      case CallNetworkQuality.poor:
        return const Color(0xFFEF4444);
      case CallNetworkQuality.unknown:
        return Colors.white70;
    }
  }

  bool get _isWaitingForConnection =>
      _snap.state == CallState.outgoing ||
      _snap.state == CallState.connecting ||
      _snap.state == CallState.incoming;

  Widget _buildStatusPill() {
    final label = _stateLabel();
    if (label.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.13),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isWaitingForConnection) ...[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.82),
                    fontSize: 14,
                    height: 1.15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNetworkPill() {
    if (_snap.state != CallState.active) return const SizedBox.shrink();
    final color = _networkColor();
    final detail = _snap.networkRttMs > 0 ? ' · ${_snap.networkRttMs} ms' : '';
    return Padding(
      padding: const EdgeInsets.only(top: 9),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '${_networkLabel()}$detail',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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
    final canSwapVideo = hasLocalVideo && hasRemoteVideo;
    final showLocalAsPrimary =
        hasLocalVideo && (_localVideoIsPrimary || !hasRemoteVideo);
    final showPrimaryVideo = showLocalAsPrimary || hasRemoteVideo;
    final showSecondaryVideo =
        canSwapVideo && !_secondaryVideoHidden && _initialized;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _onTapScreen,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Фон: удалённое видео либо градиент с аватаром ──
            if (showPrimaryVideo)
              RTCVideoView(
                showLocalAsPrimary ? svc.localRenderer! : svc.remoteRenderer!,
                mirror: showLocalAsPrimary && _snap.isFrontCamera,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              )
            else
              _buildBackgroundWithAvatar(),

            // ── Затемнение поверх видео ──
            if (showPrimaryVideo)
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

            // Один центр имени и статуса для аудиозвонка. Верхний дубль
            // намеренно не рисуем, чтобы экран выглядел как системный Call UI.
            if (!showPrimaryVideo)
              Align(
                alignment: const Alignment(0, -0.14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: _buildCenterAvatar(),
                ),
              ),

            // На видео имя и единственный статус живут поверх изображения.
            if (showPrimaryVideo)
              AnimatedSlide(
                duration: const Duration(milliseconds: 220),
                offset: _controlsVisible ? Offset.zero : const Offset(0, -1),
                curve: Curves.easeOut,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: _controlsVisible ? 1 : 0,
                  child: SafeArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                        child: _buildVideoHeader(),
                      ),
                    ),
                  ),
                ),
              ),

            // ── PiP с локальным видео — Draggable ──
            if (showSecondaryVideo)
              _DraggablePip(
                offset: _pipOffset,
                onMoved: (o) => setState(() => _pipOffset = o),
                onTap: () => _swapVideoWindows(
                  hasLocalVideo: hasLocalVideo,
                  hasRemoteVideo: hasRemoteVideo,
                ),
                child: _CallVideoPip(
                  renderer: showLocalAsPrimary
                      ? svc.remoteRenderer!
                      : svc.localRenderer!,
                  mirror: !showLocalAsPrimary && _snap.isFrontCamera,
                  label: showLocalAsPrimary
                      ? widget.chat.name
                      : tr(context, 'Вы', 'You'),
                  onHide: _toggleSecondaryVideo,
                ),
              ),

            if (canSwapVideo && _secondaryVideoHidden)
              _HiddenPipButton(
                onTap: _toggleSecondaryVideo,
                label: tr(context, 'Показать окно', 'Show window'),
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
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                      child: _buildControls(canTogglePip: canSwapVideo),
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

  Widget _buildVideoHeader() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 310),
          padding: const EdgeInsets.fromLTRB(16, 11, 16, 10),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.24),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.13),
              width: 0.8,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.chat.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_isWaitingForConnection) ...[
                    const SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 7),
                  ],
                  Flexible(
                    child: Text(
                      _stateLabel(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.76),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
              _buildNetworkPill(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBackgroundWithAvatar() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF06080B) : const Color(0xFF0B1016),
      ),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: isDark ? 0.30 : 0.38,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 54, sigmaY: 54),
                child: Transform.scale(
                  scale: 2.6,
                  child: Center(
                    child: Avatar(
                      url: widget.chat.avatarUrl,
                      name: widget.chat.name,
                      radius: 112,
                    ),
                  ),
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF05070A).withValues(alpha: 0.54),
                  const Color(0xFF08101A).withValues(alpha: 0.44),
                  const Color(0xFF040608).withValues(alpha: 0.84),
                ],
                stops: const [0, 0.48, 1],
              ),
            ),
          ),
          Positioned(
            left: -120,
            right: -120,
            top: -180,
            child: Container(
              height: 430,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    Colors.white.withValues(alpha: isDark ? 0.075 : 0.11),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCenterAvatar() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.20),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.38),
                blurRadius: 34,
                spreadRadius: -6,
                offset: const Offset(0, 18),
              ),
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.06),
                blurRadius: 18,
                spreadRadius: 1,
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Avatar(
              url: widget.chat.avatarUrl,
              name: widget.chat.name,
              radius: 64,
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          widget.chat.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: 27,
            height: 1.12,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.25,
            shadows: [
              Shadow(
                color: Colors.black.withValues(alpha: 0.30),
                blurRadius: 12,
              ),
            ],
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        _buildStatusPill(),
        _buildNetworkPill(),
        if (_snap.errorText != null) ...[
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(
              _snap.errorText!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFFF9A92), fontSize: 13),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildControls({required bool canTogglePip}) {
    if (widget.isIncoming && _snap.state == CallState.incoming) {
      return _buildIncomingControls();
    }
    final isOutgoingRinging =
        !widget.isIncoming &&
        (_snap.state == CallState.outgoing ||
            _snap.state == CallState.connecting);
    if (isOutgoingRinging) {
      return _buildControlSurface(
        primary: [
          _CallButton(
            icon: CupertinoIcons.phone_down_fill,
            label: tr(context, 'Отменить', 'Cancel'),
            role: _CallButtonRole.destructive,
            big: true,
            onTap: _cancelCall,
          ),
        ],
      );
    }

    final primary = <Widget>[
      _CallButton(
        icon: _snap.isMuted
            ? CupertinoIcons.mic_slash_fill
            : CupertinoIcons.mic_fill,
        label: tr(context, 'Микрофон', 'Microphone'),
        role: _snap.isMuted ? _CallButtonRole.selected : _CallButtonRole.glass,
        onTap: () => CallService.instance.toggleMute(),
      ),
      _CallButton(
        icon: _snap.isSpeakerOn
            ? CupertinoIcons.speaker_3_fill
            : CupertinoIcons.speaker_1_fill,
        label: tr(context, 'Динамик', 'Speaker'),
        role: _snap.isSpeakerOn
            ? _CallButtonRole.selected
            : _CallButtonRole.glass,
        onTap: () => CallService.instance.toggleSpeaker(),
      ),
      if (_snap.isVideo)
        _CallButton(
          icon: _snap.isCameraOff
              ? Icons.videocam_off_rounded
              : CupertinoIcons.video_camera_solid,
          label: tr(context, 'Камера', 'Camera'),
          role: _snap.isCameraOff
              ? _CallButtonRole.selected
              : _CallButtonRole.glass,
          onTap: () => CallService.instance.toggleCamera(),
        )
      else
        _CallButton(
          icon: CupertinoIcons.video_camera_solid,
          label: tr(context, 'Видео', 'Video'),
          role: _CallButtonRole.glass,
          onTap: _enableVideo,
        ),
      _CallButton(
        icon: CupertinoIcons.phone_down_fill,
        label: tr(context, 'Завершить', 'End'),
        role: _CallButtonRole.destructive,
        big: true,
        onTap: _endCall,
      ),
    ];

    final secondary = _snap.isVideo
        ? <Widget>[
            _CallButton(
              icon: CupertinoIcons.camera_rotate_fill,
              label: tr(context, 'Сменить', 'Switch'),
              role: _CallButtonRole.glass,
              dense: true,
              onTap: () => CallService.instance.switchCamera(),
            ),
            if (canTogglePip)
              _CallButton(
                icon: CupertinoIcons.rectangle_on_rectangle,
                label: _secondaryVideoHidden
                    ? tr(context, 'Показать', 'Show')
                    : tr(context, 'Скрыть', 'Hide'),
                role: _secondaryVideoHidden
                    ? _CallButtonRole.selected
                    : _CallButtonRole.glass,
                dense: true,
                onTap: _toggleSecondaryVideo,
              ),
          ]
        : const <Widget>[];

    return _buildControlSurface(primary: primary, secondary: secondary);
  }

  Widget _buildIncomingControls() {
    return _buildControlSurface(
      primary: [
        _CallButton(
          icon: CupertinoIcons.phone_down_fill,
          label: tr(context, 'Отклонить', 'Decline'),
          role: _CallButtonRole.destructive,
          big: true,
          onTap: _rejectCall,
        ),
        _CallButton(
          icon: CupertinoIcons.phone_fill,
          label: tr(context, 'Принять', 'Accept'),
          role: _CallButtonRole.positive,
          big: true,
          onTap: _acceptCall,
        ),
      ],
    );
  }

  Widget _buildControlSurface({
    required List<Widget> primary,
    List<Widget> secondary = const [],
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(34),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(12, secondary.isEmpty ? 13 : 11, 12, 12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(34),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.13),
              width: 0.8,
            ),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: 0.10),
                Colors.black.withValues(alpha: 0.26),
              ],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 340;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (secondary.isNotEmpty) ...[
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: compact ? 8 : 12,
                      runSpacing: 8,
                      children: secondary,
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: 44,
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Wrap(
                    alignment: WrapAlignment.center,
                    runAlignment: WrapAlignment.center,
                    spacing: compact ? 4 : 8,
                    runSpacing: 8,
                    children: primary,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _endCall() async {
    HapticFeedback.lightImpact();
    _stopRingback();
    final callId = CallService.instance.snapshot.callId ?? widget.callId;
    await CallService.instance.end();
    if (callId != null && callId.isNotEmpty) {
      unawaited(NativeCallService.endSystemCall(callId));
    }
  }

  Future<void> _enableVideo() async {
    HapticFeedback.selectionClick();
    try {
      await CallService.instance.enableVideo();
      if (!mounted) return;
      setState(() {
        _controlsVisible = true;
        _localVideoIsPrimary = true;
        _secondaryVideoHidden = false;
      });
      _scheduleHideControls();
    } catch (e) {
      if (!mounted) return;
      _showSnackBar(
        '${tr(context, 'Не удалось включить видео', 'Could not enable video')}: $e',
      );
    }
  }

  Future<void> _cancelCall() async {
    HapticFeedback.mediumImpact();
    _stopRingback();
    final callId = CallService.instance.snapshot.callId ?? widget.callId;
    await CallService.instance.end();
    if (callId != null && callId.isNotEmpty) {
      unawaited(NativeCallService.endSystemCall(callId));
    }
  }

  Future<void> _rejectCall() async {
    HapticFeedback.mediumImpact();
    final callId = CallService.instance.snapshot.callId ?? widget.callId;
    final pid = CallService.instance.snapshot.peerId ?? widget.peerId;
    await CallService.instance.rejectIncoming(peerId: pid, callId: callId);
    if (callId != null && callId.isNotEmpty) {
      unawaited(NativeCallService.endSystemCall(callId, reason: 'declined'));
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _acceptCall() async {
    if (_acceptingIncoming) return;
    HapticFeedback.lightImpact();
    setState(() => _acceptingIncoming = true);
    final callId = CallService.instance.snapshot.callId ?? widget.callId;
    final peerId = CallService.instance.snapshot.peerId ?? widget.peerId;
    final peerName = CallService.instance.snapshot.peerName ?? widget.chat.name;
    final peerAvatar =
        CallService.instance.snapshot.peerAvatar ?? widget.chat.avatarUrl;
    if (callId == null || callId.isEmpty || peerId.isEmpty) {
      if (mounted) {
        _showSnackBar(
          tr(context, 'Не удалось открыть звонок', 'Could not open call'),
        );
        setState(() => _acceptingIncoming = false);
      }
      return;
    }

    final setup = await _waitIncomingSetup(callId);
    if (!mounted) return;
    if (setup == null) {
      _showSnackBar(
        tr(
          context,
          'Не дождались сигнала от звонящего',
          'No signal from caller',
        ),
      );
      setState(() => _acceptingIncoming = false);
      return;
    }

    try {
      await CallService.instance.acceptIncoming(
        callId: callId,
        peerId: peerId,
        peerName: peerName,
        peerAvatar: peerAvatar,
        video: widget.isVideo,
        offerSdp: setup.offer,
        initialRemoteIce: setup.ice,
      );
      if (mounted) setState(() => _acceptingIncoming = false);
    } catch (e) {
      if (mounted) {
        _showSnackBar(
          '${tr(context, 'Не удалось принять', 'Could not accept')}: $e',
        );
        setState(() => _acceptingIncoming = false);
      }
    }
  }

  Future<_IncomingCallSetup?> _waitIncomingSetup(String callId) async {
    final startedAt = DateTime.now();
    while (DateTime.now().difference(startedAt).inSeconds < 20) {
      final setup = await _fetchIncomingSetup(callId);
      if (setup?.offer['sdp']?.toString().trim().isNotEmpty == true) {
        return setup;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return null;
  }

  Future<_IncomingCallSetup?> _fetchIncomingSetup(String callId) async {
    try {
      final response = await ApiClient.I.dio.get<dynamic>(
        '/calls/$callId/setup',
      );
      final data = response.data;
      if (data is! Map) return null;
      final offer = _extractOffer(data.cast<dynamic, dynamic>());
      if (offer == null) return null;
      final ice = _extractIce(data.cast<dynamic, dynamic>());
      return _IncomingCallSetup(offer: offer, ice: ice);
    } on DioException catch (e) {
      if (_isUpdateRequiredError(e)) {
        if (mounted) {
          _showSnackBar(
            tr(
              context,
              'Обновите приложение, чтобы пользоваться звонками',
              'Update the app to use calls',
            ),
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _extractOffer(Map data) {
    final direct = _offerFromMap(data);
    if (direct != null) return direct;
    for (final key in const [
      'call',
      'setup',
      'payload',
      'data',
      'signal',
      'latest_signal',
    ]) {
      final nested = data[key];
      if (nested is Map) {
        final offer = _extractOffer(nested);
        if (offer != null) return offer;
      }
    }
    final signals = data['signals'] ?? data['events'] ?? data['items'];
    if (signals is List) {
      for (final item in signals.reversed) {
        if (item is Map) {
          final offer = _extractOffer(item);
          if (offer != null) return offer;
        }
      }
    }
    return null;
  }

  Map<String, dynamic>? _offerFromMap(Map data) {
    for (final key in const [
      'offer',
      'caller_offer',
      'latest_offer',
      'remote_offer',
    ]) {
      final nested = data[key];
      if (nested is Map && nested['sdp'] != null) {
        final sdp = nested['sdp']?.toString().trim() ?? '';
        if (sdp.isEmpty) continue;
        return <String, dynamic>{
          ...nested.map((key, value) => MapEntry(key.toString(), value)),
          'sdp': sdp,
          'type': nested['type']?.toString().trim().isNotEmpty == true
              ? nested['type']?.toString()
              : 'offer',
        };
      }
      if (nested is String && nested.trim().isNotEmpty) {
        return <String, dynamic>{'sdp': nested.trim(), 'type': 'offer'};
      }
    }

    final event = (data['event'] ?? data['type'] ?? data['action'])
        ?.toString()
        .toLowerCase();
    final sdp = data['offer_sdp']?.toString().trim().isNotEmpty == true
        ? data['offer_sdp']?.toString()
        : data['sdp']?.toString();
    if (sdp == null || sdp.trim().isEmpty) return null;
    if (event != null &&
        event.isNotEmpty &&
        !event.contains('offer') &&
        event != 'incoming_call') {
      return null;
    }
    final type = data['offer_type']?.toString().trim().isNotEmpty == true
        ? data['offer_type']?.toString()
        : data['sdp_type']?.toString();
    return <String, dynamic>{
      'sdp': sdp,
      'type': type?.trim().isNotEmpty == true ? type : 'offer',
    };
  }

  List<Map<dynamic, dynamic>> _extractIce(Map data) {
    final result = <Map<dynamic, dynamic>>[];
    void collect(Object? value) {
      if (value is List) {
        for (final item in value) {
          collect(item);
        }
        return;
      }
      if (value is Map) {
        final hasCandidate =
            value['candidate'] != null ||
            value['sdpMid'] != null ||
            value['sdpMLineIndex'] != null;
        if (hasCandidate) {
          result.add(Map<dynamic, dynamic>.from(value));
          return;
        }
        for (final key in const [
          'ice',
          'candidates',
          'ice_candidates',
          'remote_ice',
          'items',
        ]) {
          collect(value[key]);
        }
      }
    }

    collect(data['ice']);
    collect(data['candidates']);
    collect(data['ice_candidates']);
    collect(data['remote_ice']);
    for (final key in const ['call', 'setup', 'payload', 'data']) {
      final nested = data[key];
      if (nested is Map) {
        result.addAll(_extractIce(nested));
      }
    }
    return result;
  }

  bool _isUpdateRequiredError(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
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
    }
    return error.toString().toLowerCase().contains('update_required');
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
}

class _IncomingCallSetup {
  const _IncomingCallSetup({required this.offer, required this.ice});

  final Map<String, dynamic> offer;
  final List<Map<dynamic, dynamic>> ice;
}

class _CallVideoPip extends StatelessWidget {
  final RTCVideoRenderer renderer;
  final bool mirror;
  final String label;
  final VoidCallback onHide;

  const _CallVideoPip({
    required this.renderer,
    required this.mirror,
    required this.label,
    required this.onHide,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: 108,
        height: 156,
        decoration: BoxDecoration(
          color: Colors.black,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.25),
            width: 0.8,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.40),
              blurRadius: 22,
              spreadRadius: -4,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            RTCVideoView(
              renderer,
              mirror: mirror,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x66000000),
                    Color(0x00000000),
                    Color(0x00000000),
                    Color(0x99000000),
                  ],
                  stops: [0, 0.25, 0.6, 1],
                ),
              ),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: ClipOval(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.25),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onHide,
                      child: const SizedBox(
                        width: 30,
                        height: 30,
                        child: Icon(
                          CupertinoIcons.eye_slash_fill,
                          color: Colors.white,
                          size: 15,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 9,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(blurRadius: 4, color: Colors.black)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HiddenPipButton extends StatelessWidget {
  final VoidCallback onTap;
  final String label;

  const _HiddenPipButton({required this.onTap, required this.label});

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top + 88;
    return Positioned(
      top: top,
      right: 16,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Material(
            color: Colors.black.withValues(alpha: 0.25),
            child: InkWell(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.13),
                    width: 0.8,
                  ),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.rectangle_on_rectangle,
                      color: Colors.white,
                      size: 17,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      label,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.84),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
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
  final VoidCallback? onTap;

  const _DraggablePip({
    required this.child,
    required this.offset,
    required this.onMoved,
    this.onTap,
  });

  @override
  State<_DraggablePip> createState() => _DraggablePipState();
}

class _DraggablePipState extends State<_DraggablePip> {
  static const _pipW = 108.0;
  static const _pipH = 156.0;
  static const _topMin = 80.0; // под app bar
  static const _bottomMin = 210.0; // над двухрядными видео-контролами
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
        onTap: widget.onTap,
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

enum _CallButtonRole { glass, selected, destructive, positive }

class _CallButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final _CallButtonRole role;
  final bool big;
  final bool dense;
  final VoidCallback onTap;

  const _CallButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.role = _CallButtonRole.glass,
    this.big = false,
    this.dense = false,
  });

  @override
  State<_CallButton> createState() => _CallButtonState();
}

class _CallButtonState extends State<_CallButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 360;
    final size = widget.dense
        ? (compact ? 42.0 : 46.0)
        : widget.big
        ? (compact ? 58.0 : 62.0)
        : (compact ? 50.0 : 54.0);
    final width = widget.dense
        ? (compact ? 58.0 : 64.0)
        : widget.big
        ? (compact ? 74.0 : 82.0)
        : (compact ? 64.0 : 72.0);
    final selected = widget.role == _CallButtonRole.selected;
    final destructive = widget.role == _CallButtonRole.destructive;
    final positive = widget.role == _CallButtonRole.positive;
    final glass = widget.role == _CallButtonRole.glass;
    final foreground = selected ? const Color(0xFF17181C) : Colors.white;
    final solidColor = destructive
        ? const Color(0xFFFF3B30)
        : positive
        ? const Color(0xFF34C759)
        : selected
        ? const Color(0xFFF2F2F7)
        : Colors.white;
    final topColor = glass
        ? Colors.white.withValues(alpha: 0.17)
        : Color.alphaBlend(Colors.white.withValues(alpha: 0.16), solidColor);
    final bottomColor = glass
        ? Colors.white.withValues(alpha: 0.075)
        : solidColor.withValues(alpha: 0.96);
    final borderColor = Colors.white.withValues(
      alpha: selected
          ? 0.72
          : glass
          ? 0.14
          : 0.20,
    );
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: (_) => setState(() => _pressed = false),
            onTap: widget.onTap,
            child: AnimatedScale(
              scale: _pressed ? 0.92 : 1,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
              child: ClipOval(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [topColor, bottomColor, bottomColor],
                        stops: const [0, 0.34, 1],
                      ),
                      border: Border.all(color: borderColor, width: 0.8),
                      boxShadow: [
                        BoxShadow(
                          color: (glass ? Colors.black : solidColor).withValues(
                            alpha: glass ? 0.18 : 0.22,
                          ),
                          blurRadius: glass ? 12 : 16,
                          spreadRadius: -5,
                          offset: const Offset(0, 7),
                        ),
                      ],
                    ),
                    child: Icon(
                      widget.icon,
                      color: foreground,
                      size: size * (widget.dense ? 0.40 : 0.43),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.76),
              fontSize: widget.dense
                  ? 9.5
                  : compact
                  ? 9.5
                  : 10.5,
              height: 1.05,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
