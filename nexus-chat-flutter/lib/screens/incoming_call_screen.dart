import 'dart:async';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../services/api_client.dart';
import '../services/call_service.dart';
import '../services/native_call_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/avatar.dart';
import 'call_screen.dart';
import '../models/chat.dart';

/// Экран входящего звонка с пульсирующим аватаром.
/// Signaling держит [CallService]; экран только показывает UI и забирает setup
/// через backend, чтобы не создавать второй конкурирующий signal-сокет.
class IncomingCallScreen extends StatefulWidget {
  final String callId;
  final String peerId;
  final String peerName;
  final String? peerAvatar;
  final bool isVideo;
  final bool autoAccept;
  final Map<String, dynamic>? initialOffer;
  final List<Map<dynamic, dynamic>> initialRemoteIce;

  const IncomingCallScreen({
    super.key,
    required this.callId,
    required this.peerId,
    required this.peerName,
    this.peerAvatar,
    required this.isVideo,
    this.autoAccept = false,
    this.initialOffer,
    this.initialRemoteIce = const [],
  });

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen> {
  StreamSubscription<CallSnapshot>? _callSub;
  StreamSubscription<Map<String, dynamic>>? _nativeActionSub;
  Map? _bufferedOffer;
  final List<Map<dynamic, dynamic>> _bufferedIce = [];
  bool _accepting = false;
  bool _setupFetchedAfterOffer = false;
  bool _updateRequired = false;
  Timer? _ringTimer;
  bool _ringActive = false;

  @override
  void initState() {
    super.initState();
    _bufferedOffer = widget.initialOffer;
    _bufferedIce.addAll(widget.initialRemoteIce);
    _callSub = CallService.instance.stream.listen(_handleCallSnapshot);
    _nativeActionSub = NativeCallService.callActions.listen(
      _handleNativeCallAction,
    );
    if (!widget.autoAccept) {
      _startRingtone();
    }
    if (widget.autoAccept) {
      unawaited(_acceptAfterSystemAnswer());
    }
  }

  void _handleCallSnapshot(CallSnapshot snapshot) {
    if (!mounted || _accepting) return;
    if (snapshot.callId != widget.callId) return;
    if (snapshot.state == CallState.ended || snapshot.state == CallState.idle) {
      unawaited(_hangupByPeer());
    }
  }

  void _handleNativeCallAction(Map<String, dynamic> data) {
    if (!mounted) return;
    final incomingCallId = data['call_id']?.toString() ?? '';
    if (incomingCallId.isEmpty || incomingCallId != widget.callId) return;

    final action =
        data['action']?.toString() ?? data['call_action']?.toString() ?? '';
    if (action == 'answer' || action == 'reject' || action == 'hangup') {
      // Main owns the durable native-action handshake and the single WebRTC
      // handoff. This screen only stops its local repeating ring immediately;
      // invoking _accept/_reject here would race and duplicate signaling.
      _stopRingtone();
    }
  }

  void _startRingtone() {
    if (_ringActive) return;
    _ringActive = true;
    unawaited(NativeCallService.startCallRingtone());
    _playRingTick();
    _ringTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _playRingTick();
    });
  }

  void _playRingTick() {
    if (!_ringActive) return;
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 650), () {
        if (_ringActive) {
          unawaited(SystemSound.play(SystemSoundType.alert));
        }
      }),
    );
  }

  void _stopRingtone() {
    _ringActive = false;
    unawaited(NativeCallService.stopCallRingtone());
    _ringTimer?.cancel();
    _ringTimer = null;
  }

  Future<void> _acceptAfterSystemAnswer() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) await _accept();
  }

  Future<void> _accept() async {
    if (_accepting) return;
    setState(() => _accepting = true);
    _stopRingtone();
    HapticFeedback.lightImpact();

    await _fetchCallSetup();
    if (_updateRequired) {
      await _closeBecauseUpdateRequired();
      return;
    }

    // Ждём offer дольше: push может открыть приложение раньше, чем caller отправит SDP.
    final waited = DateTime.now();
    while (_bufferedOffer == null &&
        DateTime.now().difference(waited).inSeconds < 20) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await _fetchCallSetup();
      if (_updateRequired) {
        await _closeBecauseUpdateRequired();
        return;
      }
    }

    if (_bufferedOffer == null) {
      if (mounted) {
        _showSnackBar(
          tr(
            context,
            'Не дождались сигнала от звонящего',
            'No signal from caller',
          ),
        );
      }
      unawaited(
        NativeCallService.endSystemCall(widget.callId, reason: 'failed'),
      );
      await _close();
      return;
    }

    final offer = _bufferedOffer!;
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
        _showSnackBar(
          '${tr(context, 'Не удалось принять', 'Could not accept')}: $e',
        );
      }
      unawaited(
        NativeCallService.endSystemCall(widget.callId, reason: 'failed'),
      );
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

  Future<void> _fetchCallSetup() async {
    if (_bufferedOffer != null && _setupFetchedAfterOffer) return;
    try {
      final response = await ApiClient.I.dio.get<dynamic>(
        '/calls/${widget.callId}/setup',
      );
      final data = response.data;
      if (data is! Map) return;

      _bufferedOffer ??= _extractOfferFromSetup(data.cast<dynamic, dynamic>());
      final ice = _extractIceFromSetup(data.cast<dynamic, dynamic>());
      if (ice.isNotEmpty) {
        _bufferedIce.addAll(ice);
      }
      if (_bufferedOffer != null) {
        _setupFetchedAfterOffer = true;
      }
    } catch (e) {
      if (_isUpdateRequiredError(e)) {
        _updateRequired = true;
      }
    }
  }

  Map<String, dynamic>? _extractOfferFromSetup(Map data) {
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
        final offer = _extractOfferFromSetup(nested);
        if (offer != null) return offer;
      }
    }
    final signals = data['signals'] ?? data['events'] ?? data['items'];
    if (signals is List) {
      for (final item in signals.reversed) {
        if (item is Map) {
          final offer = _extractOfferFromSetup(item);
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
      'sdp': sdp.trim(),
      'type': type?.trim().isNotEmpty == true ? type : 'offer',
    };
  }

  List<Map<dynamic, dynamic>> _extractIceFromSetup(Map data) {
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
        result.addAll(_extractIceFromSetup(nested));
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

  Future<void> _closeBecauseUpdateRequired() async {
    if (mounted) {
      _showSnackBar(
        tr(
          context,
          'Обновите приложение, чтобы пользоваться звонками',
          'Update the app to use calls',
        ),
      );
    }
    await _close();
  }

  Future<void> _reject() async {
    _stopRingtone();
    HapticFeedback.mediumImpact();
    try {
      await CallService.instance.rejectIncoming(
        peerId: widget.peerId,
        callId: widget.callId,
      );
    } catch (_) {}
    unawaited(
      NativeCallService.endSystemCall(widget.callId, reason: 'declined'),
    );
    await _close();
  }

  Future<void> _hangupByPeer() async {
    _stopRingtone();
    unawaited(NativeCallService.endSystemCall(widget.callId));
    if (mounted) {
      _showSnackBar(tr(context, 'Звонящий отменил вызов', 'Caller canceled'));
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
    _stopRingtone();
    try {
      await _nativeActionSub?.cancel();
    } catch (_) {}
    try {
      await _callSub?.cancel();
    } catch (_) {}
    _nativeActionSub = null;
    _callSub = null;
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _stopRingtone();
    _callSub?.cancel();
    _nativeActionSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildAvatarBackground(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
              child: Column(
                children: [
                  const Spacer(flex: 2),
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      for (var i = 0; i < 2; i++)
                        Container(
                              width: 168.0 + i * 34,
                              height: 168.0 + i * 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(
                                    alpha: 0.13 - i * 0.045,
                                  ),
                                  width: 1,
                                ),
                              ),
                            )
                            .animate(
                              onPlay: (controller) => controller.repeat(),
                            )
                            .scaleXY(
                              duration: (1700 + i * 240).ms,
                              begin: 0.92,
                              end: 1.12,
                              curve: Curves.easeInOut,
                            )
                            .fadeIn(duration: 350.ms),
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
                              blurRadius: 32,
                              spreadRadius: -6,
                              offset: const Offset(0, 16),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Avatar(
                            url: widget.peerAvatar,
                            name: widget.peerName,
                            radius: 70,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 27),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      widget.peerName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        height: 1.12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.25,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildIncomingStatus(),
                  const Spacer(flex: 3),
                  _buildIncomingControls(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatarBackground() {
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
                      url: widget.peerAvatar,
                      name: widget.peerName,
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
                  const Color(0xFF040608).withValues(alpha: 0.86),
                ],
                stops: const [0, 0.48, 1],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIncomingStatus() {
    final label = widget.isVideo
        ? tr(context, 'Входящий видеозвонок', 'Incoming video call')
        : tr(context, 'Входящий аудиозвонок', 'Incoming audio call');
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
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
              const SizedBox(
                width: 7,
                height: 7,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFF34C759),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIncomingControls() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(34),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 13),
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
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _RingButton(
                icon: CupertinoIcons.phone_down_fill,
                label: tr(context, 'Отклонить', 'Decline'),
                color: const Color(0xFFFF3B30),
                onTap: _accepting ? null : _reject,
              ),
              _RingButton(
                icon: widget.isVideo
                    ? CupertinoIcons.video_camera_solid
                    : CupertinoIcons.phone_fill,
                label: tr(context, 'Принять', 'Accept'),
                color: const Color(0xFF34C759),
                busy: _accepting,
                onTap: _accepting ? null : _accept,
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
  final bool busy;
  final VoidCallback? onTap;

  const _RingButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: onTap == null && !busy ? 0.52 : 1,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Ink(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.alphaBlend(
                        Colors.white.withValues(alpha: 0.16),
                        color,
                      ),
                      color,
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.20),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.22),
                      blurRadius: 16,
                      spreadRadius: -5,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Center(
                  child: busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : Icon(icon, color: Colors.white, size: 28),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.76),
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
