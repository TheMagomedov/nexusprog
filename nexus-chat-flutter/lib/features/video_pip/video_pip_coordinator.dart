import 'dart:async';

import 'package:flutter/foundation.dart';

import 'video_pip_models.dart';
import 'video_pip_platform.dart';

typedef NexusVideoRestoreHandler =
    Future<bool> Function(NexusVideoSourceContext sourceContext);

/// Dart owner of the single native regular-video session.
///
/// The AVPlayer itself deliberately lives in the iOS plugin, so closing or
/// replacing a Flutter surface cannot interrupt an active system PiP window.
final class NexusVideoPlaybackCoordinator extends ChangeNotifier {
  NexusVideoPlaybackCoordinator({
    NexusVideoPlaybackPlatform? platform,
    NexusVideoRestoreHandler? onRestoreRequested,
    String Function()? sessionIdFactory,
    Duration restoreSurfaceTimeout = const Duration(milliseconds: 1400),
    Duration restoreSurfacePollInterval = const Duration(milliseconds: 32),
  }) : _platform = platform ?? MethodChannelNexusVideoPlaybackPlatform(),
       _onRestoreRequested = onRestoreRequested,
       _sessionIdFactory = sessionIdFactory ?? _defaultSessionId,
       _restoreSurfaceTimeout = restoreSurfaceTimeout,
       _restoreSurfacePollInterval = restoreSurfacePollInterval {
    if (restoreSurfaceTimeout <= Duration.zero ||
        restoreSurfacePollInterval <= Duration.zero) {
      throw ArgumentError('Restore surface timing must be positive');
    }
    _eventSubscription = _platform.events.listen(
      _handleNativeEvent,
      onError: _handleEventError,
    );
  }

  final NexusVideoPlaybackPlatform _platform;
  final NexusVideoRestoreHandler? _onRestoreRequested;
  final String Function() _sessionIdFactory;
  final Duration _restoreSurfaceTimeout;
  final Duration _restoreSurfacePollInterval;
  StreamSubscription<NexusVideoNativeEvent>? _eventSubscription;
  NexusVideoPlaybackSession? _activeSession;
  bool _pipSupported = false;
  bool _disposed = false;

  static int _sessionSequence = 0;

  static String _defaultSessionId() {
    _sessionSequence += 1;
    return 'video-${DateTime.now().microsecondsSinceEpoch}-$_sessionSequence';
  }

  NexusVideoPlaybackSession? get activeSession => _activeSession;
  bool get isPiPSupported => _pipSupported;

  Future<Uint8List?> pictureInPictureButtonImage({required bool active}) =>
      _platform.pictureInPictureButtonImage(active: active);

  Future<bool> isPlayerSurfaceAttached({bool requireReady = false}) async {
    final session = _requireSession();
    return _platform.isPlayerSurfaceAttached(
      session.id,
      requireReady: requireReady,
    );
  }

  Future<bool> refreshPiPSupport() async {
    try {
      _pipSupported = await _platform.isPiPSupported();
    } catch (_) {
      _pipSupported = false;
    }
    _notifyIfAlive();
    return _pipSupported;
  }

  Future<NexusVideoPlaybackSession> open({
    required NexusVideoSourceContext sourceContext,
    required NexusVideoAssetDescriptor asset,
    bool autoPiPEnabled = false,
    bool autoplay = true,
  }) async {
    if (_disposed) throw StateError('Coordinator is disposed');
    if (!sourceContext.isValid) {
      throw const NexusVideoPolicyException('invalid_source_context');
    }
    asset.validateForRegularPlayback();

    final previous = _activeSession;
    if (previous != null) {
      await _platform.disposeSession(previous.id);
    }

    final session = NexusVideoPlaybackSession(
      id: _sessionIdFactory(),
      sourceContext: sourceContext,
      asset: asset,
      autoPiPEnabled: autoPiPEnabled,
      playbackState: NexusVideoPlaybackState.loading,
      pipState: asset.canUsePiP
          ? NexusPiPState.preparing
          : NexusPiPState.unavailable,
    );
    _activeSession = session;
    _notifyIfAlive();

    try {
      await _platform.createSession(session);
      if (autoplay) await _platform.play(session.id);
      return _activeSession ?? session;
    } catch (error) {
      _activeSession = session.copyWith(
        playbackState: NexusVideoPlaybackState.failed,
        pipState: NexusPiPState.failed,
        errorCode: _errorCode(error),
      );
      _notifyIfAlive();
      rethrow;
    }
  }

  Future<void> play() async {
    final session = _requireSession();
    if (session.accessRevoked) {
      throw const NexusVideoPolicyException('access_revoked');
    }
    await _platform.play(session.id);
  }

  Future<void> pause() => _platform.pause(_requireSession().id);

  Future<void> seek(Duration position) async {
    final session = _requireSession();
    final clamped = position < Duration.zero
        ? Duration.zero
        : session.duration > Duration.zero && position > session.duration
        ? session.duration
        : position;
    await _platform.seek(session.id, clamped);
  }

  Future<void> setRate(double rate) async {
    if (rate < 0.5 || rate > 2) {
      throw RangeError.value(rate, 'rate', 'must be between 0.5 and 2');
    }
    await _platform.setRate(_requireSession().id, rate);
  }

  Future<List<NexusVideoSubtitleTrack>> subtitleTracks() async =>
      _platform.subtitleTracks(_requireSession().id);

  Future<void> selectSubtitleTrack(String? trackId) async {
    if (trackId != null && trackId.trim().isEmpty) {
      throw ArgumentError.value(trackId, 'trackId');
    }
    await _platform.selectSubtitleTrack(_requireSession().id, trackId);
  }

  Future<void> startPiP() async {
    final session = _requireSession();
    if (!_pipSupported) {
      throw const NexusVideoPolicyException('pip_unsupported');
    }
    if (!session.asset.canUsePiP || session.accessRevoked) {
      throw const NexusVideoPolicyException('pip_policy_denied');
    }
    if (!session.isPiPPossible) {
      throw const NexusVideoPolicyException('pip_not_possible');
    }
    await _platform.startPiP(session.id);
  }

  Future<void> stopPiP() => _platform.stopPiP(_requireSession().id);

  Future<void> setAutoPiP(bool enabled) async {
    final session = _requireSession();
    if (enabled && !session.asset.canUsePiP) {
      throw const NexusVideoPolicyException('pip_policy_denied');
    }
    await _platform.setAutoPiP(session.id, enabled);
    _activeSession = session.copyWith(autoPiPEnabled: enabled);
    _notifyIfAlive();
  }

  Future<void> revokeAccess({String reason = 'access_revoked'}) async {
    final session = _requireSession();
    _activeSession = session.copyWith(
      accessRevoked: true,
      playbackState: NexusVideoPlaybackState.failed,
      pipState: NexusPiPState.stopping,
      errorCode: reason,
    );
    _notifyIfAlive();
    await _platform.revokeAccess(session.id, reason);
  }

  Future<void> handleMessageDeleted(String messageId) async {
    final session = _activeSession;
    if (session == null) return;
    final sourceMessageId = session.sourceContext.messageId;
    if (sourceMessageId == messageId) {
      _activeSession = session.copyWith(
        accessRevoked: true,
        playbackState: NexusVideoPlaybackState.failed,
        pipState: NexusPiPState.stopping,
        errorCode: 'message_deleted',
      );
      _notifyIfAlive();
    }
    await _platform.messageDeleted(
      sessionId: sourceMessageId == messageId ? session.id : null,
      messageId: messageId,
    );
  }

  Future<void> close() async {
    final session = _activeSession;
    _activeSession = null;
    _notifyIfAlive();
    if (session != null) await _platform.disposeSession(session.id);
  }

  void _handleNativeEvent(NexusVideoNativeEvent event) {
    final session = _activeSession;
    if (session == null || event.sessionId != session.id) return;

    switch (event.kind) {
      case NexusVideoNativeEventKind.state:
        final errorCode = event.payload['errorCode'] as String?;
        _pipSupported = event.payload['pipSupported'] as bool? ?? _pipSupported;
        _activeSession = session.copyWith(
          pipState: _parsePiPState(event.payload['pipState']),
          isPiPPossible:
              event.payload['pipPossible'] as bool? ?? session.isPiPPossible,
          isExternalPlaybackActive:
              event.payload['externalPlaybackActive'] as bool? ??
              session.isExternalPlaybackActive,
          isPlayerSurfaceAttached:
              event.payload['surfaceAttached'] as bool? ??
              session.isPlayerSurfaceAttached,
          errorCode: errorCode,
          clearError: errorCode == null,
        );
      case NexusVideoNativeEventKind.playback:
        final errorCode = event.payload['errorCode'] as String?;
        _activeSession = session.copyWith(
          playbackState: _parsePlaybackState(event.payload['playbackState']),
          position: _durationFromMilliseconds(event.payload['positionMs']),
          duration: _durationFromMilliseconds(event.payload['durationMs']),
          rate: (event.payload['rate'] as num?)?.toDouble(),
          waitingReason: event.payload['waitingReason'] as String?,
          clearWaitingReason: event.payload['waitingReason'] == null,
          errorCode: errorCode,
          clearError:
              errorCode == null && session.pipState != NexusPiPState.failed,
        );
      case NexusVideoNativeEventKind.restoreRequested:
        _activeSession = session.copyWith(pipState: NexusPiPState.restoring);
        unawaited(_restoreInterface(session));
      case NexusVideoNativeEventKind.accessRevoked:
        _activeSession = session.copyWith(
          accessRevoked: true,
          playbackState: NexusVideoPlaybackState.failed,
          pipState: NexusPiPState.stopped,
          errorCode: event.payload['reason'] as String? ?? 'access_revoked',
        );
      case NexusVideoNativeEventKind.sessionDisposed:
        _activeSession = null;
      case NexusVideoNativeEventKind.error:
        _activeSession = session.copyWith(
          pipState: NexusPiPState.failed,
          errorCode: event.payload['errorCode'] as String? ?? 'native_error',
        );
      case NexusVideoNativeEventKind.interruption:
      case NexusVideoNativeEventKind.routeChanged:
        // Playback state follows in a dedicated event. Keeping these events
        // separate makes analytics/debugging possible without URL leakage.
        break;
    }
    _notifyIfAlive();
  }

  Future<void> _restoreInterface(NexusVideoPlaybackSession session) async {
    var restored = false;
    try {
      final handler = _onRestoreRequested;
      if (handler != null) {
        final routePrepared = await handler(
          session.sourceContext,
        ).timeout(const Duration(seconds: 6));
        if (routePrepared) {
          restored = await _waitForRestoredPlayerSurface(session.id);
        }
      }
    } catch (_) {
      restored = false;
    } finally {
      try {
        await _platform.completeRestore(session.id, restored);
      } catch (_) {
        // Native has its own eight-second timeout and guarantees completion.
      }
    }
  }

  Future<bool> _waitForRestoredPlayerSurface(String sessionId) async {
    final deadline = DateTime.now().add(_restoreSurfaceTimeout);
    do {
      final current = _activeSession;
      if (current?.id != sessionId || current?.accessRevoked == true) {
        return false;
      }
      try {
        if (await _platform.isPlayerSurfaceAttached(
          sessionId,
          requireReady: true,
        )) {
          return true;
        }
      } on Object {
        return false;
      }
      await Future<void>.delayed(_restoreSurfacePollInterval);
    } while (DateTime.now().isBefore(deadline));
    return false;
  }

  void _handleEventError(Object error, StackTrace stackTrace) {
    final session = _activeSession;
    if (session == null) return;
    _activeSession = session.copyWith(
      pipState: NexusPiPState.failed,
      errorCode: _errorCode(error),
    );
    _notifyIfAlive();
  }

  NexusVideoPlaybackSession _requireSession() {
    final session = _activeSession;
    if (session == null) throw StateError('No active video session');
    return session;
  }

  static NexusPiPState _parsePiPState(Object? value) =>
      NexusPiPState.values.firstWhere(
        (state) => state.name == value,
        orElse: () => NexusPiPState.failed,
      );

  static NexusVideoPlaybackState _parsePlaybackState(Object? value) =>
      NexusVideoPlaybackState.values.firstWhere(
        (state) => state.name == value,
        orElse: () => NexusVideoPlaybackState.failed,
      );

  static Duration _durationFromMilliseconds(Object? value) {
    final milliseconds = (value as num?)?.round() ?? 0;
    return Duration(milliseconds: milliseconds < 0 ? 0 : milliseconds);
  }

  static String _errorCode(Object error) {
    if (error is NexusVideoPolicyException) return error.code;
    return error.runtimeType.toString();
  }

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final session = _activeSession;
    _activeSession = null;
    unawaited(_eventSubscription?.cancel());
    if (session != null) unawaited(_platform.disposeSession(session.id));
    super.dispose();
  }
}
