import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../integration/nexus_resource_coordinator.dart';
import '../../../services/media_session_coordinator.dart';
import '../data/twitch_metadata_service.dart';
import '../domain/twitch_models.dart';
import '../platform/twitch_player_platform.dart';

enum TwitchOpenOutcome { opened, alreadyOpen, conflict }

@immutable
final class TwitchOpenResult {
  const TwitchOpenResult(this.outcome, this.session);

  final TwitchOpenOutcome outcome;
  final TwitchStreamSession? session;
}

typedef TwitchExternalNavigationHandler = FutureOr<void> Function(Uri url);

/// Single owner of the one allowed official Twitch embed session.
///
/// It never receives a media playlist URL and never constructs an AVPlayer.
/// The native owner retains one WKWebView while Flutter moves its surface
/// between fullscreen and the in-app mini-player.
final class TwitchStreamCoordinator extends ChangeNotifier {
  TwitchStreamCoordinator({
    required TwitchMetadataService metadataService,
    TwitchPlayerPlatform? platform,
    MediaSessionCoordinator? mediaSessions,
    NexusResourceCoordinator? resources,
    TwitchEmbedConfiguration configuration =
        const TwitchEmbedConfiguration.production(),
    this.statusPollInterval = const Duration(seconds: 45),
    this.onExternalNavigation,
    String Function()? sessionIdFactory,
  }) : _metadataService = metadataService,
       _platform = platform ?? MethodChannelTwitchPlayerPlatform(),
       _mediaSessions = mediaSessions ?? MediaSessionCoordinator.instance,
       _resources = resources ?? NexusResourceCoordinator.instance,
       _configuration = configuration,
       _sessionIdFactory = sessionIdFactory ?? _defaultSessionId {
    _eventSubscription = _platform.events.listen(
      _enqueueNativeEvent,
      onError: _handleNativeStreamError,
    );
  }

  static final TwitchStreamCoordinator instance = TwitchStreamCoordinator(
    metadataService: DioTwitchMetadataService.shared,
  );

  final TwitchMetadataService _metadataService;
  final TwitchPlayerPlatform _platform;
  final MediaSessionCoordinator _mediaSessions;
  final NexusResourceCoordinator _resources;
  final TwitchEmbedConfiguration _configuration;
  final String Function() _sessionIdFactory;
  final Duration statusPollInterval;
  final TwitchExternalNavigationHandler? onExternalNavigation;

  TwitchStreamSession? _session;
  TwitchPlayerCapabilities _capabilities =
      const TwitchPlayerCapabilities.unsupported();
  StreamSubscription<TwitchNativeEvent>? _eventSubscription;
  Timer? _statusTimer;
  MediaSessionActivity? _ownedMediaActivity;
  NexusResourcePermit? _resourcePermit;
  Future<void> _nativeEventTail = Future<void>.value();
  bool _opening = false;
  bool _disposed = false;

  static int _sequence = 0;

  static String _defaultSessionId() {
    _sequence += 1;
    return 'twitch-${DateTime.now().microsecondsSinceEpoch}-$_sequence';
  }

  TwitchStreamSession? get session => _session;
  TwitchPlayerCapabilities get capabilities => _capabilities;
  bool get hasActiveSession => _session != null;
  bool get isOpening => _opening;

  Future<TwitchOpenResult> open({
    required TwitchContentReference reference,
    required TwitchSourceContext sourceContext,
    TwitchContentMetadata? metadata,
    bool replaceCurrent = false,
  }) async {
    _ensureUsable();
    if (!sourceContext.isValid) {
      throw const TwitchPlayerException('invalid_source_context');
    }
    final current = _session;
    if (current != null) {
      if (current.reference.kind == reference.kind &&
          current.reference.identifier == reference.identifier) {
        return TwitchOpenResult(TwitchOpenOutcome.alreadyOpen, current);
      }
      if (!replaceCurrent) {
        return TwitchOpenResult(TwitchOpenOutcome.conflict, current);
      }
      await close();
    }
    if (_opening) {
      return const TwitchOpenResult(TwitchOpenOutcome.conflict, null);
    }

    _opening = true;
    notifyListeners();
    try {
      _configuration.validate();
      _capabilities = await _platform.capabilities();
      final resolved = metadata ?? await _metadataService.resolve(reference);
      final newSession = TwitchStreamSession(
        id: _sessionIdFactory(),
        reference: reference,
        metadata: resolved,
        sourceContext: sourceContext,
        playbackPhase: TwitchPlaybackPhase.loading,
        presentationMode: TwitchPresentationMode.fullscreen,
        viewerPhase: TwitchViewerPhase.presenting,
      );
      final resourcePermit = await _resources.request(
        NexusResourceActivity.twitchStream,
        ownerId: newSession.id,
      );
      if (!resourcePermit.granted) {
        throw const TwitchPlayerException('resource_budget_exhausted');
      }
      _resourcePermit = resourcePermit;
      _session = newSession;
      notifyListeners();
      await _platform.prepare(
        session: newSession,
        configuration: _configuration,
      );
      // `prepare` only starts the wrapper navigation. The controlled page (or
      // its official embed) owns readiness and reports it through native
      // events. Do not reveal a play-ready UI before that signal.
      _startStatusPollingIfNeeded();
      notifyListeners();
      return TwitchOpenResult(TwitchOpenOutcome.opened, _session);
    } catch (error) {
      final failed = _session;
      _session = null;
      if (failed != null) {
        try {
          await _platform.disposeSession(failed.id);
        } on Object {
          // Preparation may have failed before native session creation.
        }
      }
      await _releaseMedia();
      await _releaseResource();
      notifyListeners();
      rethrow;
    } finally {
      _opening = false;
      notifyListeners();
    }
  }

  Future<void> play() async {
    final current = _requireSession();
    final acquired = await _acquireMedia(current);
    if (!acquired) {
      _session = current.copyWith(
        playbackPhase: TwitchPlaybackPhase.paused,
        viewerPhase: TwitchViewerPhase.waitingForUserGesture,
        errorCode: 'media_session_denied',
      );
      notifyListeners();
      return;
    }
    await _platform.play(current.id);
  }

  Future<void> pause() async {
    final current = _requireSession();
    await _pauseNative(current);
    _session = current.copyWith(
      playbackPhase: TwitchPlaybackPhase.paused,
      viewerPhase: _viewerPhaseForPresentation(current.presentationMode),
      firstFrameRendered: current.reference.kind == TwitchContentKind.clip
          ? false
          : current.firstFrameRendered,
      clearError: true,
    );
    await _releaseMedia();
    notifyListeners();
  }

  void beginMiniPlayerTransition() {
    final current = _requireSession();
    if (current.presentationMode == TwitchPresentationMode.inAppMiniPlayer) {
      return;
    }
    _session = current.copyWith(
      viewerPhase: TwitchViewerPhase.enteringMiniPlayer,
    );
    notifyListeners();
  }

  void cancelMiniPlayerTransition() {
    final current = _requireSession();
    if (current.viewerPhase != TwitchViewerPhase.enteringMiniPlayer) return;
    _session = current.copyWith(viewerPhase: _viewerPhaseForPlayback(current));
    notifyListeners();
  }

  void enterMiniPlayer() {
    final current = _requireSession();
    _session = current.copyWith(
      presentationMode: TwitchPresentationMode.inAppMiniPlayer,
      viewerPhase: TwitchViewerPhase.miniPlayer,
    );
    notifyListeners();
  }

  void restoreFullscreen() {
    final current = _requireSession();
    _session = current.copyWith(
      presentationMode: TwitchPresentationMode.fullscreen,
      viewerPhase: TwitchViewerPhase.restoring,
    );
    notifyListeners();
  }

  void markFullscreenRestored() {
    final current = _requireSession();
    if (current.presentationMode != TwitchPresentationMode.fullscreen ||
        current.viewerPhase != TwitchViewerPhase.restoring) {
      return;
    }
    _session = current.copyWith(viewerPhase: _viewerPhaseForPlayback(current));
    notifyListeners();
  }

  /// Retries inside the retained WKWebView and still requires a fresh user
  /// gesture before playback. It never reconstructs a direct media URL.
  Future<void> retryPlayback() async {
    final current = _requireSession();
    _session = current.copyWith(
      playbackPhase: TwitchPlaybackPhase.loading,
      viewerPhase: TwitchViewerPhase.presenting,
      firstFrameRendered: false,
      clearError: true,
    );
    notifyListeners();
    try {
      await _platform.reload(current.id);
    } on Object catch (error) {
      final latest = _session;
      if (latest == null || latest.id != current.id) return;
      _session = latest.copyWith(
        playbackPhase: TwitchPlaybackPhase.failed,
        viewerPhase: TwitchViewerPhase.failed,
        errorCode: _errorCode(error),
      );
      notifyListeners();
    }
  }

  Future<bool> requestSystemPictureInPicture() async {
    final current = _requireSession();
    if (!_capabilities.canRequestSystemPictureInPicture) return false;
    _session = current.copyWith(
      viewerPhase: TwitchViewerPhase.enteringSystemPictureInPicture,
    );
    notifyListeners();
    final accepted = await _platform.requestSystemPictureInPicture(current.id);
    if (!accepted) {
      _session = current.copyWith(
        viewerPhase: _viewerPhaseForPresentation(current.presentationMode),
      );
      notifyListeners();
    }
    return accepted;
  }

  Future<void> markSourceUnavailable({String code = 'source_revoked'}) async {
    final current = _session;
    if (current == null) return;
    _session = current.copyWith(
      playbackPhase: TwitchPlaybackPhase.failed,
      viewerPhase: TwitchViewerPhase.failed,
      errorCode: code,
    );
    notifyListeners();
    await _pauseNative(current);
    await _releaseMedia();
  }

  Future<void> close() async {
    final current = _session;
    _session = null;
    _statusTimer?.cancel();
    _statusTimer = null;
    notifyListeners();
    if (current != null) {
      try {
        await _platform.disposeSession(current.id);
      } finally {
        await _releaseMedia();
        await _releaseResource();
      }
    } else {
      await _releaseResource();
    }
  }

  Future<bool> _acquireMedia(TwitchStreamSession current) async {
    if (_ownedMediaActivity != null) return true;
    final activity = MediaSessionActivity.browserPlayback(
      tabId: current.sourceContext.mediaSessionScopeId,
      sessionId: current.id,
      backgroundContinuationAllowed:
          current.presentationMode ==
          TwitchPresentationMode.systemPictureInPicture,
    );
    final result = await _mediaSessions.request(
      activity,
      hooks: MediaSessionClientHooks(
        onPause: (_) => _pauseFromMediaConflict(),
        // MediaSessionCoordinator is currently inside its own serialized
        // preemption transaction. Calling close()/release from this hook would
        // enqueue behind that transaction and deadlock. Pause the official
        // embed and relinquish our local ownership marker; the coordinator
        // itself releases AVAudioSession immediately after the hook returns.
        onStop: (_) => _pauseFromMediaConflict(relinquishOwnership: true),
      ),
    );
    if (!result.acquired) return false;
    _ownedMediaActivity = activity;
    return true;
  }

  Future<void> _pauseFromMediaConflict({
    bool relinquishOwnership = false,
  }) async {
    final current = _session;
    if (current == null) return;
    await _pauseNative(current);
    if (relinquishOwnership) _ownedMediaActivity = null;
    _session = current.copyWith(
      playbackPhase: TwitchPlaybackPhase.paused,
      viewerPhase: _viewerPhaseForPresentation(current.presentationMode),
      firstFrameRendered: current.reference.kind == TwitchContentKind.clip
          ? false
          : current.firstFrameRendered,
    );
    notifyListeners();
  }

  Future<void> _pauseNative(TwitchStreamSession session) =>
      session.reference.kind == TwitchContentKind.clip
      // Twitch documents Clips as a non-interactive iframe without pause().
      // Reloading the controlled gate is the only official way to stop it
      // while retaining the same WKWebView for a later explicit restart.
      ? _platform.reload(session.id)
      : _platform.pause(session.id);

  Future<void> _releaseMedia() async {
    final activity = _ownedMediaActivity;
    _ownedMediaActivity = null;
    if (activity != null) await _mediaSessions.release(activity);
  }

  Future<void> _releaseResource() async {
    final permit = _resourcePermit;
    _resourcePermit = null;
    if (permit != null) await _resources.releasePermit(permit);
  }

  void _enqueueNativeEvent(TwitchNativeEvent event) {
    _nativeEventTail = _nativeEventTail
        .then((_) => _handleNativeEvent(event))
        .catchError((Object error, StackTrace stackTrace) {
          _handleNativeStreamError(error, stackTrace);
        });
  }

  Future<void> _handleNativeEvent(TwitchNativeEvent event) async {
    final current = _session;
    if (current == null || current.id != event.sessionId) return;
    if (_shouldIgnoreNativeEvent(current, event.kind)) return;
    switch (event.kind) {
      case TwitchNativeEventKind.ready:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.waitingForUserGesture,
          viewerPhase: TwitchViewerPhase.waitingForUserGesture,
        );
      case TwitchNativeEventKind.userGesture:
        final acquired = await _acquireMedia(current);
        if (!acquired) await _pauseNative(current);
      case TwitchNativeEventKind.playbackBlocked:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.waitingForUserGesture,
          viewerPhase: TwitchViewerPhase.waitingForUserGesture,
          errorCode: 'playback_blocked',
        );
      case TwitchNativeEventKind.playing:
        if (_ownedMediaActivity == null) {
          final acquired = await _acquireMedia(current);
          if (!acquired) {
            await _pauseNative(current);
            return;
          }
        }
        final active = _session;
        if (active == null || active.id != current.id) return;
        _session = active.copyWith(
          playbackPhase: TwitchPlaybackPhase.playing,
          viewerPhase:
              active.presentationMode == TwitchPresentationMode.inAppMiniPlayer
              ? TwitchViewerPhase.miniPlayer
              : TwitchViewerPhase.playing,
          firstFrameRendered: true,
          clearError: true,
        );
      case TwitchNativeEventKind.paused:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.paused,
          viewerPhase: _viewerPhaseForPresentation(current.presentationMode),
        );
        await _releaseMedia();
      case TwitchNativeEventKind.buffering:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.buffering,
          viewerPhase: TwitchViewerPhase.buffering,
        );
      case TwitchNativeEventKind.offline:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.offline,
          viewerPhase: TwitchViewerPhase.offline,
        );
        await _releaseMedia();
      case TwitchNativeEventKind.ended:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.ended,
          viewerPhase: TwitchViewerPhase.ended,
        );
        await _releaseMedia();
      case TwitchNativeEventKind.systemPictureInPictureChanged:
        final active = event.payload['active'] == true;
        final updated = current.copyWith(
          presentationMode: active
              ? TwitchPresentationMode.systemPictureInPicture
              : TwitchPresentationMode.fullscreen,
          viewerPhase: active
              ? TwitchViewerPhase.systemPictureInPicture
              : TwitchViewerPhase.restoring,
        );
        _session = updated;
        if (current.playbackPhase == TwitchPlaybackPhase.playing) {
          await _releaseMedia();
          final acquired = await _acquireMedia(updated);
          if (!acquired) await _pauseNative(updated);
        }
      case TwitchNativeEventKind.externalNavigation:
        final rawUrl = event.payload['url']?.toString();
        final url = Uri.tryParse(rawUrl ?? '');
        if (url != null && url.scheme == 'https') {
          await onExternalNavigation?.call(url);
        }
      case TwitchNativeEventKind.authenticationRequired:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.paused,
          viewerPhase: TwitchViewerPhase.failed,
          errorCode: 'twitch_authentication_required',
        );
        await _pauseNative(current);
        await _releaseMedia();
      case TwitchNativeEventKind.failed:
        _session = current.copyWith(
          playbackPhase: TwitchPlaybackPhase.failed,
          viewerPhase: TwitchViewerPhase.failed,
          errorCode: event.payload['code']?.toString() ?? 'native_failure',
        );
        if (current.reference.kind != TwitchContentKind.clip) {
          await _platform.pause(current.id);
        }
        await _releaseMedia();
      case TwitchNativeEventKind.disposed:
        _session = null;
        await _releaseMedia();
        await _releaseResource();
    }
    if (!_disposed) notifyListeners();
  }

  bool _shouldIgnoreNativeEvent(
    TwitchStreamSession current,
    TwitchNativeEventKind event,
  ) {
    if (event == TwitchNativeEventKind.disposed ||
        event == TwitchNativeEventKind.externalNavigation) {
      return false;
    }
    if (current.viewerPhase == TwitchViewerPhase.failed) return true;
    if (current.playbackPhase == TwitchPlaybackPhase.ended ||
        current.playbackPhase == TwitchPlaybackPhase.offline) {
      return event == TwitchNativeEventKind.ready ||
          event == TwitchNativeEventKind.playbackBlocked ||
          event == TwitchNativeEventKind.playing ||
          event == TwitchNativeEventKind.paused ||
          event == TwitchNativeEventKind.buffering;
    }
    return false;
  }

  void _startStatusPollingIfNeeded() {
    _statusTimer?.cancel();
    final channel = _session?.reference.channelLogin;
    if (channel == null || statusPollInterval <= Duration.zero) return;
    _statusTimer = Timer.periodic(statusPollInterval, (_) {
      unawaited(_pollStatus(channel));
    });
  }

  Future<void> _pollStatus(String channel) async {
    final current = _session;
    if (current == null || current.reference.channelLogin != channel) return;
    try {
      final status = await _metadataService.currentStatus(channel);
      final latest = _session;
      if (latest == null || latest.id != current.id) return;
      if (!status.live &&
          latest.playbackPhase != TwitchPlaybackPhase.offline &&
          latest.playbackPhase != TwitchPlaybackPhase.ended) {
        _session = latest.copyWith(
          metadata: latest.metadata.copyWith(live: false),
          playbackPhase: TwitchPlaybackPhase.ended,
          viewerPhase: TwitchViewerPhase.ended,
        );
        await _platform.pause(latest.id);
        await _releaseMedia();
        notifyListeners();
      } else if (status.live && !latest.metadata.live) {
        // The broadcast returned. Refresh the official wrapper but never
        // restart playback without a new explicit user gesture.
        _session = latest.copyWith(
          metadata: latest.metadata.copyWith(live: true),
          playbackPhase: TwitchPlaybackPhase.loading,
          viewerPhase: TwitchViewerPhase.presenting,
          firstFrameRendered: false,
          clearError: true,
        );
        notifyListeners();
        try {
          await _platform.reload(latest.id);
        } on Object catch (error) {
          final active = _session;
          if (active == null || active.id != latest.id) return;
          _session = active.copyWith(
            playbackPhase: TwitchPlaybackPhase.failed,
            viewerPhase: TwitchViewerPhase.failed,
            errorCode: _errorCode(error),
          );
          notifyListeners();
        }
      }
    } on Object {
      // Player state remains authoritative during transient backend failures.
    }
  }

  void _handleNativeStreamError(Object error, StackTrace stackTrace) {
    final current = _session;
    if (current == null) return;
    _session = current.copyWith(
      playbackPhase: TwitchPlaybackPhase.failed,
      viewerPhase: TwitchViewerPhase.failed,
      errorCode: 'native_event_stream_failed',
    );
    notifyListeners();
  }

  TwitchStreamSession _requireSession() {
    final current = _session;
    if (current == null) throw StateError('No active Twitch session');
    return current;
  }

  TwitchViewerPhase _viewerPhaseForPresentation(
    TwitchPresentationMode presentation,
  ) => switch (presentation) {
    TwitchPresentationMode.inAppMiniPlayer => TwitchViewerPhase.miniPlayer,
    TwitchPresentationMode.systemPictureInPicture =>
      TwitchViewerPhase.systemPictureInPicture,
    TwitchPresentationMode.embedded || TwitchPresentationMode.fullscreen =>
      TwitchViewerPhase.waitingForUserGesture,
  };

  TwitchViewerPhase _viewerPhaseForPlayback(TwitchStreamSession session) {
    if (session.presentationMode == TwitchPresentationMode.inAppMiniPlayer) {
      return TwitchViewerPhase.miniPlayer;
    }
    return switch (session.playbackPhase) {
      TwitchPlaybackPhase.playing => TwitchViewerPhase.playing,
      TwitchPlaybackPhase.buffering => TwitchViewerPhase.buffering,
      TwitchPlaybackPhase.offline => TwitchViewerPhase.offline,
      TwitchPlaybackPhase.ended => TwitchViewerPhase.ended,
      TwitchPlaybackPhase.failed => TwitchViewerPhase.failed,
      TwitchPlaybackPhase.loading => TwitchViewerPhase.presenting,
      TwitchPlaybackPhase.idle ||
      TwitchPlaybackPhase.waitingForUserGesture ||
      TwitchPlaybackPhase.paused => TwitchViewerPhase.waitingForUserGesture,
    };
  }

  static String _errorCode(Object error) {
    if (error is TwitchPlayerException) return error.code;
    if (error is TwitchMetadataException) return error.code;
    return error.runtimeType.toString();
  }

  void _ensureUsable() {
    if (_disposed) throw StateError('Twitch coordinator is disposed');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    unawaited(_eventSubscription?.cancel());
    final current = _session;
    _session = null;
    if (current != null) unawaited(_platform.disposeSession(current.id));
    unawaited(_releaseMedia());
    unawaited(_releaseResource());
    super.dispose();
  }
}
