import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/recording/unified_recorder_models.dart';
import '../../ephemeral_media/application/screen_capture_monitor.dart';
import '../data/one_time_note_secure_store.dart';
import '../data/one_time_pending_consumption_store.dart';
import '../domain/one_time_recorded_note_models.dart';
import 'one_time_note_lease_manager.dart';

/// Receiver-side flow. Playback engines remain injected by presentation/native
/// integration; they receive only an opaque protected resource.
final class OneTimeRecordedNoteCoordinator extends ChangeNotifier {
  OneTimeRecordedNoteCoordinator({
    required this.messageId,
    required this.deviceId,
    required this.kind,
    required this.duration,
    required OneTimeNoteLeaseManager leaseManager,
    required OneTimeNoteEncryptedLoader loader,
    required OneTimeNoteCryptoStore cryptoStore,
    required OneTimeNoteFileStore fileStore,
    required OneTimePendingConsumptionSink pendingConsumptionSink,
    required ScreenCaptureMonitor captureMonitor,
    this.expectedMessageVersion,
    Duration dissolveDuration = const Duration(milliseconds: 420),
    Future<void> Function(Duration duration)? delay,
    DateTime Function()? now,
  }) : _leaseManager = leaseManager,
       _loader = loader,
       _cryptoStore = cryptoStore,
       _fileStore = fileStore,
       _pendingConsumptionSink = pendingConsumptionSink,
       _captureMonitor = captureMonitor,
       _dissolveDuration = dissolveDuration,
       _delay = delay ?? Future<void>.delayed,
       _now = now ?? (() => DateTime.now().toUtc()) {
    if (messageId.trim().isEmpty || deviceId.trim().isEmpty) {
      throw ArgumentError('Message and device identifiers are required');
    }
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration');
    }
    if (expectedMessageVersion != null && expectedMessageVersion! <= 0) {
      throw ArgumentError.value(
        expectedMessageVersion,
        'expectedMessageVersion',
      );
    }
    if (dissolveDuration.isNegative) {
      throw ArgumentError.value(dissolveDuration, 'dissolveDuration');
    }
  }

  final String messageId;
  final String deviceId;
  final RecordedNoteKind kind;
  final Duration duration;
  final int? expectedMessageVersion;

  final OneTimeNoteLeaseManager _leaseManager;
  final OneTimeNoteEncryptedLoader _loader;
  final OneTimeNoteCryptoStore _cryptoStore;
  final OneTimeNoteFileStore _fileStore;
  final OneTimePendingConsumptionSink _pendingConsumptionSink;
  final ScreenCaptureMonitor _captureMonitor;
  final Duration _dissolveDuration;
  final Future<void> Function(Duration duration) _delay;
  final DateTime Function() _now;

  OneTimeRecordedNoteFlowState _state =
      const OneTimeRecordedNoteFlowState.idle();
  OneTimeNoteLease? _lease;
  OneTimeNoteFileHandle? _encryptedFile;
  OneTimeProtectedMediaResource? _resource;
  Future<void>? _openFuture;
  Future<void>? _startFuture;
  Future<void>? _consumeFuture;
  StreamSubscription<ScreenCaptureEvent>? _captureSubscription;
  int? _lastKnownVersion;
  bool _openingCancelled = false;
  OneTimeConsumptionReason _openingCancellationReason =
      OneTimeConsumptionReason.closedByUser;
  bool _captureAcquired = false;
  bool _locallyDeleted = false;
  bool _disposed = false;

  OneTimeRecordedNoteFlowState get state => _state;
  OneTimeProtectedMediaResource? get protectedResource => _resource;
  bool get clearContentVisible =>
      _resource != null &&
      (_state.phase == OneTimeRecordedNoteFlowPhase.preparingPlayback ||
          _state.phase == OneTimeRecordedNoteFlowPhase.playing);
  bool get playbackIrreversible =>
      _leaseManager.isPlaybackIrreversible(messageId);

  Future<void> open() {
    _ensureUsable();
    if (_locallyDeleted || playbackIrreversible) {
      return Future<void>.error(
        const OneTimeNoteError('playback_already_committed'),
      );
    }
    if (_state.phase == OneTimeRecordedNoteFlowPhase.preparingPlayback) {
      return Future<void>.value();
    }
    final inFlight = _openFuture;
    if (inFlight != null) return inFlight;
    _openingCancelled = false;
    _openingCancellationReason = OneTimeConsumptionReason.closedByUser;
    if (_lease == null) _consumeFuture = null;
    final future = _performOpen();
    _openFuture = future;
    return future;
  }

  Future<void> _performOpen() async {
    try {
      _setState(OneTimeRecordedNoteFlowState.requestingLease(messageId));
      await _acquireCaptureProtection();
      if (_captureMonitor.isCaptured ||
          (_openingCancelled &&
              _openingCancellationReason ==
                  OneTimeConsumptionReason.securityPolicy)) {
        _openingCancelled = true;
        _openingCancellationReason = OneTimeConsumptionReason.securityPolicy;
        throw const OneTimeNoteError('screen_capture_active');
      }
      final lease = await _leaseManager.requestLease(
        messageId: messageId,
        deviceId: deviceId,
        expectedVersion: expectedMessageVersion,
      );
      _lease = lease;
      _lastKnownVersion = lease.version;
      if (_openingCancelled) {
        await _consumeOpeningCancellation();
        return;
      }

      _setState(
        OneTimeRecordedNoteFlowState.downloading(
          messageId: messageId,
          progress: 0,
        ),
      );
      final encryptedFile = await _loader.download(
        lease: lease,
        onProgress: (progress) {
          if (_disposed || _openingCancelled) return;
          _setState(
            OneTimeRecordedNoteFlowState.downloading(
              messageId: messageId,
              progress: progress.clamp(0.0, 1.0),
            ),
          );
        },
      );
      _encryptedFile = encryptedFile;
      if (_openingCancelled) {
        await _consumeOpeningCancellation();
        return;
      }

      _setState(OneTimeRecordedNoteFlowState.decrypting(messageId));
      final resource = await _cryptoStore.decryptLease(
        lease: lease,
        kind: kind,
        encryptedFile: encryptedFile,
      );
      _resource = resource;
      _encryptedFile = null;
      try {
        await _fileStore.secureDelete(encryptedFile);
      } on Object {
        // Protected orphan cleanup handles an unlink failure.
      }
      if (_openingCancelled) {
        await _consumeOpeningCancellation();
        return;
      }
      _setState(OneTimeRecordedNoteFlowState.preparingPlayback(messageId));
    } on Object catch (error) {
      if (_locallyDeleted) return;
      await _cleanupClearResources();
      await _releaseCaptureProtection();
      final mapped = _mapError(error);
      _setState(OneTimeRecordedNoteFlowState.failed(mapped));
      rethrow;
    } finally {
      _openFuture = null;
    }
  }

  Future<void> reportFirstAudioSample() {
    if (kind != RecordedNoteKind.voice) {
      return Future<void>.error(
        const OneTimeNoteError('wrong_playback_signal'),
      );
    }
    return _markPlaybackStarted();
  }

  Future<void> reportFirstVideoFrame() {
    if (kind != RecordedNoteKind.videoNote) {
      return Future<void>.error(
        const OneTimeNoteError('wrong_playback_signal'),
      );
    }
    return _markPlaybackStarted();
  }

  Future<void> _markPlaybackStarted() {
    _ensureUsable();
    final inFlight = _startFuture;
    if (inFlight != null) return inFlight;
    if (_state.phase == OneTimeRecordedNoteFlowPhase.playing) {
      return Future<void>.value();
    }
    if (_state.phase != OneTimeRecordedNoteFlowPhase.preparingPlayback ||
        _resource == null ||
        _lease == null) {
      return Future<void>.error(
        const OneTimeNoteError('playback_not_prepared'),
      );
    }
    final future = _performPlaybackStarted();
    _startFuture = future;
    return future;
  }

  Future<void> _performPlaybackStarted() async {
    final lease = _lease!;
    final acknowledgement = _leaseManager.markPlaybackStarted(lease);
    // State moves immediately with the actual media signal. The lease manager
    // flips its irreversible bit before awaiting the server acknowledgement.
    _setState(
      OneTimeRecordedNoteFlowState.playing(
        messageId: messageId,
        kind: kind,
        remaining: duration,
      ),
    );
    try {
      final receipt = await acknowledgement;
      _lastKnownVersion = receipt.version;
    } on Object {
      await consume(OneTimeConsumptionReason.playerFailureAfterStart);
      throw const OneTimeNoteError('playback_start_unconfirmed');
    } finally {
      _startFuture = null;
    }
  }

  void reportRemaining(Duration remaining) {
    if (_state.phase != OneTimeRecordedNoteFlowPhase.playing) return;
    final safe = remaining < Duration.zero
        ? Duration.zero
        : (remaining > duration ? duration : remaining);
    _setState(
      OneTimeRecordedNoteFlowState.playing(
        messageId: messageId,
        kind: kind,
        remaining: safe,
      ),
    );
    if (safe == Duration.zero) {
      unawaited(completePlayback());
    }
  }

  Future<void> completePlayback() =>
      consume(OneTimeConsumptionReason.completed);

  Future<void> closeAndDelete() =>
      consume(OneTimeConsumptionReason.closedByUser);

  Future<void> handleApplicationBackgrounded() =>
      consume(OneTimeConsumptionReason.applicationBackgrounded);

  Future<void> handleInterruption() =>
      consume(OneTimeConsumptionReason.interruption);

  Future<void> handleSecurityPolicyViolation() => _cancelForSecurityPolicy();

  Future<void> _cancelForSecurityPolicy() {
    _openingCancellationReason = OneTimeConsumptionReason.securityPolicy;
    return consume(OneTimeConsumptionReason.securityPolicy);
  }

  Future<void> consume(OneTimeConsumptionReason reason) {
    if (_locallyDeleted) return _consumeFuture ?? Future<void>.value();
    if (!_openingCancelled ||
        reason == OneTimeConsumptionReason.securityPolicy) {
      _openingCancellationReason = reason;
    }
    _openingCancelled = true;
    final inFlight = _consumeFuture;
    if (inFlight != null) return inFlight;
    final future = _performConsume(reason);
    _consumeFuture = future;
    return future;
  }

  Future<void> _performConsume(OneTimeConsumptionReason reason) async {
    final lease = _lease;
    if (lease == null) {
      // Closing before the server granted a lease consumes no media. The
      // pending open checks [_openingCancelled] immediately after returning.
      if (_openFuture == null) {
        _setState(const OneTimeRecordedNoteFlowState.idle());
        await _releaseCaptureProtection();
      }
      return;
    }

    _setState(OneTimeRecordedNoteFlowState.consuming(messageId));
    await _cleanupClearResources();
    await _releaseCaptureProtection();

    final idempotencyKey = _leaseManager.consumptionIdempotencyKey(messageId);
    final pending = PendingOneTimeConsumption(
      messageId: messageId,
      leaseId: lease.leaseId,
      reason: reason,
      idempotencyKey: idempotencyKey,
      updatedAt: _now(),
      lastKnownVersion: _lastKnownVersion,
    );
    var journaled = false;
    try {
      await _pendingConsumptionSink.upsert(pending);
      journaled = true;
    } on Object {
      // Still attempt the online consume. Local replay remains blocked.
    }

    try {
      await _leaseManager.consume(
        lease,
        reason: reason,
        lastKnownVersion: _lastKnownVersion,
      );
      if (journaled) await _pendingConsumptionSink.remove(messageId);
    } on Object {
      // The durable record is retried by OneTimePendingConsumptionRunner.
    }

    await _runDissolve();
    _locallyDeleted = true;
    _leaseManager.clearAfterDeletion(messageId);
    _setState(OneTimeRecordedNoteFlowState.deleted(messageId));
  }

  Future<void> _runDissolve() async {
    if (_dissolveDuration == Duration.zero) {
      _setState(
        OneTimeRecordedNoteFlowState.dissolving(
          messageId: messageId,
          progress: 1,
        ),
      );
      return;
    }
    const steps = 6;
    final stepDuration = Duration(
      microseconds: _dissolveDuration.inMicroseconds ~/ steps,
    );
    for (var index = 1; index <= steps; index += 1) {
      _setState(
        OneTimeRecordedNoteFlowState.dissolving(
          messageId: messageId,
          progress: index / steps,
        ),
      );
      await _delay(stepDuration);
    }
  }

  Future<void> _cleanupClearResources() async {
    final resource = _resource;
    _resource = null; // Hide clear content before awaiting I/O.
    if (resource != null) {
      try {
        await resource.disposeSecurely();
      } on Object {
        // Crash cleanup removes an orphaned protected file.
      }
    }
    final lease = _lease;
    if (lease != null) {
      try {
        await _cryptoStore.destroyLeaseKey(lease);
      } on Object {
        // Logout/account cleanup retries key deletion.
      }
    }
    final encrypted = _encryptedFile;
    _encryptedFile = null;
    if (encrypted != null) {
      try {
        await _fileStore.secureDelete(encrypted);
      } on Object {
        // Protected orphan cleanup is the fallback.
      }
    }
  }

  Future<void> _consumeOpeningCancellation() async {
    // A cancellation can arrive before requestLease completes. The first
    // consume future then has no lease to revoke, so the eventual claim must
    // start a fresh terminal consume with the original security/lifecycle
    // reason.
    _consumeFuture = null;
    await consume(_openingCancellationReason);
  }

  Future<void> _acquireCaptureProtection() async {
    if (_captureAcquired) return;
    _captureSubscription ??= _captureMonitor.events.listen(
      (event) => unawaited(_handleCaptureEvent(event)),
    );
    try {
      await _captureMonitor.acquire('one-time-note:$messageId');
      _captureAcquired = true;
    } on Object {
      final subscription = _captureSubscription;
      _captureSubscription = null;
      await subscription?.cancel();
      rethrow;
    }
  }

  Future<void> _handleCaptureEvent(ScreenCaptureEvent event) async {
    if (event.type == ScreenCaptureEventType.captureEnded ||
        _locallyDeleted ||
        _disposed) {
      return;
    }
    // Screenshot notification is necessarily after-the-fact on iOS. Treat it
    // exactly like recording/mirroring: stop the renderer, synchronously move
    // out of a clear-content state, cryptographically erase, and consume.
    _openingCancelled = true;
    _openingCancellationReason = OneTimeConsumptionReason.securityPolicy;
    await _cancelForSecurityPolicy();
  }

  Future<void> _releaseCaptureProtection() async {
    final subscription = _captureSubscription;
    _captureSubscription = null;
    if (subscription != null) {
      // Capture streams are synchronous. Detach without awaiting cancellation
      // from inside their own callback to avoid a self-cancellation deadlock.
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
    if (!_captureAcquired) return;
    _captureAcquired = false;
    try {
      await _captureMonitor.release('one-time-note:$messageId');
    } on Object {
      // The native owner remains fail-closed; process/account cleanup is the
      // final release boundary if the bridge is temporarily unavailable.
    }
  }

  Future<void> shutdown({
    OneTimeConsumptionReason reason =
        OneTimeConsumptionReason.applicationBackgrounded,
  }) async {
    if (_locallyDeleted) return;
    if (_lease != null) {
      await consume(reason);
    } else {
      _openingCancelled = true;
      _openingCancellationReason = reason;
      await _cleanupClearResources();
      await _releaseCaptureProtection();
    }
  }

  OneTimeNoteError _mapError(Object error) {
    if (error is OneTimeNoteError) return error;
    if (error is OneTimeNoteProtocolException) {
      final retryable =
          error.code == 'transport_failed' ||
          error.code == 'request_cancelled' ||
          error.code == 'rate_limited';
      return OneTimeNoteError(error.code, retryable: retryable);
    }
    return const OneTimeNoteError('one_time_flow_failed', retryable: true);
  }

  void _setState(OneTimeRecordedNoteFlowState next) {
    _state = next;
    if (!_disposed) notifyListeners();
  }

  void _ensureUsable() {
    if (_disposed) throw StateError('Coordinator has been disposed');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_lease != null && !_locallyDeleted) {
      unawaited(shutdown());
    } else {
      unawaited(_cleanupClearResources());
      unawaited(_releaseCaptureProtection());
    }
    super.dispose();
  }
}
