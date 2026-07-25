import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/ephemeral_media_services.dart';
import '../data/ephemeral_media_storage.dart';
import '../domain/ephemeral_media_models.dart';
import 'ephemeral_crash_recovery.dart';
import 'screen_capture_monitor.dart';

typedef EphemeralDownloadProgress = void Function(double progress);

abstract interface class EphemeralEncryptedMediaLoader {
  Future<EphemeralProtectedFile> download({
    required String messageId,
    required EphemeralOpenLease lease,
    required EphemeralDownloadProgress onProgress,
  });
}

/// Higher-level unwrap/decrypt port. A production implementation composes the
/// native [EphemeralMediaCryptoStore] with the account/session key agreement.
abstract interface class EphemeralLeaseMediaDecryptor {
  Future<ProtectedMediaResource> decrypt({
    required String messageId,
    required EphemeralMediaType mediaType,
    required EphemeralOpenLease lease,
    required EphemeralProtectedFile encryptedFile,
  });

  Future<void> destroyKeyMaterial({
    required String messageId,
    required EphemeralOpenLease lease,
  });
}

abstract interface class EphemeralMonotonicClock {
  Duration get elapsed;
  DateTime get wallNow;
}

final class SystemEphemeralMonotonicClock implements EphemeralMonotonicClock {
  SystemEphemeralMonotonicClock() : _stopwatch = Stopwatch()..start();

  final Stopwatch _stopwatch;

  @override
  Duration get elapsed => _stopwatch.elapsed;

  @override
  DateTime get wallNow => DateTime.now().toUtc();
}

abstract interface class EphemeralScheduledTask {
  void cancel();
}

abstract interface class EphemeralCountdownScheduler {
  EphemeralScheduledTask schedulePeriodic(
    Duration interval,
    void Function() callback,
  );
}

final class TimerEphemeralCountdownScheduler
    implements EphemeralCountdownScheduler {
  const TimerEphemeralCountdownScheduler();

  @override
  EphemeralScheduledTask schedulePeriodic(
    Duration interval,
    void Function() callback,
  ) => _TimerScheduledTask(Timer.periodic(interval, (_) => callback()));
}

final class _TimerScheduledTask implements EphemeralScheduledTask {
  const _TimerScheduledTask(this._timer);
  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

abstract interface class EphemeralIdempotencyKeyFactory {
  String create({required String messageId, required String operation});
}

final class SecureEphemeralIdempotencyKeyFactory
    implements EphemeralIdempotencyKeyFactory {
  SecureEphemeralIdempotencyKeyFactory([Random? random])
    : _random = random ?? Random.secure();

  final Random _random;

  @override
  String create({required String messageId, required String operation}) {
    final bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    final suffix = base64UrlEncode(bytes).replaceAll('=', '');
    final safeOperation = operation.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return 'ephemeral:$safeOperation:$suffix';
  }
}

final class EphemeralMediaCoordinator extends ChangeNotifier {
  EphemeralMediaCoordinator({
    required this.messageId,
    required this.mediaType,
    required this.deviceSessionId,
    required EphemeralMediaLeaseService leaseService,
    required EphemeralMediaSecurityEventService securityEventService,
    required EphemeralEncryptedMediaLoader loader,
    required EphemeralLeaseMediaDecryptor decryptor,
    required EphemeralMediaTemporaryFileStore temporaryFileStore,
    required EphemeralCrashRecoveryJournal recoveryJournal,
    required ScreenCaptureMonitor captureMonitor,
    EphemeralMonotonicClock? clock,
    EphemeralCountdownScheduler scheduler =
        const TimerEphemeralCountdownScheduler(),
    EphemeralIdempotencyKeyFactory? idempotencyKeyFactory,
    Duration countdownUpdateInterval = const Duration(milliseconds: 250),
    Duration protectedDissolveDuration = const Duration(milliseconds: 450),
    Future<void> Function(Duration duration)? delay,
  }) : _leaseService = leaseService,
       _securityEventService = securityEventService,
       _loader = loader,
       _decryptor = decryptor,
       _temporaryFileStore = temporaryFileStore,
       _recoveryJournal = recoveryJournal,
       _captureMonitor = captureMonitor,
       _clock = clock ?? SystemEphemeralMonotonicClock(),
       _scheduler = scheduler,
       _idempotencyKeyFactory =
           idempotencyKeyFactory ?? SecureEphemeralIdempotencyKeyFactory(),
       _countdownUpdateInterval = countdownUpdateInterval,
       _protectedDissolveDuration = protectedDissolveDuration,
       _delay = delay ?? Future<void>.delayed {
    if (messageId.trim().isEmpty || deviceSessionId.trim().isEmpty) {
      throw ArgumentError(
        'Message and device session identifiers are required',
      );
    }
    if (countdownUpdateInterval <= Duration.zero) {
      throw ArgumentError.value(
        countdownUpdateInterval,
        'countdownUpdateInterval',
      );
    }
    if (protectedDissolveDuration.isNegative) {
      throw ArgumentError.value(
        protectedDissolveDuration,
        'protectedDissolveDuration',
      );
    }
  }

  final String messageId;
  final EphemeralMediaType mediaType;
  final String deviceSessionId;
  final EphemeralMediaLeaseService _leaseService;
  final EphemeralMediaSecurityEventService _securityEventService;
  final EphemeralEncryptedMediaLoader _loader;
  final EphemeralLeaseMediaDecryptor _decryptor;
  final EphemeralMediaTemporaryFileStore _temporaryFileStore;
  final EphemeralCrashRecoveryJournal _recoveryJournal;
  final ScreenCaptureMonitor _captureMonitor;
  final EphemeralMonotonicClock _clock;
  final EphemeralCountdownScheduler _scheduler;
  final EphemeralIdempotencyKeyFactory _idempotencyKeyFactory;
  final Duration _countdownUpdateInterval;
  final Duration _protectedDissolveDuration;
  final Future<void> Function(Duration duration) _delay;
  final Map<String, String> _operationKeys = <String, String>{};

  EphemeralViewerState _state = const ClosedEphemeralViewerState();
  EphemeralOpenLease? _lease;
  EphemeralProtectedFile? _encryptedFile;
  ProtectedMediaResource? _resource;
  StreamSubscription<ScreenCaptureEvent>? _captureSubscription;
  EphemeralScheduledTask? _countdownTask;
  Duration? _viewStartedTick;
  Duration? _initialRemaining;
  Future<void>? _openFuture;
  Future<void>? _firstFrameFuture;
  Future<void>? _consumeFuture;
  int? _lastKnownServerVersion;
  bool _openingCancelled = false;
  bool _captureAcquired = false;
  bool _isDisposed = false;

  EphemeralViewerState get state => _state;
  ProtectedMediaResource? get protectedResource => _resource;
  EphemeralMediaPolicy? get activePolicy => _lease?.policy;

  Future<void> open() {
    _ensureNotDisposed();
    if (_state is FailedEphemeralViewerState && _lease == null) {
      // A pre-lease transport/capture failure is safe to retry. Once a lease
      // exists, failures are consumed and must never create a second view.
      _openFuture = null;
      _firstFrameFuture = null;
      _openingCancelled = false;
    }
    final existing = _openFuture;
    if (existing != null) return existing;
    if (_state is ConsumedEphemeralViewerState ||
        _state is ExpiredEphemeralViewerState) {
      return Future<void>.error(
        const EphemeralCoordinatorException('already_consumed'),
      );
    }
    final future = _performOpen();
    _openFuture = future;
    return future;
  }

  Future<void> _performOpen() async {
    _setState(RequestingLeaseEphemeralViewerState(messageId: messageId));
    try {
      await _captureMonitor.acquire(messageId);
      _captureAcquired = true;
      _captureSubscription ??= _captureMonitor.events.listen(
        (event) => unawaited(_handleCaptureEvent(event)),
      );
      if (_captureMonitor.isCaptured) {
        _openingCancelled = true;
        _setState(CaptureBlockedEphemeralViewerState(messageId: messageId));
        throw const EphemeralCoordinatorException('capture_active');
      }

      final lease = await _leaseService.requestOpenLease(
        messageId: messageId,
        deviceSessionId: deviceSessionId,
        idempotencyKey: _operationKey('open_lease'),
      );
      _lease = lease;
      _lastKnownServerVersion = lease.version;
      await _recoveryJournal.upsert(
        EphemeralRecoveryRecord(
          messageId: messageId,
          leaseId: lease.leaseId,
          phase: EphemeralRecoveryPhase.leaseIssued,
          consumeIdempotencyKey: _operationKey('consume'),
          updatedAt: _clock.wallNow,
        ),
      );

      if (_openingCancelled) {
        await consume(
          _captureMonitor.isCaptured
              ? EphemeralConsumeReason.screenCapture
              : EphemeralConsumeReason.closedBeforeFirstFrame,
        );
        return;
      }
      final leaseExpiry = lease.leaseExpiresAt;
      if (leaseExpiry != null && !leaseExpiry.isAfter(_clock.wallNow)) {
        await consume(EphemeralConsumeReason.viewStartRejected);
        return;
      }
      final deadline = lease.serverDeadline;
      if (deadline != null && !deadline.isAfter(_clock.wallNow)) {
        _setState(ExpiredEphemeralViewerState(messageId: messageId));
        await consume(EphemeralConsumeReason.timerElapsed);
        return;
      }

      _setState(
        DownloadingEphemeralViewerState(messageId: messageId, progress: 0),
      );
      final encryptedFile = await _loader.download(
        messageId: messageId,
        lease: lease,
        onProgress: (progress) {
          if (_state is! DownloadingEphemeralViewerState) return;
          final safe = progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0;
          _setState(
            DownloadingEphemeralViewerState(
              messageId: messageId,
              progress: safe,
            ),
          );
        },
      );
      _encryptedFile = encryptedFile;
      if (_openingCancelled) {
        await consume(EphemeralConsumeReason.closedBeforeFirstFrame);
        return;
      }

      _setState(DecryptingEphemeralViewerState(messageId: messageId));
      final resource = await _decryptor.decrypt(
        messageId: messageId,
        mediaType: mediaType,
        lease: lease,
        encryptedFile: encryptedFile,
      );
      _resource = resource;
      await _recoveryJournal.upsert(
        EphemeralRecoveryRecord(
          messageId: messageId,
          leaseId: lease.leaseId,
          phase: EphemeralRecoveryPhase.mediaPrepared,
          consumeIdempotencyKey: _operationKey('consume'),
          updatedAt: _clock.wallNow,
        ),
      );
      if (_openingCancelled || _captureMonitor.isCaptured) {
        await consume(EphemeralConsumeReason.screenCapture);
        return;
      }
      final leaseExpiryAfterPreparation = lease.leaseExpiresAt;
      if (leaseExpiryAfterPreparation != null &&
          !leaseExpiryAfterPreparation.isAfter(_clock.wallNow)) {
        await consume(EphemeralConsumeReason.viewStartRejected);
        return;
      }
      _setState(PreparingFirstFrameEphemeralViewerState(messageId: messageId));
    } on EphemeralCoordinatorException catch (error) {
      if (_lease == null) {
        _setState(
          FailedEphemeralViewerState(messageId: messageId, code: error.code),
        );
        await _releaseCaptureProtection();
      }
      rethrow;
    } on Object {
      if (_lease != null) {
        await consume(EphemeralConsumeReason.viewStartRejected);
      } else {
        _setState(
          FailedEphemeralViewerState(messageId: messageId, code: 'open_failed'),
        );
        await _releaseCaptureProtection();
      }
      throw const EphemeralCoordinatorException('open_failed');
    }
  }

  /// Must be called by the injected renderer only after the first photo or
  /// video frame has actually reached the screen.
  Future<void> firstFramePresented() {
    _ensureNotDisposed();
    final existing = _firstFrameFuture;
    if (existing != null) return existing;
    if (_state is! PreparingFirstFrameEphemeralViewerState) {
      return Future<void>.error(
        const EphemeralCoordinatorException('first_frame_not_expected'),
      );
    }
    final future = _performFirstFramePresented();
    _firstFrameFuture = future;
    return future;
  }

  Future<void> _performFirstFramePresented() async {
    final lease = _lease;
    if (lease == null || _resource == null) {
      throw const EphemeralCoordinatorException('media_not_prepared');
    }
    if (_captureMonitor.isCaptured) {
      await _handleCaptureEvent(
        ScreenCaptureEvent(
          type: ScreenCaptureEventType.captureStarted,
          occurredAt: _clock.wallNow,
        ),
      );
      return;
    }

    final firstFrameAt = _clock.wallNow;
    final firstFrameClientMonotonic = _clock.elapsed;
    _viewStartedTick = firstFrameClientMonotonic;
    _initialRemaining = _calculateInitialRemaining(lease, firstFrameAt);
    if (_initialRemaining != null && _initialRemaining! <= Duration.zero) {
      await consume(EphemeralConsumeReason.timerElapsed);
      return;
    }
    _setState(
      ViewingEphemeralViewerState(
        messageId: messageId,
        remaining: _initialRemaining,
      ),
    );
    await _recoveryJournal.upsert(
      EphemeralRecoveryRecord(
        messageId: messageId,
        leaseId: lease.leaseId,
        phase: EphemeralRecoveryPhase.viewing,
        consumeIdempotencyKey: _operationKey('consume'),
        updatedAt: firstFrameAt,
      ),
    );
    if (_initialRemaining != null) {
      _countdownTask = _scheduler.schedulePeriodic(
        _countdownUpdateInterval,
        refreshCountdown,
      );
    }
    try {
      final receipt = await _leaseService.confirmViewStarted(
        messageId: messageId,
        leaseId: lease.leaseId,
        firstFrameClientMonotonic: firstFrameClientMonotonic,
        idempotencyKey: _operationKey('view_started'),
      );
      if (receipt.version < lease.version) {
        throw const EphemeralProtocolException('stale_view_start_receipt');
      }
      _lastKnownServerVersion = receipt.version;
      final policy = lease.policy;
      if (policy is TimedEphemeralPolicy) {
        final deadline = receipt.serverDeadline;
        if (deadline == null) {
          throw const EphemeralProtocolException(
            'missing_authoritative_deadline',
          );
        }
        final serverAuthorizedDuration = deadline.difference(
          receipt.serverStartedAt,
        );
        if (serverAuthorizedDuration <= Duration.zero) {
          throw const EphemeralProtocolException(
            'invalid_authoritative_deadline',
          );
        }
        final policyDuration = Duration(seconds: policy.seconds);
        _initialRemaining = serverAuthorizedDuration < policyDuration
            ? serverAuthorizedDuration
            : policyDuration;
        refreshCountdown();
      }
    } on Object {
      await consume(EphemeralConsumeReason.viewStartRejected);
      throw const EphemeralCoordinatorException('view_start_rejected');
    }
  }

  /// Public for deterministic foreground ticks and tests. UI progress remains
  /// based on a monotonic source even if the wall clock changes.
  void refreshCountdown() {
    if (_state is! ViewingEphemeralViewerState ||
        _initialRemaining == null ||
        _viewStartedTick == null) {
      return;
    }
    final elapsed = _clock.elapsed - _viewStartedTick!;
    final remaining = _initialRemaining! - elapsed;
    if (remaining <= Duration.zero) {
      _countdownTask?.cancel();
      _countdownTask = null;
      unawaited(consume(EphemeralConsumeReason.timerElapsed));
      return;
    }
    _setState(
      ViewingEphemeralViewerState(messageId: messageId, remaining: remaining),
    );
  }

  Future<void> handleBackground() =>
      _cancelOrConsume(EphemeralConsumeReason.applicationBackgrounded);

  Future<void> handleInterruption() =>
      _cancelOrConsume(EphemeralConsumeReason.sessionInterrupted);

  Future<void> handleAccountChanged() =>
      _cancelOrConsume(EphemeralConsumeReason.accountChanged);

  Future<void> close() => _cancelOrConsume(
    _state is PreparingFirstFrameEphemeralViewerState
        ? EphemeralConsumeReason.closedBeforeFirstFrame
        : EphemeralConsumeReason.viewerClosed,
  );

  Future<void> _cancelOrConsume(EphemeralConsumeReason reason) async {
    if (_state is ClosedEphemeralViewerState ||
        _state is ConsumedEphemeralViewerState ||
        _state is ExpiredEphemeralViewerState) {
      return;
    }
    _openingCancelled = true;
    if (_lease != null) {
      await consume(reason);
      return;
    }
    _setState(const ClosedEphemeralViewerState());
    await _releaseCaptureProtection();
  }

  Future<void> consume(EphemeralConsumeReason reason) {
    final existing = _consumeFuture;
    if (existing != null) return existing;
    final future = _performConsume(reason);
    _consumeFuture = future;
    return future;
  }

  Future<void> _performConsume(EphemeralConsumeReason reason) async {
    final lease = _lease;
    _countdownTask?.cancel();
    _countdownTask = null;
    if (lease == null) {
      _setState(ConsumedEphemeralViewerState(messageId: messageId));
      await _releaseCaptureProtection();
      return;
    }

    _setState(ConsumingEphemeralViewerState(messageId: messageId));
    try {
      await _recoveryJournal.upsert(
        EphemeralRecoveryRecord(
          messageId: messageId,
          leaseId: lease.leaseId,
          phase: EphemeralRecoveryPhase.pendingConsume,
          consumeIdempotencyKey: _operationKey('consume'),
          updatedAt: _clock.wallNow,
        ),
      );
    } on Object {
      // Continue local destruction even if the recovery store is unavailable.
    }

    final resource = _resource;
    _resource = null;
    if (resource != null) {
      try {
        await resource.disposeSecurely();
      } on Object {
        // Continue with the remaining cleanup layers.
      }
    }
    final encryptedFile = _encryptedFile;
    _encryptedFile = null;
    if (encryptedFile != null) {
      try {
        await _temporaryFileStore.secureDelete(encryptedFile);
      } on Object {
        // The crash/orphan cleanup pass is the fallback.
      }
    }
    try {
      await _decryptor.destroyKeyMaterial(messageId: messageId, lease: lease);
    } on Object {
      // Server revocation still prevents a new lease; local cleanup will retry
      // through the platform store's orphan/key cleanup policy.
    }
    await _releaseCaptureProtection();

    var serverAcknowledged = false;
    try {
      await _leaseService.markConsumed(
        messageId: messageId,
        leaseId: lease.leaseId,
        reason: reason,
        idempotencyKey: _operationKey('consume'),
        lastKnownVersion: _lastKnownServerVersion,
      );
      serverAcknowledged = true;
    } on Object {
      // Keep the pending journal record for an idempotent recovery retry.
    }

    _setState(
      DissolvingEphemeralViewerState(messageId: messageId, progress: 0),
    );
    if (_protectedDissolveDuration > Duration.zero) {
      await _delay(_protectedDissolveDuration);
    }
    _setState(ConsumedEphemeralViewerState(messageId: messageId));
    if (serverAcknowledged) {
      try {
        await _recoveryJournal.remove(messageId);
      } on Object {
        // A later idempotent recovery receives already-consumed and clears it.
      }
    }
  }

  Future<void> _handleCaptureEvent(ScreenCaptureEvent event) async {
    if (event.type == ScreenCaptureEventType.captureEnded ||
        _state is ClosedEphemeralViewerState ||
        _state is ConsumedEphemeralViewerState) {
      return;
    }
    final isScreenshot = event.type == ScreenCaptureEventType.screenshot;
    final reason = isScreenshot
        ? EphemeralConsumeReason.screenshot
        : EphemeralConsumeReason.screenCapture;
    final securityType = switch (event.type) {
      ScreenCaptureEventType.screenshot =>
        EphemeralSecurityEventType.screenshotDetected,
      ScreenCaptureEventType.mirroringStarted =>
        EphemeralSecurityEventType.mirroringDetected,
      ScreenCaptureEventType.captureStarted ||
      ScreenCaptureEventType.captureEnded =>
        EphemeralSecurityEventType.screenRecordingDetected,
    };
    _openingCancelled = true;
    final lease = _lease;
    if (lease == null) {
      _setState(CaptureBlockedEphemeralViewerState(messageId: messageId));
      return;
    }

    _setState(CaptureBlockedEphemeralViewerState(messageId: messageId));
    try {
      await _securityEventService.recordSecurityEvent(
        messageId: messageId,
        leaseId: lease.leaseId,
        type: securityType,
        occurredAt: event.occurredAt,
        idempotencyKey: _operationKey('security_${event.type.name}'),
      );
    } on Object {
      // Capture response is fail-closed regardless of telemetry availability.
    } finally {
      await consume(reason);
    }
  }

  Duration? _calculateInitialRemaining(
    EphemeralOpenLease lease,
    DateTime firstFrameAt,
  ) {
    final policy = lease.policy;
    if (policy is! TimedEphemeralPolicy) return null;
    var remaining = Duration(seconds: policy.seconds);
    final deadline = lease.serverDeadline;
    if (deadline != null) {
      final serverRemaining = deadline.difference(firstFrameAt);
      if (serverRemaining < remaining) remaining = serverRemaining;
    }
    return remaining;
  }

  String _operationKey(String operation) => _operationKeys.putIfAbsent(
    operation,
    () => _idempotencyKeyFactory.create(
      messageId: messageId,
      operation: operation,
    ),
  );

  Future<void> _releaseCaptureProtection() async {
    if (!_captureAcquired) return;
    _captureAcquired = false;
    final subscription = _captureSubscription;
    _captureSubscription = null;
    if (subscription != null) {
      // A capture event can itself trigger this cleanup. Awaiting cancellation
      // from inside that delivery path can deadlock some synchronous stream
      // adapters, so detach first and let cancellation finish independently.
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
    try {
      await _captureMonitor.release(messageId);
    } on Object {
      // Native owner cleanup should also run during host lifecycle teardown.
    }
  }

  Future<void> shutdown() async {
    if (_isDisposed) return;
    if (_lease != null && _state is! ConsumedEphemeralViewerState) {
      await consume(EphemeralConsumeReason.viewerClosed);
    }
    await _releaseCaptureProtection();
    _countdownTask?.cancel();
    _countdownTask = null;
    _isDisposed = true;
    super.dispose();
  }

  void _setState(EphemeralViewerState value) {
    if (_isDisposed) return;
    _state = value;
    notifyListeners();
  }

  void _ensureNotDisposed() {
    if (_isDisposed) throw StateError('EphemeralMediaCoordinator is disposed');
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _countdownTask?.cancel();
    _captureSubscription?.cancel();
    if (_captureAcquired) {
      unawaited(_captureMonitor.release(messageId));
    }
    final resource = _resource;
    if (resource != null) unawaited(resource.disposeSecurely());
    super.dispose();
  }
}

final class EphemeralCoordinatorException implements Exception {
  const EphemeralCoordinatorException(this.code);
  final String code;

  @override
  String toString() => 'EphemeralCoordinatorException: $code';
}
