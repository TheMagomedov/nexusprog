import 'package:flutter/foundation.dart';

enum NexusStoryPauseReason {
  hold,
  buffering,
  reactionPicker,
  keyboard,
  sharing,
  manual,
  applicationBackgrounded,
  systemInterruption,
}

@immutable
class NexusStoryFlowFailure {
  const NexusStoryFlowFailure({
    required this.code,
    required this.message,
    this.retryable = false,
  });

  final String code;
  final String message;
  final bool retryable;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryFlowFailure &&
          code == other.code &&
          message == other.message &&
          retryable == other.retryable;

  @override
  int get hashCode => Object.hash(code, message, retryable);
}

enum NexusStoryRailPhase { compact, expanding, expanded, collapsing }

@immutable
class NexusStoryRailState {
  const NexusStoryRailState._(this.phase, this.progress);

  const NexusStoryRailState.compact() : this._(NexusStoryRailPhase.compact, 0);
  const NexusStoryRailState.expanded()
    : this._(NexusStoryRailPhase.expanded, 1);

  factory NexusStoryRailState.expanding(double progress) =>
      NexusStoryRailState._(
        NexusStoryRailPhase.expanding,
        _unitProgress(progress),
      );

  factory NexusStoryRailState.collapsing(double progress) =>
      NexusStoryRailState._(
        NexusStoryRailPhase.collapsing,
        _unitProgress(progress),
      );

  final NexusStoryRailPhase phase;
  final double progress;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryRailState &&
          phase == other.phase &&
          progress == other.progress;

  @override
  int get hashCode => Object.hash(phase, progress);
}

enum NexusStoryViewerPhase {
  closed,
  presenting,
  loading,
  playing,
  paused,
  changingSegment,
  reactionPicker,
  replying,
  sharing,
  interactivelyDismissing,
  dismissing,
  failed,
}

@immutable
class NexusStoryViewerFlowState {
  const NexusStoryViewerFlowState._({
    required this.phase,
    this.storyId,
    this.progress,
    this.pauseReason,
    this.fromStoryId,
    this.toStoryId,
    this.failure,
  });

  const NexusStoryViewerFlowState.closed()
    : this._(phase: NexusStoryViewerPhase.closed);

  factory NexusStoryViewerFlowState.presenting(
    String storyId,
    double progress,
  ) => NexusStoryViewerFlowState._(
    phase: NexusStoryViewerPhase.presenting,
    storyId: _nonEmpty(storyId, 'storyId'),
    progress: _unitProgress(progress),
  );

  factory NexusStoryViewerFlowState.loading(String storyId) =>
      NexusStoryViewerFlowState._(
        phase: NexusStoryViewerPhase.loading,
        storyId: _nonEmpty(storyId, 'storyId'),
      );

  factory NexusStoryViewerFlowState.playing(String storyId, double progress) =>
      NexusStoryViewerFlowState._(
        phase: NexusStoryViewerPhase.playing,
        storyId: _nonEmpty(storyId, 'storyId'),
        progress: _unitProgress(progress),
      );

  factory NexusStoryViewerFlowState.paused(
    String storyId,
    NexusStoryPauseReason reason,
  ) => NexusStoryViewerFlowState._(
    phase: NexusStoryViewerPhase.paused,
    storyId: _nonEmpty(storyId, 'storyId'),
    pauseReason: reason,
  );

  factory NexusStoryViewerFlowState.changingSegment({
    required String fromStoryId,
    required String toStoryId,
    required double progress,
  }) => NexusStoryViewerFlowState._(
    phase: NexusStoryViewerPhase.changingSegment,
    storyId: _nonEmpty(toStoryId, 'toStoryId'),
    fromStoryId: _nonEmpty(fromStoryId, 'fromStoryId'),
    toStoryId: _nonEmpty(toStoryId, 'toStoryId'),
    progress: _unitProgress(progress),
  );

  factory NexusStoryViewerFlowState.reactionPicker(String storyId) =>
      NexusStoryViewerFlowState._(
        phase: NexusStoryViewerPhase.reactionPicker,
        storyId: _nonEmpty(storyId, 'storyId'),
      );

  factory NexusStoryViewerFlowState.replying(String storyId) =>
      NexusStoryViewerFlowState._(
        phase: NexusStoryViewerPhase.replying,
        storyId: _nonEmpty(storyId, 'storyId'),
      );

  factory NexusStoryViewerFlowState.sharing(String storyId) =>
      NexusStoryViewerFlowState._(
        phase: NexusStoryViewerPhase.sharing,
        storyId: _nonEmpty(storyId, 'storyId'),
      );

  factory NexusStoryViewerFlowState.interactivelyDismissing(
    String storyId,
    double progress,
  ) => NexusStoryViewerFlowState._(
    phase: NexusStoryViewerPhase.interactivelyDismissing,
    storyId: _nonEmpty(storyId, 'storyId'),
    progress: _unitProgress(progress),
  );

  factory NexusStoryViewerFlowState.dismissing([String? storyId]) =>
      NexusStoryViewerFlowState._(
        phase: NexusStoryViewerPhase.dismissing,
        storyId: storyId == null ? null : _nonEmpty(storyId, 'storyId'),
      );

  factory NexusStoryViewerFlowState.failed(
    NexusStoryFlowFailure failure, {
    String? storyId,
  }) => NexusStoryViewerFlowState._(
    phase: NexusStoryViewerPhase.failed,
    storyId: storyId == null ? null : _nonEmpty(storyId, 'storyId'),
    failure: failure,
  );

  final NexusStoryViewerPhase phase;
  final String? storyId;
  final double? progress;
  final NexusStoryPauseReason? pauseReason;
  final String? fromStoryId;
  final String? toStoryId;
  final NexusStoryFlowFailure? failure;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryViewerFlowState &&
          phase == other.phase &&
          storyId == other.storyId &&
          progress == other.progress &&
          pauseReason == other.pauseReason &&
          fromStoryId == other.fromStoryId &&
          toStoryId == other.toStoryId &&
          failure == other.failure;

  @override
  int get hashCode => Object.hash(
    phase,
    storyId,
    progress,
    pauseReason,
    fromStoryId,
    toStoryId,
    failure,
  );
}

enum NexusStoryCreationPhase {
  idle,
  selectingSource,
  capturing,
  editing,
  choosingPrivacy,
  choosingLifetime,
  preparing,
  uploading,
  published,
  failed,
}

@immutable
class NexusStoryCreationState {
  const NexusStoryCreationState._({
    required this.phase,
    this.progress,
    this.storyId,
    this.failure,
  });

  const NexusStoryCreationState.idle()
    : this._(phase: NexusStoryCreationPhase.idle);
  const NexusStoryCreationState.selectingSource()
    : this._(phase: NexusStoryCreationPhase.selectingSource);
  const NexusStoryCreationState.capturing()
    : this._(phase: NexusStoryCreationPhase.capturing);
  const NexusStoryCreationState.editing()
    : this._(phase: NexusStoryCreationPhase.editing);
  const NexusStoryCreationState.choosingPrivacy()
    : this._(phase: NexusStoryCreationPhase.choosingPrivacy);
  const NexusStoryCreationState.choosingLifetime()
    : this._(phase: NexusStoryCreationPhase.choosingLifetime);
  const NexusStoryCreationState.preparing()
    : this._(phase: NexusStoryCreationPhase.preparing);

  factory NexusStoryCreationState.uploading(double progress) =>
      NexusStoryCreationState._(
        phase: NexusStoryCreationPhase.uploading,
        progress: _unitProgress(progress),
      );

  factory NexusStoryCreationState.published(String storyId) =>
      NexusStoryCreationState._(
        phase: NexusStoryCreationPhase.published,
        storyId: _nonEmpty(storyId, 'storyId'),
      );

  factory NexusStoryCreationState.failed(NexusStoryFlowFailure failure) =>
      NexusStoryCreationState._(
        phase: NexusStoryCreationPhase.failed,
        failure: failure,
      );

  final NexusStoryCreationPhase phase;
  final double? progress;
  final String? storyId;
  final NexusStoryFlowFailure? failure;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusStoryCreationState &&
          phase == other.phase &&
          progress == other.progress &&
          storyId == other.storyId &&
          failure == other.failure;

  @override
  int get hashCode => Object.hash(phase, progress, storyId, failure);
}

class NexusStoryInvalidTransition extends StateError {
  NexusStoryInvalidTransition({required Object from, required Object to})
    : super('Invalid story state transition: $from -> $to');
}

class NexusStoryRailStateMachine {
  NexusStoryRailStateMachine([
    NexusStoryRailState initial = const NexusStoryRailState.compact(),
  ]) : _state = initial;

  NexusStoryRailState _state;
  NexusStoryRailState get state => _state;

  void transitionTo(NexusStoryRailState next) {
    final allowed = switch (_state.phase) {
      NexusStoryRailPhase.compact => <NexusStoryRailPhase>{
        NexusStoryRailPhase.compact,
        NexusStoryRailPhase.expanding,
        NexusStoryRailPhase.expanded,
      },
      NexusStoryRailPhase.expanding => <NexusStoryRailPhase>{
        NexusStoryRailPhase.expanding,
        NexusStoryRailPhase.expanded,
        NexusStoryRailPhase.collapsing,
        NexusStoryRailPhase.compact,
      },
      NexusStoryRailPhase.expanded => <NexusStoryRailPhase>{
        NexusStoryRailPhase.expanded,
        NexusStoryRailPhase.collapsing,
        NexusStoryRailPhase.compact,
      },
      NexusStoryRailPhase.collapsing => <NexusStoryRailPhase>{
        NexusStoryRailPhase.collapsing,
        NexusStoryRailPhase.compact,
        NexusStoryRailPhase.expanding,
        NexusStoryRailPhase.expanded,
      },
    };
    if (!allowed.contains(next.phase)) {
      throw NexusStoryInvalidTransition(from: _state.phase, to: next.phase);
    }
    _state = next;
  }
}

class NexusStoryViewerStateMachine {
  NexusStoryViewerStateMachine([
    NexusStoryViewerFlowState initial =
        const NexusStoryViewerFlowState.closed(),
  ]) : _state = initial;

  NexusStoryViewerFlowState _state;
  NexusStoryViewerFlowState get state => _state;

  void transitionTo(NexusStoryViewerFlowState next) {
    if (!_viewerTransitions[_state.phase]!.contains(next.phase)) {
      throw NexusStoryInvalidTransition(from: _state.phase, to: next.phase);
    }
    _state = next;
  }

  static const Map<NexusStoryViewerPhase, Set<NexusStoryViewerPhase>>
  _viewerTransitions = <NexusStoryViewerPhase, Set<NexusStoryViewerPhase>>{
    NexusStoryViewerPhase.closed: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.closed,
      NexusStoryViewerPhase.presenting,
      NexusStoryViewerPhase.loading,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.presenting: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.presenting,
      NexusStoryViewerPhase.loading,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.loading: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.loading,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.playing: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.changingSegment,
      NexusStoryViewerPhase.reactionPicker,
      NexusStoryViewerPhase.replying,
      NexusStoryViewerPhase.sharing,
      NexusStoryViewerPhase.interactivelyDismissing,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.paused: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.changingSegment,
      NexusStoryViewerPhase.reactionPicker,
      NexusStoryViewerPhase.replying,
      NexusStoryViewerPhase.sharing,
      NexusStoryViewerPhase.interactivelyDismissing,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.changingSegment: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.changingSegment,
      NexusStoryViewerPhase.loading,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.reactionPicker: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.reactionPicker,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.replying: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.replying,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.sharing,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.sharing: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.sharing,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.interactivelyDismissing: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.interactivelyDismissing,
      NexusStoryViewerPhase.playing,
      NexusStoryViewerPhase.paused,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.dismissing: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.closed,
      NexusStoryViewerPhase.failed,
    },
    NexusStoryViewerPhase.failed: <NexusStoryViewerPhase>{
      NexusStoryViewerPhase.failed,
      NexusStoryViewerPhase.loading,
      NexusStoryViewerPhase.dismissing,
      NexusStoryViewerPhase.closed,
    },
  };
}

class NexusStoryCreationStateMachine {
  NexusStoryCreationStateMachine([
    NexusStoryCreationState initial = const NexusStoryCreationState.idle(),
  ]) : _state = initial;

  NexusStoryCreationState _state;
  NexusStoryCreationState get state => _state;

  void transitionTo(NexusStoryCreationState next) {
    if (!_creationTransitions[_state.phase]!.contains(next.phase)) {
      throw NexusStoryInvalidTransition(from: _state.phase, to: next.phase);
    }
    _state = next;
  }

  static const Map<NexusStoryCreationPhase, Set<NexusStoryCreationPhase>>
  _creationTransitions =
      <NexusStoryCreationPhase, Set<NexusStoryCreationPhase>>{
        NexusStoryCreationPhase.idle: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.idle,
          NexusStoryCreationPhase.selectingSource,
        },
        NexusStoryCreationPhase.selectingSource: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.idle,
          NexusStoryCreationPhase.selectingSource,
          NexusStoryCreationPhase.capturing,
          NexusStoryCreationPhase.editing,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.capturing: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.idle,
          NexusStoryCreationPhase.capturing,
          NexusStoryCreationPhase.editing,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.editing: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.idle,
          NexusStoryCreationPhase.editing,
          NexusStoryCreationPhase.choosingPrivacy,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.choosingPrivacy: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.editing,
          NexusStoryCreationPhase.choosingPrivacy,
          NexusStoryCreationPhase.choosingLifetime,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.choosingLifetime: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.choosingPrivacy,
          NexusStoryCreationPhase.choosingLifetime,
          NexusStoryCreationPhase.preparing,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.preparing: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.preparing,
          NexusStoryCreationPhase.uploading,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.uploading: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.uploading,
          NexusStoryCreationPhase.published,
          NexusStoryCreationPhase.failed,
        },
        NexusStoryCreationPhase.published: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.published,
          NexusStoryCreationPhase.idle,
        },
        NexusStoryCreationPhase.failed: <NexusStoryCreationPhase>{
          NexusStoryCreationPhase.failed,
          NexusStoryCreationPhase.idle,
          NexusStoryCreationPhase.editing,
          NexusStoryCreationPhase.preparing,
          NexusStoryCreationPhase.uploading,
        },
      };
}

double _unitProgress(double progress) {
  if (!progress.isFinite || progress < 0 || progress > 1) {
    throw RangeError.range(progress, 0, 1, 'progress');
  }
  return progress;
}

String _nonEmpty(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty) throw ArgumentError.value(value, name);
  return normalized;
}
