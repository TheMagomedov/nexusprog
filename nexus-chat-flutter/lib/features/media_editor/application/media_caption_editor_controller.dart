import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../domain/media_editor_models.dart';

enum MediaCaptionEditorPhase {
  idle,
  editing,
  moving,
  preparingSend,
  sending,
  sent,
  failed,
}

@immutable
class MediaCaptionEditorState {
  const MediaCaptionEditorState({
    required this.phase,
    required this.placement,
    required this.visualPosition,
    required this.hasFocus,
    this.fromPlacement,
    this.toPlacement,
    this.transitionProgress = 1,
    this.clientMessageId,
    this.messageId,
    this.errorCode,
  }) : assert(visualPosition >= 0 && visualPosition <= 1),
       assert(transitionProgress >= 0 && transitionProgress <= 1);

  factory MediaCaptionEditorState.initial(MediaCaptionPlacement placement) =>
      MediaCaptionEditorState(
        phase: MediaCaptionEditorPhase.idle,
        placement: placement,
        visualPosition: placement == MediaCaptionPlacement.above ? 0 : 1,
        hasFocus: false,
      );

  final MediaCaptionEditorPhase phase;

  /// Last requested placement. During an interrupted transition this changes
  /// immediately, while [visualPosition] continues from its current geometry.
  final MediaCaptionPlacement placement;

  /// 0 is above and 1 is below. Presentation may use this for subtle scale or
  /// debugging while AnimatedPositioned owns the interruptible reflow.
  final double visualPosition;
  final bool hasFocus;
  final MediaCaptionPlacement? fromPlacement;
  final MediaCaptionPlacement? toPlacement;
  final double transitionProgress;
  final String? clientMessageId;
  final String? messageId;
  final String? errorCode;

  bool get isMoving => phase == MediaCaptionEditorPhase.moving;

  MediaCaptionEditorState copyWith({
    MediaCaptionEditorPhase? phase,
    MediaCaptionPlacement? placement,
    double? visualPosition,
    bool? hasFocus,
    MediaCaptionPlacement? fromPlacement,
    MediaCaptionPlacement? toPlacement,
    bool clearTransition = false,
    double? transitionProgress,
    String? clientMessageId,
    String? messageId,
    String? errorCode,
    bool clearError = false,
  }) => MediaCaptionEditorState(
    phase: phase ?? this.phase,
    placement: placement ?? this.placement,
    visualPosition: visualPosition ?? this.visualPosition,
    hasFocus: hasFocus ?? this.hasFocus,
    fromPlacement: clearTransition
        ? null
        : (fromPlacement ?? this.fromPlacement),
    toPlacement: clearTransition ? null : (toPlacement ?? this.toPlacement),
    transitionProgress: transitionProgress ?? this.transitionProgress,
    clientMessageId: clientMessageId ?? this.clientMessageId,
    messageId: messageId ?? this.messageId,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaCaptionEditorState &&
          phase == other.phase &&
          placement == other.placement &&
          visualPosition == other.visualPosition &&
          hasFocus == other.hasFocus &&
          fromPlacement == other.fromPlacement &&
          toPlacement == other.toPlacement &&
          transitionProgress == other.transitionProgress &&
          clientMessageId == other.clientMessageId &&
          messageId == other.messageId &&
          errorCode == other.errorCode;

  @override
  int get hashCode => Object.hash(
    phase,
    placement,
    visualPosition,
    hasFocus,
    fromPlacement,
    toPlacement,
    transitionProgress,
    clientMessageId,
    messageId,
    errorCode,
  );
}

/// Owns placement intent independently from widget geometry.
///
/// Every new request cancels the previous completion timer, starts from the
/// current visual position and makes the newest intent authoritative. Flutter's
/// AnimatedPositioned performs the actual interruptible frame interpolation.
class MediaCaptionEditorController extends ChangeNotifier {
  MediaCaptionEditorController({
    MediaCaptionPlacement initialPlacement = MediaCaptionPlacement.below,
    this.transitionDuration = const Duration(milliseconds: 320),
    this.reduceMotionDuration = const Duration(milliseconds: 190),
    this.tickInterval = const Duration(milliseconds: 16),
  }) : assert(!transitionDuration.isNegative),
       assert(!reduceMotionDuration.isNegative),
       assert(tickInterval > Duration.zero),
       _state = MediaCaptionEditorState.initial(initialPlacement);

  final Duration transitionDuration;
  final Duration reduceMotionDuration;
  final Duration tickInterval;

  MediaCaptionEditorState _state;
  Timer? _transitionTimer;
  Completer<bool>? _transitionCompleter;
  int _generation = 0;
  bool _disposed = false;

  MediaCaptionEditorState get state => _state;

  Future<bool> toggle({bool reduceMotion = false}) {
    final target = _state.placement == MediaCaptionPlacement.above
        ? MediaCaptionPlacement.below
        : MediaCaptionPlacement.above;
    return setPlacement(target, reduceMotion: reduceMotion);
  }

  /// Resolves `true` if this request reaches its target, or `false` when a
  /// newer placement intent interrupts it.
  Future<bool> setPlacement(
    MediaCaptionPlacement target, {
    bool reduceMotion = false,
  }) {
    if (_disposed) return Future<bool>.value(false);
    if (_state.placement == target && !_state.isMoving) {
      return Future<bool>.value(true);
    }

    _interruptTransition();
    final generation = ++_generation;
    final start = _state.visualPosition;
    final end = target == MediaCaptionPlacement.above ? 0.0 : 1.0;
    final distance = (end - start).abs();
    final completer = Completer<bool>();
    _transitionCompleter = completer;

    if (distance < 0.0001) {
      _state = _state.copyWith(
        phase: _state.hasFocus
            ? MediaCaptionEditorPhase.editing
            : MediaCaptionEditorPhase.idle,
        placement: target,
        visualPosition: end,
        transitionProgress: 1,
        clearTransition: true,
      );
      notifyListeners();
      completer.complete(true);
      _transitionCompleter = null;
      return completer.future;
    }

    final baseDuration = reduceMotion
        ? reduceMotionDuration
        : transitionDuration;
    final duration = Duration(
      milliseconds: math.max(
        80,
        (baseDuration.inMilliseconds * distance).round(),
      ),
    );
    final from = start < 0.5
        ? MediaCaptionPlacement.above
        : MediaCaptionPlacement.below;
    _state = _state.copyWith(
      phase: MediaCaptionEditorPhase.moving,
      placement: target,
      fromPlacement: from,
      toPlacement: target,
      transitionProgress: 0,
      clearError: true,
    );
    notifyListeners();

    _transitionTimer = Timer.periodic(tickInterval, (timer) {
      if (_disposed || generation != _generation) {
        timer.cancel();
        return;
      }
      final raw = duration == Duration.zero
          ? 1.0
          : ((timer.tick * tickInterval.inMicroseconds) /
                    duration.inMicroseconds)
                .clamp(0.0, 1.0)
                .toDouble();
      final eased = reduceMotion ? raw : _easeOutCubic(raw);
      _state = _state.copyWith(
        visualPosition: start + ((end - start) * eased),
        transitionProgress: raw,
      );
      notifyListeners();
      if (raw < 1) return;

      timer.cancel();
      _transitionTimer = null;
      _state = _state.copyWith(
        phase: _state.hasFocus
            ? MediaCaptionEditorPhase.editing
            : MediaCaptionEditorPhase.idle,
        placement: target,
        visualPosition: end,
        transitionProgress: 1,
        clearTransition: true,
      );
      notifyListeners();
      if (!completer.isCompleted) completer.complete(true);
      if (identical(_transitionCompleter, completer)) {
        _transitionCompleter = null;
      }
    });
    return completer.future;
  }

  void updateFocus(bool hasFocus) {
    if (_disposed || _state.hasFocus == hasFocus) return;
    final phase = _state.isMoving
        ? MediaCaptionEditorPhase.moving
        : hasFocus
        ? MediaCaptionEditorPhase.editing
        : MediaCaptionEditorPhase.idle;
    _state = _state.copyWith(phase: phase, hasFocus: hasFocus);
    notifyListeners();
  }

  void prepareSend() =>
      _setTerminalPhase(MediaCaptionEditorPhase.preparingSend);

  void markSending(String clientMessageId) {
    _cancelForTerminalState();
    _state = _state.copyWith(
      phase: MediaCaptionEditorPhase.sending,
      clientMessageId: clientMessageId,
      clearError: true,
    );
    notifyListeners();
  }

  void markSent(String messageId) {
    _cancelForTerminalState();
    _state = _state.copyWith(
      phase: MediaCaptionEditorPhase.sent,
      messageId: messageId,
      clearError: true,
    );
    notifyListeners();
  }

  void markFailed(String errorCode) {
    _cancelForTerminalState();
    _state = _state.copyWith(
      phase: MediaCaptionEditorPhase.failed,
      errorCode: errorCode,
    );
    notifyListeners();
  }

  void resumeEditing() {
    if (_disposed) return;
    _state = _state.copyWith(
      phase: _state.hasFocus
          ? MediaCaptionEditorPhase.editing
          : MediaCaptionEditorPhase.idle,
      clearError: true,
    );
    notifyListeners();
  }

  void _setTerminalPhase(MediaCaptionEditorPhase phase) {
    if (_disposed) return;
    _cancelForTerminalState();
    _state = _state.copyWith(phase: phase, clearError: true);
    notifyListeners();
  }

  void _cancelForTerminalState() {
    _interruptTransition();
    _state = _state.copyWith(clearTransition: true);
  }

  void _interruptTransition() {
    _transitionTimer?.cancel();
    _transitionTimer = null;
    final completer = _transitionCompleter;
    _transitionCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }
  }

  double _easeOutCubic(double value) {
    final inverse = 1 - value;
    return 1 - (inverse * inverse * inverse);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _interruptTransition();
    super.dispose();
  }
}
