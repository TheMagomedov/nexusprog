import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/chat.dart';
import '../services/app_lock_service.dart';
import '../services/group_call_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/avatar.dart';

class GroupCallScreen extends StatefulWidget {
  const GroupCallScreen({
    super.key,
    required this.chat,
    required this.video,
    required this.notify,
  });

  final Chat chat;
  final bool video;
  final bool notify;

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  final _service = const GroupCallService();
  final List<_ParticipantView> _participants = [];

  Room? _room;
  EventsListener<RoomEvent>? _listener;
  String _status = 'Подключение...';
  bool _connecting = true;
  bool _reconnecting = false;
  bool _ending = false;
  bool _micEnabled = true;
  bool _cameraEnabled = false;
  bool _speakerOn = true;
  CameraPosition _cameraPosition = CameraPosition.front;

  @override
  void initState() {
    super.initState();
    AppLockService.pushCallUiVisible();
    _cameraEnabled = widget.video;
    unawaited(_connect());
  }

  @override
  void dispose() {
    final room = _room;
    final listener = _listener;
    _room?.removeListener(_syncParticipants);
    unawaited(listener?.dispose());
    unawaited(room?.disconnect());
    unawaited(room?.dispose());
    AppLockService.popCallUiVisible();
    super.dispose();
  }

  Future<void> _connect() async {
    try {
      final ok = await _ensurePermissions();
      if (!ok) {
        throw Exception(
          widget.video
              ? 'Нужны разрешения на камеру и микрофон'
              : 'Нужно разрешение на микрофон',
        );
      }

      final token = await _service.createRoomToken(
        chatId: widget.chat.id,
        video: widget.video,
        notify: widget.notify,
      );

      E2EEOptions? e2eeOptions;
      if (token.e2eeKey.isNotEmpty) {
        final keyProvider = await BaseKeyProvider.create();
        await keyProvider.setKey(token.e2eeKey);
        e2eeOptions = E2EEOptions(keyProvider: keyProvider);
      }

      final room = Room(
        roomOptions: RoomOptions(
          adaptiveStream: true,
          dynacast: true,
          defaultAudioOutputOptions: const AudioOutputOptions(speakerOn: true),
          defaultCameraCaptureOptions: const CameraCaptureOptions(
            cameraPosition: CameraPosition.front,
            maxFrameRate: 30,
            params: VideoParametersPresets.h720_169,
          ),
          e2eeOptions: e2eeOptions,
        ),
      );
      final listener = room.createListener();
      _room = room;
      _listener = listener;
      room.addListener(_syncParticipants);
      _setupListeners(listener);

      await room.connect(
        token.url,
        token.token,
        connectOptions: const ConnectOptions(autoSubscribe: true),
      );
      await room.setSpeakerOn(true, forceSpeakerOutput: widget.video);
      await room.localParticipant?.setMicrophoneEnabled(true);
      if (widget.video) {
        await room.localParticipant?.setCameraEnabled(true);
      }

      if (!mounted) return;
      setState(() {
        _connecting = false;
        _reconnecting = false;
        _status = 'В звонке';
      });
      _syncParticipants();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _status = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _setupListeners(EventsListener<RoomEvent> listener) {
    listener
      ..on<RoomReconnectingEvent>((_) {
        if (!mounted) return;
        setState(() {
          _reconnecting = true;
          _status = 'Восстановление сети...';
        });
      })
      ..on<RoomReconnectedEvent>((_) {
        if (!mounted) return;
        setState(() {
          _reconnecting = false;
          _status = 'В звонке';
        });
      })
      ..on<RoomDisconnectedEvent>((_) {
        if (!mounted || _ending) return;
        setState(() {
          _status = 'Звонок завершен';
          _connecting = false;
        });
      })
      ..on<ParticipantEvent>((_) => _syncParticipants())
      ..on<LocalTrackPublishedEvent>((_) => _syncParticipants())
      ..on<LocalTrackUnpublishedEvent>((_) => _syncParticipants())
      ..on<TrackSubscribedEvent>((_) => _syncParticipants())
      ..on<TrackUnsubscribedEvent>((_) => _syncParticipants())
      ..on<TrackMutedEvent>((_) => _syncParticipants())
      ..on<TrackUnmutedEvent>((_) => _syncParticipants());
  }

  Future<bool> _ensurePermissions() async {
    final permissions = <Permission>[Permission.microphone];
    if (widget.video) permissions.add(Permission.camera);
    final result = await permissions.request();
    return result.values.every((status) => status.isGranted);
  }

  void _syncParticipants() {
    final room = _room;
    if (!mounted || room == null) return;
    final next = <_ParticipantView>[];
    final local = room.localParticipant;
    if (local != null) {
      next.add(_ParticipantView(participant: local, isLocal: true));
    }
    next.addAll(
      room.remoteParticipants.values.map(
        (participant) => _ParticipantView(participant: participant),
      ),
    );
    next.sort((a, b) {
      if (a.isLocal != b.isLocal) return a.isLocal ? -1 : 1;
      if (a.participant.isSpeaking != b.participant.isSpeaking) {
        return a.participant.isSpeaking ? -1 : 1;
      }
      return a.displayName.compareTo(b.displayName);
    });
    setState(() {
      _participants
        ..clear()
        ..addAll(next);
    });
  }

  Future<void> _toggleMic() async {
    final next = !_micEnabled;
    await HapticFeedback.selectionClick();
    await _room?.localParticipant?.setMicrophoneEnabled(next);
    if (mounted) setState(() => _micEnabled = next);
  }

  Future<void> _toggleCamera() async {
    final next = !_cameraEnabled;
    await HapticFeedback.selectionClick();
    await _room?.localParticipant?.setCameraEnabled(next);
    if (mounted) setState(() => _cameraEnabled = next);
  }

  Future<void> _switchCamera() async {
    final room = _room;
    final publication = room?.localParticipant?.videoTrackPublications
        .where((item) => item.track is LocalVideoTrack)
        .cast<LocalTrackPublication<LocalVideoTrack>>()
        .firstOrNull;
    final track = publication?.track;
    if (track == null) return;
    await HapticFeedback.selectionClick();
    final next = _cameraPosition.switched();
    await track.setCameraPosition(next);
    if (mounted) setState(() => _cameraPosition = next);
  }

  Future<void> _toggleSpeaker() async {
    final next = !_speakerOn;
    await HapticFeedback.selectionClick();
    await _room?.setSpeakerOn(next, forceSpeakerOutput: next);
    if (mounted) setState(() => _speakerOn = next);
  }

  Future<void> _endCall() async {
    if (_ending) return;
    setState(() => _ending = true);
    await HapticFeedback.mediumImpact();
    await _room?.disconnect();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isRu = Localizations.localeOf(context).languageCode == 'ru';
    final title = widget.chat.name.trim().isEmpty
        ? (isRu ? 'Групповой звонок' : 'Group call')
        : widget.chat.name.trim();
    return Scaffold(
      backgroundColor: const Color(0xFF05070B),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: _buildParticipants(isRu)),
            Positioned(
              top: 14,
              left: 16,
              right: 16,
              child: _CallHeader(
                title: title,
                status: tr(context, _status, _status),
                reconnecting: _reconnecting,
                onClose: _endCall,
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 20,
              child: _CallControls(
                micEnabled: _micEnabled,
                cameraEnabled: _cameraEnabled,
                speakerOn: _speakerOn,
                videoCall: widget.video,
                connecting: _connecting,
                onMic: _toggleMic,
                onCamera: _toggleCamera,
                onSwitchCamera: _switchCamera,
                onSpeaker: _toggleSpeaker,
                onEnd: _endCall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildParticipants(bool isRu) {
    if (_connecting) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    if (_room == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Text(
            _status,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }
    if (_participants.isEmpty) {
      return Center(
        child: Text(
          isRu ? 'Вы в звонке' : 'You are in the call',
          style: const TextStyle(color: Colors.white70),
        ),
      );
    }

    final count = _participants.length;
    final columns = count <= 1
        ? 1
        : count <= 4
        ? 2
        : 3;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 86, 12, 118),
      child: GridView.builder(
        physics: const BouncingScrollPhysics(),
        itemCount: count,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          childAspectRatio: columns == 1 ? 0.72 : 0.78,
        ),
        itemBuilder: (context, index) {
          return _ParticipantTile(view: _participants[index]);
        },
      ),
    );
  }
}

class _ParticipantView {
  const _ParticipantView({required this.participant, this.isLocal = false});

  final Participant participant;
  final bool isLocal;

  String get displayName {
    final name = participant.name.trim();
    if (name.isNotEmpty) return name;
    final identity = participant.identity.trim();
    if (identity.isNotEmpty) return identity;
    return isLocal ? 'Вы' : 'Участник';
  }

  VideoTrack? get videoTrack {
    for (final publication in participant.videoTrackPublications) {
      final track = publication.track;
      if (track is VideoTrack && !publication.muted) return track;
    }
    return null;
  }
}

class _ParticipantTile extends StatelessWidget {
  const _ParticipantTile({required this.view});

  final _ParticipantView view;

  @override
  Widget build(BuildContext context) {
    final track = view.videoTrack;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF121722),
          border: Border.all(
            color: view.participant.isSpeaking
                ? const Color(0xFF35A7FF)
                : Colors.white.withValues(alpha: 0.08),
            width: view.participant.isSpeaking ? 2 : 1,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (track != null)
              VideoTrackRenderer(
                track,
                fit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                mirrorMode: view.isLocal
                    ? VideoViewMirrorMode.mirror
                    : VideoViewMirrorMode.auto,
              )
            else
              _ParticipantAudioFallback(view: view),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.42),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        view.participant.isMuted
                            ? Icons.mic_off_rounded
                            : Icons.mic_rounded,
                        color: Colors.white,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          view.isLocal ? 'Вы' : view.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ParticipantAudioFallback extends StatelessWidget {
  const _ParticipantAudioFallback({required this.view});

  final _ParticipantView view;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF141B2B), Color(0xFF05070B)],
        ),
      ),
      child: Center(
        child: Transform.scale(
          scale: view.participant.isSpeaking ? 1.08 : 1,
          child: Avatar(name: view.displayName, radius: 46),
        ),
      ),
    );
  }
}

class _CallHeader extends StatelessWidget {
  const _CallHeader({
    required this.title,
    required this.status,
    required this.reconnecting,
    required this.onClose,
  });

  final String title;
  final String status;
  final bool reconnecting;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _RoundCallButton(
          icon: Icons.close_rounded,
          color: Colors.white.withValues(alpha: 0.12),
          onTap: onClose,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  if (reconnecting) ...[
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(width: 7),
                  ],
                  Expanded(
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CallControls extends StatelessWidget {
  const _CallControls({
    required this.micEnabled,
    required this.cameraEnabled,
    required this.speakerOn,
    required this.videoCall,
    required this.connecting,
    required this.onMic,
    required this.onCamera,
    required this.onSwitchCamera,
    required this.onSpeaker,
    required this.onEnd,
  });

  final bool micEnabled;
  final bool cameraEnabled;
  final bool speakerOn;
  final bool videoCall;
  final bool connecting;
  final VoidCallback onMic;
  final VoidCallback onCamera;
  final VoidCallback onSwitchCamera;
  final VoidCallback onSpeaker;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.54),
        borderRadius: BorderRadius.circular(34),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 24,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _RoundCallButton(
              icon: micEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
              color: micEnabled
                  ? Colors.white.withValues(alpha: 0.13)
                  : const Color(0xFFFF3B30),
              onTap: connecting ? null : onMic,
            ),
            if (videoCall)
              _RoundCallButton(
                icon: cameraEnabled
                    ? Icons.videocam_rounded
                    : Icons.videocam_off_rounded,
                color: cameraEnabled
                    ? Colors.white.withValues(alpha: 0.13)
                    : const Color(0xFFFF3B30),
                onTap: connecting ? null : onCamera,
              ),
            if (videoCall)
              _RoundCallButton(
                icon: Icons.cameraswitch_rounded,
                color: Colors.white.withValues(alpha: 0.13),
                onTap: connecting || !cameraEnabled ? null : onSwitchCamera,
              ),
            _RoundCallButton(
              icon: speakerOn
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
              color: Colors.white.withValues(alpha: 0.13),
              onTap: connecting ? null : onSpeaker,
            ),
            _RoundCallButton(
              icon: Icons.call_end_rounded,
              color: const Color(0xFFFF3B30),
              onTap: onEnd,
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundCallButton extends StatelessWidget {
  const _RoundCallButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: onTap == null ? color.withValues(alpha: 0.35) : color,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 56,
          height: 56,
          child: Icon(icon, color: Colors.white, size: 25),
        ),
      ),
    );
  }
}

extension _IterableFirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
