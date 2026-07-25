// Recorder methods live in an extension on the owning State so the large chat
// screen can stay split into focused part files. Calls are still made on the
// same State instance and are guarded by mounted checks.
// ignore_for_file: invalid_use_of_protected_member

part of 'chat_screen.dart';

final Expando<bool> _unifiedRecorderCaptureMutation = Expando<bool>(
  'unified-recorder-capture-mutation',
);
final Expando<int> _unifiedRecorderPreparationEpoch = Expando<int>(
  'unified-recorder-preparation-epoch',
);
final Expando<Completer<void>> _unifiedRecorderPreparationCompleter =
    Expando<Completer<void>>('unified-recorder-preparation-completer');
final Expando<bool> _unifiedRecorderOwnerDisposed = Expando<bool>(
  'unified-recorder-owner-disposed',
);
final Expando<bool> _unifiedRecorderDestructiveHaptic = Expando<bool>(
  'unified-recorder-destructive-haptic',
);
final Expando<bool> _unifiedRecorderLockMutation = Expando<bool>(
  'unified-recorder-lock-mutation',
);

/// Geometry for the full-screen video-note recorder.
///
/// Keeping this calculation independent from the camera makes the critical
/// layout testable on compact portrait and landscape iPhones. Controls may
/// visually hug the circular preview, but the footer always owns a separate
/// safe region so Send/Cancel never cover the recording.
@immutable
class UnifiedVideoNoteRecorderLayout {
  const UnifiedVideoNoteRecorderLayout({
    required this.previewRect,
    required this.cameraControlsRect,
    required this.rightRailRect,
    required this.footerRect,
    required this.hintRect,
    required this.compactHorizontal,
  });

  final Rect previewRect;
  final Rect cameraControlsRect;
  final Rect rightRailRect;
  final Rect footerRect;
  final Rect hintRect;
  final bool compactHorizontal;
}

UnifiedVideoNoteRecorderLayout calculateUnifiedVideoNoteRecorderLayout(
  Size viewport, {
  double textScale = 1,
}) {
  final width = math.max(0.0, viewport.width);
  final height = math.max(0.0, viewport.height);
  final horizontal = width > height && height < 500;
  final footerHeight = textScale > 1.35 ? 64.0 : 54.0;

  if (horizontal) {
    final diameter = math
        .min(236.0, math.min(width * 0.44, height - 34))
        .clamp(160.0, 236.0)
        .toDouble();
    final preview = Rect.fromLTWH(
      18,
      ((height - diameter) / 2).clamp(12.0, 42.0).toDouble(),
      diameter,
      diameter,
    );
    final contentLeft = preview.right + 14;
    final footer = Rect.fromLTWH(
      contentLeft,
      math.max(8, height - footerHeight - 12),
      math.max(0, width - contentLeft - 12),
      footerHeight,
    );
    final rail = Rect.fromLTWH(
      width - 64,
      14,
      52,
      math.max(0, footer.top - 24),
    );
    final hint = Rect.fromLTWH(
      contentLeft,
      math.max(8, footer.top - 42),
      math.max(0, width - contentLeft - 76),
      34,
    );
    return UnifiedVideoNoteRecorderLayout(
      previewRect: preview,
      cameraControlsRect: Rect.fromLTWH(
        preview.left + 8,
        preview.bottom - 58,
        114,
        52,
      ),
      rightRailRect: rail,
      footerRect: footer,
      hintRect: hint,
      compactHorizontal: true,
    );
  }

  final diameter = math
      .min(310.0, math.min(width - 80, height * 0.48))
      .clamp(190.0, 310.0)
      .toDouble();
  final top = (height < 690 ? 30.0 : 68.0).clamp(
    12.0,
    math.max(12, height - diameter - footerHeight - 92),
  );
  final preview = Rect.fromLTWH(
    (width - diameter) / 2,
    top.toDouble(),
    diameter,
    diameter,
  );
  final footer = Rect.fromLTWH(
    20,
    math.max(8, height - footerHeight - 18),
    math.max(0, width - 40),
    footerHeight,
  );
  final railTop = preview.top + math.min(66, diameter * 0.20);
  return UnifiedVideoNoteRecorderLayout(
    previewRect: preview,
    cameraControlsRect: Rect.fromLTWH(22, preview.bottom - 54, 114, 52),
    rightRailRect: Rect.fromLTWH(
      width - 74,
      railTop,
      52,
      math.max(0, footer.top - railTop - 12),
    ),
    footerRect: footer,
    hintRect: Rect.fromLTWH(
      24,
      math.max(preview.bottom + 8, footer.top - 42),
      math.max(0, width - 48),
      34,
    ),
    compactHorizontal: false,
  );
}

extension _ChatScreenUnifiedRecorder on _ChatScreenState {
  RecorderState get _recorderState => _unifiedRecorder.state;

  bool get _captureMutationInFlight =>
      _unifiedRecorderCaptureMutation[this] == true;

  bool _beginCaptureMutation() {
    if (_captureMutationInFlight) return false;
    _unifiedRecorderCaptureMutation[this] = true;
    return true;
  }

  void _endCaptureMutation() {
    _unifiedRecorderCaptureMutation[this] = false;
  }

  Completer<void>? _beginRecorderPreparation() {
    final existing = _unifiedRecorderPreparationCompleter[this];
    if (existing != null && !existing.isCompleted) return null;
    final completer = Completer<void>();
    _unifiedRecorderPreparationCompleter[this] = completer;
    _unifiedRecorderPreparationEpoch[this] =
        (_unifiedRecorderPreparationEpoch[this] ?? 0) + 1;
    return completer;
  }

  int get _currentRecorderPreparationEpoch =>
      _unifiedRecorderPreparationEpoch[this] ?? 0;

  void _invalidateRecorderPreparation() {
    _unifiedRecorderPreparationEpoch[this] =
        _currentRecorderPreparationEpoch + 1;
  }

  bool _recorderPreparationWasInvalidated(int epoch) =>
      _unifiedRecorderOwnerDisposed[this] == true ||
      epoch != _currentRecorderPreparationEpoch;

  void _finishRecorderPreparation(Completer<void> completer) {
    if (!completer.isCompleted) completer.complete();
    if (identical(_unifiedRecorderPreparationCompleter[this], completer)) {
      _unifiedRecorderPreparationCompleter[this] = null;
    }
  }

  Future<void> _settleInvalidatedFreshPreparation() async {
    final phase = _recorderState.phase;
    try {
      if (phase == RecorderStatePhase.preparing) {
        await _unifiedRecorder.cancel();
        await _resetTerminalRecorder();
      } else if (phase == RecorderStatePhase.requestingPermissions) {
        await _unifiedRecorder.fail(
          const RecorderFailure(
            RecorderFailureCode.recorderUnavailable,
            'Recording preparation was interrupted',
          ),
          preserveDraft: false,
        );
        await _resetTerminalRecorder();
      }
    } on RecorderTransitionException {
      // Another lifecycle/cancel path already settled this preparation.
    }
  }

  String get _voiceSendTransitionSourceId =>
      'chat:${widget.chat.id}:composer:voice-draft';

  String get _videoNoteSendTransitionSourceId =>
      'chat:${widget.chat.id}:recorder:video-note';

  Duration get _recorderVisibleDuration {
    final state = _recorderState;
    final draftDuration =
        _unifiedRecorder.draft?.accumulatedDuration ?? Duration.zero;
    final liveDuration = draftDuration + _activeSegmentElapsed;
    final maximum = _unifiedRecorder.maximumDuration;
    final boundedLive = liveDuration > maximum ? maximum : liveDuration;
    return switch (state) {
      RecorderHolding() => boundedLive,
      RecorderLocked() => boundedLive,
      RecorderPaused(:final duration) => duration,
      RecorderPreviewing(:final duration) => duration,
      RecorderResuming(:final duration) => duration,
      _ => draftDuration,
    };
  }

  bool get _hasUnifiedRecorderUi {
    final phase = _recorderState.phase;
    return phase == RecorderStatePhase.holding ||
        phase == RecorderStatePhase.locked ||
        phase == RecorderStatePhase.paused ||
        phase == RecorderStatePhase.previewing ||
        phase == RecorderStatePhase.resuming ||
        phase == RecorderStatePhase.finalizing ||
        phase == RecorderStatePhase.uploading ||
        (phase == RecorderStatePhase.failed &&
            _unifiedRecorder.draft?.hasMedia == true);
  }

  bool get _isVideoNoteRecorderVisible =>
      _isVideoCircleStarting ||
      _isVideoCircleRecording ||
      (_hasUnifiedRecorderUi &&
          _recorderState.mode == ComposerCaptureMode.videoNote);

  OneTimeNoteEligibility get _recordedNoteOneTimeEligibility {
    final normalizedType = widget.chat.type.trim().toLowerCase();
    final normalizedName = widget.chat.name.trim().toLowerCase();
    final isExplicitSavedMessages =
        normalizedName == 'saved messages' ||
        normalizedName == 'favorites' ||
        normalizedName == 'избранное';
    final peerIsBot = widget.chat.participants.any((participant) {
      final id =
          (participant['id'] ?? participant['user_id'] ?? participant['userId'])
              ?.toString();
      if (id == _currentUserId) return false;
      final role = (participant['role'] ?? participant['type'])
          ?.toString()
          .toLowerCase();
      final rawBot = participant['is_bot'] ?? participant['isBot'];
      final botFlag =
          rawBot == true ||
          rawBot == 1 ||
          rawBot?.toString().trim().toLowerCase() == 'true';
      return botFlag ||
          role == 'bot' ||
          role == 'service' ||
          role == 'service_account';
    });
    final conversationKind = isExplicitSavedMessages
        ? OneTimeNoteConversationKind.savedMessages
        : peerIsBot
        ? OneTimeNoteConversationKind.bot
        : widget.chat.isSecret
        ? OneTimeNoteConversationKind.protectedDirect
        : normalizedType == 'personal' || normalizedType == 'private'
        ? OneTimeNoteConversationKind.direct
        : normalizedType == 'group'
        ? OneTimeNoteConversationKind.group
        : normalizedType == 'channel'
        ? OneTimeNoteConversationKind.channel
        : OneTimeNoteConversationKind.unknown;
    return const OneTimeRecordedNoteEligibilityPolicy().evaluate(
      OneTimeNoteEligibilityContext(
        conversationKind: conversationKind,
        // Personal-chat payloads commonly contain only the peer. Count the
        // authenticated account as part of the one-to-one membership, while
        // still rejecting empty/ambiguous and 3+ member snapshots.
        memberCount: <String>{
          ...widget.chat.participantIds.where((id) => id.trim().isNotEmpty),
          if (_currentUserId.trim().isNotEmpty) _currentUserId,
        }.length,
        canSendMessages: _canSendMessages,
        backendServiceAvailable:
            widget.chat.oneTimeRecordedNotesAvailable &&
            _oneTimeNoteBinding != null,
        protectedSessionAvailable: widget.chat.protectedSessionAvailable,
        isCrossChatReply: _replyReference?.isCrossChat == true,
      ),
    );
  }

  bool get _canPresentOneTimeMode {
    final active =
        _unifiedRecorder.draft?.playbackPolicy ==
        RecordedNotePlaybackPolicy.viewOnce;
    return active || _recordedNoteOneTimeEligibility.canSend;
  }

  Widget _buildOneTimeModeControl({
    required RecordedNoteKind kind,
    bool busy = false,
    bool tooltipToLeft = false,
  }) {
    if (!_canPresentOneTimeMode) return const SizedBox.shrink();
    final active =
        _unifiedRecorder.draft?.playbackPolicy ==
        RecordedNotePlaybackPolicy.viewOnce;
    final onboardingMessage = kind == RecordedNoteKind.voice
        ? (_isRu
              ? 'Получатель сможет прослушать это сообщение только один раз'
              : 'The recipient can listen to this message only once')
        : (_isRu
              ? 'Получатель сможет посмотреть это сообщение только один раз'
              : 'The recipient can watch this message only once');
    final tooltipMessage = _oneTimeTooltipMessage ?? onboardingMessage;
    return SizedBox.square(
      dimension: 52,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          OneTimeModeButton(
            isActive: active,
            enabled:
                !busy && (active || _recordedNoteOneTimeEligibility.canSend),
            onPressed: () => unawaited(_toggleRecordedNoteViewOnce()),
          ),
          if (_oneTimeTooltipVisible)
            Positioned(
              right: tooltipToLeft ? 58 : 0,
              top: tooltipToLeft ? 0 : null,
              bottom: tooltipToLeft ? null : 58,
              child: OneTimeModeTooltip(
                key: ValueKey<String>('one-time-tooltip-$tooltipMessage'),
                message: tooltipMessage,
                tail: tooltipToLeft
                    ? OneTimeModeTooltipTail.trailing
                    : OneTimeModeTooltipTail.bottomEnd,
                onDismissed: () =>
                    unawaited(_dismissOneTimeTooltip(remember: true)),
              ),
            ),
        ],
      ),
    );
  }

  void _initializeUnifiedRecorder() {
    _unifiedRecorderOwnerDisposed[this] = false;
    _recordingDraftStore = RecordingDraftStore();
    _unifiedRecorder = UnifiedRecorderCoordinator(
      store: _recordingDraftStore,
      initialMode: _composerCaptureMode,
    );
    void listener() {
      if (!mounted) return;
      final state = _unifiedRecorder.state;
      setState(() {
        _composerCaptureMode = state.mode;
        _composerCaptureLocked = state.phase == RecorderStatePhase.locked;
        _isRecording =
            state.mode == ComposerCaptureMode.voice &&
            (state.phase == RecorderStatePhase.holding ||
                state.phase == RecorderStatePhase.locked ||
                state.phase == RecorderStatePhase.resuming);
        _videoCirclePaused =
            state.mode == ComposerCaptureMode.videoNote &&
            (state.phase == RecorderStatePhase.paused ||
                state.phase == RecorderStatePhase.previewing ||
                state.phase == RecorderStatePhase.failed);
      });
    }

    _unifiedRecorderListener = listener;
    _unifiedRecorder.addListener(listener);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      var restored = false;
      try {
        if (_recorderState.phase != RecorderStatePhase.idle) return;
        restored = await _unifiedRecorder.restoreLatest(
          accountId: _cacheAccountId.isEmpty ? 'local' : _cacheAccountId,
          chatId: widget.chat.id,
        );
      } on RecorderTransitionException {
        // The user started recording before the post-frame restore completed.
        // The active capture owns the composer; never replace it with a draft.
        return;
      }
      if (!mounted || !restored) return;
      final restoredDraft = _unifiedRecorder.draft;
      if (restoredDraft?.kind == ComposerCaptureMode.videoNote) {
        final freeze = await _recordingDraftStore.allocateFreezeFrameFile(
          restoredDraft!,
        );
        if (await freeze.exists() && mounted) {
          setState(() => _videoCircleFreezeFramePath = freeze.path);
        }
      }
      if (!mounted) return;
      HapticFeedback.selectionClick();
      _showSnackBar(
        _isRu ? 'Черновик записи восстановлен' : 'Recording draft restored',
      );
    });
    unawaited(
      _recordingDraftStore.cleanupExpired(
        accountId: _cacheAccountId.isEmpty ? null : _cacheAccountId,
      ),
    );
  }

  void _disposeUnifiedRecorder() {
    _unifiedRecorderOwnerDisposed[this] = true;
    _invalidateRecorderPreparation();
    _disarmUnifiedComposerPointer();
    _recordingTimer?.cancel();
    _recordingAmplitudeSub?.cancel();
    final voicePositionSub = _recordingDraftPositionSub;
    final voiceStateSub = _recordingDraftStateSub;
    _recordingDraftPositionSub = null;
    _recordingDraftStateSub = null;
    final voicePreview = _recordingDraftPlayer;
    _recordingDraftPlayer = null;
    final videoPreview = _videoCircleDraftPlayer;
    _videoCircleDraftPlayer = null;

    final recorder = _recorder;
    final voicePath = _activeRecordingSegmentPath;
    final voiceStartedAt = _activeRecordingSegmentStartedAt;
    final voiceDuration = voiceStartedAt == null
        ? Duration.zero
        : DateTime.now().difference(voiceStartedAt);
    _recorder = null;
    _activeRecordingSegmentPath = null;
    _activeRecordingSegmentStartedAt = null;

    final camera = _videoCircleCameraController;
    final videoStartedAt = _videoCircleStartedAt;
    final videoDuration = videoStartedAt == null
        ? Duration.zero
        : DateTime.now().difference(videoStartedAt);
    _videoCircleCameraController = null;
    _videoCircleStartedAt = null;

    final listener = _unifiedRecorderListener;
    if (listener != null) _unifiedRecorder.removeListener(listener);
    final preparation = _unifiedRecorderPreparationCompleter[this];
    final ownedMediaActivity = MediaSessionCoordinator.instance.currentActivity;
    final waveform = List<double>.from(_liveRecordingWaveform);

    unawaited(() async {
      try {
        if (preparation != null && !preparation.isCompleted) {
          await preparation.future;
        }
        await voicePositionSub?.cancel();
        await voiceStateSub?.cancel();
        await voicePreview?.dispose();
        if (videoPreview != null) {
          videoPreview.removeListener(_onVideoDraftTick);
          await videoPreview.dispose();
        }

        if (recorder != null) {
          String? stoppedPath = voicePath;
          try {
            stoppedPath = await recorder.stop() ?? stoppedPath;
          } catch (_) {
          } finally {
            await recorder.dispose();
          }
          final path = stoppedPath;
          if (path != null && voiceDuration > Duration.zero) {
            final segment = RecordingSegment(
              id: 'voice_${DateTime.now().microsecondsSinceEpoch}',
              localPath: path,
              kind: ComposerCaptureMode.voice,
              duration: voiceDuration,
              createdAt: DateTime.now().toUtc(),
            );
            try {
              if (_recorderState.phase == RecorderStatePhase.holding ||
                  _recorderState.phase == RecorderStatePhase.locked) {
                await _unifiedRecorder.pause(
                  segment,
                  waveformSamples: waveform,
                );
              }
            } catch (_) {
              try {
                await File(path).delete();
              } catch (_) {}
            }
          }
        }

        if (camera != null) {
          String? sourcePath;
          try {
            if (camera.value.isRecordingVideo) {
              sourcePath = (await camera.stopVideoRecording()).path;
            }
          } catch (_) {
          } finally {
            await camera.dispose();
          }
          if (sourcePath != null && videoDuration > Duration.zero) {
            try {
              final draft = _unifiedRecorder.draft;
              if (draft != null &&
                  (_recorderState.phase == RecorderStatePhase.holding ||
                      _recorderState.phase == RecorderStatePhase.locked)) {
                final target = await _recordingDraftStore.allocateSegmentFile(
                  draft,
                );
                await File(sourcePath).copy(target.path);
                if (sourcePath != target.path) await File(sourcePath).delete();
                await _unifiedRecorder.pause(
                  RecordingSegment(
                    id: 'video_${DateTime.now().microsecondsSinceEpoch}',
                    localPath: target.path,
                    kind: ComposerCaptureMode.videoNote,
                    duration: videoDuration,
                    createdAt: DateTime.now().toUtc(),
                    cameraPosition: _videoCircleCameraPosition,
                  ),
                );
              } else {
                await File(sourcePath).delete();
              }
            } catch (_) {
              try {
                await File(sourcePath).delete();
              } catch (_) {}
            }
          }
        }

        if (_recorderState.phase == RecorderStatePhase.previewing) {
          try {
            await _unifiedRecorder.stopPreview();
          } catch (_) {}
        }
        if (!ownedMediaActivity.isIdle) {
          await MediaSessionCoordinator.instance.release(ownedMediaActivity);
        }
      } finally {
        _unifiedRecorder.dispose();
      }
    }());
  }

  Future<void> _toggleComposerCaptureMode() async {
    if (_recorderState.phase != RecorderStatePhase.idle) return;
    final next = _composerCaptureMode == ComposerCaptureMode.voice
        ? ComposerCaptureMode.videoNote
        : ComposerCaptureMode.voice;
    await _unifiedRecorder.selectMode(next);
    HapticFeedback.selectionClick();
  }

  void _beginUnifiedCaptureHold(LongPressStartDetails details) {
    if (_recorderState.phase != RecorderStatePhase.idle ||
        _hasUnifiedRecorderUi ||
        _recordingFinalizing) {
      return;
    }
    _composerCaptureGestureOrigin = details.globalPosition;
    _composerCaptureCancelled = false;
    _composerCaptureReleasePending = false;
    _composerCaptureLocked = false;
    _composerCaptureDragX = 0;
    _unifiedRecorderDestructiveHaptic[this] = false;
    if (_composerCaptureMode == ComposerCaptureMode.voice) {
      unawaited(_startUnifiedVoiceSegment(resuming: false));
    } else {
      unawaited(_startUnifiedVideoSegment(resuming: false));
    }
  }

  void _updateUnifiedCaptureHold(LongPressMoveUpdateDetails details) {
    final origin = _composerCaptureGestureOrigin;
    if (origin == null || _composerCaptureCancelled) return;
    final delta = details.globalPosition - origin;
    _composerCaptureDragX = delta.dx.clamp(-120.0, 0.0).toDouble();
    if (mounted) setState(() {});

    if (!_composerCaptureLocked &&
        delta.dx <= -72 &&
        _unifiedRecorderDestructiveHaptic[this] != true) {
      _unifiedRecorderDestructiveHaptic[this] = true;
      HapticFeedback.heavyImpact();
    } else if (delta.dx > -52) {
      _unifiedRecorderDestructiveHaptic[this] = false;
    }

    if (!_composerCaptureLocked && delta.dx <= -100) {
      _composerCaptureCancelled = true;
      unawaited(_cancelUnifiedCapture());
      return;
    }
    if (!_composerCaptureLocked && delta.dy <= -80) {
      _composerCaptureLocked = true;
      HapticFeedback.mediumImpact();
      unawaited(_commitPendingUnifiedCaptureLock());
      if (!_oneTimeOnboardingSeen && _recordedNoteOneTimeEligibility.canSend) {
        final isVoice = _composerCaptureMode == ComposerCaptureMode.voice;
        _showOneTimeTooltip(
          isVoice
              ? (_isRu
                    ? 'Получатель сможет прослушать это сообщение только один раз'
                    : 'The recipient can listen to this message only once')
              : (_isRu
                    ? 'Получатель сможет посмотреть это сообщение только один раз'
                    : 'The recipient can watch this message only once'),
        );
      }
    }
  }

  Future<void> _commitPendingUnifiedCaptureLock() async {
    if (!_composerCaptureLocked ||
        _unifiedRecorderLockMutation[this] == true ||
        _recorderState.phase != RecorderStatePhase.holding) {
      return;
    }
    _unifiedRecorderLockMutation[this] = true;
    try {
      if (_composerCaptureLocked &&
          _recorderState.phase == RecorderStatePhase.holding) {
        await _unifiedRecorder.lock(
          activeSegmentElapsed: _activeSegmentElapsed,
        );
      }
    } on RecorderTransitionException {
      // A simultaneous cancel/background transition already owns the state.
    } finally {
      _unifiedRecorderLockMutation[this] = false;
    }
  }

  void _endUnifiedCaptureHold() {
    _composerCaptureGestureOrigin = null;
    if (_composerCaptureCancelled || _composerCaptureLocked) return;
    final phase = _recorderState.phase;
    if (phase == RecorderStatePhase.idle ||
        phase == RecorderStatePhase.preparing ||
        phase == RecorderStatePhase.requestingPermissions) {
      // Permission and AV session preparation are asynchronous. A short hold
      // can end while the coordinator still reports idle; remember the release
      // so the segment is sent as soon as recording actually becomes ready.
      _composerCaptureReleasePending = true;
      return;
    }
    if (_composerCaptureMode == ComposerCaptureMode.voice) {
      unawaited(_sendUnifiedVoiceRecording());
    } else {
      unawaited(_sendUnifiedVideoRecording());
    }
  }

  void _cancelUnifiedCaptureHold() {
    _composerCaptureGestureOrigin = null;
    if (_composerCaptureCancelled || _composerCaptureLocked) return;
    _composerCaptureCancelled = true;
    unawaited(_cancelUnifiedCapture());
  }

  Duration get _activeSegmentElapsed {
    final started = _activeRecordingSegmentStartedAt;
    return started == null ? Duration.zero : DateTime.now().difference(started);
  }

  Future<void> _prepareFreshRecording(ComposerCaptureMode mode) async {
    var phase = _recorderState.phase;
    if (phase == RecorderStatePhase.cancelled ||
        phase == RecorderStatePhase.sent ||
        (phase == RecorderStatePhase.failed &&
            _unifiedRecorder.draft == null)) {
      await _unifiedRecorder.reset(mode: mode);
      phase = _recorderState.phase;
    }
    if (phase != RecorderStatePhase.idle) {
      throw RecorderTransitionException(phase, 'start a new recording');
    }
    if (_recorderState.mode != mode) await _unifiedRecorder.selectMode(mode);
    await _unifiedRecorder.requestPermissions();
    await _unifiedRecorder.prepare(
      accountId: _cacheAccountId.isEmpty ? 'local' : _cacheAccountId,
      chatId: widget.chat.id,
      mode: mode,
    );
  }

  Future<void> _startUnifiedVoiceSegment({required bool resuming}) async {
    if (_recorder != null || _recordingFinalizing) return;
    final preparation = _beginRecorderPreparation();
    if (preparation == null) return;
    final preparationEpoch = _currentRecorderPreparationEpoch;
    final recorder = AudioRecorder();
    MediaSessionActivity? activity;
    String? allocatedPath;
    var nativeStarted = false;
    var handedToOwner = false;
    var preparationCleaned = false;

    Future<void> cleanPreparation() async {
      if (preparationCleaned) return;
      preparationCleaned = true;
      String? path = allocatedPath;
      if (nativeStarted && !handedToOwner) {
        try {
          path = await recorder.stop() ?? path;
        } catch (_) {}
      }
      if (!handedToOwner) {
        try {
          await recorder.dispose();
        } catch (_) {}
      }
      if (path != null && !handedToOwner) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      final requestedActivity = activity;
      if (requestedActivity != null && !handedToOwner) {
        await MediaSessionCoordinator.instance.release(requestedActivity);
      }
      if (!resuming) await _settleInvalidatedFreshPreparation();
    }

    Future<void> rollbackOwnedRecorder() async {
      if (!handedToOwner || !identical(_recorder, recorder)) return;
      handedToOwner = false;
      _recorder = null;
      _recordingTimer?.cancel();
      await _recordingAmplitudeSub?.cancel();
      _recordingAmplitudeSub = null;
      _activeRecordingSegmentStartedAt = null;
      _activeRecordingSegmentPath = null;
      String? path = allocatedPath;
      try {
        path = await recorder.stop() ?? path;
      } catch (_) {
      } finally {
        try {
          await recorder.dispose();
        } catch (_) {}
      }
      if (path != null) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      final requestedActivity = activity;
      if (requestedActivity != null) {
        await MediaSessionCoordinator.instance.release(requestedActivity);
      }
    }

    Future<bool> abortIfInvalidated() async {
      if (!_composerCaptureCancelled &&
          !_recorderPreparationWasInvalidated(preparationEpoch)) {
        return false;
      }
      await cleanPreparation();
      return true;
    }

    try {
      await VoicePlaybackService.instance.close();
      if (await abortIfInvalidated()) return;
      final allowed = await recorder.hasPermission();
      if (await abortIfInvalidated()) return;
      if (!allowed) {
        _composerCaptureReleasePending = false;
        if (_recorderState.phase == RecorderStatePhase.idle) {
          await _unifiedRecorder.requestPermissions();
        }
        if (_recorderState.phase == RecorderStatePhase.requestingPermissions) {
          await _unifiedRecorder.permissionDenied();
        }
        await recorder.dispose();
        await _resetTerminalRecorder();
        if (mounted) _showRecorderPermissionAlert(needsCamera: false);
        return;
      }
      if (_composerCaptureCancelled) {
        await recorder.dispose();
        return;
      }

      if (resuming) {
        if (_recorderState.phase == RecorderStatePhase.previewing) {
          await _stopRecordingDraftPreview();
          if (await abortIfInvalidated()) return;
        }
      } else {
        await _prepareFreshRecording(ComposerCaptureMode.voice);
        if (await abortIfInvalidated()) return;
      }
      final draft = _unifiedRecorder.draft!;
      final segmentFile = await _recordingDraftStore.allocateSegmentFile(draft);
      allocatedPath = segmentFile.path;
      if (await abortIfInvalidated()) return;
      activity = MediaSessionActivity.voiceRecording(draftId: draft.id);
      final session = await MediaSessionCoordinator.instance.request(
        activity,
        hooks: MediaSessionClientHooks(
          onPause: (_) => _pauseUnifiedRecording(
            interrupted: true,
            releaseMediaSession: false,
          ),
        ),
      );
      if (!session.acquired) throw StateError('Microphone is busy');
      if (await abortIfInvalidated()) return;

      await recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 96000,
          sampleRate: 48000,
          numChannels: 1,
          autoGain: false,
          echoCancel: true,
          noiseSuppress: true,
        ),
        path: segmentFile.path,
      );
      nativeStarted = true;
      if (await abortIfInvalidated()) return;
      _recorder = recorder;
      handedToOwner = true;
      _activeRecordingSegmentPath = segmentFile.path;
      _activeRecordingSegmentStartedAt = DateTime.now();
      _liveRecordingWaveform.clear();
      _recordingAmplitudeSub?.cancel();
      _recordingAmplitudeSub = recorder
          .onAmplitudeChanged(const Duration(milliseconds: 80))
          .listen((amplitude) {
            final normalized = ((amplitude.current + 55) / 55)
                .clamp(0.04, 1.0)
                .toDouble();
            if (_liveRecordingWaveform.length >= 180) {
              _liveRecordingWaveform.removeAt(0);
            }
            _liveRecordingWaveform.add(normalized);
            if (mounted) setState(() {});
          });
      _startUnifiedRecordingTimer(maximum: _unifiedRecorder.maximumDuration);
      if (resuming) {
        await _unifiedRecorder.resume();
        if (_recorderPreparationWasInvalidated(preparationEpoch)) {
          await _unifiedRecorder.markResumeReady();
          await _pauseUnifiedRecording(
            interrupted: true,
            releaseMediaSession: false,
          );
          return;
        }
        await _unifiedRecorder.markResumeReady();
      } else {
        await _unifiedRecorder.beginHolding();
      }
      if (_recorderPreparationWasInvalidated(preparationEpoch)) {
        await _pauseUnifiedRecording(
          interrupted: true,
          releaseMediaSession: false,
        );
        return;
      }
      if (_composerCaptureLocked) {
        await _commitPendingUnifiedCaptureLock();
      }
      HapticFeedback.mediumImpact();
      if (_composerCaptureReleasePending && !_composerCaptureLocked) {
        _composerCaptureReleasePending = false;
        await _sendUnifiedVoiceRecording();
      }
    } catch (error, stackTrace) {
      debugPrint('Unified voice start failed: $error\n$stackTrace');
      if (handedToOwner) {
        await rollbackOwnedRecorder();
      } else {
        await cleanPreparation();
      }
      if (_composerCaptureCancelled ||
          _recorderPreparationWasInvalidated(preparationEpoch)) {
        return;
      }
      await _failUnifiedRecorder(
        error,
        RecorderFailureCode.recorderUnavailable,
      );
    } finally {
      _finishRecorderPreparation(preparation);
    }
  }

  void _startUnifiedRecordingTimer({required Duration maximum}) {
    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      final total =
          (_unifiedRecorder.draft?.accumulatedDuration ?? Duration.zero) +
          _activeSegmentElapsed;
      setState(() {
        _recordingSeconds = total.inSeconds;
        _videoCircleSeconds = total.inSeconds;
      });
      if (total >= maximum) {
        if (_composerCaptureMode == ComposerCaptureMode.videoNote) {
          unawaited(_sendUnifiedVideoRecording());
        } else {
          unawaited(_sendUnifiedVoiceRecording());
        }
      }
    });
  }

  Future<RecordingSegment?> _closeVoiceSegment() async {
    final recorder = _recorder;
    final started = _activeRecordingSegmentStartedAt;
    final capturedDuration = started == null
        ? Duration.zero
        : DateTime.now().difference(started);
    _recorder = null;
    _recordingTimer?.cancel();
    _recordingAmplitudeSub?.cancel();
    _recordingAmplitudeSub = null;
    _activeRecordingSegmentStartedAt = null;
    if (recorder == null || started == null) return null;
    String? path;
    try {
      path = await recorder.stop();
    } finally {
      await recorder.dispose();
    }
    path ??= _activeRecordingSegmentPath;
    _activeRecordingSegmentPath = null;
    if (path == null || !await File(path).exists()) return null;
    return RecordingSegment(
      id: 'voice_${DateTime.now().microsecondsSinceEpoch}',
      localPath: path,
      kind: ComposerCaptureMode.voice,
      duration: capturedDuration,
      createdAt: DateTime.now().toUtc(),
    );
  }

  Future<void> _sendUnifiedVoiceRecording() async {
    if (_recordingFinalizing) return;
    _invalidateRecorderPreparation();
    if (!_beginCaptureMutation()) return;
    try {
      if (!_validateUnifiedSendPreflight()) return;
      final state = _recorderState;
      RecordingSegment? segment;
      if (state.phase == RecorderStatePhase.holding ||
          state.phase == RecorderStatePhase.locked) {
        segment = await _closeVoiceSegment();
        if (segment == null) {
          await _cancelUnifiedCapture(allowInFlight: true);
          return;
        }
        if (state.phase == RecorderStatePhase.holding) {
          await _unifiedRecorder.releaseToSend(
            segment,
            waveformSamples: List<double>.from(_liveRecordingWaveform),
          );
        } else {
          await _unifiedRecorder.beginFinalizing(
            activeSegment: segment,
            waveformSamples: List<double>.from(_liveRecordingWaveform),
          );
        }
      } else if (state.phase == RecorderStatePhase.paused ||
          state.phase == RecorderStatePhase.previewing ||
          state.phase == RecorderStatePhase.failed) {
        if (state.phase == RecorderStatePhase.failed) {
          await _unifiedRecorder.resume();
          await _unifiedRecorder.markResumeReady();
        }
        await _unifiedRecorder.beginFinalizing();
      } else {
        return;
      }

      if (_recorderState.phase == RecorderStatePhase.failed) {
        HapticFeedback.heavyImpact();
        if (mounted) {
          _showSnackBar(
            _isRu ? 'Запись слишком короткая' : 'Recording is too short',
            isError: true,
          );
        }
        await _resetTerminalRecorder();
        return;
      }
      await _finalizeAndSendUnifiedDraft();
    } finally {
      _endCaptureMutation();
    }
  }

  Future<void> _pauseUnifiedRecording({
    bool interrupted = false,
    bool releaseMediaSession = true,
  }) async {
    if (_recordingFinalizing) return;
    if (_recorderState.mode == ComposerCaptureMode.videoNote) {
      await _pauseUnifiedVideoRecording(
        interrupted: interrupted,
        releaseMediaSession: releaseMediaSession,
      );
      return;
    }
    _invalidateRecorderPreparation();
    if (!_beginCaptureMutation()) return;
    try {
      if (_recorderState.phase != RecorderStatePhase.holding &&
          _recorderState.phase != RecorderStatePhase.locked) {
        return;
      }
      final segment = await _closeVoiceSegment();
      if (segment == null) return;
      await _unifiedRecorder.pause(
        segment,
        waveformSamples: List<double>.from(_liveRecordingWaveform),
      );
      if (releaseMediaSession) {
        await MediaSessionCoordinator.instance.request(
          const MediaSessionActivity.idle(),
        );
      }
      HapticFeedback.lightImpact();
      if (interrupted && mounted) {
        _showSnackBar(_isRu ? 'Запись приостановлена' : 'Recording paused');
      }
    } finally {
      _endCaptureMutation();
    }
  }

  Future<void> _resumeUnifiedRecording() async {
    if (_captureMutationInFlight || _recordingFinalizing) return;
    if (_recorderState.mode == ComposerCaptureMode.videoNote) {
      await _startUnifiedVideoSegment(resuming: true);
    } else {
      await _startUnifiedVoiceSegment(resuming: true);
    }
  }

  Future<void> _toggleRecordingDraftPreview() async {
    final draft = _unifiedRecorder.draft;
    if (draft == null || !draft.hasMedia) return;
    if (draft.kind == ComposerCaptureMode.videoNote) {
      await _toggleVideoDraftPreview();
      return;
    }
    if (!_beginCaptureMutation()) return;
    try {
      if (_recordingDraftPlaying) {
        await _recordingDraftPlayer?.pause();
        if (mounted) setState(() => _recordingDraftPlaying = false);
        return;
      }
      await _stopRecordingDraftPreview(disposeOnly: true);
      if (_recorderState.phase == RecorderStatePhase.paused) {
        await _unifiedRecorder.beginPreview();
      }
      final activity = MediaSessionActivity.voiceDraftPreview(
        draftId: draft.id,
      );
      final result = await MediaSessionCoordinator.instance.request(
        activity,
        hooks: MediaSessionClientHooks(
          onPause: (_) =>
              _stopRecordingDraftPreview(releaseMediaSession: false),
        ),
      );
      if (!result.acquired) return;
      try {
        final file = await SegmentCompositionExporter().export(draft);
        final player = AudioPlayer();
        _recordingDraftPlayer = player;
        await player.setFilePath(file.path);
        _recordingDraftPositionSub = player.positionStream.listen((position) {
          if (!mounted) return;
          setState(() => _recordingDraftPosition = position);
          if (_recorderState.phase == RecorderStatePhase.previewing) {
            unawaited(_unifiedRecorder.updatePreviewPosition(position));
          }
        });
        _recordingDraftStateSub = player.playerStateStream.listen((state) {
          if (!mounted) return;
          final completed = state.processingState == ProcessingState.completed;
          setState(() => _recordingDraftPlaying = state.playing && !completed);
          if (completed) unawaited(_stopRecordingDraftPreview());
        });
        await player.play();
        if (mounted) setState(() => _recordingDraftPlaying = true);
      } catch (error, stackTrace) {
        debugPrint('Voice draft preview failed: $error\n$stackTrace');
        await _stopRecordingDraftPreview();
        if (mounted) {
          _showSnackBar(
            _isRu
                ? 'Не удалось открыть предпросмотр'
                : 'Could not open recording preview',
            isError: true,
          );
        }
      }
    } finally {
      _endCaptureMutation();
    }
  }

  Future<void> _seekRecordingDraft(double fraction) async {
    final draft = _unifiedRecorder.draft;
    final player = _recordingDraftPlayer;
    if (draft == null || player == null) return;
    final position = Duration(
      milliseconds: (draft.accumulatedDuration.inMilliseconds * fraction)
          .round(),
    );
    await player.seek(position);
    if (_recorderState.phase == RecorderStatePhase.previewing) {
      await _unifiedRecorder.updatePreviewPosition(position);
    }
  }

  Future<void> _stopRecordingDraftPreview({
    bool disposeOnly = false,
    bool releaseMediaSession = true,
  }) async {
    final player = _recordingDraftPlayer;
    _recordingDraftPlayer = null;
    await _recordingDraftPositionSub?.cancel();
    await _recordingDraftStateSub?.cancel();
    _recordingDraftPositionSub = null;
    _recordingDraftStateSub = null;
    await player?.dispose();
    if (!disposeOnly && _recorderState.phase == RecorderStatePhase.previewing) {
      try {
        await _unifiedRecorder.stopPreview();
      } on RecorderTransitionException {
        // A simultaneous send/cancel already advanced the draft state.
      }
    }
    if (releaseMediaSession) {
      await MediaSessionCoordinator.instance.request(
        const MediaSessionActivity.idle(),
      );
    }
    if (mounted) {
      setState(() {
        _recordingDraftPlaying = false;
        _recordingDraftPosition = Duration.zero;
      });
    }
  }

  Future<void> _cancelUnifiedCapture({bool allowInFlight = false}) async {
    final phase = _recorderState.phase;
    if (!allowInFlight &&
        (_captureMutationInFlight ||
            _recordingFinalizing ||
            phase == RecorderStatePhase.finalizing ||
            phase == RecorderStatePhase.uploading)) {
      return;
    }
    _invalidateRecorderPreparation();
    _recordingTimer?.cancel();
    _recordingAmplitudeSub?.cancel();
    _recordingAmplitudeSub = null;
    final recorder = _recorder;
    _recorder = null;
    String? activePath = _activeRecordingSegmentPath;
    _activeRecordingSegmentPath = null;
    _activeRecordingSegmentStartedAt = null;
    try {
      activePath = await recorder?.stop() ?? activePath;
      await recorder?.dispose();
    } catch (_) {}
    if (_videoCircleCameraController != null) {
      await _discardActiveVideoSegment();
    }
    if (_videoCircleDraftPlayer != null ||
        (_recorderState.phase == RecorderStatePhase.previewing &&
            _recorderState.mode == ComposerCaptureMode.videoNote)) {
      await _stopVideoDraftPreview(releaseMediaSession: false);
    } else {
      await _stopRecordingDraftPreview(
        disposeOnly: true,
        releaseMediaSession: false,
      );
    }
    if (_recorderState.phase != RecorderStatePhase.idle &&
        _recorderState.phase != RecorderStatePhase.cancelled &&
        _recorderState.phase != RecorderStatePhase.sent) {
      try {
        await _unifiedRecorder.cancel();
      } catch (_) {}
    }
    if (activePath != null) {
      try {
        await File(activePath).delete();
      } catch (_) {}
    }
    await MediaSessionCoordinator.instance.request(
      const MediaSessionActivity.idle(),
    );
    _clearUnifiedRecorderVisualState();
    await _resetTerminalRecorder();
    HapticFeedback.lightImpact();
  }

  Future<void> _resetTerminalRecorder() async {
    final phase = _recorderState.phase;
    if (phase == RecorderStatePhase.sent ||
        phase == RecorderStatePhase.cancelled ||
        (phase == RecorderStatePhase.failed &&
            _unifiedRecorder.draft == null)) {
      await _unifiedRecorder.reset(mode: _composerCaptureMode);
    }
  }

  void _clearUnifiedRecorderVisualState() {
    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _recordingSeconds = 0;
      _videoCircleSeconds = 0;
      _composerCaptureLocked = false;
      _composerCaptureReleasePending = false;
      _composerCaptureDragX = 0;
      _liveRecordingWaveform.clear();
      _videoCirclePaused = false;
      _videoCircleFreezeFramePath = null;
      _recordingFinalizing = false;
    });
  }

  bool _validateUnifiedSendPreflight() {
    final draft = _unifiedRecorder.draft;
    if (draft == null) return false;
    if (draft.playbackPolicy == RecordedNotePlaybackPolicy.viewOnce &&
        !_recordedNoteOneTimeEligibility.canSend) {
      _showSnackBar(
        _isRu
            ? 'Защищённая одноразовая отправка сейчас недоступна'
            : 'Secure one-time delivery is currently unavailable',
        isError: true,
      );
      return false;
    }
    if (_replyReference?.isCrossChat == true) {
      _showSnackBar(
        _isRu
            ? 'Голос и видео пока нельзя прикрепить к ответу в другой чат'
            : 'Voice and video cannot be attached to a cross-chat reply yet',
        isError: true,
      );
      return false;
    }
    return true;
  }

  Future<void> _finalizeAndSendUnifiedDraft() async {
    final draft = _unifiedRecorder.draft;
    if (draft == null || _recordingFinalizing) return;
    await _stopRecordingDraftPreview(disposeOnly: true);
    _recordingFinalizing = true;
    if (mounted) setState(() {});
    try {
      final exported = await SegmentCompositionExporter().export(draft);
      final viewOnce =
          draft.playbackPolicy == RecordedNotePlaybackPolicy.viewOnce;
      // markSent removes the recorder draft directory. Keep an owned upload
      // copy so the composer can return to idle immediately after snapshot
      // capture while the transport continues independently in the bubble.
      // One-time media stays in the recorder's recoverable draft until commit;
      // do not duplicate its plaintext into the ordinary temporary upload
      // namespace.
      final output = viewOnce
          ? exported
          : await _retainOutgoingRecording(exported, draft.kind);
      await _unifiedRecorder.updateFinalizingProgress(1);
      final localMessageId =
          'temp_recording_${DateTime.now().microsecondsSinceEpoch}';
      await _unifiedRecorder.beginUploading(messageId: localMessageId);
      final seconds = math.max(
        1,
        (draft.accumulatedDuration.inMilliseconds / 1000).ceil(),
      );
      final voice = draft.kind == ComposerCaptureMode.voice;
      final type = voice ? 'voice' : 'video_circle';
      final mimeType = voice ? 'audio/m4a' : 'video/mp4';
      final waveformSamples = voice
          ? compactWaveformSamples(draft.waveformSamples)
          : const <double>[];
      final reply = _replyingMessage;
      final replyReference = _replyReference;
      final replyMetadata = replyReference == null
          ? null
          : ReplyMetadata.replyingTo(source: replyReference);
      final me = _authService.currentUser;
      final optimistic = Message(
        id: localMessageId,
        clientMessageId: localMessageId,
        chatId: widget.chat.id,
        text: '',
        attachments: <MessageAttachment>[
          MessageAttachment(
            url: '',
            type: type,
            name: voice ? 'voice.m4a' : 'video-note.mp4',
            duration: seconds,
            localPath: output.path,
            viewOnce: viewOnce,
            viewOnceTtlSeconds: null,
            videoCircle: !voice,
            waveformSamples: waveformSamples,
          ),
        ],
        senderId: _currentUserId,
        senderName: me?.displayName ?? me?.username ?? '',
        timestamp: DateTime.now(),
        isMe: true,
        status: MessageStatus.sending,
        ttlSeconds: null,
        replyMetadata: replyMetadata,
        replyToId: replyReference?.sourceMessageId ?? reply?.id,
        replyTo: reply == null
            ? null
            : MessageReply(
                messageId: reply.id,
                senderName: reply.senderName,
                text: reply.text,
                attachmentType: _replyAttachmentTypeForMessage(reply),
              ),
      );

      var destinationInserted = false;
      Future<void> reserveDestination() async {
        if (destinationInserted || !mounted) return;
        destinationInserted = true;
        setState(() {
          _messages = _applyGrouping(<Message>[..._messages, optimistic]);
          _messageIds.add(localMessageId);
          _uploadProgress[localMessageId] = 0;
          _replyReference = null;
        });
        _scrollToBottom();
      }

      var sourceReleased = false;
      Future<void> releaseRecorderSource() async {
        if (sourceReleased) return;
        sourceReleased = true;
        // Reusable notes may release their recoverable draft after the send
        // transition captured the source. A one-time draft is retained until
        // the backend commit succeeds, because losing it during upload would
        // make a retry impossible and could leave an orphan encrypted asset.
        if (!viewOnce && _recorderState.phase == RecorderStatePhase.uploading) {
          await _unifiedRecorder.markSent();
        }
        await MediaSessionCoordinator.instance.request(
          const MediaSessionActivity.idle(),
        );
        _clearUnifiedRecorderVisualState();
        await _resetTerminalRecorder();
        HapticFeedback.lightImpact();
      }

      Future<void> startTransport() async {
        if (viewOnce) {
          await _sendOneTimeRecordedNote(
            draft: draft,
            output: output,
            optimistic: optimistic,
            localMessageId: localMessageId,
          );
          return;
        }
        await _uploadAndSendFile(
          output,
          type: type,
          mimeType: mimeType,
          displayName: voice ? 'voice.m4a' : 'video-note.mp4',
          duration: seconds,
          includeAudio: true,
          compressBeforeUpload: voice,
          waveformSamples: waveformSamples,
          clientMessageId: localMessageId,
          optimisticAlreadyInserted: true,
          replyOverride: reply,
          replyReferenceOverride: replyReference,
          ownsTemporaryLocalFile: true,
          useReplyOverrideExactly: true,
        );
      }

      if (!mounted) return;
      try {
        final handle = _sendTransitionCoordinator.begin(
          context,
          MessageSendTransitionRequest(
            sourceId: voice
                ? _voiceSendTransitionSourceId
                : _videoNoteSendTransitionSourceId,
            clientMessageId: localMessageId,
            content: voice
                ? MessageTransitionContent.voice
                : MessageTransitionContent.videoNote,
            onReserveDestination: reserveDestination,
            onSourceCaptured: releaseRecorderSource,
            onStartNetworkSend: startTransport,
            sourceCornerRadius: voice ? 25 : 999,
            destinationCornerRadius: voice ? 16 : 24,
            snapshotPolicy: viewOnce
                ? MessageTransitionSnapshotPolicy.protectedBlurred
                : MessageTransitionSnapshotPolicy.normal,
          ),
        );
        await handle.sourceCaptured.timeout(
          const Duration(milliseconds: 260),
          onTimeout: () {},
        );
      } catch (_) {
        await reserveDestination();
        unawaited(startTransport());
        await releaseRecorderSource();
      }
    } catch (error, stackTrace) {
      debugPrint('Recorder finalization failed: $error\n$stackTrace');
      _recordingFinalizing = false;
      try {
        await _unifiedRecorder.fail(
          RecorderFailure(
            RecorderFailureCode.export,
            'Could not finalize recording',
            cause: error,
          ),
          preserveDraft: true,
        );
      } catch (_) {}
      if (mounted) {
        setState(() {});
        _showSnackBar(
          _isRu
              ? 'Не удалось подготовить запись. Черновик сохранён.'
              : 'Could not prepare recording. Draft was saved.',
          isError: true,
        );
      }
    }
  }

  Future<void> _sendOneTimeRecordedNote({
    required RecordedNoteDraft draft,
    required File output,
    required Message optimistic,
    required String localMessageId,
  }) async {
    final binding = _oneTimeNoteBinding;
    if (binding == null || !_recordedNoteOneTimeEligibility.canSend) {
      _markError(localMessageId);
      _showSnackBar(
        _isRu
            ? 'Защищённый сервис одноразовых сообщений недоступен'
            : 'The secure one-time message service is unavailable',
        isError: true,
      );
      return;
    }

    final sender = binding.runtime.sender;
    void syncProgress() {
      if (!mounted) return;
      final state = sender.state;
      if (state.draftId != null && state.draftId != draft.id) return;
      final progress = switch (state.phase) {
        OneTimeRecordedNoteFlowPhase.finalizing =>
          ((state.progress ?? 0) * 0.12).clamp(0.0, 0.12).toDouble(),
        OneTimeRecordedNoteFlowPhase.uploading =>
          (0.12 + ((state.progress ?? 0) * 0.88)).clamp(0.12, 1.0).toDouble(),
        _ => null,
      };
      if (progress == null) return;
      _sendTransitionCoordinator.markUploading(localMessageId, progress);
      setState(() => _uploadProgress[localMessageId] = progress);
    }

    _mediaRetryActions[localMessageId] = () => _sendOneTimeRecordedNote(
      draft: draft,
      output: output,
      optimistic: optimistic,
      localMessageId: localMessageId,
    );
    sender.addListener(syncProgress);
    try {
      await sender.send(
        draft: draft,
        finalizedPlaintextPath: output.path,
        deletePlaintextAfterCommit: () async {
          await _deleteTemporaryUploadFile(output);
          if (_recorderState.phase == RecorderStatePhase.uploading) {
            await _unifiedRecorder.markSent();
            await _resetTerminalRecorder();
          }
        },
        onCleanupFailure: (error) {
          debugPrint('One-time note secure cleanup failed: $error');
        },
        onServerCommitted: (note) async {
          if (!mounted) return;
          final committed = optimistic.copyWith(
            id: note.id,
            clientMessageId: localMessageId,
            chatId: note.chatId,
            timestamp: note.createdAt,
            status: MessageStatus.sent,
            oneTimeRecordedNote: note,
            hasOneTimeRecordedNoteEnvelope: true,
          );
          setState(() {
            final localIndex = _messages.indexWhere(
              (message) =>
                  message.id == localMessageId ||
                  message.stableClientId == localMessageId,
            );
            final duplicateIndex = _messages.indexWhere(
              (message) => message.id == note.id,
            );
            if (localIndex >= 0) {
              _messageIds.remove(_messages[localIndex].id);
              _messages[localIndex] = committed;
              if (duplicateIndex >= 0 && duplicateIndex != localIndex) {
                _messages.removeAt(duplicateIndex);
              }
            } else if (duplicateIndex >= 0) {
              _messages[duplicateIndex] = committed;
            } else {
              _messages.add(committed);
              _messages.sort((a, b) => a.timestamp.compareTo(b.timestamp));
            }
            _messageIds
              ..remove(localMessageId)
              ..add(note.id);
            _uploadProgress.remove(localMessageId);
            _messages = _applyGrouping(_messages);
          });
          _mediaRetryActions.remove(localMessageId);
          _mediaRetryInFlight.remove(localMessageId);
          _sendTransitionCoordinator.markDelivered(localMessageId);
          _sendTransitionCoordinator.forget(localMessageId);
          await MessageCacheService.addMessage(
            widget.chat.id,
            committed,
            accountId: _cacheAccountId,
          );
          _persistChatPreviewFromMessage(committed, unreadCount: 0);
          if (mounted) setState(() {});
        },
      );
    } catch (error, stackTrace) {
      debugPrint('One-time note send failed: $error\n$stackTrace');
      _markError(localMessageId);
      _showSnackBar(
        _isRu
            ? 'Не удалось безопасно отправить. Черновик сохранён.'
            : 'Secure delivery failed. The draft was kept.',
        isError: true,
      );
    } finally {
      sender.removeListener(syncProgress);
    }
  }

  Future<File> _retainOutgoingRecording(
    File source,
    ComposerCaptureMode kind,
  ) async {
    final directory = await getTemporaryDirectory();
    final extension = kind == ComposerCaptureMode.voice ? 'm4a' : 'mp4';
    final retained = File(
      '${directory.path}/nexus_outgoing_${kind.name}_'
      '${DateTime.now().microsecondsSinceEpoch}.$extension',
    );
    return source.copy(retained.path);
  }

  Future<void> _failUnifiedRecorder(
    Object error,
    RecorderFailureCode code,
  ) async {
    _composerCaptureReleasePending = false;
    await MediaSessionCoordinator.instance.request(
      const MediaSessionActivity.idle(),
    );
    try {
      await _unifiedRecorder.fail(
        RecorderFailure(code, error.toString(), cause: error),
        preserveDraft: true,
      );
    } catch (_) {}
    if (_unifiedRecorder.draft == null) {
      await _resetTerminalRecorder();
    }
    if (mounted) {
      _showSnackBar(
        _isRu ? 'Не удалось начать запись' : 'Could not start recording',
        isError: true,
      );
    }
  }

  Future<void> _handleRecorderBackgrounding() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final phaseAtEntry = _recorderState.phase;
    if (lifecycle == AppLifecycleState.inactive &&
        phaseAtEntry != RecorderStatePhase.holding &&
        phaseAtEntry != RecorderStatePhase.locked &&
        phaseAtEntry != RecorderStatePhase.previewing) {
      // Permission and system sheets also make iOS temporarily inactive. Do
      // not invalidate an in-flight permission request, but active capture or
      // preview must still be made safe immediately.
      return;
    }
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.detached) {
      _invalidateRecorderPreparation();
      final preparation = _unifiedRecorderPreparationCompleter[this];
      if (preparation != null && !preparation.isCompleted) {
        await preparation.future;
      }
    }
    if (_unifiedRecorderOwnerDisposed[this] == true) return;
    if (_recorderState.phase == RecorderStatePhase.holding ||
        _recorderState.phase == RecorderStatePhase.locked) {
      await _pauseUnifiedRecording(interrupted: true);
    } else if (_recorderState.phase == RecorderStatePhase.previewing) {
      if (_recorderState.mode == ComposerCaptureMode.videoNote) {
        await _stopVideoDraftPreview();
      } else {
        await _stopRecordingDraftPreview();
      }
    }
  }

  Future<void> _showRecorderPermissionAlert({required bool needsCamera}) async {
    if (!mounted) return;
    final title = needsCamera
        ? (_isRu ? 'Нет доступа к камере' : 'Camera access unavailable')
        : (_isRu ? 'Нет доступа к микрофону' : 'Microphone access unavailable');
    final body = _isRu
        ? 'Разрешите доступ к камере и микрофону в настройках iPhone, чтобы записывать сообщения.'
        : 'Allow camera and microphone access in iPhone Settings to record messages.';
    await showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_isRu ? 'Отмена' : 'Cancel'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              Navigator.pop(dialogContext);
              unawaited(openAppSettings());
            },
            child: Text(_isRu ? 'Настройки' : 'Settings'),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // Video-note native camera segments
  // ─────────────────────────────────────────────────────────────

  Future<void> _startUnifiedVideoSegment({required bool resuming}) async {
    final preparation = _beginRecorderPreparation();
    if (preparation == null) return;
    final preparationEpoch = _currentRecorderPreparationEpoch;
    try {
      await _startUnifiedVideoSegmentImpl(
        resuming: resuming,
        preparationEpoch: preparationEpoch,
      );
    } catch (error, stackTrace) {
      debugPrint('Unified video note preparation failed: $error\n$stackTrace');
      _isVideoCircleStarting = false;
      _isVideoCircleRecording = false;
      if (_composerCaptureCancelled ||
          _recorderPreparationWasInvalidated(preparationEpoch)) {
        return;
      }
      await _failUnifiedRecorder(
        error,
        RecorderFailureCode.recorderUnavailable,
      );
      if (mounted) setState(() {});
    } finally {
      _finishRecorderPreparation(preparation);
    }
  }

  Future<void> _startUnifiedVideoSegmentImpl({
    required bool resuming,
    required int preparationEpoch,
  }) async {
    if (_isVideoCircleStarting || _isVideoCircleRecording) return;
    MediaSessionActivity? activity;
    cam.CameraController? controller;
    var nativeStarted = false;
    var handedToOwner = false;
    var preparationCleaned = false;

    Future<void> cleanPreparation() async {
      if (preparationCleaned) return;
      preparationCleaned = true;
      if (nativeStarted && !handedToOwner) {
        try {
          final file = await controller?.stopVideoRecording();
          final path = file?.path;
          if (path != null) await File(path).delete();
        } catch (_) {}
      }
      if (!handedToOwner) {
        try {
          await controller?.dispose();
        } catch (_) {}
      }
      final requestedActivity = activity;
      if (requestedActivity != null && !handedToOwner) {
        await MediaSessionCoordinator.instance.release(requestedActivity);
      }
      if (!resuming) await _settleInvalidatedFreshPreparation();
      _isVideoCircleStarting = false;
      _isVideoCircleRecording = false;
      if (mounted) setState(() {});
    }

    Future<void> rollbackOwnedController() async {
      if (!handedToOwner ||
          !identical(_videoCircleCameraController, controller)) {
        return;
      }
      handedToOwner = false;
      _videoCircleCameraController = null;
      _recordingTimer?.cancel();
      _activeRecordingSegmentStartedAt = null;
      _videoCircleStartedAt = null;
      String? path;
      try {
        if (controller?.value.isRecordingVideo == true) {
          path = (await controller?.stopVideoRecording())?.path;
        }
      } catch (_) {
      } finally {
        try {
          await controller?.dispose();
        } catch (_) {}
      }
      if (path != null) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      final requestedActivity = activity;
      if (requestedActivity != null) {
        await MediaSessionCoordinator.instance.release(requestedActivity);
      }
      _isVideoCircleStarting = false;
      _isVideoCircleRecording = false;
      if (mounted) setState(() {});
    }

    Future<bool> abortIfInvalidated() async {
      if (!_composerCaptureCancelled &&
          !_recorderPreparationWasInvalidated(preparationEpoch)) {
        return false;
      }
      await cleanPreparation();
      return true;
    }

    await VoicePlaybackService.instance.close();
    if (await abortIfInvalidated()) return;
    final permissions = await <Permission>[
      Permission.camera,
      Permission.microphone,
    ].request();
    if (await abortIfInvalidated()) return;
    if (!permissions.values.every((status) => status.isGranted)) {
      _composerCaptureReleasePending = false;
      if (_recorderState.phase == RecorderStatePhase.idle) {
        await _unifiedRecorder.requestPermissions();
      }
      if (_recorderState.phase == RecorderStatePhase.requestingPermissions) {
        await _unifiedRecorder.permissionDenied();
      }
      await _resetTerminalRecorder();
      if (mounted) _showRecorderPermissionAlert(needsCamera: true);
      return;
    }
    if (_composerCaptureCancelled) return;
    if (resuming) {
      if (_recorderState.phase == RecorderStatePhase.previewing) {
        await _stopVideoDraftPreview();
        if (await abortIfInvalidated()) return;
      }
    } else {
      await _prepareFreshRecording(ComposerCaptureMode.videoNote);
      if (await abortIfInvalidated()) return;
    }
    final draft = _unifiedRecorder.draft!;
    activity = MediaSessionActivity.videoNoteRecording(draftId: draft.id);
    final session = await MediaSessionCoordinator.instance.request(
      activity,
      hooks: MediaSessionClientHooks(
        onPause: (_) => _pauseUnifiedVideoRecording(
          interrupted: true,
          releaseMediaSession: false,
        ),
      ),
    );
    if (!session.acquired) throw StateError('Camera is busy');
    if (await abortIfInvalidated()) return;

    try {
      if (mounted) {
        setState(() {
          _isVideoCircleStarting = true;
          _videoCirclePaused = false;
          _videoCircleSeconds = draft.accumulatedDuration.inSeconds;
        });
      }
      final cameras = await cam.availableCameras();
      if (await abortIfInvalidated()) return;
      final desired = _videoCircleCameraPosition == RecorderCameraPosition.front
          ? cam.CameraLensDirection.front
          : cam.CameraLensDirection.back;
      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == desired,
        orElse: () => cameras.first,
      );
      controller = cam.CameraController(
        description,
        cam.ResolutionPreset.high,
        enableAudio: true,
        fps: 30,
        videoBitrate: 3 * 1000 * 1000,
        audioBitrate: 96000,
        imageFormatGroup: cam.ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      if (await abortIfInvalidated()) return;
      await controller.prepareForVideoRecording();
      if (await abortIfInvalidated()) return;
      await controller.setFlashMode(
        _videoCircleFlashEnabled && desired == cam.CameraLensDirection.back
            ? cam.FlashMode.torch
            : cam.FlashMode.off,
      );
      if (await abortIfInvalidated()) return;
      await controller.startVideoRecording();
      nativeStarted = true;
      if (await abortIfInvalidated()) return;
      _videoCircleCameraController = controller;
      handedToOwner = true;
      _activeRecordingSegmentStartedAt = DateTime.now();
      _videoCircleStartedAt = _activeRecordingSegmentStartedAt;
      _startUnifiedRecordingTimer(maximum: const Duration(seconds: 60));
      if (resuming) {
        await _unifiedRecorder.resume();
        if (_recorderPreparationWasInvalidated(preparationEpoch)) {
          await _unifiedRecorder.markResumeReady();
          await _pauseUnifiedVideoRecording(
            interrupted: true,
            releaseMediaSession: false,
          );
          return;
        }
        await _unifiedRecorder.markResumeReady();
      } else {
        await _unifiedRecorder.beginHolding();
      }
      if (_recorderPreparationWasInvalidated(preparationEpoch)) {
        await _pauseUnifiedVideoRecording(
          interrupted: true,
          releaseMediaSession: false,
        );
        return;
      }
      if (_composerCaptureLocked) {
        await _commitPendingUnifiedCaptureLock();
      }
      if (!mounted) return;
      setState(() {
        _isVideoCircleStarting = false;
        _isVideoCircleRecording = true;
      });
      HapticFeedback.mediumImpact();
      if (_composerCaptureReleasePending && !_composerCaptureLocked) {
        _composerCaptureReleasePending = false;
        await _sendUnifiedVideoRecording();
      }
    } catch (error, stackTrace) {
      debugPrint('Unified video note start failed: $error\n$stackTrace');
      if (handedToOwner) {
        await rollbackOwnedController();
      } else {
        await cleanPreparation();
      }
      if (_composerCaptureCancelled ||
          _recorderPreparationWasInvalidated(preparationEpoch)) {
        return;
      }
      if (mounted) {
        setState(() {
          _isVideoCircleStarting = false;
          _isVideoCircleRecording = false;
        });
      }
      await _failUnifiedRecorder(
        error,
        RecorderFailureCode.recorderUnavailable,
      );
    }
  }

  Future<RecordingSegment?> _closeVideoSegment({bool keepFreeze = true}) async {
    final controller = _videoCircleCameraController;
    final started = _activeRecordingSegmentStartedAt;
    final capturedDuration = started == null
        ? Duration.zero
        : DateTime.now().difference(started);
    _videoCircleCameraController = null;
    _recordingTimer?.cancel();
    _activeRecordingSegmentStartedAt = null;
    _videoCircleStartedAt = null;
    if (controller == null || started == null) return null;
    dynamic xFile;
    String? capturedFreezePath;
    try {
      if (controller.value.isRecordingVideo) {
        xFile = await controller.stopVideoRecording();
      }
      if (keepFreeze && controller.value.isInitialized) {
        try {
          final image = await controller.takePicture();
          capturedFreezePath = image.path;
        } catch (_) {}
      }
    } finally {
      await controller.dispose();
    }
    final sourcePath = xFile?.path?.toString();
    final draft = _unifiedRecorder.draft;
    if (sourcePath == null ||
        !await File(sourcePath).exists() ||
        draft == null) {
      if (sourcePath != null) {
        try {
          final source = File(sourcePath);
          if (await source.exists()) await source.delete();
        } catch (_) {}
      }
      if (capturedFreezePath != null) {
        try {
          await File(capturedFreezePath).delete();
        } catch (_) {}
      }
      return null;
    }
    if (capturedFreezePath != null) {
      try {
        final ownedFreeze = await _recordingDraftStore.allocateFreezeFrameFile(
          draft,
        );
        if (capturedFreezePath != ownedFreeze.path) {
          await File(capturedFreezePath).copy(ownedFreeze.path);
          await File(capturedFreezePath).delete();
        }
        _videoCircleFreezeFramePath = ownedFreeze.path;
      } catch (error) {
        debugPrint('Could not retain video-note freeze frame: $error');
        try {
          await File(capturedFreezePath).delete();
        } catch (_) {}
      }
    }
    final target = await _recordingDraftStore.allocateSegmentFile(draft);
    await File(sourcePath).copy(target.path);
    if (sourcePath != target.path) {
      try {
        await File(sourcePath).delete();
      } catch (_) {}
    }
    return RecordingSegment(
      id: 'video_${DateTime.now().microsecondsSinceEpoch}',
      localPath: target.path,
      kind: ComposerCaptureMode.videoNote,
      duration: capturedDuration,
      createdAt: DateTime.now().toUtc(),
      cameraPosition: _videoCircleCameraPosition,
    );
  }

  Future<void> _discardActiveVideoSegment() async {
    final controller = _videoCircleCameraController;
    _videoCircleCameraController = null;
    _recordingTimer?.cancel();
    _activeRecordingSegmentStartedAt = null;
    try {
      dynamic file;
      if (controller?.value.isRecordingVideo == true) {
        file = await controller?.stopVideoRecording();
      }
      final path = file?.path?.toString();
      if (path != null) await File(path).delete();
    } catch (_) {
    } finally {
      await controller?.dispose();
    }
  }

  Future<void> _pauseUnifiedVideoRecording({
    bool interrupted = false,
    bool releaseMediaSession = true,
  }) async {
    _invalidateRecorderPreparation();
    if (!_beginCaptureMutation()) return;
    try {
      if (_recorderState.phase != RecorderStatePhase.holding &&
          _recorderState.phase != RecorderStatePhase.locked) {
        return;
      }
      final segment = await _closeVideoSegment();
      if (segment == null) return;
      await _unifiedRecorder.pause(segment);
      if (releaseMediaSession) {
        await MediaSessionCoordinator.instance.request(
          const MediaSessionActivity.idle(),
        );
      }
      if (mounted) {
        setState(() {
          _isVideoCircleStarting = false;
          _isVideoCircleRecording = false;
          _videoCirclePaused = true;
        });
      }
      HapticFeedback.lightImpact();
      if (interrupted && mounted) {
        _showSnackBar(_isRu ? 'Запись приостановлена' : 'Recording paused');
      }
    } finally {
      _endCaptureMutation();
    }
  }

  Future<void> _sendUnifiedVideoRecording() async {
    if (_recordingFinalizing) return;
    _invalidateRecorderPreparation();
    if (!_beginCaptureMutation()) return;
    try {
      if (!_validateUnifiedSendPreflight()) return;
      final state = _recorderState;
      if (state.phase == RecorderStatePhase.holding ||
          state.phase == RecorderStatePhase.locked) {
        final segment = await _closeVideoSegment();
        if (segment == null) {
          await _cancelUnifiedCapture(allowInFlight: true);
          return;
        }
        if (state.phase == RecorderStatePhase.holding) {
          await _unifiedRecorder.releaseToSend(segment);
        } else {
          await _unifiedRecorder.beginFinalizing(activeSegment: segment);
        }
      } else if (state.phase == RecorderStatePhase.paused ||
          state.phase == RecorderStatePhase.previewing) {
        await _stopVideoDraftPreview();
        await _unifiedRecorder.beginFinalizing();
      } else {
        return;
      }
      if (_recorderState.phase == RecorderStatePhase.failed) {
        HapticFeedback.heavyImpact();
        if (mounted) {
          _showSnackBar(
            _isRu
                ? 'Видеокружок слишком короткий'
                : 'Video message is too short',
            isError: true,
          );
        }
        await _resetTerminalRecorder();
        return;
      }
      if (mounted) {
        setState(() {
          _isVideoCircleRecording = false;
          _videoCirclePaused = false;
        });
      }
      await _finalizeAndSendUnifiedDraft();
    } finally {
      _endCaptureMutation();
    }
  }

  Future<void> _switchVideoCircleCamera() async {
    final preparation = _unifiedRecorderPreparationCompleter[this];
    if (_recordingFinalizing ||
        _captureMutationInFlight ||
        (preparation != null && !preparation.isCompleted)) {
      return;
    }
    final wasActive =
        _recorderState.phase == RecorderStatePhase.holding ||
        _recorderState.phase == RecorderStatePhase.locked;
    if (wasActive) await _pauseUnifiedVideoRecording();
    if (wasActive && _recorderState.phase != RecorderStatePhase.paused) return;
    _videoCircleCameraPosition =
        _videoCircleCameraPosition == RecorderCameraPosition.front
        ? RecorderCameraPosition.back
        : RecorderCameraPosition.front;
    _videoCircleFlashEnabled = false;
    HapticFeedback.selectionClick();
    if (mounted) setState(() {});
    if (wasActive) await _startUnifiedVideoSegment(resuming: true);
  }

  Future<void> _toggleVideoCircleFlash() async {
    if (_videoCircleCameraPosition == RecorderCameraPosition.front) return;
    _videoCircleFlashEnabled = !_videoCircleFlashEnabled;
    try {
      await _videoCircleCameraController?.setFlashMode(
        _videoCircleFlashEnabled ? cam.FlashMode.torch : cam.FlashMode.off,
      );
    } catch (_) {
      _videoCircleFlashEnabled = false;
    }
    HapticFeedback.selectionClick();
    if (mounted) setState(() {});
  }

  Future<void> _toggleRecordedNoteViewOnce() async {
    if (!_unifiedRecorder.canChangePlaybackPolicy) return;
    final currentlyActive =
        _unifiedRecorder.draft?.playbackPolicy ==
        RecordedNotePlaybackPolicy.viewOnce;
    if (!currentlyActive && !_recordedNoteOneTimeEligibility.canSend) {
      _showSnackBar(
        _isRu
            ? 'Один просмотр недоступен в этом чате'
            : 'One-time playback is unavailable in this chat',
        isError: true,
      );
      return;
    }
    await _unifiedRecorder.togglePlaybackPolicy();
    final enabled =
        _unifiedRecorder.draft?.playbackPolicy ==
        RecordedNotePlaybackPolicy.viewOnce;
    if (mounted) {
      setState(() {});
      if (enabled) {
        final voice = _unifiedRecorder.draft?.kind == ComposerCaptureMode.voice;
        await _dismissOneTimeTooltip(remember: true);
        if (!mounted) return;
        _showOneTimeTooltip(
          voice
              ? (_isRu
                    ? 'Сообщение можно будет прослушать один раз'
                    : 'The message can be listened to once')
              : (_isRu
                    ? 'Сообщение можно будет посмотреть один раз'
                    : 'The message can be watched once'),
        );
      } else {
        await _dismissOneTimeTooltip(remember: true);
      }
    }
  }

  Future<void> _toggleVideoDraftPreview() async {
    if (!_beginCaptureMutation()) return;
    try {
      final current = _videoCircleDraftPlayer;
      if (current != null && current.value.isInitialized) {
        if (current.value.isPlaying) {
          await current.pause();
        } else {
          if (current.value.position >= current.value.duration) {
            await current.seekTo(Duration.zero);
          }
          await current.play();
        }
        if (mounted) setState(() {});
        return;
      }
      final draft = _unifiedRecorder.draft;
      if (draft == null) return;
      if (_recorderState.phase == RecorderStatePhase.paused) {
        await _unifiedRecorder.beginPreview();
      }
      final session = await MediaSessionCoordinator.instance.request(
        MediaSessionActivity.videoNotePreview(draftId: draft.id),
        hooks: MediaSessionClientHooks(
          onPause: (_) => _stopVideoDraftPreview(releaseMediaSession: false),
        ),
      );
      if (!session.acquired) return;
      try {
        final file = await SegmentCompositionExporter().export(draft);
        final player = VideoPlayerController.file(file);
        _videoCircleDraftPlayer = player;
        player.addListener(_onVideoDraftTick);
        await player.initialize();
        await player.setLooping(false);
        await player.play();
        if (mounted) setState(() {});
      } catch (error, stackTrace) {
        debugPrint('Video draft preview failed: $error\n$stackTrace');
        await _stopVideoDraftPreview();
        if (mounted) {
          _showSnackBar(
            _isRu
                ? 'Не удалось открыть видеочерновик'
                : 'Could not open video draft',
            isError: true,
          );
        }
      }
    } finally {
      _endCaptureMutation();
    }
  }

  void _onVideoDraftTick() {
    final player = _videoCircleDraftPlayer;
    if (!mounted || player == null) return;
    setState(() {});
    if (player.value.isCompleted) unawaited(_stopVideoDraftPreview());
  }

  Future<void> _stopVideoDraftPreview({bool releaseMediaSession = true}) async {
    final player = _videoCircleDraftPlayer;
    _videoCircleDraftPlayer = null;
    player?.removeListener(_onVideoDraftTick);
    await player?.dispose();
    if (_recorderState.phase == RecorderStatePhase.previewing) {
      try {
        await _unifiedRecorder.stopPreview();
      } on RecorderTransitionException {
        // A simultaneous send/cancel already advanced the draft state.
      }
    }
    if (releaseMediaSession) {
      await MediaSessionCoordinator.instance.request(
        const MediaSessionActivity.idle(),
      );
    }
    if (mounted) setState(() {});
  }

  // ─────────────────────────────────────────────────────────────
  // Composer and video overlay UI
  // ─────────────────────────────────────────────────────────────

  Widget _buildUnifiedVoiceRecorderBar(bool isRu, bool isDark) {
    final resuming = _recorderState.phase == RecorderStatePhase.resuming;
    final locked =
        _recorderState.phase == RecorderStatePhase.locked || resuming;
    final destructive = _composerCaptureDragX <= -40;
    final duration = _recorderVisibleDuration;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    if (locked) {
      return LockedRecordingControls(
        content: Container(
          key: const Key('locked-voice-waveform'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF17191F).withValues(alpha: 0.97),
            borderRadius: BorderRadius.circular(NexusCornerTokens.panel),
            border: Border.all(color: NexusGlassTokens.border),
          ),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.lock_rounded,
                color: NexusGlassTokens.secondaryText,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: CustomPaint(
                  painter: _NexusLiveWaveformPainter(
                    samples: _liveRecordingWaveform,
                    color: NexusGlassTokens.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        status: Row(
          children: <Widget>[
            _PulsingRecordDot(active: !resuming && _isRecording),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                _formatPreciseRecorderTime(duration),
                maxLines: 1,
                style: const TextStyle(
                  color: NexusGlassTokens.primaryText,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        cancelControl: TextButton(
          key: const Key('locked-recording-cancel'),
          onPressed: resuming ? null : _cancelUnifiedCapture,
          style: TextButton.styleFrom(
            foregroundColor: NexusGlassTokens.primaryText,
            minimumSize: const Size(72, 48),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          child: Text(isRu ? 'Отмена' : 'Cancel'),
        ),
        oneTimeControl: _canPresentOneTimeMode
            ? _buildOneTimeModeControl(
                kind: RecordedNoteKind.voice,
                busy: resuming,
                tooltipToLeft: true,
              )
            : null,
        pauseControl: _recorderRoundControl(
          icon: Icons.pause_rounded,
          label: isRu ? 'Поставить запись на паузу' : 'Pause recording',
          busy: resuming,
          onTap: _pauseUnifiedRecording,
        ),
        sendControl: _recorderRoundControl(
          icon: Icons.arrow_upward_rounded,
          label: isRu ? 'Отправить сообщение' : 'Send message',
          prominent: true,
          busy: resuming,
          onTap: _sendUnifiedVoiceRecording,
        ),
      );
    }
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          const SizedBox(width: 4),
          const SizedBox(width: 5),
          Expanded(
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: const Color(0xFF17191F).withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(23),
                border: Border.all(
                  color: destructive
                      ? const Color(0xFFFF453A).withValues(alpha: 0.45)
                      : Colors.white.withValues(alpha: 0.09),
                ),
              ),
              child: Row(
                children: [
                  _PulsingRecordDot(active: _isRecording),
                  const SizedBox(width: 8),
                  Text(
                    _formatPreciseRecorderTime(duration),
                    style: const TextStyle(
                      color: Color(0xFFF5F5F7),
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: CustomPaint(
                      painter: _NexusLiveWaveformPainter(
                        samples: _liveRecordingWaveform,
                        color: destructive
                            ? const Color(0xFFFF453A)
                            : const Color(0xFF0A84FF),
                      ),
                    ),
                  ),
                  if (!largeText) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      destructive
                          ? (isRu
                                ? 'Отпустите, чтобы удалить'
                                : 'Release to delete')
                          : (isRu
                                ? 'Влево — отмена · вверх — замок'
                                : 'Left to cancel · up to lock'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: destructive
                            ? NexusGlassTokens.destructive
                            : Colors.white.withValues(alpha: 0.52),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ignore: unused_element
  Widget _buildUnifiedPausedDraftBar(bool isRu, bool isDark) {
    final draft = _unifiedRecorder.draft;
    if (draft == null) return const SizedBox.shrink();
    final voice = draft.kind == ComposerCaptureMode.voice;
    final busy =
        _recordingFinalizing ||
        _recorderState.phase == RecorderStatePhase.finalizing ||
        _recorderState.phase == RecorderStatePhase.uploading;
    final previewProgress = draft.accumulatedDuration.inMilliseconds <= 0
        ? 0.0
        : (_recordingDraftPosition.inMilliseconds /
                  draft.accumulatedDuration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble();
    return LockedRecordingControls(
      content: MessageTransitionSource(
        sourceId: _voiceSendTransitionSourceId,
        registry: _sendTransitionCoordinator.sourceRegistry,
        child: Container(
          key: const Key('recording-draft-preview'),
          decoration: BoxDecoration(
            color: const Color(0xFF17191F).withValues(alpha: 0.97),
            borderRadius: BorderRadius.circular(NexusCornerTokens.panel),
            border: Border.all(color: NexusGlassTokens.border),
          ),
          child: Row(
            children: <Widget>[
              IconButton(
                tooltip: isRu ? 'Прослушать черновик' : 'Preview draft',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                onPressed: busy ? null : _toggleRecordingDraftPreview,
                icon: Icon(
                  _recordingDraftPlaying ||
                          (_videoCircleDraftPlayer?.value.isPlaying ?? false)
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  color: NexusGlassTokens.accent,
                ),
              ),
              Expanded(
                child: voice
                    ? VoiceProgressBar(
                        progress: previewProgress,
                        trackColor: Colors.white.withValues(alpha: 0.2),
                        fillColor: NexusGlassTokens.accent,
                        samples: draft.waveformSamples,
                        enabled: _recordingDraftPlayer != null,
                        onSeekTo: _seekRecordingDraft,
                      )
                    : Text(
                        isRu ? 'Видеокружок готов' : 'Video message ready',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatPreciseRecorderTime(draft.accumulatedDuration),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.66),
                  fontSize: 12,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
      ),
      status: Row(
        children: <Widget>[
          const Icon(
            Icons.drafts_outlined,
            size: 17,
            color: NexusGlassTokens.secondaryText,
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              isRu ? 'Черновик' : 'Draft',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: NexusGlassTokens.secondaryText,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      cancelControl: TextButton(
        key: const Key('recording-draft-delete'),
        onPressed: busy ? null : _cancelUnifiedCapture,
        style: TextButton.styleFrom(
          foregroundColor: NexusGlassTokens.destructive,
          minimumSize: const Size(76, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        child: Text(isRu ? 'Удалить' : 'Delete'),
      ),
      oneTimeControl: _canPresentOneTimeMode
          ? _buildOneTimeModeControl(
              kind: draft.kind,
              busy: busy,
              tooltipToLeft: true,
            )
          : null,
      pauseControl: _recorderRoundControl(
        icon: voice ? Icons.mic_rounded : Icons.circle_outlined,
        label: isRu ? 'Продолжить запись' : 'Continue recording',
        busy: busy,
        onTap: _resumeUnifiedRecording,
      ),
      sendControl: _recorderRoundControl(
        icon: Icons.arrow_upward_rounded,
        label: isRu ? 'Отправить сообщение' : 'Send message',
        prominent: true,
        busy: busy,
        onTap: voice ? _sendUnifiedVoiceRecording : _sendUnifiedVideoRecording,
      ),
    );
  }

  Widget _recorderRoundControl({
    required IconData icon,
    required String label,
    required FutureOr<void> Function() onTap,
    Color color = const Color(0xFFF5F5F7),
    bool prominent = false,
    bool busy = false,
  }) {
    final visualSize = prominent ? 52.0 : 46.0;
    final enabled = !busy;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: enabled ? () => onTap() : null,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 52,
          child: Center(
            child: Material(
              color: prominent
                  ? NexusGlassTokens.accent
                  : NexusGlassTokens.groupedSurface,
              shape: CircleBorder(
                side: BorderSide(
                  color: prominent
                      ? NexusGlassTokens.accent.withValues(alpha: 0.9)
                      : NexusGlassTokens.border,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkResponse(
                onTap: enabled ? () => onTap() : null,
                radius: 26,
                containedInkWell: true,
                child: SizedBox.square(
                  dimension: visualSize,
                  child: Center(
                    child: busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: NexusGlassTokens.primaryText,
                            ),
                          )
                        : Icon(icon, color: color, size: prominent ? 27 : 23),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatPreciseRecorderTime(Duration duration) {
    final total = duration.inSeconds;
    final minutes = (total ~/ 60).toString().padLeft(2, '0');
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  // ignore: unused_element
  Widget _buildUnifiedVideoNoteOverlay(bool isRu) {
    final draft = _unifiedRecorder.draft;
    final duration = _recorderVisibleDuration;
    final progress = (duration.inMilliseconds / 60000)
        .clamp(0.0, 1.0)
        .toDouble();
    final finalSeconds = 60 - duration.inSeconds;
    final ringColor = finalSeconds <= 10
        ? const Color(0xFFFF453A)
        : const Color(0xFF0A84FF);
    final resuming = _recorderState.phase == RecorderStatePhase.resuming;
    final paused =
        _videoCirclePaused ||
        _recorderState.phase == RecorderStatePhase.paused ||
        _recorderState.phase == RecorderStatePhase.previewing ||
        _recorderState.phase == RecorderStatePhase.failed;
    final previewPaused = paused || resuming;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: ColoredBox(
          color: const Color(0xFF050609).withValues(alpha: 0.88),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1);
                final layout = calculateUnifiedVideoNoteRecorderLayout(
                  Size(constraints.maxWidth, constraints.maxHeight),
                  textScale: textScale,
                );
                final diameter = layout.previewRect.width;
                final compactFooter =
                    layout.compactHorizontal ||
                    constraints.maxWidth < 350 ||
                    textScale > 1.35;
                return Stack(
                  children: [
                    Positioned.fromRect(
                      rect: layout.previewRect,
                      child: AnimatedScale(
                        // The shared overlay owns the shrink-to-bubble phase;
                        // keeping the real recorder at 1 avoids double scale.
                        scale: 1,
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeInOutCubic,
                        child: MessageTransitionSource(
                          sourceId: _videoNoteSendTransitionSourceId,
                          registry: _sendTransitionCoordinator.sourceRegistry,
                          child: SizedBox.square(
                            dimension: diameter,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                ClipOval(
                                  child: SizedBox.square(
                                    dimension: diameter - 8,
                                    child: _buildVideoRecorderPreview(
                                      previewPaused,
                                      diameter: diameter,
                                    ),
                                  ),
                                ),
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _NexusRecorderRingPainter(
                                      progress: progress,
                                      color: ringColor,
                                    ),
                                  ),
                                ),
                                if (paused && !resuming)
                                  _recorderRoundControl(
                                    icon:
                                        _videoCircleDraftPlayer
                                                ?.value
                                                .isPlaying ==
                                            true
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    label: isRu
                                        ? 'Предпросмотр видеокружка'
                                        : 'Preview video message',
                                    onTap: _toggleVideoDraftPreview,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fromRect(
                      rect: layout.cameraControlsRect,
                      child: Row(
                        children: [
                          _recorderRoundControl(
                            icon: Icons.cameraswitch_outlined,
                            label: isRu
                                ? 'Переключить камеру'
                                : 'Switch camera',
                            onTap: _switchVideoCircleCamera,
                          ),
                          const SizedBox(width: 10),
                          _recorderRoundControl(
                            icon: _videoCircleFlashEnabled
                                ? Icons.flash_on_rounded
                                : Icons.flash_off_rounded,
                            label: isRu ? 'Включить вспышку' : 'Toggle flash',
                            color: _videoCircleFlashEnabled
                                ? const Color(0xFF0A84FF)
                                : const Color(0xFF8E8E93),
                            onTap: _toggleVideoCircleFlash,
                          ),
                        ],
                      ),
                    ),
                    Positioned.fromRect(
                      rect: layout.rightRailRect,
                      child: Column(
                        children: [
                          if (_canPresentOneTimeMode) ...[
                            _buildOneTimeModeControl(
                              kind: RecordedNoteKind.videoNote,
                              busy: resuming,
                              tooltipToLeft: true,
                            ),
                            const SizedBox(height: 12),
                          ],
                          _recorderRoundControl(
                            icon: previewPaused
                                ? Icons.circle_outlined
                                : Icons.pause_rounded,
                            label: previewPaused
                                ? (isRu
                                      ? 'Продолжить запись'
                                      : 'Continue recording')
                                : (isRu
                                      ? 'Поставить запись на паузу'
                                      : 'Pause recording'),
                            busy: resuming,
                            onTap: previewPaused
                                ? _resumeUnifiedRecording
                                : _pauseUnifiedVideoRecording,
                          ),
                        ],
                      ),
                    ),
                    Positioned.fromRect(
                      rect: layout.footerRect,
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                _PulsingRecordDot(active: !paused),
                                const SizedBox(width: 9),
                                Text(
                                  _formatPreciseRecorderTime(duration),
                                  style: const TextStyle(
                                    color: Color(0xFFF5F5F7),
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (compactFooter)
                            IconButton(
                              tooltip: isRu ? 'Отмена' : 'Cancel',
                              onPressed: _recordingFinalizing || resuming
                                  ? null
                                  : _cancelUnifiedCapture,
                              icon: const Icon(
                                Icons.close_rounded,
                                color: Color(0xFFF5F5F7),
                              ),
                            )
                          else
                            TextButton(
                              onPressed: _recordingFinalizing || resuming
                                  ? null
                                  : _cancelUnifiedCapture,
                              child: Text(
                                isRu ? 'Отмена' : 'Cancel',
                                style: const TextStyle(
                                  color: Color(0xFFF5F5F7),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          const SizedBox(width: 6),
                          _recorderRoundControl(
                            icon: Icons.arrow_upward_rounded,
                            label: isRu
                                ? 'Отправить видеосообщение'
                                : 'Send video message',
                            prominent: true,
                            busy: _recordingFinalizing || resuming,
                            onTap: _sendUnifiedVideoRecording,
                          ),
                        ],
                      ),
                    ),
                    if (!previewPaused && !_composerCaptureLocked)
                      Positioned.fromRect(
                        rect: layout.hintRect,
                        child: Text(
                          _composerCaptureDragX <= -40
                              ? (isRu
                                    ? 'Отпустите, чтобы удалить'
                                    : 'Release to delete')
                              : (isRu
                                    ? 'Вверх — зафиксировать · влево — удалить'
                                    : 'Up to lock · left to delete'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _composerCaptureDragX <= -40
                                ? const Color(0xFFFF453A)
                                : Colors.white.withValues(alpha: 0.56),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (draft == null || _isVideoCircleStarting)
                      Positioned.fromRect(
                        rect: layout.previewRect,
                        child: const IgnorePointer(
                          child: Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVideoRecorderPreview(bool paused, {required double diameter}) {
    final draftPlayer = _videoCircleDraftPlayer;
    if (draftPlayer != null && draftPlayer.value.isInitialized) {
      final size = draftPlayer.value.size;
      return FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: VideoPlayer(draftPlayer),
        ),
      );
    }
    final freeze = _videoCircleFreezeFramePath;
    final controller = _videoCircleCameraController;
    final freezeExists = freeze != null && File(freeze).existsSync();
    if (shouldUseVideoNoteFreezeFrame(
      paused: paused,
      finalizing: _recordingFinalizing,
      cameraAvailable: controller?.value.isInitialized == true,
      freezeFrameExists: freezeExists,
    )) {
      return Image.file(File(freeze!), fit: BoxFit.cover);
    }
    if (controller != null && controller.value.isInitialized) {
      return _TelegramVideoCirclePreview(
        controller: controller,
        isReady: true,
        isStarting: false,
        diameter: diameter,
        progress: 0,
      );
    }
    return const ColoredBox(
      color: Color(0xFF111319),
      child: Center(
        child: Icon(
          Icons.videocam_outlined,
          color: Color(0xFF8E8E93),
          size: 40,
        ),
      ),
    );
  }
}

class _PulsingRecordDot extends StatefulWidget {
  const _PulsingRecordDot({required this.active});

  final bool active;

  @override
  State<_PulsingRecordDot> createState() => _PulsingRecordDotState();
}

class _PulsingRecordDotState extends State<_PulsingRecordDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  bool _motionReduced = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final environment = NexusGlassEnvironment.of(context);
    _motionReduced = environment.reduceMotion || environment.lowPowerMode;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _PulsingRecordDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    if (widget.active && !_motionReduced && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.active || _motionReduced) {
      _controller.stop();
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.42, end: 1).animate(_controller),
      child: Container(
        width: 9,
        height: 9,
        decoration: const BoxDecoration(
          color: Color(0xFFFF453A),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _NexusLiveWaveformPainter extends CustomPainter {
  const _NexusLiveWaveformPainter({required this.samples, required this.color});

  final List<double> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final count = math.min(72, math.max(18, (size.width / 4).floor()));
    final visible = samples.length <= count
        ? samples
        : samples.sublist(samples.length - count);
    final paint = Paint()
      ..color = color.withValues(alpha: 0.90)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final step = size.width / count;
    for (var index = 0; index < count; index++) {
      final source = index - (count - visible.length);
      final amplitude = source >= 0 ? visible[source] : 0.08;
      final bar = math.max(3.0, size.height * amplitude.clamp(0.08, 1.0));
      final x = step * index + step / 2;
      canvas.drawLine(
        Offset(x, (size.height - bar) / 2),
        Offset(x, (size.height + bar) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _NexusLiveWaveformPainter oldDelegate) =>
      !listEquals(oldDelegate.samples, samples) || oldDelegate.color != color;
}

class _NexusRecorderRingPainter extends CustomPainter {
  const _NexusRecorderRingPainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 2;
    final track = Paint()
      ..color = NexusGlassTokens.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final active = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, track);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      active,
    );
  }

  @override
  bool shouldRepaint(covariant _NexusRecorderRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
