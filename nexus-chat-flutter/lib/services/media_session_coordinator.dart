import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum MediaSessionActivityKind {
  idle,
  profileVideo,
  storyVideo,
  mediaEditorPreview,
  mediaCapture,
  voicePlayback,
  voiceDraftPreview,
  voiceRecording,
  videoNoteRecording,
  videoNotePreview,
  oneTimeVoicePlayback,
  oneTimeVideoNotePlayback,
  videoCall,
  normalVideoPlayback,
  pictureInPicture,
  browserPlayback,
}

@immutable
class MediaSessionActivity {
  const MediaSessionActivity._(
    this.kind, {
    this.mediaId,
    this.messageId,
    this.draftId,
    this.sessionId,
    this.callId,
    this.browserTabId,
    this.soundEnabled = false,
    this.backgroundContinuationAllowed = false,
  });

  const MediaSessionActivity.idle() : this._(MediaSessionActivityKind.idle);

  const MediaSessionActivity.profileVideo({
    required String mediaId,
    required bool soundEnabled,
  }) : this._(
         MediaSessionActivityKind.profileVideo,
         mediaId: mediaId,
         soundEnabled: soundEnabled,
       );

  const MediaSessionActivity.storyVideo({
    required String mediaId,
    required bool soundEnabled,
  }) : this._(
         MediaSessionActivityKind.storyVideo,
         mediaId: mediaId,
         soundEnabled: soundEnabled,
       );

  const MediaSessionActivity.mediaEditorPreview({
    required String draftId,
    required bool soundEnabled,
  }) : this._(
         MediaSessionActivityKind.mediaEditorPreview,
         draftId: draftId,
         soundEnabled: soundEnabled,
       );

  const MediaSessionActivity.mediaCapture({required String draftId})
    : this._(
        MediaSessionActivityKind.mediaCapture,
        draftId: draftId,
        soundEnabled: true,
      );

  const MediaSessionActivity.voicePlayback({required String messageId})
    : this._(
        MediaSessionActivityKind.voicePlayback,
        messageId: messageId,
        soundEnabled: true,
      );

  const MediaSessionActivity.voiceDraftPreview({required String draftId})
    : this._(
        MediaSessionActivityKind.voiceDraftPreview,
        draftId: draftId,
        soundEnabled: true,
      );

  const MediaSessionActivity.voiceRecording({required String draftId})
    : this._(
        MediaSessionActivityKind.voiceRecording,
        draftId: draftId,
        soundEnabled: true,
      );

  const MediaSessionActivity.videoNoteRecording({required String draftId})
    : this._(
        MediaSessionActivityKind.videoNoteRecording,
        draftId: draftId,
        soundEnabled: true,
      );

  const MediaSessionActivity.videoNotePreview({required String draftId})
    : this._(
        MediaSessionActivityKind.videoNotePreview,
        draftId: draftId,
        soundEnabled: true,
      );

  const MediaSessionActivity.oneTimeVoicePlayback({required String messageId})
    : this._(
        MediaSessionActivityKind.oneTimeVoicePlayback,
        messageId: messageId,
        soundEnabled: true,
      );

  const MediaSessionActivity.oneTimeVideoNotePlayback({
    required String messageId,
  }) : this._(
         MediaSessionActivityKind.oneTimeVideoNotePlayback,
         messageId: messageId,
         soundEnabled: true,
       );

  const MediaSessionActivity.videoCall({required String callId})
    : this._(
        MediaSessionActivityKind.videoCall,
        callId: callId,
        soundEnabled: true,
      );

  const MediaSessionActivity.normalVideoPlayback({
    required String sessionId,
    bool backgroundContinuationAllowed = false,
  }) : this._(
         MediaSessionActivityKind.normalVideoPlayback,
         sessionId: sessionId,
         soundEnabled: true,
         backgroundContinuationAllowed: backgroundContinuationAllowed,
       );

  const MediaSessionActivity.pictureInPicture({required String sessionId})
    : this._(
        MediaSessionActivityKind.pictureInPicture,
        sessionId: sessionId,
        soundEnabled: true,
        backgroundContinuationAllowed: true,
      );

  const MediaSessionActivity.browserPlayback({
    required String tabId,
    required String sessionId,
    bool backgroundContinuationAllowed = false,
  }) : this._(
         MediaSessionActivityKind.browserPlayback,
         browserTabId: tabId,
         sessionId: sessionId,
         soundEnabled: true,
         backgroundContinuationAllowed: backgroundContinuationAllowed,
       );

  final MediaSessionActivityKind kind;
  final String? mediaId;
  final String? messageId;
  final String? draftId;
  final String? sessionId;
  final String? callId;
  final String? browserTabId;
  final bool soundEnabled;
  final bool backgroundContinuationAllowed;

  bool get isIdle => kind == MediaSessionActivityKind.idle;
  bool get isRecording =>
      kind == MediaSessionActivityKind.voiceRecording ||
      kind == MediaSessionActivityKind.videoNoteRecording ||
      kind == MediaSessionActivityKind.mediaCapture;
  bool get isDraftPreview =>
      kind == MediaSessionActivityKind.voiceDraftPreview ||
      kind == MediaSessionActivityKind.videoNotePreview;
  bool get isVoicePlayback => kind == MediaSessionActivityKind.voicePlayback;
  bool get isOneTimePlayback =>
      kind == MediaSessionActivityKind.oneTimeVoicePlayback ||
      kind == MediaSessionActivityKind.oneTimeVideoNotePlayback;
  bool get isVideoCall => kind == MediaSessionActivityKind.videoCall;
  bool get isNormalVideoPlayback =>
      kind == MediaSessionActivityKind.normalVideoPlayback;
  bool get isPictureInPicture =>
      kind == MediaSessionActivityKind.pictureInPicture;
  bool get isBrowserPlayback =>
      kind == MediaSessionActivityKind.browserPlayback;
  bool get isProfileVideo => kind == MediaSessionActivityKind.profileVideo;
  bool get isStoryVideo => kind == MediaSessionActivityKind.storyVideo;
  bool get isMediaEditorPreview =>
      kind == MediaSessionActivityKind.mediaEditorPreview;
  bool get isVisualPlayback =>
      isProfileVideo ||
      isStoryVideo ||
      isMediaEditorPreview ||
      isNormalVideoPlayback ||
      isPictureInPicture ||
      isBrowserPlayback ||
      kind == MediaSessionActivityKind.oneTimeVideoNotePlayback;
  bool get mayContinueInBackground =>
      isVoicePlayback ||
      isPictureInPicture ||
      ((isNormalVideoPlayback || isBrowserPlayback) &&
          backgroundContinuationAllowed);
  bool get allowsMutedCoexistence => isVisualPlayback && !soundEnabled;

  int get priority => switch (kind) {
    MediaSessionActivityKind.voiceRecording ||
    MediaSessionActivityKind.videoNoteRecording ||
    MediaSessionActivityKind.mediaCapture => 800,
    MediaSessionActivityKind.oneTimeVoicePlayback ||
    MediaSessionActivityKind.oneTimeVideoNotePlayback => 700,
    MediaSessionActivityKind.voiceDraftPreview ||
    MediaSessionActivityKind.videoNotePreview => 650,
    MediaSessionActivityKind.videoCall => 600,
    MediaSessionActivityKind.pictureInPicture => 500,
    MediaSessionActivityKind.normalVideoPlayback ||
    MediaSessionActivityKind.browserPlayback => 450,
    MediaSessionActivityKind.voicePlayback => 400,
    // An explicitly unmuted story is a foreground user action and takes the
    // audio session from a background voice message. Muted stories remain a
    // non-owning visual surface through [allowsMutedCoexistence].
    MediaSessionActivityKind.storyVideo when soundEnabled => 425,
    MediaSessionActivityKind.mediaEditorPreview when soundEnabled => 350,
    MediaSessionActivityKind.profileVideo when soundEnabled => 200,
    MediaSessionActivityKind.profileVideo ||
    MediaSessionActivityKind.storyVideo ||
    MediaSessionActivityKind.mediaEditorPreview => 100,
    MediaSessionActivityKind.idle => 0,
  };

  String get clientKey => switch (kind) {
    MediaSessionActivityKind.idle => 'idle',
    MediaSessionActivityKind.profileVideo => 'profile:${mediaId ?? ''}',
    MediaSessionActivityKind.storyVideo => 'story:${mediaId ?? ''}',
    MediaSessionActivityKind.mediaEditorPreview =>
      'media-editor:${draftId ?? ''}',
    MediaSessionActivityKind.mediaCapture => 'media-capture:${draftId ?? ''}',
    MediaSessionActivityKind.voicePlayback => 'voice:${messageId ?? ''}',
    MediaSessionActivityKind.voiceDraftPreview =>
      'voice-draft:${draftId ?? ''}',
    MediaSessionActivityKind.voiceRecording =>
      'voice-recording:${draftId ?? ''}',
    MediaSessionActivityKind.videoNoteRecording =>
      'video-recording:${draftId ?? ''}',
    MediaSessionActivityKind.videoNotePreview =>
      'video-preview:${draftId ?? ''}',
    MediaSessionActivityKind.oneTimeVoicePlayback =>
      'one-time-voice:${messageId ?? ''}',
    MediaSessionActivityKind.oneTimeVideoNotePlayback =>
      'one-time-video-note:${messageId ?? ''}',
    MediaSessionActivityKind.videoCall => 'video-call:${callId ?? ''}',
    MediaSessionActivityKind.normalVideoPlayback =>
      'video-session:${sessionId ?? ''}',
    MediaSessionActivityKind.pictureInPicture => 'pip:${sessionId ?? ''}',
    MediaSessionActivityKind.browserPlayback =>
      'browser:${browserTabId ?? ''}:${sessionId ?? ''}',
  };

  Map<String, Object?> toArguments() => <String, Object?>{
    'kind': kind.name,
    if (mediaId != null) 'media_id': mediaId,
    if (messageId != null) 'message_id': messageId,
    if (draftId != null) 'draft_id': draftId,
    if (sessionId != null) 'session_id': sessionId,
    if (callId != null) 'call_id': callId,
    if (browserTabId != null) 'browser_tab_id': browserTabId,
    'sound_enabled': soundEnabled,
    'background_continuation_allowed': backgroundContinuationAllowed,
  };

  void validate() {
    final identifier = switch (kind) {
      MediaSessionActivityKind.idle => 'idle',
      MediaSessionActivityKind.profileVideo => mediaId,
      MediaSessionActivityKind.storyVideo => mediaId,
      MediaSessionActivityKind.voicePlayback => messageId,
      MediaSessionActivityKind.oneTimeVoicePlayback ||
      MediaSessionActivityKind.oneTimeVideoNotePlayback => messageId,
      MediaSessionActivityKind.videoCall => callId,
      MediaSessionActivityKind.normalVideoPlayback ||
      MediaSessionActivityKind.pictureInPicture => sessionId,
      MediaSessionActivityKind.browserPlayback =>
        (browserTabId?.trim().isNotEmpty == true &&
                sessionId?.trim().isNotEmpty == true)
            ? '$browserTabId:$sessionId'
            : null,
      MediaSessionActivityKind.mediaEditorPreview ||
      MediaSessionActivityKind.mediaCapture => draftId,
      MediaSessionActivityKind.voiceDraftPreview ||
      MediaSessionActivityKind.voiceRecording ||
      MediaSessionActivityKind.videoNoteRecording ||
      MediaSessionActivityKind.videoNotePreview => draftId,
    };
    if ((identifier ?? '').trim().isEmpty) {
      throw FormatException('${kind.name} requires a non-empty identifier');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is MediaSessionActivity &&
      other.kind == kind &&
      other.mediaId == mediaId &&
      other.messageId == messageId &&
      other.draftId == draftId &&
      other.sessionId == sessionId &&
      other.callId == callId &&
      other.browserTabId == browserTabId &&
      other.soundEnabled == soundEnabled &&
      other.backgroundContinuationAllowed == backgroundContinuationAllowed;

  @override
  int get hashCode => Object.hash(
    kind,
    mediaId,
    messageId,
    draftId,
    sessionId,
    callId,
    browserTabId,
    soundEnabled,
    backgroundContinuationAllowed,
  );

  @override
  String toString() => 'MediaSessionActivity(${toArguments()})';
}

enum MediaSessionConflictReason {
  preemptedByRecording,
  preemptedByPreview,
  preemptedByPlayback,
  preemptedByProfileVideo,
  preemptedByStoryVideo,
  preemptedByMediaEditor,
  preemptedByOneTimePlayback,
  preemptedByVideoCall,
  preemptedByPictureInPicture,
  preemptedByVideoPlayback,
  applicationBackgrounded,
  systemInterruption,
  audioRouteLost,
  mediaAccessRevoked,
  sourceMessageDeleted,
  explicitIdleRequest,
}

class MediaSessionClientHooks {
  const MediaSessionClientHooks({
    this.onPause,
    this.onStop,
    this.onMute,
    this.onReleaseResources,
  });

  final FutureOr<void> Function(MediaSessionConflictReason reason)? onPause;
  final FutureOr<void> Function(MediaSessionConflictReason reason)? onStop;
  final FutureOr<void> Function(MediaSessionConflictReason reason)? onMute;
  final FutureOr<void> Function(MediaSessionConflictReason reason)?
  onReleaseResources;
}

enum MediaSessionRequestOutcome {
  acquired,
  alreadyActive,
  deniedByPriority,
  deniedByNativeConfiguration,
  allowedMuted,
}

@immutable
class MediaSessionRequestResult {
  const MediaSessionRequestResult({
    required this.outcome,
    required this.requested,
    required this.active,
  });

  final MediaSessionRequestOutcome outcome;
  final MediaSessionActivity requested;
  final MediaSessionActivity active;

  bool get acquired =>
      outcome == MediaSessionRequestOutcome.acquired ||
      outcome == MediaSessionRequestOutcome.alreadyActive;
}

enum MediaSessionInterruption { began, ended }

enum MediaSessionRouteChange {
  oldDeviceUnavailable,
  newDeviceAvailable,
  categoryChange,
  unknown,
}

@immutable
class MediaSessionDebugSnapshot {
  const MediaSessionDebugSnapshot({
    required this.activity,
    required this.audioCategory,
    required this.currentRoute,
    required this.interrupted,
    required this.backgrounded,
    required this.generation,
    this.lastEvent,
    this.lastError,
  });

  const MediaSessionDebugSnapshot.idle()
    : activity = const MediaSessionActivity.idle(),
      audioCategory = 'unknown',
      currentRoute = 'unknown',
      interrupted = false,
      backgrounded = false,
      generation = 0,
      lastEvent = null,
      lastError = null;

  final MediaSessionActivity activity;
  final String audioCategory;
  final String currentRoute;
  final bool interrupted;
  final bool backgrounded;
  final int generation;
  final String? lastEvent;
  final String? lastError;

  MediaSessionDebugSnapshot copyWith({
    MediaSessionActivity? activity,
    String? audioCategory,
    String? currentRoute,
    bool? interrupted,
    bool? backgrounded,
    int? generation,
    String? lastEvent,
    String? lastError,
    bool clearError = false,
  }) => MediaSessionDebugSnapshot(
    activity: activity ?? this.activity,
    audioCategory: audioCategory ?? this.audioCategory,
    currentRoute: currentRoute ?? this.currentRoute,
    interrupted: interrupted ?? this.interrupted,
    backgrounded: backgrounded ?? this.backgrounded,
    generation: generation ?? this.generation,
    lastEvent: lastEvent ?? this.lastEvent,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

abstract interface class MediaSessionNativeBridge {
  Future<Map<String, Object?>?> request(MediaSessionActivity activity);
  Future<void> release(MediaSessionActivity activity);
  Future<void> background({required bool entering});
  void setEventHandler(
    Future<void> Function(String event, Map<String, Object?> arguments)?
    handler,
  );
}

class MethodChannelMediaSessionBridge implements MediaSessionNativeBridge {
  MethodChannelMediaSessionBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.nexus/media_session');

  final MethodChannel _channel;

  @override
  Future<Map<String, Object?>?> request(MediaSessionActivity activity) async {
    try {
      final response = await _channel.invokeMapMethod<String, Object?>(
        'request',
        activity.toArguments(),
      );
      return response;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> release(MediaSessionActivity activity) async {
    try {
      await _channel.invokeMethod<void>('release', activity.toArguments());
    } on MissingPluginException {
      // Dart arbitration remains fully functional before native wiring exists.
    }
  }

  @override
  Future<void> background({required bool entering}) async {
    try {
      await _channel.invokeMethod<void>('background', <String, Object>{
        'entering': entering,
      });
    } on MissingPluginException {
      // Safe on unsupported platforms and in widget/unit tests.
    }
  }

  @override
  void setEventHandler(
    Future<void> Function(String event, Map<String, Object?> arguments)?
    handler,
  ) {
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      final raw = call.arguments;
      final arguments = raw is Map
          ? Map<String, Object?>.from(raw)
          : const <String, Object?>{};
      await handler(call.method, arguments);
    });
  }
}

/// Single serialized owner of app-level camera/microphone/audio activities.
///
/// The coordinator deliberately does not own AVPlayer/recorder instances.
/// Clients provide lifecycle hooks and keep their media implementation local,
/// while all AVAudioSession-affecting decisions are made here.
class MediaSessionCoordinator {
  MediaSessionCoordinator({MediaSessionNativeBridge? nativeBridge})
    : _nativeBridge = nativeBridge ?? MethodChannelMediaSessionBridge() {
    _nativeBridge.setEventHandler(_handleNativeEvent);
  }

  static final MediaSessionCoordinator instance = MediaSessionCoordinator();

  final MediaSessionNativeBridge _nativeBridge;
  final ValueNotifier<MediaSessionDebugSnapshot> debugSnapshot =
      ValueNotifier<MediaSessionDebugSnapshot>(
        const MediaSessionDebugSnapshot.idle(),
      );

  MediaSessionActivity _current = const MediaSessionActivity.idle();
  MediaSessionClientHooks _currentHooks = const MediaSessionClientHooks();
  Future<void> _tail = Future<void>.value();
  static final Object _hookExecutionZoneKey = Object();
  Object? _activeHookExecutionToken;
  bool _retainedDuringInterruption = false;
  bool _disposed = false;

  MediaSessionActivity get currentActivity => _current;

  Future<MediaSessionRequestResult> request(
    MediaSessionActivity activity, {
    MediaSessionClientHooks hooks = const MediaSessionClientHooks(),
  }) => _serial(() async {
    activity.validate();
    if (activity.isIdle) {
      if (!_current.isIdle) {
        await _preemptCurrent(MediaSessionConflictReason.explicitIdleRequest);
      }
      return MediaSessionRequestResult(
        outcome: MediaSessionRequestOutcome.acquired,
        requested: activity,
        active: _current,
      );
    }

    if (activity == _current) {
      // Reasserting the native configuration matters after an interruption:
      // iOS may have deactivated AVAudioSession while the AVPlayer and its
      // ownership permit intentionally remained alive. Never report an
      // acquired permit when native explicitly rejected that configuration.
      final nativeState = await _nativeBridge.request(activity);
      if (_nativeConfigurationWasRejected(nativeState)) {
        _publish(
          activity: _current,
          nativeState: nativeState,
          lastEvent: 'request-denied:${activity.kind.name}',
          lastError: _nativeConfigurationError(nativeState),
        );
        return MediaSessionRequestResult(
          outcome: MediaSessionRequestOutcome.deniedByNativeConfiguration,
          requested: activity,
          active: _current,
        );
      }
      _currentHooks = hooks;
      _retainedDuringInterruption = false;
      _publish(
        activity: activity,
        nativeState: nativeState,
        lastEvent: 'request-refresh:${activity.kind.name}',
      );
      return MediaSessionRequestResult(
        outcome: MediaSessionRequestOutcome.alreadyActive,
        requested: activity,
        active: _current,
      );
    }

    final transfersVideoOwnership = _isVideoOwnershipTransfer(
      _current,
      activity,
    );

    if (!transfersVideoOwnership &&
        !_current.isIdle &&
        activity.priority < _current.priority) {
      if (activity.allowsMutedCoexistence) {
        await _invokeHook(
          hooks.onMute,
          MediaSessionConflictReason.preemptedByPlayback,
        );
        return MediaSessionRequestResult(
          outcome: MediaSessionRequestOutcome.allowedMuted,
          requested: activity,
          active: _current,
        );
      }
      return MediaSessionRequestResult(
        outcome: MediaSessionRequestOutcome.deniedByPriority,
        requested: activity,
        active: _current,
      );
    }

    if (!transfersVideoOwnership &&
        !_current.isIdle &&
        !_canReplaceEqualPriority(activity)) {
      return MediaSessionRequestResult(
        outcome: MediaSessionRequestOutcome.deniedByPriority,
        requested: activity,
        active: _current,
      );
    }

    if (!_current.isIdle) {
      if (transfersVideoOwnership) {
        // Inline/fullscreen/PiP are surfaces of the same native player. Never
        // invoke release-resources or deactivate AVAudioSession while
        // transferring ownership. The following native request atomically
        // replaces the owner and preserves AirPlay/PiP routing.
      } else if (_current.allowsMutedCoexistence && activity.isVoicePlayback) {
        // The muted visual keeps rendering, but it never owns audio. Transfer
        // AVAudioSession to voice without pausing the story/editor preview.
        await _nativeBridge.release(_current);
        _current = const MediaSessionActivity.idle();
        _currentHooks = const MediaSessionClientHooks();
      } else {
        await _preemptCurrent(_reasonFor(activity));
      }
    }

    final nativeState = await _nativeBridge.request(activity);
    if (_nativeConfigurationWasRejected(nativeState)) {
      // A failed fullscreen <-> PiP hand-off leaves the previous surface as
      // owner. Other requests have already preempted their predecessor, so
      // they safely fail back to idle.
      if (!transfersVideoOwnership) {
        _current = const MediaSessionActivity.idle();
        _currentHooks = const MediaSessionClientHooks();
      }
      _publish(
        activity: _current,
        nativeState: nativeState,
        lastEvent: 'request-denied:${activity.kind.name}',
        lastError: _nativeConfigurationError(nativeState),
      );
      return MediaSessionRequestResult(
        outcome: MediaSessionRequestOutcome.deniedByNativeConfiguration,
        requested: activity,
        active: _current,
      );
    }
    _current = activity;
    _currentHooks = hooks;
    _retainedDuringInterruption = false;
    _publish(
      activity: activity,
      nativeState: nativeState,
      lastEvent: 'request:${activity.kind.name}',
    );
    return MediaSessionRequestResult(
      outcome: MediaSessionRequestOutcome.acquired,
      requested: activity,
      active: _current,
    );
  });

  /// Releases only when [activity] is still the active owner. A delayed release
  /// from a preempted client cannot tear down the newer owner's audio session.
  Future<bool> release(MediaSessionActivity activity) => _serial(() async {
    if (activity != _current) return false;
    await _nativeBridge.release(activity);
    _current = const MediaSessionActivity.idle();
    _currentHooks = const MediaSessionClientHooks();
    _retainedDuringInterruption = false;
    _publish(activity: _current, lastEvent: 'release:${activity.kind.name}');
    return true;
  });

  Future<void> handleInterruption(
    MediaSessionInterruption interruption,
  ) => _serial(() async {
    if (interruption == MediaSessionInterruption.began) {
      if (!_current.isIdle) {
        if (_current.isOneTimePlayback) {
          // Once playback has started, interruption is terminal for the
          // secure viewer and its stop hook owns consume/key cleanup.
          await _stopAndRelease(MediaSessionConflictReason.systemInterruption);
        } else if (_retainsResourcesAcrossRecoverablePause(_current)) {
          await _pauseRetainingOwnership(
            MediaSessionConflictReason.systemInterruption,
          );
          _retainedDuringInterruption = true;
        } else {
          await _pauseAndRelease(MediaSessionConflictReason.systemInterruption);
        }
      }
      _publish(
        activity: _current,
        interrupted: true,
        lastEvent: 'interruption:began',
      );
    } else {
      // Never auto-resume capture/playback after a system interruption.
      Map<String, Object?>? nativeState;
      String? nativeError;
      if (_retainedDuringInterruption && !_current.isIdle) {
        nativeState = await _nativeBridge.request(_current);
        if (_nativeConfigurationWasRejected(nativeState)) {
          // Keep the paused player/session alive. A later explicit user
          // request can retry configuration, but playback is not resumed.
          nativeError = _nativeConfigurationError(nativeState);
        } else {
          _retainedDuringInterruption = false;
        }
      }
      _publish(
        activity: _current,
        nativeState: nativeState,
        interrupted: false,
        lastEvent: 'interruption:ended',
        lastError: nativeError,
      );
    }
  });

  Future<void> handleRouteChange(MediaSessionRouteChange change) =>
      _serial(() async {
        if (change == MediaSessionRouteChange.oldDeviceUnavailable &&
            !_current.isIdle) {
          if (_current.isOneTimePlayback) {
            // Removing AirPods/headphones ends the secure viewing session. A
            // normal voice note is paused, but a one-time note must not remain
            // replayable after its private route disappears.
            await _stopAndRelease(MediaSessionConflictReason.audioRouteLost);
          } else if (_retainsResourcesAcrossRecoverablePause(_current)) {
            await _pauseRetainingOwnership(
              MediaSessionConflictReason.audioRouteLost,
            );
          } else {
            await _pauseAndRelease(MediaSessionConflictReason.audioRouteLost);
          }
        }
        _publish(
          activity: _current,
          currentRoute: change.name,
          lastEvent: 'route:${change.name}',
        );
      });

  Future<void> handleBackground({required bool entering}) => _serial(() async {
    await _nativeBridge.background(entering: entering);
    if (entering && !_current.isIdle) {
      if (_current.mayContinueInBackground) {
        // Native PiP and explicitly background-capable playback retain the
        // same session. The native owner is responsible for pausing when PiP
        // did not actually start.
      } else if (_current.isOneTimePlayback) {
        // A background transition after playback begins is terminal. The
        // client's stop hook owns consume + plaintext/key cleanup.
        await _stopAndRelease(
          MediaSessionConflictReason.applicationBackgrounded,
        );
      } else if (_current.isRecording || _current.isDraftPreview) {
        await _pauseAndRelease(
          MediaSessionConflictReason.applicationBackgrounded,
        );
      } else if (_current.isVisualPlayback) {
        await _stopAndRelease(
          MediaSessionConflictReason.applicationBackgrounded,
        );
      }
    }
    _publish(
      activity: _current,
      backgrounded: entering,
      lastEvent: entering ? 'background:entered' : 'background:exited',
    );
  });

  /// Terminates an active player when its message/asset authorization changes.
  /// Delayed events for another session are harmless no-ops.
  Future<bool> handleAccessRevoked({
    String? messageId,
    String? sessionId,
    bool sourceDeleted = false,
  }) {
    var stopped = false;
    return _serial(() async {
      if (_current.isIdle) return;
      final matchesMessage =
          messageId != null &&
          messageId.trim().isNotEmpty &&
          _current.messageId == messageId;
      final matchesSession =
          sessionId != null &&
          sessionId.trim().isNotEmpty &&
          _current.sessionId == sessionId;
      if (!matchesMessage && !matchesSession) return;
      await _stopAndRelease(
        sourceDeleted
            ? MediaSessionConflictReason.sourceMessageDeleted
            : MediaSessionConflictReason.mediaAccessRevoked,
      );
      stopped = true;
    }).then((_) => stopped);
  }

  Future<void> _preemptCurrent(MediaSessionConflictReason reason) async {
    final current = _current;
    if (current.isIdle) return;
    final hooks = _currentHooks;

    // Detach the old logical owner before invoking client code. A hook is
    // allowed to synchronously request idle (for example while stopping an
    // AVPlayer). Leaving the old owner installed would recursively invoke the
    // same hook forever when that nested request is evaluated.
    _current = const MediaSessionActivity.idle();
    _currentHooks = const MediaSessionClientHooks();
    _retainedDuringInterruption = false;

    try {
      if ((current.isOneTimePlayback || current.isPictureInPicture) &&
          reason != MediaSessionConflictReason.explicitIdleRequest) {
        await _invokeHook(hooks.onStop, reason);
      } else if (current.isNormalVideoPlayback &&
          reason != MediaSessionConflictReason.explicitIdleRequest) {
        await _invokeHook(hooks.onPause, reason);
      } else if (current.isProfileVideo &&
          reason != MediaSessionConflictReason.explicitIdleRequest) {
        await _invokeHook(hooks.onMute, reason);
      } else if ((current.isStoryVideo || current.isMediaEditorPreview) &&
          reason != MediaSessionConflictReason.explicitIdleRequest) {
        await _invokeHook(hooks.onPause, reason);
      } else if (current.isRecording) {
        await _invokeHook(hooks.onPause, reason);
      } else {
        await _invokeHook(hooks.onStop, reason);
      }
    } finally {
      try {
        await _invokeHook(hooks.onReleaseResources, reason);
      } finally {
        // Client cleanup must not be able to strand the native audio/camera
        // session after the logical owner has already been detached.
        await _nativeBridge.release(current);
      }
    }
  }

  Future<void> _pauseRetainingOwnership(
    MediaSessionConflictReason reason,
  ) async {
    // onPause must only stop the playback clock. It must not dispose AVPlayer,
    // detach the stable AVPlayerLayer, stop PiP, or release AVAudioSession.
    final activity = _current;
    final hooks = _currentHooks;
    _currentHooks = const MediaSessionClientHooks();
    try {
      await _invokeHook(hooks.onPause, reason);
    } finally {
      // A nested idle request from the hook may have released ownership. Only
      // restore callbacks when the same activity is still the current owner.
      if (_current == activity) {
        _currentHooks = hooks;
      }
    }
  }

  Future<void> _pauseAndRelease(MediaSessionConflictReason reason) async {
    final current = _current;
    final hooks = _currentHooks;
    _current = const MediaSessionActivity.idle();
    _currentHooks = const MediaSessionClientHooks();
    _retainedDuringInterruption = false;
    try {
      await _invokeHook(hooks.onPause, reason);
    } finally {
      try {
        await _invokeHook(hooks.onReleaseResources, reason);
      } finally {
        await _nativeBridge.release(current);
      }
    }
  }

  Future<void> _stopAndRelease(MediaSessionConflictReason reason) async {
    final current = _current;
    final hooks = _currentHooks;
    _current = const MediaSessionActivity.idle();
    _currentHooks = const MediaSessionClientHooks();
    _retainedDuringInterruption = false;
    try {
      await _invokeHook(hooks.onStop, reason);
    } finally {
      try {
        await _invokeHook(hooks.onReleaseResources, reason);
      } finally {
        await _nativeBridge.release(current);
      }
    }
  }

  bool _retainsResourcesAcrossRecoverablePause(MediaSessionActivity activity) =>
      activity.isNormalVideoPlayback ||
      activity.isPictureInPicture ||
      activity.isBrowserPlayback;

  bool _nativeConfigurationWasRejected(Map<String, Object?>? state) =>
      state?['configured'] == false;

  String _nativeConfigurationError(Map<String, Object?>? state) {
    final detail = state?['error']?.toString().trim();
    return detail == null || detail.isEmpty
        ? 'Native media-session configuration was rejected'
        : detail;
  }

  bool _canReplaceEqualPriority(MediaSessionActivity incoming) {
    if (incoming.priority != _current.priority) return true;
    // Never let a second recorder steal camera/microphone from active capture.
    if (incoming.isRecording && _current.isRecording) return false;
    return true;
  }

  bool _isVideoOwnershipTransfer(
    MediaSessionActivity current,
    MediaSessionActivity incoming,
  ) {
    final currentSession = current.sessionId?.trim();
    final incomingSession = incoming.sessionId?.trim();
    if (currentSession == null ||
        currentSession.isEmpty ||
        incomingSession == null ||
        incomingSession.isEmpty ||
        currentSession != incomingSession) {
      return false;
    }
    bool ownsVideoSession(MediaSessionActivity activity) =>
        activity.isNormalVideoPlayback ||
        activity.isPictureInPicture ||
        activity.isBrowserPlayback;
    return ownsVideoSession(current) && ownsVideoSession(incoming);
  }

  MediaSessionConflictReason _reasonFor(MediaSessionActivity incoming) {
    if (incoming.isRecording) {
      return MediaSessionConflictReason.preemptedByRecording;
    }
    if (incoming.isDraftPreview) {
      return MediaSessionConflictReason.preemptedByPreview;
    }
    if (incoming.isOneTimePlayback) {
      return MediaSessionConflictReason.preemptedByOneTimePlayback;
    }
    if (incoming.isVideoCall) {
      return MediaSessionConflictReason.preemptedByVideoCall;
    }
    if (incoming.isPictureInPicture) {
      return MediaSessionConflictReason.preemptedByPictureInPicture;
    }
    if (incoming.isNormalVideoPlayback || incoming.isBrowserPlayback) {
      return MediaSessionConflictReason.preemptedByVideoPlayback;
    }
    if (incoming.isVoicePlayback) {
      return MediaSessionConflictReason.preemptedByPlayback;
    }
    if (incoming.isStoryVideo) {
      return MediaSessionConflictReason.preemptedByStoryVideo;
    }
    if (incoming.isMediaEditorPreview) {
      return MediaSessionConflictReason.preemptedByMediaEditor;
    }
    return MediaSessionConflictReason.preemptedByProfileVideo;
  }

  Future<void> _invokeHook(
    FutureOr<void> Function(MediaSessionConflictReason reason)? hook,
    MediaSessionConflictReason reason,
  ) async {
    if (hook == null) return;
    final previousToken = _activeHookExecutionToken;
    final token = Object();
    _activeHookExecutionToken = token;
    try {
      // Client code runs in a deliberately re-entrant zone. The normal serial
      // queue remains closed to unrelated callers, preserving request order,
      // while a request awaited by this exact hook can execute immediately
      // instead of waiting behind the operation that is waiting for the hook.
      await runZoned<Future<void>>(
        () async => hook(reason),
        zoneValues: <Object, Object>{_hookExecutionZoneKey: token},
      );
    } finally {
      _activeHookExecutionToken = previousToken;
    }
  }

  Future<void> _handleNativeEvent(
    String event,
    Map<String, Object?> arguments,
  ) async {
    switch (event) {
      case 'interruptionBegan':
        await handleInterruption(MediaSessionInterruption.began);
      case 'interruptionEnded':
        await handleInterruption(MediaSessionInterruption.ended);
      case 'routeChange':
        final reason = arguments['reason']?.toString();
        final change = MediaSessionRouteChange.values.firstWhere(
          (value) => value.name == reason,
          orElse: () => MediaSessionRouteChange.unknown,
        );
        await handleRouteChange(change);
      default:
        _publish(
          activity: _current,
          lastEvent: 'native:$event',
          nativeState: arguments,
        );
    }
  }

  void _publish({
    required MediaSessionActivity activity,
    Map<String, Object?>? nativeState,
    String? audioCategory,
    String? currentRoute,
    bool? interrupted,
    bool? backgrounded,
    String? lastEvent,
    String? lastError,
  }) {
    final previous = debugSnapshot.value;
    debugSnapshot.value = previous.copyWith(
      activity: activity,
      audioCategory:
          audioCategory ?? nativeState?['audio_category']?.toString(),
      currentRoute: currentRoute ?? nativeState?['route']?.toString(),
      interrupted: interrupted,
      backgrounded: backgrounded,
      generation: previous.generation + 1,
      lastEvent: lastEvent,
      lastError: lastError,
      clearError: lastError == null,
    );
  }

  Future<T> _serial<T>(Future<T> Function() operation) {
    if (_disposed) {
      return Future<T>.error(StateError('MediaSessionCoordinator is disposed'));
    }
    final hookToken = Zone.current[_hookExecutionZoneKey];
    if (hookToken != null && identical(hookToken, _activeHookExecutionToken)) {
      // `_invokeHook` has suspended the coordinator's critical section for
      // this callback only. Executing its nested command directly is safe:
      // resource-releasing paths detach the old logical owner before hooks,
      // and unrelated callers remain queued on `_tail`.
      return Future<T>.sync(operation);
    }
    final completer = Completer<T>();
    _tail = _tail.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await operation());
      } on Object catch (error, stackTrace) {
        _publish(
          activity: _current,
          lastEvent: 'error',
          lastError: error.toString(),
        );
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _nativeBridge.setEventHandler(null);
    debugSnapshot.dispose();
  }
}
