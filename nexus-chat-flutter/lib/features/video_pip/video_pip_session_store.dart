import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/media_session_coordinator.dart';
import 'video_pip_access_validator.dart';
import 'video_pip_coordinator.dart';
import 'video_pip_models.dart';
import 'video_pip_platform.dart';
import 'video_pip_preferences.dart';
import 'video_pip_restore_coordinator.dart';
import 'video_pip_widgets.dart';

typedef NexusVideoSessionRestoreHandler =
    Future<bool> Function(
      NexusVideoSourceContext source,
      NexusVideoSessionStore store,
    );

/// App-level owner of the single regular-video player/session.
///
/// Fullscreen routes and source chat routes are intentionally disposable. The
/// store outlives both, so native PiP can keep the exact same AVPlayer and later
/// ask a session-specific navigation callback to restore Nexus UI.
final class NexusVideoSessionStore extends ChangeNotifier {
  NexusVideoSessionStore({
    NexusVideoPlaybackPlatform? platform,
    MediaSessionCoordinator? mediaSessionCoordinator,
    NexusPiPRestoreCoordinator? restoreCoordinator,
    NexusPlaybackAccessValidator? accessValidator,
    NexusPiPSuppressionStore? pipSuppressionStore,
  }) : _mediaSession =
           mediaSessionCoordinator ?? MediaSessionCoordinator.instance,
       _restoreCoordinator =
           restoreCoordinator ?? NexusPiPRestoreCoordinator.instance,
       _defaultAccessValidator = accessValidator,
       _pipSuppressionStore =
           pipSuppressionStore ?? NexusPiPPreferences.instance {
    playback = NexusVideoPlaybackCoordinator(
      platform: platform,
      onRestoreRequested: _restoreRequested,
    );
    playback.addListener(_playbackChanged);
  }

  static final NexusVideoSessionStore instance = NexusVideoSessionStore();

  final MediaSessionCoordinator _mediaSession;
  final NexusPiPRestoreCoordinator _restoreCoordinator;
  final NexusPlaybackAccessValidator? _defaultAccessValidator;
  final NexusPiPSuppressionStore _pipSuppressionStore;
  late final NexusVideoPlaybackCoordinator playback;

  NexusVideoSessionRestoreHandler? _restoreHandler;
  NexusPlaybackAccessValidator? _accessValidator;
  MediaSessionActivity? _activity;
  String? _syncingPiPSessionId;
  String? _observedSessionId;
  NexusPiPState? _lastPiPState;
  bool _didEnterPiPForObservedSession = false;
  bool _restoringFromPiP = false;
  bool _opening = false;
  String? _presentedFullscreenSessionId;
  int _lifecycleGeneration = 0;
  Future<void> _pendingSuppressionWrite = Future<void>.value();
  bool _disposed = false;

  NexusVideoPlaybackSession? get activeSession => playback.activeSession;
  bool get hasActiveSession => activeSession != null;
  bool get isPiPActive =>
      activeSession?.pipState == NexusPiPState.active ||
      activeSession?.pipState == NexusPiPState.suspended;
  bool get hasFullscreenPresentation =>
      activeSession?.id != null &&
      activeSession?.id == _presentedFullscreenSessionId;

  Future<NexusVideoPlaybackSession> open({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    NexusVideoSessionRestoreHandler? restoreHandler,
    NexusPlaybackAccessValidator? accessValidator,
    bool autoPiPEnabled = false,
  }) async {
    if (_disposed) throw StateError('Video session store is disposed');
    if (_opening) {
      throw const NexusVideoPolicyException('video_open_in_progress');
    }
    // Validate before closing an existing legal session. A malformed new
    // request must not tear down the AVPlayer already owned by the user.
    if (!sourceContext.isValid) {
      throw const NexusVideoPolicyException('invalid_source_context');
    }
    asset.validateForRegularPlayback();
    _opening = true;
    try {
      if (hasActiveSession) await close();
      _restoreHandler = restoreHandler;
      _accessValidator = accessValidator ?? _defaultAccessValidator;
      var effectiveAutoPiPEnabled = autoPiPEnabled;
      if (effectiveAutoPiPEnabled) {
        await _pendingSuppressionWrite;
        try {
          effectiveAutoPiPEnabled = !await _pipSuppressionStore
              .isAutoPiPSuppressed();
        } on Object {
          // A cooldown read failure must not unexpectedly continue video into
          // the background. Manual PiP remains available.
          effectiveAutoPiPEnabled = false;
        }
      }
      if (effectiveAutoPiPEnabled &&
          _requiresMessageAccessValidation(sourceContext)) {
        final decision = await _validateAccess(
          sourceContext: sourceContext,
          asset: asset,
          operation: NexusPlaybackAccessOperation.automaticPictureInPicture,
        );
        // A network or policy failure may not block ordinary foreground video,
        // but it must never opt that video into automatic system PiP.
        effectiveAutoPiPEnabled =
            decision == NexusPlaybackAccessDecision.allowed;
      }
      await playback.refreshPiPSupport();
      final session = await playback.open(
        sourceContext: sourceContext,
        asset: asset,
        autoPiPEnabled: effectiveAutoPiPEnabled,
        autoplay: false,
      );
      final activity = MediaSessionActivity.normalVideoPlayback(
        sessionId: session.id,
        backgroundContinuationAllowed: effectiveAutoPiPEnabled,
      );
      final permit = await _mediaSession.request(
        activity,
        hooks: MediaSessionClientHooks(
          onPause: (_) => playback.pause(),
          onStop: (_) => playback.close(),
          onReleaseResources: (_) => playback.close(),
        ),
      );
      if (!permit.acquired || activeSession?.id != session.id) {
        if (permit.acquired) await _mediaSession.release(activity);
        await playback.close();
        _restoreHandler = null;
        _accessValidator = null;
        throw const NexusVideoPolicyException('media_session_denied');
      }
      _activity = activity;
      await playback.play();
      notifyListeners();
      return playback.activeSession ?? session;
    } catch (_) {
      final activity = _activity;
      _activity = null;
      _restoreHandler = null;
      _accessValidator = null;
      await playback.close();
      if (activity != null) await _mediaSession.release(activity);
      rethrow;
    } finally {
      _opening = false;
    }
  }

  bool claimFullscreenPresentation() {
    final sessionId = activeSession?.id;
    if (sessionId == null) return false;
    if (_presentedFullscreenSessionId == sessionId) return false;
    _presentedFullscreenSessionId = sessionId;
    return true;
  }

  /// Starts system PiP only after a fresh authenticated source check.
  Future<void> startPiP() async {
    final session = activeSession;
    if (session == null) {
      throw const NexusVideoPolicyException('video_session_missing');
    }
    final decision = await _validateAccess(
      sourceContext: session.sourceContext,
      asset: session.asset,
      operation: NexusPlaybackAccessOperation.startPictureInPicture,
    );
    final current = activeSession;
    if (current?.id != session.id || current?.accessRevoked == true) {
      throw const NexusVideoPolicyException('video_session_changed');
    }
    switch (decision) {
      case NexusPlaybackAccessDecision.allowed:
        try {
          // A manual PiP request is an explicit user decision and therefore
          // clears a previous system-close cooldown for future sessions.
          await _pipSuppressionStore.clearAutoPiPSuppression();
        } on Object {
          // Persistence failure must not block this foreground user action.
        }
        await playback.startPiP();
        return;
      case NexusPlaybackAccessDecision.denied:
        await revokeAccess(reason: 'rights_changed');
        throw const NexusVideoPolicyException('pip_access_denied');
      case NexusPlaybackAccessDecision.unavailable:
        throw const NexusVideoPolicyException(
          'pip_access_revalidation_unavailable',
        );
    }
  }

  void releaseFullscreenPresentation(String sessionId) {
    if (_presentedFullscreenSessionId == sessionId) {
      _presentedFullscreenSessionId = null;
    }
  }

  /// AVKit requires the application UI to be restored before its delegate
  /// completion handler is acknowledged. Waiting for the native layer (not
  /// merely a Flutter frame) prevents a transient black PiP-to-app handoff.
  Future<bool> waitForFullscreenSurfaceAttachment({
    required String sessionId,
    bool requireReady = false,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    final deadline = DateTime.now().add(timeout);
    do {
      final current = activeSession;
      if (current?.id != sessionId || current?.accessRevoked == true) {
        return false;
      }
      try {
        if (await playback.isPlayerSurfaceAttached(
          requireReady: requireReady,
        )) {
          return true;
        }
      } on Object {
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 32));
    } while (DateTime.now().isBefore(deadline));
    return false;
  }

  /// Restores a PiP session because the user tapped its source inside Nexus.
  /// This is distinct from the system restore callback but uses the same
  /// ownership transfer: native PiP stops before a Flutter player layer is
  /// attached, so the app can never render a second playback surface.
  Future<bool> restoreActivePiPInApp({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final session = activeSession;
    if (session == null) return false;
    if (session.pipState != NexusPiPState.active &&
        session.pipState != NexusPiPState.suspended) {
      return session.pipState != NexusPiPState.failed && !session.accessRevoked;
    }
    final access = await _validateAccess(
      sourceContext: session.sourceContext,
      asset: session.asset,
      operation: NexusPlaybackAccessOperation.restoreUserInterface,
    );
    if (access != NexusPlaybackAccessDecision.allowed ||
        activeSession?.id != session.id) {
      if (activeSession?.id == session.id) {
        await revokeAccess(reason: 'rights_changed');
      }
      return false;
    }
    _restoringFromPiP = true;
    final completed = Completer<bool>();
    void listener() {
      final current = activeSession;
      if (current == null || current.id != session.id) {
        if (!completed.isCompleted) completed.complete(false);
        return;
      }
      if (current.accessRevoked || current.pipState == NexusPiPState.failed) {
        if (!completed.isCompleted) completed.complete(false);
      } else if (current.pipState == NexusPiPState.stopped ||
          current.pipState == NexusPiPState.possible ||
          current.pipState == NexusPiPState.idle) {
        if (!completed.isCompleted) completed.complete(true);
      }
    }

    playback.addListener(listener);
    try {
      await playback.stopPiP();
      listener();
      return await completed.future.timeout(timeout, onTimeout: () => false);
    } catch (_) {
      return false;
    } finally {
      playback.removeListener(listener);
      if (!completed.isCompleted || !(await _isRestorableSession(session.id))) {
        _restoringFromPiP = false;
      }
    }
  }

  Future<bool> _isRestorableSession(String sessionId) async {
    final current = activeSession;
    return current?.id == sessionId &&
        current?.accessRevoked == false &&
        current?.pipState != NexusPiPState.failed;
  }

  Future<void> attachFullscreenSurface() async {
    final session = activeSession;
    if (session == null) return;
    if (session.pipState == NexusPiPState.active ||
        session.pipState == NexusPiPState.restoring ||
        session.pipState == NexusPiPState.stopping) {
      _restoringFromPiP = true;
    }
    final activity = MediaSessionActivity.normalVideoPlayback(
      sessionId: session.id,
      backgroundContinuationAllowed: session.autoPiPEnabled,
    );
    final permit = await _mediaSession.request(
      activity,
      hooks: MediaSessionClientHooks(
        onPause: (_) => playback.pause(),
        onStop: (_) => playback.close(),
        onReleaseResources: (_) => playback.close(),
      ),
    );
    if (!permit.acquired) {
      throw const NexusVideoPolicyException('media_session_denied');
    }
    _activity = activity;
  }

  Future<void> handleMessageDeleted(String messageId) async {
    final session = activeSession;
    if (session == null || session.sourceContext.messageId != messageId) return;
    await playback.handleMessageDeleted(messageId);
    await _mediaSession.handleAccessRevoked(
      messageId: messageId,
      sessionId: session.id,
      sourceDeleted: true,
    );
    _activity = null;
    _restoreHandler = null;
    _accessValidator = null;
  }

  Future<void> revokeAccess({required String reason}) async {
    final session = activeSession;
    if (session == null) return;
    await playback.revokeAccess(reason: reason);
    await _mediaSession.handleAccessRevoked(
      sessionId: session.id,
      sourceDeleted: false,
    );
    _activity = null;
    _restoreHandler = null;
    _accessValidator = null;
  }

  Future<void> close() async {
    _lifecycleGeneration += 1;
    final activity = _activity;
    _activity = null;
    _restoreHandler = null;
    _accessValidator = null;
    _restoringFromPiP = false;
    _syncingPiPSessionId = null;
    _presentedFullscreenSessionId = null;
    _observedSessionId = null;
    _lastPiPState = null;
    _didEnterPiPForObservedSession = false;
    await playback.close();
    if (activity != null) await _mediaSession.release(activity);
    if (!_disposed) notifyListeners();
  }

  Future<bool> _restoreRequested(NexusVideoSourceContext source) async {
    final session = activeSession;
    if (session == null || session.sourceContext != source) return false;
    final handler = _restoreHandler;
    if (session.accessRevoked) return false;
    final access = await _validateAccess(
      sourceContext: source,
      asset: session.asset,
      operation: NexusPlaybackAccessOperation.restoreUserInterface,
    );
    if (access != NexusPlaybackAccessDecision.allowed ||
        activeSession?.id != session.id) {
      if (activeSession?.id == session.id) {
        await revokeAccess(reason: 'rights_changed');
      }
      return false;
    }
    final restored = handler != null
        ? await handler(source, this)
        : await _restoreCoordinator.restore(source, this);
    // Access can be revoked or the source can be deleted while navigation is
    // loading. Never acknowledge a stale UI as restored in that race.
    final current = activeSession;
    return restored &&
        current?.id == session.id &&
        current?.sourceContext == source &&
        current?.accessRevoked == false &&
        current?.pipState != NexusPiPState.failed;
  }

  bool _requiresMessageAccessValidation(NexusVideoSourceContext source) =>
      source.kind == NexusVideoSourceKind.chatMessage ||
      source.kind == NexusVideoSourceKind.channelPost;

  Future<NexusPlaybackAccessDecision> _validateAccess({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    required NexusPlaybackAccessOperation operation,
  }) async {
    if (!asset.canUsePiP || !sourceContext.isValid) {
      return NexusPlaybackAccessDecision.denied;
    }
    // Browser tabs are revalidated by their workspace-owned restore bridge.
    if (!_requiresMessageAccessValidation(sourceContext)) {
      return NexusPlaybackAccessDecision.allowed;
    }
    final validator = _accessValidator;
    if (validator == null) return NexusPlaybackAccessDecision.unavailable;
    try {
      return await validator.validate(
        sourceContext: sourceContext,
        asset: asset,
        operation: operation,
      );
    } on Object {
      return NexusPlaybackAccessDecision.unavailable;
    }
  }

  void _playbackChanged() {
    if (_disposed) return;
    final session = activeSession;
    if (session?.id != _observedSessionId) {
      _observedSessionId = session?.id;
      _lastPiPState = null;
      _didEnterPiPForObservedSession = false;
      _restoringFromPiP = false;
      _lifecycleGeneration += 1;
    }
    final previousPiPState = _lastPiPState;
    final nextPiPState = session?.pipState;
    _lastPiPState = nextPiPState;

    if (nextPiPState == NexusPiPState.restoring) {
      _restoringFromPiP = true;
    }
    if (nextPiPState == NexusPiPState.active ||
        nextPiPState == NexusPiPState.suspended) {
      _didEnterPiPForObservedSession = true;
    }
    if (nextPiPState == NexusPiPState.active &&
        _syncingPiPSessionId != session?.id) {
      final sessionId = session!.id;
      _syncingPiPSessionId = sessionId;
      unawaited(
        _transferToPiP(session).whenComplete(() {
          if (_syncingPiPSessionId == sessionId) {
            _syncingPiPSessionId = null;
          }
        }),
      );
    } else if (session != null &&
        nextPiPState == NexusPiPState.stopped &&
        previousPiPState != NexusPiPState.stopped) {
      if (_restoringFromPiP) {
        _restoringFromPiP = false;
        _didEnterPiPForObservedSession = false;
        unawaited(_transferBackFromPiP(session));
      } else if (_didEnterPiPForObservedSession && !session.accessRevoked) {
        _didEnterPiPForObservedSession = false;
        // System Close has no Flutter surface to own the player. Dispose the
        // session so hidden audio and a stale PiP permit cannot survive.
        _pendingSuppressionWrite = _persistSystemCloseSuppression();
        unawaited(_pendingSuppressionWrite);
        final generation = _lifecycleGeneration;
        scheduleMicrotask(() {
          if (!_disposed &&
              generation == _lifecycleGeneration &&
              activeSession?.id == session.id &&
              activeSession?.pipState == NexusPiPState.stopped &&
              !_restoringFromPiP) {
            unawaited(close());
          }
        });
      }
    } else if (session != null &&
        nextPiPState == NexusPiPState.failed &&
        _activity?.isPictureInPicture == true) {
      unawaited(close());
    } else if (session == null) {
      final activity = _activity;
      _activity = null;
      if (activity != null) unawaited(_mediaSession.release(activity));
    }
    notifyListeners();
  }

  Future<void> _persistSystemCloseSuppression() async {
    try {
      await _pipSuppressionStore.suppressAutoPiPAfterSystemClose();
    } on Object {
      // The active player is still closed. Failure to persist a best-effort
      // cooldown must never retain hidden playback resources.
    }
  }

  Future<void> _transferToPiP(NexusVideoPlaybackSession session) async {
    final generation = _lifecycleGeneration;
    final activity = MediaSessionActivity.pictureInPicture(
      sessionId: session.id,
    );
    final permit = await _mediaSession.request(
      activity,
      hooks: MediaSessionClientHooks(
        onStop: (_) => playback.close(),
        onPause: (_) => playback.pause(),
        onReleaseResources: (_) => playback.close(),
      ),
    );
    final current = activeSession;
    final isStillCurrent =
        generation == _lifecycleGeneration &&
        current?.id == session.id &&
        (current?.pipState == NexusPiPState.active ||
            current?.pipState == NexusPiPState.suspended);
    if (!isStillCurrent) {
      if (permit.acquired) await _mediaSession.release(activity);
      return;
    }
    if (permit.acquired) {
      _activity = activity;
    } else {
      // The identity check above guarantees this stop cannot affect a newer
      // session opened while the media-session request was in flight.
      await playback.stopPiP();
    }
  }

  Future<void> _transferBackFromPiP(NexusVideoPlaybackSession session) async {
    if (activeSession?.id != session.id || session.accessRevoked) return;
    final activity = MediaSessionActivity.normalVideoPlayback(
      sessionId: session.id,
      backgroundContinuationAllowed: session.autoPiPEnabled,
    );
    final permit = await _mediaSession.request(
      activity,
      hooks: MediaSessionClientHooks(
        onPause: (_) => playback.pause(),
        onStop: (_) => playback.close(),
        onReleaseResources: (_) => playback.close(),
      ),
    );
    if (permit.acquired && activeSession?.id == session.id) {
      _activity = activity;
    } else if (activeSession?.id == session.id) {
      await close();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    playback.removeListener(_playbackChanged);
    unawaited(close());
    playback.dispose();
    super.dispose();
  }
}

/// Fullscreen route bound to [NexusVideoSessionStore]. Starting native PiP
/// detaches this route only after the plugin reports `active`; it never closes
/// the underlying session in that path.
class NexusVideoFullscreenPage extends StatefulWidget {
  const NexusVideoFullscreenPage({super.key, required this.store});

  final NexusVideoSessionStore store;

  /// Presents at most one Flutter surface for the active native session.
  ///
  /// The route future is deliberately not awaited (it completes on pop); one
  /// rendered frame is enough for AVKit's restore completion contract because
  /// the platform view has attached the session's existing AVPlayerLayer.
  static Future<bool> present({
    required NavigatorState navigator,
    required NexusVideoSessionStore store,
  }) async {
    final session = store.activeSession;
    if (session == null || session.accessRevoked || !navigator.mounted) {
      return false;
    }
    if (!store.claimFullscreenPresentation()) {
      return store.hasFullscreenPresentation && navigator.mounted;
    }
    final restoringFromPiP = session.pipState == NexusPiPState.restoring;
    try {
      unawaited(
        navigator
            .push<void>(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => NexusVideoFullscreenPage(store: store),
              ),
            )
            .whenComplete(
              () => store.releaseFullscreenPresentation(session.id),
            ),
      );
      await WidgetsBinding.instance.endOfFrame;
      final current = store.activeSession;
      final surfaceAttached = await store.waitForFullscreenSurfaceAttachment(
        sessionId: session.id,
        requireReady: restoringFromPiP,
      );
      return surfaceAttached &&
          navigator.mounted &&
          current?.id == session.id &&
          current?.accessRevoked == false;
    } catch (_) {
      store.releaseFullscreenPresentation(session.id);
      return false;
    }
  }

  @override
  State<NexusVideoFullscreenPage> createState() =>
      _NexusVideoFullscreenPageState();
}

class _NexusVideoFullscreenPageState extends State<NexusVideoFullscreenPage> {
  bool _leavingForPiP = false;
  bool _explicitlyClosing = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
    unawaited(_attachSurface());
  }

  Future<void> _attachSurface() async {
    try {
      await widget.store.attachFullscreenSurface();
    } catch (error) {
      if (!mounted) return;
      _showPlaybackError(error);
      await _close();
    }
  }

  void _storeChanged() {
    if (!mounted || _leavingForPiP || !widget.store.isPiPActive) return;
    _leavingForPiP = true;
    final sessionId = widget.store.activeSession?.id;
    if (sessionId != null) {
      // Release before the reverse route animation completes. The user can
      // tap the system restore control immediately after PiP becomes active;
      // that restore must be able to claim a new surface instead of mistaking
      // this departing route for a usable fullscreen presentation.
      widget.store.releaseFullscreenPresentation(sessionId);
    }
    Navigator.of(context).pop<void>();
  }

  Future<void> _close() async {
    if (_explicitlyClosing) return;
    _explicitlyClosing = true;
    await widget.store.close();
    if (mounted) Navigator.of(context).pop<void>();
  }

  void _showPiPError(Object error) {
    if (!mounted) return;
    final code = error is NexusVideoPolicyException ? error.code : '';
    final message = switch (code) {
      'pip_access_revalidation_unavailable' =>
        'Для включения картинки в картинке требуется подключение',
      'external_playback_active' =>
        'Картинка в картинке недоступна при воспроизведении на внешнем экране',
      'pip_policy_denied' ||
      'pip_access_denied' => 'Для этого видео режим недоступен',
      _ => 'Не удалось включить картинку в картинке',
    };
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showPlaybackError(Object error) {
    if (!mounted) return;
    final code = error is NexusVideoPolicyException ? error.code : '';
    final message = switch (code) {
      'message_deleted' ||
      'rights_changed' ||
      'access_revoked' => 'Исходное видео больше недоступно',
      'media_session_denied' =>
        'Сейчас видео нельзя воспроизвести из-за другой медиасессии',
      _ => 'Не удалось воспроизвести видео',
    };
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    if (!_leavingForPiP &&
        !_explicitlyClosing &&
        widget.store.hasActiveSession) {
      unawaited(widget.store.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && !_leavingForPiP && !_explicitlyClosing) {
          unawaited(widget.store.close());
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: NexusFullscreenVideoSurface(
            coordinator: widget.store.playback,
            onStartPiP: widget.store.startPiP,
            onClose: () => unawaited(_close()),
            onPiPError: _showPiPError,
            onPlaybackError: _showPlaybackError,
          ),
        ),
      ),
    );
  }
}
