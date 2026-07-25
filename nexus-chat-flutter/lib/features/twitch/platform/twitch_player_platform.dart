import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/twitch_models.dart';

@immutable
final class TwitchEmbedConfiguration {
  const TwitchEmbedConfiguration({
    required this.parentDomain,
    required this.wrapperOrigin,
    this.privateSession = false,
  });

  const TwitchEmbedConfiguration.production()
    : parentDomain = const String.fromEnvironment(
        'TWITCH_EMBED_PARENT',
        defaultValue: 'embed.nexus.example',
      ),
      wrapperOrigin = const String.fromEnvironment(
        'TWITCH_EMBED_ORIGIN',
        defaultValue: 'https://embed.nexus.example',
      ),
      privateSession = false;

  final String parentDomain;
  final String wrapperOrigin;
  final bool privateSession;

  void validate() {
    final normalizedParent = parentDomain.trim().toLowerCase();
    final origin = Uri.tryParse(wrapperOrigin.trim());
    final hostPattern = RegExp(
      r'^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
    );
    if (!hostPattern.hasMatch(normalizedParent) ||
        origin == null ||
        origin.scheme != 'https' ||
        origin.host.toLowerCase() != normalizedParent ||
        origin.userInfo.isNotEmpty ||
        (origin.hasPort && origin.port != 443)) {
      throw const TwitchPlayerException('invalid_embed_configuration');
    }
  }

  Map<String, Object> toJson() => <String, Object>{
    'parentDomain': parentDomain.trim().toLowerCase(),
    'wrapperOrigin': wrapperOrigin.trim(),
    'privateSession': privateSession,
  };
}

@immutable
final class TwitchPlayerCapabilities {
  const TwitchPlayerCapabilities({
    required this.inlinePlayback,
    required this.webKitPictureInPictureSupported,
    required this.embedPictureInPictureConfirmed,
    required this.programmaticPictureInPictureAllowed,
  });

  const TwitchPlayerCapabilities.unsupported()
    : inlinePlayback = false,
      webKitPictureInPictureSupported = false,
      embedPictureInPictureConfirmed = false,
      programmaticPictureInPictureAllowed = false;

  final bool inlinePlayback;
  final bool webKitPictureInPictureSupported;
  final bool embedPictureInPictureConfirmed;
  final bool programmaticPictureInPictureAllowed;

  bool get canRequestSystemPictureInPicture =>
      webKitPictureInPictureSupported &&
      embedPictureInPictureConfirmed &&
      programmaticPictureInPictureAllowed;

  factory TwitchPlayerCapabilities.fromMap(Map<Object?, Object?> map) =>
      TwitchPlayerCapabilities(
        inlinePlayback: map['inlinePlayback'] == true,
        webKitPictureInPictureSupported:
            map['webKitPictureInPictureSupported'] == true,
        embedPictureInPictureConfirmed:
            map['embedPictureInPictureConfirmed'] == true,
        programmaticPictureInPictureAllowed:
            map['programmaticPictureInPictureAllowed'] == true,
      );
}

enum TwitchNativeEventKind {
  ready,
  userGesture,
  playbackBlocked,
  playing,
  paused,
  buffering,
  offline,
  ended,
  systemPictureInPictureChanged,
  externalNavigation,
  authenticationRequired,
  failed,
  disposed,
}

@immutable
final class TwitchNativeEvent {
  const TwitchNativeEvent({
    required this.kind,
    required this.sessionId,
    required this.payload,
  });

  factory TwitchNativeEvent.fromMap(Map<Object?, Object?> map) {
    final eventName = map['event']?.toString() ?? 'failed';
    final kind = TwitchNativeEventKind.values.firstWhere(
      (candidate) => candidate.name == eventName,
      orElse: () => TwitchNativeEventKind.failed,
    );
    return TwitchNativeEvent(
      kind: kind,
      sessionId: map['sessionId']?.toString() ?? '',
      payload: <String, Object?>{
        for (final entry in map.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      },
    );
  }

  final TwitchNativeEventKind kind;
  final String sessionId;
  final Map<String, Object?> payload;
}

abstract interface class TwitchPlayerPlatform {
  Stream<TwitchNativeEvent> get events;

  Future<TwitchPlayerCapabilities> capabilities();

  Future<void> prepare({
    required TwitchStreamSession session,
    required TwitchEmbedConfiguration configuration,
  });

  Future<void> play(String sessionId);

  Future<void> pause(String sessionId);

  /// Reloads the controlled wrapper in the existing retained WKWebView.
  Future<void> reload(String sessionId);

  Future<bool> requestSystemPictureInPicture(String sessionId);

  Future<void> disposeSession(String sessionId);
}

final class MethodChannelTwitchPlayerPlatform implements TwitchPlayerPlatform {
  MethodChannelTwitchPlayerPlatform({
    MethodChannel methodChannel = const MethodChannel(
      'com.nexus/twitch_player',
    ),
    EventChannel eventChannel = const EventChannel(
      'com.nexus/twitch_player/events',
    ),
  }) : _methodChannel = methodChannel,
       _eventChannel = eventChannel;

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  Stream<TwitchNativeEvent>? _events;

  @override
  Stream<TwitchNativeEvent> get events =>
      _events ??= _eventChannel.receiveBroadcastStream().map((dynamic value) {
        if (value is! Map) {
          return const TwitchNativeEvent(
            kind: TwitchNativeEventKind.failed,
            sessionId: '',
            payload: <String, Object?>{'code': 'invalid_native_event'},
          );
        }
        return TwitchNativeEvent.fromMap(value);
      }).asBroadcastStream();

  @override
  Future<TwitchPlayerCapabilities> capabilities() async {
    try {
      final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
        'capabilities',
      );
      return result == null
          ? const TwitchPlayerCapabilities.unsupported()
          : TwitchPlayerCapabilities.fromMap(result);
    } on MissingPluginException {
      return const TwitchPlayerCapabilities.unsupported();
    }
  }

  @override
  Future<void> prepare({
    required TwitchStreamSession session,
    required TwitchEmbedConfiguration configuration,
  }) async {
    configuration.validate();
    await _methodChannel.invokeMethod<void>('prepare', <String, Object>{
      'sessionId': session.id,
      'reference': session.reference.toJson(),
      'metadata': <String, Object>{
        'title': session.metadata.title,
        'channelName': session.metadata.channelName,
        if (session.metadata.thumbnailUrl != null)
          'thumbnailUrl': session.metadata.thumbnailUrl.toString(),
      },
      'configuration': configuration.toJson(),
    });
  }

  @override
  Future<void> play(String sessionId) => _methodChannel.invokeMethod<void>(
    'play',
    <String, Object>{'sessionId': sessionId},
  );

  @override
  Future<void> pause(String sessionId) => _methodChannel.invokeMethod<void>(
    'pause',
    <String, Object>{'sessionId': sessionId},
  );

  @override
  Future<void> reload(String sessionId) => _methodChannel.invokeMethod<void>(
    'reload',
    <String, Object>{'sessionId': sessionId},
  );

  @override
  Future<bool> requestSystemPictureInPicture(String sessionId) async {
    final response = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'requestSystemPictureInPicture',
      <String, Object>{'sessionId': sessionId},
    );
    return response?['accepted'] == true;
  }

  @override
  Future<void> disposeSession(String sessionId) => _methodChannel
      .invokeMethod<void>('dispose', <String, Object>{'sessionId': sessionId});
}

final class TwitchPlayerException implements Exception {
  const TwitchPlayerException(this.code);

  final String code;

  @override
  String toString() => 'TwitchPlayerException($code)';
}
