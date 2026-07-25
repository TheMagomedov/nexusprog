import 'dart:async';
import 'dart:typed_data';

import 'package:nexus_chat/features/video_pip/video_pip.dart';

final class FakeNexusVideoPlaybackPlatform
    implements NexusVideoPlaybackPlatform {
  final StreamController<NexusVideoNativeEvent> _events =
      StreamController<NexusVideoNativeEvent>.broadcast(sync: true);

  final List<String> calls = <String>[];
  bool supported = true;
  bool failCreate = false;
  bool failPlay = false;
  bool surfaceAttached = true;
  bool surfaceReady = true;
  NexusVideoPlaybackSession? createdSession;
  List<NexusVideoSubtitleTrack> availableSubtitleTracks =
      const <NexusVideoSubtitleTrack>[];

  @override
  Stream<NexusVideoNativeEvent> get events => _events.stream;

  void emit({
    required NexusVideoNativeEventKind kind,
    required String sessionId,
    Map<String, Object?> payload = const <String, Object?>{},
  }) {
    _events.add(
      NexusVideoNativeEvent(
        kind: kind,
        sessionId: sessionId,
        payload: <String, Object?>{'event': kind.name, ...payload},
      ),
    );
  }

  Future<void> closeEvents() => _events.close();

  @override
  Future<bool> isPiPSupported() async {
    calls.add('isPiPSupported');
    return supported;
  }

  @override
  Future<Uint8List?> pictureInPictureButtonImage({required bool active}) async {
    calls.add('pipImage:$active');
    return null;
  }

  @override
  Future<void> createSession(NexusVideoPlaybackSession session) async {
    calls.add('create:${session.id}');
    if (failCreate) throw StateError('create_failed');
    createdSession = session;
  }

  @override
  Future<void> play(String sessionId) async {
    calls.add('play:$sessionId');
    if (failPlay) throw StateError('play_failed');
  }

  @override
  Future<void> pause(String sessionId) async => calls.add('pause:$sessionId');

  @override
  Future<void> seek(String sessionId, Duration position) async =>
      calls.add('seek:$sessionId:${position.inMilliseconds}');

  @override
  Future<void> setRate(String sessionId, double rate) async =>
      calls.add('rate:$sessionId:$rate');

  @override
  Future<List<NexusVideoSubtitleTrack>> subtitleTracks(String sessionId) async {
    calls.add('subtitles:$sessionId');
    return availableSubtitleTracks;
  }

  @override
  Future<void> selectSubtitleTrack(String sessionId, String? trackId) async =>
      calls.add('subtitle:$sessionId:${trackId ?? 'off'}');

  @override
  Future<void> startPiP(String sessionId) async =>
      calls.add('startPiP:$sessionId');

  @override
  Future<void> stopPiP(String sessionId) async =>
      calls.add('stopPiP:$sessionId');

  @override
  Future<void> setAutoPiP(String sessionId, bool enabled) async =>
      calls.add('autoPiP:$sessionId:$enabled');

  @override
  Future<void> completeRestore(String sessionId, bool restored) async =>
      calls.add('restore:$sessionId:$restored');

  @override
  Future<bool> isPlayerSurfaceAttached(
    String sessionId, {
    bool requireReady = false,
  }) async {
    calls.add('surface:$sessionId:$requireReady');
    return surfaceAttached && (!requireReady || surfaceReady);
  }

  @override
  Future<void> revokeAccess(String sessionId, String reason) async =>
      calls.add('revoke:$sessionId:$reason');

  @override
  Future<void> messageDeleted({String? sessionId, String? messageId}) async =>
      calls.add('deleted:$sessionId:$messageId');

  @override
  Future<void> disposeSession(String sessionId) async =>
      calls.add('dispose:$sessionId');
}

final testVideoAsset = NexusVideoAssetDescriptor(
  uri: Uri(scheme: 'https', host: 'media.example', path: '/video.mp4'),
  isLocal: false,
  allowsPiP: true,
  isProtected: false,
  isViewOnce: false,
  isEphemeral: false,
  isEncrypted: false,
);

const testVideoSource = NexusVideoSourceContext.chatMessage(
  chatId: 'chat-1',
  messageId: 'message-1',
);
