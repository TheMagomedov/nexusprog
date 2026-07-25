import 'dart:async';

import 'package:flutter/services.dart';

import 'video_pip_models.dart';

abstract interface class NexusVideoPlaybackPlatform {
  Stream<NexusVideoNativeEvent> get events;

  Future<bool> isPiPSupported();

  /// Apple-provided PiP template glyph. Custom player controls should use the
  /// same familiar affordance as AVPlayerViewController whenever available.
  Future<Uint8List?> pictureInPictureButtonImage({required bool active});

  Future<void> createSession(NexusVideoPlaybackSession session);

  Future<void> play(String sessionId);

  Future<void> pause(String sessionId);

  Future<void> seek(String sessionId, Duration position);

  Future<void> setRate(String sessionId, double rate);

  Future<List<NexusVideoSubtitleTrack>> subtitleTracks(String sessionId);

  Future<void> selectSubtitleTrack(String sessionId, String? trackId);

  Future<void> startPiP(String sessionId);

  Future<void> stopPiP(String sessionId);

  Future<void> setAutoPiP(String sessionId, bool enabled);

  Future<void> completeRestore(String sessionId, bool restored);

  /// Confirms that the stable AVPlayerLayer has reached the restored Flutter
  /// platform view before the AVKit restore completion handler is called.
  Future<bool> isPlayerSurfaceAttached(
    String sessionId, {
    bool requireReady = false,
  });

  Future<void> revokeAccess(String sessionId, String reason);

  Future<void> messageDeleted({String? sessionId, String? messageId});

  Future<void> disposeSession(String sessionId);
}

final class MethodChannelNexusVideoPlaybackPlatform
    implements NexusVideoPlaybackPlatform {
  MethodChannelNexusVideoPlaybackPlatform({
    MethodChannel methodChannel = const MethodChannel(
      'com.nexus/video_playback',
    ),
    EventChannel eventChannel = const EventChannel(
      'com.nexus/video_playback/events',
    ),
  }) : _methodChannel = methodChannel,
       _eventChannel = eventChannel;

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  Stream<NexusVideoNativeEvent>? _events;

  @override
  Stream<NexusVideoNativeEvent> get events =>
      _events ??= _eventChannel.receiveBroadcastStream().map((dynamic value) {
        final map = Map<Object?, Object?>.from(value as Map);
        return NexusVideoNativeEvent.fromMap(map);
      }).asBroadcastStream();

  Future<void> _invoke(String method, [Map<String, Object?>? arguments]) async {
    await _methodChannel.invokeMethod<void>(method, arguments);
  }

  @override
  Future<bool> isPiPSupported() async =>
      await _methodChannel.invokeMethod<bool>('isPiPSupported') ?? false;

  @override
  Future<Uint8List?> pictureInPictureButtonImage({required bool active}) =>
      _methodChannel.invokeMethod<Uint8List>(
        'pictureInPictureButtonImage',
        <String, Object?>{'active': active},
      );

  @override
  Future<void> createSession(NexusVideoPlaybackSession session) =>
      _invoke('createSession', <String, Object?>{
        'sessionId': session.id,
        'sourceContext': session.sourceContext.toMap(),
        'asset': session.asset.toMap(),
        'autoPiPEnabled': session.autoPiPEnabled,
      });

  @override
  Future<void> play(String sessionId) =>
      _invoke('play', <String, Object?>{'sessionId': sessionId});

  @override
  Future<void> pause(String sessionId) =>
      _invoke('pause', <String, Object?>{'sessionId': sessionId});

  @override
  Future<void> seek(String sessionId, Duration position) =>
      _invoke('seek', <String, Object?>{
        'sessionId': sessionId,
        'positionMs': position.inMilliseconds,
      });

  @override
  Future<void> setRate(String sessionId, double rate) => _invoke(
    'setRate',
    <String, Object?>{'sessionId': sessionId, 'rate': rate},
  );

  @override
  Future<List<NexusVideoSubtitleTrack>> subtitleTracks(String sessionId) async {
    final raw =
        await _methodChannel.invokeListMethod<Object?>(
          'subtitleTracks',
          <String, Object?>{'sessionId': sessionId},
        ) ??
        const <Object?>[];
    return List<NexusVideoSubtitleTrack>.unmodifiable(
      raw.map(
        (entry) => NexusVideoSubtitleTrack.fromMap(
          Map<Object?, Object?>.from(entry! as Map),
        ),
      ),
    );
  }

  @override
  Future<void> selectSubtitleTrack(String sessionId, String? trackId) =>
      _invoke('selectSubtitleTrack', <String, Object?>{
        'sessionId': sessionId,
        'trackId': trackId,
      });

  @override
  Future<void> startPiP(String sessionId) =>
      _invoke('startPiP', <String, Object?>{'sessionId': sessionId});

  @override
  Future<void> stopPiP(String sessionId) =>
      _invoke('stopPiP', <String, Object?>{'sessionId': sessionId});

  @override
  Future<void> setAutoPiP(String sessionId, bool enabled) => _invoke(
    'setAutoPiP',
    <String, Object?>{'sessionId': sessionId, 'enabled': enabled},
  );

  @override
  Future<void> completeRestore(String sessionId, bool restored) => _invoke(
    'completeRestore',
    <String, Object?>{'sessionId': sessionId, 'restored': restored},
  );

  @override
  Future<bool> isPlayerSurfaceAttached(
    String sessionId, {
    bool requireReady = false,
  }) async =>
      await _methodChannel.invokeMethod<bool>(
        'isPlayerSurfaceAttached',
        <String, Object?>{'sessionId': sessionId, 'requireReady': requireReady},
      ) ??
      false;

  @override
  Future<void> revokeAccess(String sessionId, String reason) => _invoke(
    'revokeAccess',
    <String, Object?>{'sessionId': sessionId, 'reason': reason},
  );

  @override
  Future<void> messageDeleted({String? sessionId, String? messageId}) {
    final arguments = <String, Object?>{};
    if (sessionId != null) arguments['sessionId'] = sessionId;
    if (messageId != null) arguments['messageId'] = messageId;
    return _invoke('messageDeleted', arguments);
  }

  @override
  Future<void> disposeSession(String sessionId) =>
      _invoke('disposeSession', <String, Object?>{'sessionId': sessionId});
}
