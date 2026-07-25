import 'package:flutter/foundation.dart';

enum TwitchContentKind { liveChannel, video, clip }

@immutable
final class TwitchContentReference {
  const TwitchContentReference({
    required this.kind,
    required this.identifier,
    required this.canonicalUrl,
    required this.originalUrl,
  });

  final TwitchContentKind kind;
  final String identifier;
  final Uri canonicalUrl;
  final Uri originalUrl;

  String? get channelLogin =>
      kind == TwitchContentKind.liveChannel ? identifier : null;
  String? get videoId => kind == TwitchContentKind.video ? identifier : null;
  String? get clipSlug => kind == TwitchContentKind.clip ? identifier : null;

  Map<String, Object> toJson() => <String, Object>{
    'kind': kind.name,
    'identifier': identifier,
    'canonical_url': canonicalUrl.toString(),
    'original_url': originalUrl.toString(),
  };

  factory TwitchContentReference.fromJson(Map<String, Object?> json) {
    final kindName = json['kind']?.toString();
    final kind = TwitchContentKind.values.firstWhere(
      (candidate) => candidate.name == kindName,
      orElse: () => throw const FormatException('Invalid Twitch kind'),
    );
    final identifier = json['identifier']?.toString().trim() ?? '';
    final canonicalUrl = Uri.tryParse(json['canonical_url']?.toString() ?? '');
    final originalUrl = Uri.tryParse(json['original_url']?.toString() ?? '');
    if (identifier.isEmpty || canonicalUrl == null || originalUrl == null) {
      throw const FormatException('Incomplete Twitch reference');
    }
    return TwitchContentReference(
      kind: kind,
      identifier: identifier,
      canonicalUrl: canonicalUrl,
      originalUrl: originalUrl,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TwitchContentReference &&
      other.kind == kind &&
      other.identifier == identifier &&
      other.canonicalUrl == canonicalUrl &&
      other.originalUrl == originalUrl;

  @override
  int get hashCode => Object.hash(kind, identifier, canonicalUrl, originalUrl);
}

@immutable
final class TwitchContentMetadata {
  const TwitchContentMetadata({
    required this.reference,
    required this.title,
    required this.channelName,
    required this.live,
    this.channelLogin,
    this.channelAvatarUrl,
    this.thumbnailUrl,
    this.gameName,
    this.viewerCount,
    this.startedAt,
    this.duration,
    this.language,
    this.stale = false,
  });

  final TwitchContentReference reference;
  final String title;
  final String channelName;
  final String? channelLogin;
  final Uri? channelAvatarUrl;
  final Uri? thumbnailUrl;
  final String? gameName;
  final bool live;
  final int? viewerCount;
  final DateTime? startedAt;
  final Duration? duration;
  final String? language;
  final bool stale;

  factory TwitchContentMetadata.fromJson(
    Map<String, Object?> json, {
    TwitchContentReference? reference,
  }) {
    Uri? safeHttpsUri(Object? value) {
      final uri = Uri.tryParse(value?.toString() ?? '');
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
      return uri;
    }

    int? safeInt(Object? value) {
      if (value is int) return value < 0 ? null : value;
      final parsed = int.tryParse(value?.toString() ?? '');
      return parsed == null || parsed < 0 ? null : parsed;
    }

    final resolvedReference =
        reference ??
        TwitchContentReference.fromJson(
          Map<String, Object?>.from(json['reference']! as Map),
        );
    final title = json['title']?.toString().trim() ?? '';
    final channelName = json['channel_name']?.toString().trim() ?? '';
    final durationMilliseconds = safeInt(json['duration_ms']);
    return TwitchContentMetadata(
      reference: resolvedReference,
      title: title.isEmpty ? 'Twitch' : title,
      channelName: channelName.isEmpty
          ? (resolvedReference.channelLogin ?? 'Twitch')
          : channelName,
      channelLogin: _clean(json['channel_login']),
      channelAvatarUrl: safeHttpsUri(json['channel_avatar_url']),
      thumbnailUrl: safeHttpsUri(json['thumbnail_url']),
      gameName: _clean(json['game_name']),
      live: json['live'] == true,
      viewerCount: safeInt(json['viewer_count']),
      startedAt: DateTime.tryParse(
        json['started_at']?.toString() ?? '',
      )?.toUtc(),
      duration: durationMilliseconds == null
          ? null
          : Duration(milliseconds: durationMilliseconds),
      language: _clean(json['language']),
      stale: json['stale'] == true,
    );
  }

  TwitchContentMetadata copyWith({bool? live, bool? stale}) =>
      TwitchContentMetadata(
        reference: reference,
        title: title,
        channelName: channelName,
        channelLogin: channelLogin,
        channelAvatarUrl: channelAvatarUrl,
        thumbnailUrl: thumbnailUrl,
        gameName: gameName,
        live: live ?? this.live,
        viewerCount: viewerCount,
        startedAt: startedAt,
        duration: duration,
        language: language,
        stale: stale ?? this.stale,
      );

  @override
  bool operator ==(Object other) =>
      other is TwitchContentMetadata &&
      other.reference == reference &&
      other.title == title &&
      other.channelName == channelName &&
      other.channelLogin == channelLogin &&
      other.channelAvatarUrl == channelAvatarUrl &&
      other.thumbnailUrl == thumbnailUrl &&
      other.gameName == gameName &&
      other.live == live &&
      other.viewerCount == viewerCount &&
      other.startedAt == startedAt &&
      other.duration == duration &&
      other.language == language &&
      other.stale == stale;

  @override
  int get hashCode => Object.hash(
    reference,
    title,
    channelName,
    channelLogin,
    channelAvatarUrl,
    thumbnailUrl,
    gameName,
    live,
    viewerCount,
    startedAt,
    duration,
    language,
    stale,
  );
}

@immutable
final class TwitchLiveStatus {
  const TwitchLiveStatus({required this.live, this.startedAt});

  final bool live;
  final DateTime? startedAt;
}

enum TwitchSourceKind { chatMessage, browserTab }

@immutable
final class TwitchSourceContext {
  const TwitchSourceContext.chatMessage({
    required String chatId,
    required String messageId,
  }) : kind = TwitchSourceKind.chatMessage,
       primaryId = chatId,
       secondaryId = messageId;

  const TwitchSourceContext.browserTab({required String tabId})
    : kind = TwitchSourceKind.browserTab,
      primaryId = tabId,
      secondaryId = null;

  final TwitchSourceKind kind;
  final String primaryId;
  final String? secondaryId;

  String get mediaSessionScopeId => switch (kind) {
    TwitchSourceKind.chatMessage => 'chat:$primaryId:${secondaryId ?? ''}',
    TwitchSourceKind.browserTab => 'browser:$primaryId',
  };

  bool get isValid =>
      primaryId.trim().isNotEmpty &&
      (kind == TwitchSourceKind.browserTab ||
          secondaryId?.trim().isNotEmpty == true);

  Map<String, Object> toJson() => <String, Object>{
    'kind': kind.name,
    'primary_id': primaryId,
    'secondary_id': ?secondaryId,
  };

  @override
  bool operator ==(Object other) =>
      other is TwitchSourceContext &&
      other.kind == kind &&
      other.primaryId == primaryId &&
      other.secondaryId == secondaryId;

  @override
  int get hashCode => Object.hash(kind, primaryId, secondaryId);
}

enum TwitchPresentationMode {
  embedded,
  fullscreen,
  inAppMiniPlayer,
  systemPictureInPicture,
}

enum TwitchPlaybackPhase {
  idle,
  loading,
  waitingForUserGesture,
  playing,
  paused,
  buffering,
  offline,
  ended,
  failed,
}

enum TwitchViewerPhase {
  closed,
  resolving,
  presenting,
  waitingForUserGesture,
  playing,
  buffering,
  enteringMiniPlayer,
  miniPlayer,
  enteringSystemPictureInPicture,
  systemPictureInPicture,
  restoring,
  offline,
  ended,
  failed,
}

@immutable
final class TwitchStreamSession {
  const TwitchStreamSession({
    required this.id,
    required this.reference,
    required this.metadata,
    required this.sourceContext,
    required this.playbackPhase,
    required this.presentationMode,
    required this.viewerPhase,
    this.firstFrameRendered = false,
    this.errorCode,
  });

  final String id;
  final TwitchContentReference reference;
  final TwitchContentMetadata metadata;
  final TwitchSourceContext sourceContext;
  final TwitchPlaybackPhase playbackPhase;
  final TwitchPresentationMode presentationMode;
  final TwitchViewerPhase viewerPhase;

  /// Becomes true only after the official embed emits PLAYING, not PLAY.
  ///
  /// Twitch documents PLAY as the beginning of an unpause/buffering cycle;
  /// keeping this separate prevents a black flash while the first frame is
  /// still being decoded or while the retained WKWebView changes containers.
  final bool firstFrameRendered;
  final String? errorCode;

  TwitchStreamSession copyWith({
    TwitchContentMetadata? metadata,
    TwitchPlaybackPhase? playbackPhase,
    TwitchPresentationMode? presentationMode,
    TwitchViewerPhase? viewerPhase,
    bool? firstFrameRendered,
    String? errorCode,
    bool clearError = false,
  }) => TwitchStreamSession(
    id: id,
    reference: reference,
    metadata: metadata ?? this.metadata,
    sourceContext: sourceContext,
    playbackPhase: playbackPhase ?? this.playbackPhase,
    presentationMode: presentationMode ?? this.presentationMode,
    viewerPhase: viewerPhase ?? this.viewerPhase,
    firstFrameRendered: firstFrameRendered ?? this.firstFrameRendered,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
  );
}

String? _clean(Object? value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? null : text;
}
