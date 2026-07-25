import 'package:flutter/foundation.dart';

/// Origin used to restore the Nexus UI after the system PiP window is tapped.
enum NexusVideoSourceKind { chatMessage, browserTab, channelPost }

@immutable
final class NexusVideoSourceContext {
  const NexusVideoSourceContext.chatMessage({
    required this.chatId,
    required this.messageId,
  }) : kind = NexusVideoSourceKind.chatMessage,
       browserTabId = null;

  const NexusVideoSourceContext.browserTab({required this.browserTabId})
    : kind = NexusVideoSourceKind.browserTab,
      chatId = null,
      messageId = null;

  const NexusVideoSourceContext.channelPost({
    required this.chatId,
    required this.messageId,
  }) : kind = NexusVideoSourceKind.channelPost,
       browserTabId = null;

  final NexusVideoSourceKind kind;
  final String? chatId;
  final String? messageId;
  final String? browserTabId;

  bool get isValid => switch (kind) {
    NexusVideoSourceKind.chatMessage || NexusVideoSourceKind.channelPost =>
      chatId?.trim().isNotEmpty == true && messageId?.trim().isNotEmpty == true,
    NexusVideoSourceKind.browserTab => browserTabId?.trim().isNotEmpty == true,
  };

  Map<String, Object> toMap() {
    if (!isValid) {
      throw const NexusVideoPolicyException('invalid_source_context');
    }
    final result = <String, Object>{'type': kind.name};
    if (chatId != null) result['chatId'] = chatId!;
    if (messageId != null) result['messageId'] = messageId!;
    if (browserTabId != null) result['browserTabId'] = browserTabId!;
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is NexusVideoSourceContext &&
      other.kind == kind &&
      other.chatId == chatId &&
      other.messageId == messageId &&
      other.browserTabId == browserTabId;

  @override
  int get hashCode => Object.hash(kind, chatId, messageId, browserTabId);
}

/// Complete native access policy. Callers must provide every flag so a missing
/// backend capability can never silently opt protected media into PiP.
@immutable
final class NexusVideoAssetDescriptor {
  const NexusVideoAssetDescriptor({
    required this.uri,
    required this.isLocal,
    required this.allowsPiP,
    required this.isProtected,
    required this.isViewOnce,
    required this.isEphemeral,
    required this.isEncrypted,
  });

  final Uri uri;
  final bool isLocal;
  final bool allowsPiP;
  final bool isProtected;
  final bool isViewOnce;
  final bool isEphemeral;

  /// The URI still resolves to ciphertext and therefore cannot be handed to
  /// AVPlayer. A compatible decrypting resource-loader must first expose a
  /// separate regular-playback descriptor whose URI is clear to the player.
  final bool isEncrypted;

  bool get canUsePiP =>
      allowsPiP && !isProtected && !isViewOnce && !isEphemeral && !isEncrypted;

  void validateForRegularPlayback() {
    if (isEncrypted) {
      throw const NexusVideoPolicyException(
        'encrypted_asset_requires_compatible_pipeline',
      );
    }
    if (!uri.hasScheme && !isLocal) {
      throw const NexusVideoPolicyException('invalid_asset_url');
    }
    if (isViewOnce || isEphemeral) {
      throw const NexusVideoPolicyException('ephemeral_media_forbidden');
    }
  }

  Map<String, Object> toMap() {
    validateForRegularPlayback();
    return <String, Object>{
      // Asset URLs are method inputs only. Native events intentionally never
      // echo this value back to Flutter or analytics.
      'url': uri.toString(),
      'isLocal': isLocal,
      'allowsPiP': allowsPiP,
      'isProtected': isProtected,
      'isViewOnce': isViewOnce,
      'isEphemeral': isEphemeral,
      'isEncrypted': isEncrypted,
    };
  }
}

enum NexusVideoPlaybackState {
  idle,
  loading,
  ready,
  playing,
  paused,
  buffering,
  completed,
  failed,
}

enum NexusPiPState {
  unsupported,
  unavailable,
  idle,
  preparing,
  possible,
  starting,
  active,
  suspended,
  restoring,
  stopping,
  stopped,
  failed,
}

/// Session-local AVMediaSelection option. The identifier is intentionally
/// opaque and is valid only for the current native AVPlayerItem.
@immutable
final class NexusVideoSubtitleTrack {
  const NexusVideoSubtitleTrack({
    required this.id,
    required this.displayName,
    required this.isSelected,
    this.languageCode,
  });

  factory NexusVideoSubtitleTrack.fromMap(Map<Object?, Object?> map) {
    final id = map['id'] as String? ?? '';
    final displayName = map['displayName'] as String? ?? '';
    if (id.isEmpty || displayName.isEmpty) {
      throw const NexusVideoPolicyException('invalid_subtitle_track');
    }
    return NexusVideoSubtitleTrack(
      id: id,
      displayName: displayName,
      languageCode: map['languageCode'] as String?,
      isSelected: map['isSelected'] as bool? ?? false,
    );
  }

  final String id;
  final String displayName;
  final String? languageCode;
  final bool isSelected;

  @override
  bool operator ==(Object other) =>
      other is NexusVideoSubtitleTrack &&
      other.id == id &&
      other.displayName == displayName &&
      other.languageCode == languageCode &&
      other.isSelected == isSelected;

  @override
  int get hashCode => Object.hash(id, displayName, languageCode, isSelected);
}

@immutable
final class NexusVideoPlaybackSession {
  const NexusVideoPlaybackSession({
    required this.id,
    required this.sourceContext,
    required this.asset,
    required this.autoPiPEnabled,
    this.playbackState = NexusVideoPlaybackState.idle,
    this.pipState = NexusPiPState.idle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.rate = 1,
    this.isPiPPossible = false,
    this.isExternalPlaybackActive = false,
    this.isPlayerSurfaceAttached = false,
    this.waitingReason,
    this.accessRevoked = false,
    this.errorCode,
  });

  final String id;
  final NexusVideoSourceContext sourceContext;
  final NexusVideoAssetDescriptor asset;
  final bool autoPiPEnabled;
  final NexusVideoPlaybackState playbackState;
  final NexusPiPState pipState;
  final Duration position;
  final Duration duration;
  final double rate;
  final bool isPiPPossible;
  final bool isExternalPlaybackActive;
  final bool isPlayerSurfaceAttached;
  final String? waitingReason;
  final bool accessRevoked;
  final String? errorCode;

  bool get canStartPiP =>
      asset.canUsePiP &&
      !accessRevoked &&
      !isExternalPlaybackActive &&
      isPiPPossible &&
      (pipState == NexusPiPState.possible ||
          pipState == NexusPiPState.stopped ||
          pipState == NexusPiPState.idle);

  bool get isPlaying => playbackState == NexusVideoPlaybackState.playing;

  NexusVideoPlaybackSession copyWith({
    bool? autoPiPEnabled,
    NexusVideoPlaybackState? playbackState,
    NexusPiPState? pipState,
    Duration? position,
    Duration? duration,
    double? rate,
    bool? isPiPPossible,
    bool? isExternalPlaybackActive,
    bool? isPlayerSurfaceAttached,
    String? waitingReason,
    bool clearWaitingReason = false,
    bool? accessRevoked,
    String? errorCode,
    bool clearError = false,
  }) => NexusVideoPlaybackSession(
    id: id,
    sourceContext: sourceContext,
    asset: asset,
    autoPiPEnabled: autoPiPEnabled ?? this.autoPiPEnabled,
    playbackState: playbackState ?? this.playbackState,
    pipState: pipState ?? this.pipState,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    rate: rate ?? this.rate,
    isPiPPossible: isPiPPossible ?? this.isPiPPossible,
    isExternalPlaybackActive:
        isExternalPlaybackActive ?? this.isExternalPlaybackActive,
    isPlayerSurfaceAttached:
        isPlayerSurfaceAttached ?? this.isPlayerSurfaceAttached,
    waitingReason: clearWaitingReason
        ? null
        : (waitingReason ?? this.waitingReason),
    accessRevoked: accessRevoked ?? this.accessRevoked,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
  );
}

enum NexusVideoNativeEventKind {
  state,
  playback,
  restoreRequested,
  accessRevoked,
  sessionDisposed,
  interruption,
  routeChanged,
  error,
}

@immutable
final class NexusVideoNativeEvent {
  const NexusVideoNativeEvent({
    required this.kind,
    required this.sessionId,
    required this.payload,
  });

  factory NexusVideoNativeEvent.fromMap(Map<Object?, Object?> map) {
    final rawKind = map['event'] as String? ?? 'error';
    final kind = NexusVideoNativeEventKind.values.firstWhere(
      (candidate) => candidate.name == rawKind,
      orElse: () => NexusVideoNativeEventKind.error,
    );
    final payload = <String, Object?>{};
    for (final entry in map.entries) {
      if (entry.key case final String key) payload[key] = entry.value;
    }
    return NexusVideoNativeEvent(
      kind: kind,
      sessionId: map['sessionId'] as String? ?? '',
      payload: Map<String, Object?>.unmodifiable(payload),
    );
  }

  final NexusVideoNativeEventKind kind;
  final String sessionId;
  final Map<String, Object?> payload;
}

final class NexusVideoPolicyException implements Exception {
  const NexusVideoPolicyException(this.code);

  final String code;

  @override
  String toString() => 'NexusVideoPolicyException($code)';
}
