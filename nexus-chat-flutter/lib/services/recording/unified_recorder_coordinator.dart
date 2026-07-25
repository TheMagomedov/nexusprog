import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'recording_draft_store.dart';
import 'unified_recorder_models.dart';

/// State-machine owner for voice and circular-video recording.
///
/// Views only render [state] and forward gestures. Camera, microphone, preview,
/// exporter and uploader adapters remain replaceable, but every critical state
/// transition and durable draft mutation passes through this coordinator.
class UnifiedRecorderCoordinator extends ChangeNotifier {
  UnifiedRecorderCoordinator({
    required RecordingDraftStore store,
    ComposerCaptureMode initialMode = ComposerCaptureMode.voice,
    this.lockThreshold = 80,
    this.cancelThreshold = 100,
    this.minimumVoiceDuration = const Duration(milliseconds: 500),
    this.minimumVideoNoteDuration = const Duration(milliseconds: 700),
    this.maximumVoiceDuration = const Duration(hours: 6),
    this.maximumVideoNoteDuration = const Duration(seconds: 60),
    DateTime Function()? now,
  }) : _store = store,
       _now = now ?? DateTime.now,
       _state = RecorderIdle(initialMode);

  final RecordingDraftStore _store;
  final DateTime Function() _now;
  final double lockThreshold;
  final double cancelThreshold;
  final Duration minimumVoiceDuration;
  final Duration minimumVideoNoteDuration;
  final Duration maximumVoiceDuration;
  final Duration maximumVideoNoteDuration;

  RecorderState _state;
  RecordingDraft? _draft;
  Future<void> _tail = Future<void>.value();
  bool _disposed = false;

  RecorderState get state => _state;
  RecordingDraft? get draft => _draft;
  bool get hasRecoverableDraft =>
      _draft != null &&
      (_state.phase == RecorderStatePhase.paused ||
          _state.phase == RecorderStatePhase.previewing ||
          _state.phase == RecorderStatePhase.failed);

  Duration get minimumDuration => _minimumFor(_state.mode);
  Duration get maximumDuration => _maximumFor(_state.mode);
  bool get canChangePlaybackPolicy =>
      _draft != null &&
      (_state.phase == RecorderStatePhase.locked ||
          _state.phase == RecorderStatePhase.paused ||
          _state.phase == RecorderStatePhase.previewing ||
          _state.phase == RecorderStatePhase.resuming);

  Future<void> selectMode(ComposerCaptureMode mode) => _serial(() async {
    if (_state.phase != RecorderStatePhase.idle) {
      throw RecorderTransitionException(_state.phase, 'select mode');
    }
    if (_state.mode != mode) _emit(RecorderIdle(mode));
  });

  Future<void> requestPermissions() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.idle,
    }, 'request permissions');
    _emit(RecorderRequestingPermissions(_state.mode));
  });

  Future<void> permissionDenied({
    String message = 'Camera or microphone permission was denied',
  }) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.requestingPermissions,
    }, 'reject permissions');
    _emit(
      RecorderFailed(
        _state.mode,
        failure: RecorderFailure(RecorderFailureCode.permissionDenied, message),
      ),
    );
  });

  Future<void> prepare({
    required String accountId,
    required String chatId,
    ComposerCaptureMode? mode,
  }) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.idle,
      RecorderStatePhase.requestingPermissions,
      RecorderStatePhase.cancelled,
      RecorderStatePhase.sent,
      RecorderStatePhase.failed,
    }, 'prepare recording');
    if (_draft != null) {
      throw RecorderTransitionException(_state.phase, 'replace active draft');
    }
    final selectedMode = mode ?? _state.mode;
    final draft = await _store.createDraft(
      accountId: accountId,
      chatId: chatId,
      kind: selectedMode,
    );
    _draft = draft;
    _emit(RecorderPreparing(selectedMode, draftId: draft.id));
  });

  Future<void> beginHolding() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.preparing,
      RecorderStatePhase.resuming,
    }, 'begin holding');
    final draft = _requiredDraft();
    _emit(
      RecorderHolding(
        draft.kind,
        draftId: draft.id,
        elapsed: draft.accumulatedDuration,
        horizontalDrag: 0,
        verticalDrag: 0,
      ),
    );
  });

  /// Updates a standard Flutter drag where left/up values are negative.
  /// Crossing a threshold performs the transition exactly once.
  Future<void> updateHolding({
    required double horizontalDrag,
    required double verticalDrag,
    Duration activeSegmentElapsed = Duration.zero,
  }) => _serial(() async {
    _require(<RecorderStatePhase>{RecorderStatePhase.holding}, 'update hold');
    final draft = _requiredDraft();
    if (horizontalDrag <= -cancelThreshold) {
      await _cancelInternal();
      return;
    }
    final elapsed = _boundedElapsed(draft, activeSegmentElapsed);
    if (verticalDrag <= -lockThreshold) {
      _emit(
        RecorderLocked(
          draft.kind,
          draftId: draft.id,
          elapsed: elapsed,
          playbackPolicy: draft.playbackPolicy,
        ),
      );
      return;
    }
    _emit(
      RecorderHolding(
        draft.kind,
        draftId: draft.id,
        elapsed: elapsed,
        horizontalDrag: horizontalDrag,
        verticalDrag: verticalDrag,
      ),
    );
  });

  Future<void> lock({Duration activeSegmentElapsed = Duration.zero}) =>
      _serial(() async {
        _require(<RecorderStatePhase>{RecorderStatePhase.holding}, 'lock');
        final draft = _requiredDraft();
        _emit(
          RecorderLocked(
            draft.kind,
            draftId: draft.id,
            elapsed: _boundedElapsed(draft, activeSegmentElapsed),
            playbackPolicy: draft.playbackPolicy,
          ),
        );
      });

  /// Updates the visible timer without persisting wall-clock time.
  Future<void> updateActiveElapsed(Duration activeSegmentElapsed) => _serial(
    () async {
      _require(<RecorderStatePhase>{
        RecorderStatePhase.holding,
        RecorderStatePhase.locked,
      }, 'update elapsed time');
      if (activeSegmentElapsed.isNegative) {
        throw ArgumentError.value(activeSegmentElapsed, 'activeSegmentElapsed');
      }
      final draft = _requiredDraft();
      final elapsed = _boundedElapsed(draft, activeSegmentElapsed);
      if (_state is RecorderHolding) {
        final holding = _state as RecorderHolding;
        _emit(
          RecorderHolding(
            draft.kind,
            draftId: draft.id,
            elapsed: elapsed,
            horizontalDrag: holding.horizontalDrag,
            verticalDrag: holding.verticalDrag,
          ),
        );
      } else {
        _emit(
          RecorderLocked(
            draft.kind,
            draftId: draft.id,
            elapsed: elapsed,
            playbackPolicy: draft.playbackPolicy,
          ),
        );
      }
    },
  );

  /// Closes the current native segment and enters durable paused-draft state.
  Future<void> pause(
    RecordingSegment segment, {
    List<double> waveformSamples = const <double>[],
  }) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.holding,
      RecorderStatePhase.locked,
    }, 'pause recording');
    final draft = await _appendSegment(segment, waveformSamples);
    final paused = draft.copyWith(
      status: RecordingDraftStatus.paused,
      lastModifiedAt: _now().toUtc(),
      clearFailure: true,
    );
    await _store.saveDraft(paused);
    _draft = paused;
    _emit(
      RecorderPaused(
        paused.kind,
        draftId: paused.id,
        duration: paused.accumulatedDuration,
        playbackPolicy: paused.playbackPolicy,
      ),
    );
  });

  /// Finger release before locking: a valid segment proceeds directly to
  /// finalization, while a too-short capture is removed and reported.
  Future<void> releaseToSend(
    RecordingSegment segment, {
    List<double> waveformSamples = const <double>[],
  }) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.holding,
    }, 'release to send');
    final draft = await _appendSegment(segment, waveformSamples);
    if (draft.accumulatedDuration < _minimumFor(draft.kind)) {
      final failure = RecorderFailure(
        RecorderFailureCode.tooShort,
        'Recording is shorter than the minimum duration',
      );
      await _deleteDraft(draft);
      _draft = null;
      _emit(RecorderFailed(draft.kind, failure: failure));
      return;
    }
    await _enterFinalizing(draft);
  });

  Future<void> beginPreview() => _serial(() async {
    _require(<RecorderStatePhase>{RecorderStatePhase.paused}, 'preview draft');
    final draft = _requiredDraft().copyWith(
      status: RecordingDraftStatus.previewing,
      lastModifiedAt: _now().toUtc(),
    );
    await _store.saveDraft(draft);
    _draft = draft;
    _emit(
      RecorderPreviewing(
        draft.kind,
        draftId: draft.id,
        position: Duration.zero,
        duration: draft.accumulatedDuration,
        playbackPolicy: draft.playbackPolicy,
      ),
    );
  });

  Future<void> updatePreviewPosition(Duration position) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.previewing,
    }, 'seek preview');
    final draft = _requiredDraft();
    final clamped = Duration(
      milliseconds: position.inMilliseconds.clamp(
        0,
        draft.accumulatedDuration.inMilliseconds,
      ),
    );
    _emit(
      RecorderPreviewing(
        draft.kind,
        draftId: draft.id,
        position: clamped,
        duration: draft.accumulatedDuration,
        playbackPolicy: draft.playbackPolicy,
      ),
    );
  });

  Future<void> stopPreview() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.previewing,
    }, 'stop preview');
    final draft = _requiredDraft().copyWith(
      status: RecordingDraftStatus.paused,
      lastModifiedAt: _now().toUtc(),
    );
    await _store.saveDraft(draft);
    _draft = draft;
    _emit(
      RecorderPaused(
        draft.kind,
        draftId: draft.id,
        duration: draft.accumulatedDuration,
        playbackPolicy: draft.playbackPolicy,
      ),
    );
  });

  Future<void> resume() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.paused,
      RecorderStatePhase.previewing,
      RecorderStatePhase.failed,
    }, 'resume recording');
    final draft = _requiredDraft().copyWith(
      status: RecordingDraftStatus.recording,
      lastModifiedAt: _now().toUtc(),
      clearFailure: true,
    );
    await _store.saveDraft(draft);
    _draft = draft;
    _emit(
      RecorderResuming(
        draft.kind,
        draftId: draft.id,
        duration: draft.accumulatedDuration,
        playbackPolicy: draft.playbackPolicy,
      ),
    );
  });

  /// Called once the microphone/camera adapter has actually started a new
  /// segment. Resumed drafts are locked, so no hold gesture is required again.
  Future<void> markResumeReady() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.resuming,
    }, 'finish resume');
    final draft = _requiredDraft();
    _emit(
      RecorderLocked(
        draft.kind,
        draftId: draft.id,
        elapsed: draft.accumulatedDuration,
        playbackPolicy: draft.playbackPolicy,
      ),
    );
  });

  Future<void> beginFinalizing({
    RecordingSegment? activeSegment,
    List<double> waveformSamples = const <double>[],
  }) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.paused,
      RecorderStatePhase.previewing,
      RecorderStatePhase.holding,
      RecorderStatePhase.locked,
    }, 'finalize draft');
    var draft = _requiredDraft();
    final active =
        _state.phase == RecorderStatePhase.holding ||
        _state.phase == RecorderStatePhase.locked;
    if (active && activeSegment == null) {
      throw StateError('An active recording must close its segment first');
    }
    if (activeSegment != null) {
      draft = await _appendSegment(activeSegment, waveformSamples);
    }
    if (draft.accumulatedDuration < _minimumFor(draft.kind)) {
      throw StateError('Recording is shorter than the minimum duration');
    }
    await _enterFinalizing(draft);
  });

  /// Mutates only policy metadata on the existing draft. Segment paths,
  /// waveform, timer and current preview position stay untouched.
  Future<void> setPlaybackPolicy(RecordedNotePlaybackPolicy policy) =>
      _serial(() async {
        _require(<RecorderStatePhase>{
          RecorderStatePhase.locked,
          RecorderStatePhase.paused,
          RecorderStatePhase.previewing,
          RecorderStatePhase.resuming,
        }, 'change playback policy');
        final current = _requiredDraft();
        if (current.playbackPolicy == policy) return;
        final updated = current.copyWith(
          playbackPolicy: policy,
          lastModifiedAt: _now().toUtc(),
        );
        await _store.saveDraft(updated);
        _draft = updated;
        _emit(_stateWithPlaybackPolicy(_state, policy));
      });

  Future<void> togglePlaybackPolicy() => setPlaybackPolicy(
    _requiredDraft().playbackPolicy == RecordedNotePlaybackPolicy.viewOnce
        ? RecordedNotePlaybackPolicy.reusable
        : RecordedNotePlaybackPolicy.viewOnce,
  );

  Future<void> updateFinalizingProgress(double progress) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.finalizing,
    }, 'update finalizing progress');
    final draft = _requiredDraft();
    _emit(
      RecorderFinalizing(
        draft.kind,
        draftId: draft.id,
        progress: progress.clamp(0.0, 1.0).toDouble(),
      ),
    );
  });

  Future<void> beginUploading({required String messageId}) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.finalizing,
    }, 'begin upload');
    if (messageId.trim().isEmpty) {
      throw const FormatException('messageId cannot be empty');
    }
    final draft = _requiredDraft().copyWith(
      status: RecordingDraftStatus.uploading,
      lastModifiedAt: _now().toUtc(),
    );
    await _store.saveDraft(draft);
    _draft = draft;
    _emit(
      RecorderUploading(
        draft.kind,
        draftId: draft.id,
        messageId: messageId,
        progress: 0,
      ),
    );
  });

  Future<void> updateUploadProgress(double progress) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.uploading,
    }, 'update upload progress');
    final upload = _state as RecorderUploading;
    _emit(
      RecorderUploading(
        upload.mode,
        draftId: upload.draftId,
        messageId: upload.messageId,
        progress: progress.clamp(0.0, 1.0).toDouble(),
      ),
    );
  });

  Future<void> markSent() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.uploading,
    }, 'complete send');
    final upload = _state as RecorderUploading;
    final draft = _requiredDraft().copyWith(
      status: RecordingDraftStatus.sent,
      lastModifiedAt: _now().toUtc(),
    );
    await _store.saveDraft(draft);
    await _deleteDraft(draft);
    _draft = null;
    _emit(RecorderSent(upload.mode, messageId: upload.messageId));
  });

  Future<void> cancel() => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.preparing,
      RecorderStatePhase.holding,
      RecorderStatePhase.locked,
      RecorderStatePhase.paused,
      RecorderStatePhase.previewing,
      RecorderStatePhase.resuming,
      RecorderStatePhase.failed,
    }, 'cancel recording');
    await _cancelInternal();
  });

  Future<void> fail(RecorderFailure failure, {bool preserveDraft = true}) =>
      _serial(() async {
        _require(<RecorderStatePhase>{
          RecorderStatePhase.requestingPermissions,
          RecorderStatePhase.preparing,
          RecorderStatePhase.holding,
          RecorderStatePhase.locked,
          RecorderStatePhase.paused,
          RecorderStatePhase.previewing,
          RecorderStatePhase.resuming,
          RecorderStatePhase.finalizing,
          RecorderStatePhase.uploading,
          RecorderStatePhase.failed,
        }, 'fail recording');
        final mode = _state.mode;
        final draft = _draft;
        if (draft != null) {
          if (preserveDraft && draft.hasMedia) {
            final failed = draft.copyWith(
              status: RecordingDraftStatus.failed,
              lastModifiedAt: _now().toUtc(),
              failureCode: failure.code.name,
            );
            await _store.saveDraft(failed);
            _draft = failed;
          } else {
            await _deleteDraft(draft);
            _draft = null;
          }
        }
        _emit(RecorderFailed(mode, failure: failure, draftId: _draft?.id));
      });

  /// Restores a crash/background draft as paused. An empty active manifest has
  /// no closed media to recover and is safely removed.
  Future<bool> restoreLatest({
    required String accountId,
    required String chatId,
    ComposerCaptureMode? mode,
  }) {
    var restored = false;
    return _serial(() async {
      _require(<RecorderStatePhase>{
        RecorderStatePhase.idle,
        RecorderStatePhase.cancelled,
        RecorderStatePhase.sent,
        RecorderStatePhase.failed,
      }, 'restore draft');
      final draft = await _store.latestRecoverableDraft(
        accountId: accountId,
        chatId: chatId,
        kind: mode,
      );
      if (draft == null) return;
      if (!draft.hasMedia && draft.accumulatedDuration <= Duration.zero) {
        await _deleteDraft(draft);
        return;
      }
      final paused = draft.copyWith(
        status: RecordingDraftStatus.paused,
        lastModifiedAt: _now().toUtc(),
        clearFailure: true,
      );
      await _store.saveDraft(paused);
      _draft = paused;
      _emit(
        RecorderPaused(
          paused.kind,
          draftId: paused.id,
          duration: paused.accumulatedDuration,
          playbackPolicy: paused.playbackPolicy,
        ),
      );
      restored = true;
    }).then((_) => restored);
  }

  Future<void> reset({ComposerCaptureMode? mode}) => _serial(() async {
    _require(<RecorderStatePhase>{
      RecorderStatePhase.idle,
      RecorderStatePhase.sent,
      RecorderStatePhase.cancelled,
      RecorderStatePhase.failed,
    }, 'reset recorder');
    if (_draft != null) {
      throw RecorderTransitionException(_state.phase, 'reset a retained draft');
    }
    _emit(RecorderIdle(mode ?? _state.mode));
  });

  Future<RecordingDraft> _appendSegment(
    RecordingSegment segment,
    List<double> waveformSamples,
  ) async {
    final draft = _requiredDraft();
    if (segment.kind != draft.kind) {
      throw StateError('Cannot mix voice and video-note segments');
    }
    if (!segment.isUsable) throw StateError('Recording segment is empty');
    final maximum = _maximumFor(draft.kind);
    final remaining = maximum - draft.accumulatedDuration;
    if (remaining <= Duration.zero) {
      // The timer can request stop exactly at the limit while the native
      // recorder still needs a few frames to close its file. There is no
      // remaining media budget, but the already-persisted draft is valid and
      // must still be allowed to pause/finalize.
      await _deleteUnpersistedSegmentFile(draft, segment);
      return draft;
    }
    final effectiveSegment = segment.duration > remaining
        ? segment.copyWith(duration: remaining)
        : segment;
    final effectiveWaveform = _trimWaveformForEffectiveDuration(
      waveformSamples,
      sourceDuration: segment.duration,
      effectiveDuration: effectiveSegment.duration,
    );
    final duration = draft.accumulatedDuration + effectiveSegment.duration;
    final next = draft.copyWith(
      segments: <RecordingSegment>[...draft.segments, effectiveSegment],
      waveformSamples: <double>[...draft.waveformSamples, ...effectiveWaveform],
      accumulatedDuration: duration,
      lastModifiedAt: _now().toUtc(),
      status: RecordingDraftStatus.recording,
      clearFailure: true,
    );
    await _store.saveDraft(next);
    _draft = next;
    return next;
  }

  Duration _boundedElapsed(
    RecordingDraft draft,
    Duration activeSegmentElapsed,
  ) {
    if (activeSegmentElapsed.isNegative) {
      throw ArgumentError.value(activeSegmentElapsed, 'activeSegmentElapsed');
    }
    final total = draft.accumulatedDuration + activeSegmentElapsed;
    final maximum = _maximumFor(draft.kind);
    return total > maximum ? maximum : total;
  }

  List<double> _trimWaveformForEffectiveDuration(
    List<double> samples, {
    required Duration sourceDuration,
    required Duration effectiveDuration,
  }) {
    if (samples.isEmpty || effectiveDuration >= sourceDuration) {
      return samples;
    }
    if (sourceDuration <= Duration.zero || effectiveDuration <= Duration.zero) {
      return const <double>[];
    }
    final retained =
        (samples.length *
                effectiveDuration.inMicroseconds /
                sourceDuration.inMicroseconds)
            .round()
            .clamp(1, samples.length);
    return samples.take(retained).toList(growable: false);
  }

  Future<void> _deleteUnpersistedSegmentFile(
    RecordingDraft draft,
    RecordingSegment segment,
  ) async {
    if (draft.segments.any((item) => item.localPath == segment.localPath)) {
      return;
    }
    final file = File(segment.localPath);
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Draft correctness takes priority over best-effort orphan cleanup. The
      // draft TTL sweep will remove files allocated inside its directory.
    }
  }

  Future<void> _enterFinalizing(RecordingDraft source) async {
    final draft = source.copyWith(
      status: RecordingDraftStatus.finalizing,
      lastModifiedAt: _now().toUtc(),
    );
    await _store.saveDraft(draft);
    _draft = draft;
    _emit(RecorderFinalizing(draft.kind, draftId: draft.id, progress: 0));
  }

  Future<void> _cancelInternal() async {
    final mode = _state.mode;
    final draft = _draft;
    if (draft != null) await _deleteDraft(draft);
    _draft = null;
    _emit(RecorderCancelled(mode));
  }

  Future<void> _deleteDraft(RecordingDraft draft) => _store.deleteDraft(
    accountId: draft.accountId,
    chatId: draft.chatId,
    draftId: draft.id,
  );

  RecordingDraft _requiredDraft() {
    final draft = _draft;
    if (draft == null) throw StateError('Recorder has no active draft');
    return draft;
  }

  RecorderState _stateWithPlaybackPolicy(
    RecorderState source,
    RecordedNotePlaybackPolicy policy,
  ) => switch (source) {
    RecorderLocked(:final mode, :final draftId, :final elapsed) =>
      RecorderLocked(
        mode,
        draftId: draftId,
        elapsed: elapsed,
        playbackPolicy: policy,
      ),
    RecorderPaused(:final mode, :final draftId, :final duration) =>
      RecorderPaused(
        mode,
        draftId: draftId,
        duration: duration,
        playbackPolicy: policy,
      ),
    RecorderPreviewing(
      :final mode,
      :final draftId,
      :final position,
      :final duration,
    ) =>
      RecorderPreviewing(
        mode,
        draftId: draftId,
        position: position,
        duration: duration,
        playbackPolicy: policy,
      ),
    RecorderResuming(:final mode, :final draftId, :final duration) =>
      RecorderResuming(
        mode,
        draftId: draftId,
        duration: duration,
        playbackPolicy: policy,
      ),
    _ => throw RecorderTransitionException(
      source.phase,
      'change playback policy',
    ),
  };

  Duration _minimumFor(ComposerCaptureMode mode) =>
      mode == ComposerCaptureMode.voice
      ? minimumVoiceDuration
      : minimumVideoNoteDuration;

  Duration _maximumFor(ComposerCaptureMode mode) =>
      mode == ComposerCaptureMode.voice
      ? maximumVoiceDuration
      : maximumVideoNoteDuration;

  void _require(Set<RecorderStatePhase> allowed, String action) {
    if (!allowed.contains(_state.phase)) {
      throw RecorderTransitionException(_state.phase, action);
    }
  }

  void _emit(RecorderState next) {
    _state = next;
    if (!_disposed) notifyListeners();
  }

  Future<void> _serial(Future<void> Function() action) {
    if (_disposed) {
      return Future<void>.error(StateError('Recorder is disposed'));
    }
    final previous = _tail;
    final operation = previous.catchError((Object _) {}).then((_) => action());
    _tail = operation.catchError((Object _) {});
    return operation;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
