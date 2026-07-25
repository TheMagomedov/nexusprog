import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../application/one_time_recorded_note_coordinator.dart';
import '../data/one_time_note_secure_store.dart';
import '../domain/one_time_recorded_note_models.dart';
import 'one_time_progress_effects.dart';

typedef OneTimeMediaRendererBuilder =
    Widget Function(
      BuildContext context,
      OneTimeProtectedMediaResource resource,
      OneTimePlaybackCallbacks callbacks,
    );

/// The only bridge a native/audio renderer needs. It contains no seek, pause,
/// replay, speed, PiP, route picker or global-player operation.
final class OneTimePlaybackCallbacks {
  const OneTimePlaybackCallbacks._(this._coordinator);

  final OneTimeRecordedNoteCoordinator _coordinator;

  Future<void> reportFirstAudioSample() =>
      _coordinator.reportFirstAudioSample();

  Future<void> reportFirstVideoFrame() => _coordinator.reportFirstVideoFrame();

  void reportRemaining(Duration remaining) =>
      _coordinator.reportRemaining(remaining);

  Future<void> completed() => _coordinator.completePlayback();

  Future<void> failedAfterStart() =>
      _coordinator.consume(OneTimeConsumptionReason.playerFailureAfterStart);

  /// Native preparation failed before an audio sample/video frame was
  /// rendered. No playback-started event is emitted, but the granted lease and
  /// clear resource are still closed fail-safe.
  Future<void> abortBeforePlayback() => _coordinator.closeAndDelete();

  Future<void> applicationBackgrounded() =>
      _coordinator.handleApplicationBackgrounded();

  Future<void> interrupted() => _coordinator.handleInterruption();
}

class OneTimeVoiceViewer extends StatelessWidget {
  const OneTimeVoiceViewer({
    super.key,
    required this.coordinator,
    required this.waveform,
    required this.rendererBuilder,
    required this.onDismissed,
    this.autoOpen = true,
  });

  final OneTimeRecordedNoteCoordinator coordinator;
  final List<double> waveform;
  final OneTimeMediaRendererBuilder rendererBuilder;
  final VoidCallback onDismissed;
  final bool autoOpen;

  @override
  Widget build(BuildContext context) => _OneTimeViewerHost(
    coordinator: coordinator,
    rendererBuilder: rendererBuilder,
    onDismissed: onDismissed,
    autoOpen: autoOpen,
    contentBuilder: (context, state, resource, callbacks) {
      final remaining = state.remaining ?? coordinator.duration;
      final durationMilliseconds = math.max(
        1,
        coordinator.duration.inMilliseconds,
      );
      final playbackProgress = switch (state.phase) {
        OneTimeRecordedNoteFlowPhase.consuming => 0.94,
        OneTimeRecordedNoteFlowPhase.dissolving =>
          0.94 + 0.06 * (state.progress ?? 0),
        _ =>
          1 - (remaining.inMilliseconds / durationMilliseconds).clamp(0.0, 1.0),
      };
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (state.phase ==
                        OneTimeRecordedNoteFlowPhase.preparingPlayback)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 14),
                        child: _OneTimeViewerNotice(
                          text:
                              'Это сообщение можно прослушать только один раз',
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 15, 18, 13),
                      decoration: BoxDecoration(
                        color: const Color(0xFF202733),
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1),
                        ),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: Color(0x42000000),
                            blurRadius: 28,
                            offset: Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              const _ActiveOneTimeIndicator(),
                              const SizedBox(width: 12),
                              Expanded(
                                child: OneTimeWaveformDissolve(
                                  samples: waveform,
                                  progress: playbackProgress,
                                  height: 44,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Align(
                            alignment: Alignment.centerRight,
                            child: _OneTimeRemainingLabel(remaining: remaining),
                          ),
                          if (resource != null)
                            SizedBox(
                              width: 1,
                              height: 1,
                              child: rendererBuilder(
                                context,
                                resource,
                                callbacks,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class OneTimeVideoNoteViewer extends StatelessWidget {
  const OneTimeVideoNoteViewer({
    super.key,
    required this.coordinator,
    required this.rendererBuilder,
    required this.onDismissed,
    this.autoOpen = true,
  });

  final OneTimeRecordedNoteCoordinator coordinator;
  final OneTimeMediaRendererBuilder rendererBuilder;
  final VoidCallback onDismissed;
  final bool autoOpen;

  @override
  Widget build(BuildContext context) => _OneTimeViewerHost(
    coordinator: coordinator,
    rendererBuilder: rendererBuilder,
    onDismissed: onDismissed,
    autoOpen: autoOpen,
    contentBuilder: (context, state, resource, callbacks) {
      final remaining = state.remaining ?? coordinator.duration;
      final durationMilliseconds = math.max(
        1,
        coordinator.duration.inMilliseconds,
      );
      final remainingProgress =
          state.phase == OneTimeRecordedNoteFlowPhase.consuming ||
              state.phase == OneTimeRecordedNoteFlowPhase.dissolving
          ? 0.0
          : (remaining.inMilliseconds / durationMilliseconds).clamp(0.0, 1.0);
      return LayoutBuilder(
        builder: (context, constraints) {
          final preparing =
              state.phase == OneTimeRecordedNoteFlowPhase.preparingPlayback;
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final noticeReserve = preparing
              ? 68 * textScale.clamp(1.0, 2.0)
              : 0.0;
          final availableHeight = math.max(
            144.0,
            constraints.maxHeight - noticeReserve - 42,
          );
          final availableWidth = math.max(144.0, constraints.maxWidth - 16);
          final size = math
              .min(availableWidth, availableHeight)
              .clamp(144.0, 330.0)
              .toDouble();
          return SingleChildScrollView(
            primary: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (preparing)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: _OneTimeViewerNotice(
                          text:
                              'Это сообщение можно посмотреть только один раз',
                        ),
                      ),
                    OneTimeCircularProgress(
                      progress: remainingProgress,
                      size: size,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: ClipOval(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              color: Color(0xFF161B23),
                            ),
                            child: resource != null
                                ? rendererBuilder(context, resource, callbacks)
                                : state.phase ==
                                          OneTimeRecordedNoteFlowPhase
                                              .consuming ||
                                      state.phase ==
                                          OneTimeRecordedNoteFlowPhase
                                              .dissolving
                                ? OneTimeCircularDissolve(
                                    progress:
                                        state.phase ==
                                            OneTimeRecordedNoteFlowPhase
                                                .dissolving
                                        ? state.progress ?? 0
                                        : 0,
                                    size: size - 10,
                                  )
                                : const Center(
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 13),
                    _OneTimeRemainingLabel(remaining: remaining),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

typedef _ViewerContentBuilder =
    Widget Function(
      BuildContext context,
      OneTimeRecordedNoteFlowState state,
      OneTimeProtectedMediaResource? resource,
      OneTimePlaybackCallbacks callbacks,
    );

const _oneTimePreparationNoticeDuration = Duration(milliseconds: 780);

class _OneTimeViewerHost extends StatefulWidget {
  const _OneTimeViewerHost({
    required this.coordinator,
    required this.rendererBuilder,
    required this.onDismissed,
    required this.autoOpen,
    required this.contentBuilder,
  });

  final OneTimeRecordedNoteCoordinator coordinator;
  final OneTimeMediaRendererBuilder rendererBuilder;
  final VoidCallback onDismissed;
  final bool autoOpen;
  final _ViewerContentBuilder contentBuilder;

  @override
  State<_OneTimeViewerHost> createState() => _OneTimeViewerHostState();
}

class _OneTimeViewerHostState extends State<_OneTimeViewerHost>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late OneTimePlaybackCallbacks _callbacks;
  late final AnimationController _entranceController;
  late final Animation<double> _entranceOpacity;
  late final Animation<double> _entranceScale;
  bool _dismissed = false;
  bool _backgroundHandled = false;
  bool _rendererGateOpen = false;
  Timer? _preparationGateTimer;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: NexusMotionTokens.hero,
    );
    _entranceOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: NexusMotionTokens.standard,
    );
    _entranceScale = Tween<double>(begin: 0.94, end: 1).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: NexusMotionTokens.emphasized,
      ),
    );
    _callbacks = OneTimePlaybackCallbacks._(widget.coordinator);
    widget.coordinator.addListener(_coordinatorChanged);
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(widget.coordinator.open().catchError((_) {}));
      });
    }
    if (widget.coordinator.state.phase ==
        OneTimeRecordedNoteFlowPhase.deleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _dismissOnce());
    }
    _syncPreparationGate(widget.coordinator.state);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
      if (reduceMotion) {
        _entranceController.value = 1;
      } else {
        _entranceController.forward();
      }
    });
  }

  @override
  void didUpdateWidget(covariant _OneTimeViewerHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator == widget.coordinator) return;
    if (oldWidget.coordinator.state.phase !=
        OneTimeRecordedNoteFlowPhase.deleted) {
      unawaited(oldWidget.coordinator.closeAndDelete());
    }
    oldWidget.coordinator.removeListener(_coordinatorChanged);
    widget.coordinator.addListener(_coordinatorChanged);
    _callbacks = OneTimePlaybackCallbacks._(widget.coordinator);
    _dismissed = false;
    _cancelPreparationGate();
    _rendererGateOpen = false;
    _syncPreparationGate(widget.coordinator.state);
    if (widget.coordinator.state.phase ==
        OneTimeRecordedNoteFlowPhase.deleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _dismissOnce());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _backgroundHandled = false;
      return;
    }
    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        !_backgroundHandled) {
      _backgroundHandled = true;
      _cancelPreparationGate();
      unawaited(widget.coordinator.handleApplicationBackgrounded());
    }
  }

  void _coordinatorChanged() {
    if (!mounted) return;
    final state = widget.coordinator.state;
    _syncPreparationGate(state);
    if (state.phase == OneTimeRecordedNoteFlowPhase.deleted && !_dismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _dismissOnce());
    }
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.coordinator.removeListener(_coordinatorChanged);
    _cancelPreparationGate();
    _entranceController.dispose();
    if (widget.coordinator.state.phase !=
        OneTimeRecordedNoteFlowPhase.deleted) {
      unawaited(widget.coordinator.closeAndDelete());
    }
    super.dispose();
  }

  void _dismissOnce() {
    if (!mounted || _dismissed) return;
    _dismissed = true;
    widget.onDismissed();
  }

  Future<void> _closeViewer() async {
    _cancelPreparationGate();
    await widget.coordinator.closeAndDelete();
    final phase = widget.coordinator.state.phase;
    // Closing before a lease exists must only dismiss the viewer; the bubble
    // remains available. Once a lease exists, the coordinator reaches deleted
    // after journaling/consume and the normal listener dismisses it.
    if (phase == OneTimeRecordedNoteFlowPhase.idle ||
        phase == OneTimeRecordedNoteFlowPhase.failed) {
      _dismissOnce();
    }
  }

  void _syncPreparationGate(OneTimeRecordedNoteFlowState state) {
    if (state.phase != OneTimeRecordedNoteFlowPhase.preparingPlayback) {
      if (state.phase != OneTimeRecordedNoteFlowPhase.playing) {
        _cancelPreparationGate();
      }
      return;
    }
    if (_rendererGateOpen || _preparationGateTimer != null) return;
    _preparationGateTimer = Timer(_oneTimePreparationNoticeDuration, () {
      _preparationGateTimer = null;
      if (!mounted ||
          widget.coordinator.state.phase !=
              OneTimeRecordedNoteFlowPhase.preparingPlayback) {
        return;
      }
      setState(() => _rendererGateOpen = true);
    });
  }

  void _cancelPreparationGate() {
    _preparationGateTimer?.cancel();
    _preparationGateTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.coordinator.state;
    final environment = NexusGlassEnvironment.of(context);
    final reduceMotion = environment.reduceMotion;
    if (reduceMotion && _entranceController.value != 1) {
      _entranceController.value = 1;
    }
    final terminalOpacity =
        state.phase == OneTimeRecordedNoteFlowPhase.dissolving
        ? 1.0 - (state.progress ?? 0)
        : state.phase == OneTimeRecordedNoteFlowPhase.deleted
        ? 0.0
        : 1.0;
    final willDeleteOnClose = switch (state.phase) {
      OneTimeRecordedNoteFlowPhase.idle ||
      OneTimeRecordedNoteFlowPhase.requestingLease ||
      OneTimeRecordedNoteFlowPhase.failed =>
        widget.coordinator.playbackIrreversible,
      _ => true,
    };
    return BlockSemantics(
      blocking: true,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) unawaited(_closeViewer());
        },
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          liveRegion: state.phase == OneTimeRecordedNoteFlowPhase.deleted,
          label: 'Одноразовое сообщение',
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.12),
                radius: 1.05,
                colors: <Color>[Color(0x8A0D1520), Color(0xF5000000)],
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: environment.reduceTransparency ? 0 : 18,
                    sigmaY: environment.reduceTransparency ? 0 : 18,
                  ),
                  child: const SizedBox.expand(),
                ),
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 190,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            Colors.transparent,
                            Color(0xFA000000),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                    child: Column(
                      children: <Widget>[
                        Expanded(
                          child: FadeTransition(
                            opacity: _entranceOpacity,
                            child: AnimatedOpacity(
                              opacity: terminalOpacity,
                              duration: reduceMotion
                                  ? Duration.zero
                                  : NexusMotionTokens.instantFeedback,
                              child: ScaleTransition(
                                scale: reduceMotion
                                    ? const AlwaysStoppedAnimation<double>(1)
                                    : _entranceScale,
                                child: _buildBody(state),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        _OneTimeCloseAndDeleteButton(
                          deleting:
                              state.phase ==
                                  OneTimeRecordedNoteFlowPhase.consuming ||
                              state.phase ==
                                  OneTimeRecordedNoteFlowPhase.dissolving,
                          deleted:
                              state.phase ==
                              OneTimeRecordedNoteFlowPhase.deleted,
                          willDelete: willDeleteOnClose,
                          onPressed: () => unawaited(_closeViewer()),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(OneTimeRecordedNoteFlowState state) {
    final resource = widget.coordinator.protectedResource;
    switch (state.phase) {
      case OneTimeRecordedNoteFlowPhase.idle:
      case OneTimeRecordedNoteFlowPhase.requestingLease:
      case OneTimeRecordedNoteFlowPhase.decrypting:
        return const _OneTimeLoadingState(
          label: 'Подготавливаем защищённое сообщение…',
        );
      case OneTimeRecordedNoteFlowPhase.downloading:
        return _OneTimeLoadingState(
          label: 'Загружаем защищённое сообщение…',
          progress: state.progress ?? 0,
        );
      case OneTimeRecordedNoteFlowPhase.preparingPlayback:
      case OneTimeRecordedNoteFlowPhase.playing:
      case OneTimeRecordedNoteFlowPhase.consuming:
      case OneTimeRecordedNoteFlowPhase.dissolving:
        return widget.contentBuilder(
          context,
          state,
          state.phase == OneTimeRecordedNoteFlowPhase.preparingPlayback &&
                  !_rendererGateOpen
              ? null
              : resource,
          _callbacks,
        );
      case OneTimeRecordedNoteFlowPhase.failed:
        return Center(
          child: Text(
            _failureLabel(state.error),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        );
      case OneTimeRecordedNoteFlowPhase.deleted:
        return Center(
          child: Semantics(
            label: 'Одноразовое сообщение удалено',
            child: const Text(
              'Одноразовое сообщение удалено',
              style: TextStyle(color: Colors.white70),
            ),
          ),
        );
      case OneTimeRecordedNoteFlowPhase.recording:
      case OneTimeRecordedNoteFlowPhase.lockedRecording:
      case OneTimeRecordedNoteFlowPhase.paused:
      case OneTimeRecordedNoteFlowPhase.finalizing:
      case OneTimeRecordedNoteFlowPhase.uploading:
      case OneTimeRecordedNoteFlowPhase.sent:
        return const SizedBox.shrink();
    }
  }
}

class _OneTimeViewerNotice extends StatelessWidget {
  const _OneTimeViewerNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: text,
    child: ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xE6191D25),
          borderRadius: BorderRadius.circular(NexusGlassTokens.smallRadius),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.82),
              fontSize: 13,
              height: 1.25,
            ),
          ),
        ),
      ),
    ),
  );
}

class _OneTimeCloseAndDeleteButton extends StatelessWidget {
  const _OneTimeCloseAndDeleteButton({
    required this.deleting,
    required this.deleted,
    required this.willDelete,
    required this.onPressed,
  });

  final bool deleting;
  final bool deleted;
  final bool willDelete;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final availableWidth = math.max(
      120.0,
      MediaQuery.sizeOf(context).width - NexusSpacingTokens.xxl * 2,
    );
    final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final buttonHeight =
        52.0 + ((textScale - 1).clamp(0.0, 2.0) * 30).toDouble();
    final label = deleted
        ? 'Удалено'
        : deleting
        ? 'Удаление…'
        : willDelete
        ? 'Закрыть и удалить'
        : 'Закрыть';
    return SizedBox(
      width: math.min(300.0, availableWidth),
      child: NexusGlassButton(
        key: const Key('one-time-viewer-close-delete'),
        width: double.infinity,
        height: buttonHeight,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        onPressed: deleting || deleted ? null : onPressed,
        loading: deleting,
        loadingSemanticLabel: 'Удаление одноразового сообщения',
        semanticLabel: label,
        expandForDynamicType: false,
        child: ExcludeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const Icon(
                Icons.close_rounded,
                size: 19,
                color: NexusGlassTokens.primaryText,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: NexusTypographyTokens.caption.copyWith(
                    color: NexusGlassTokens.primaryText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OneTimeRemainingLabel extends StatelessWidget {
  const _OneTimeRemainingLabel({required this.remaining});

  final Duration remaining;

  @override
  Widget build(BuildContext context) {
    final seconds = remaining.inSeconds.clamp(0, 359999);
    return Semantics(
      label: 'Осталось $seconds ${_secondsWord(seconds)}',
      child: ExcludeSemantics(
        child: Text(
          _clockDuration(remaining),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _OneTimeLoadingState extends StatelessWidget {
  const _OneTimeLoadingState({required this.label, this.progress});

  final String label;
  final double? progress;

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      liveRegion: true,
      label: label,
      value: progress == null ? null : '${(progress! * 100).round()}%',
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox.square(
              dimension: 34,
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 2.5,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ActiveOneTimeIndicator extends StatelessWidget {
  const _ActiveOneTimeIndicator();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Один просмотр активен',
    child: ExcludeSemantics(
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: NexusGlassTokens.accent.withValues(alpha: 0.18),
          shape: BoxShape.circle,
          border: Border.all(color: NexusGlassTokens.accent),
        ),
        child: const Text(
          '1',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: NexusGlassTokens.accent,
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
    ),
  );
}

String _clockDuration(Duration duration) {
  final seconds = duration.inSeconds.clamp(0, 359999);
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _secondsWord(int seconds) {
  final mod100 = seconds % 100;
  final mod10 = seconds % 10;
  if (mod100 >= 11 && mod100 <= 14) return 'секунд';
  return switch (mod10) {
    1 => 'секунда',
    2 || 3 || 4 => 'секунды',
    _ => 'секунд',
  };
}

String _failureLabel(OneTimeNoteError? error) => switch (error?.code) {
  'transport_failed' ||
  'request_cancelled' => 'Для открытия требуется подключение',
  'lease_conflict' ||
  'already_consumed' ||
  'playback_already_committed' => 'Сообщение уже открыто на другом устройстве',
  _ => 'Не удалось открыть одноразовое сообщение',
};
