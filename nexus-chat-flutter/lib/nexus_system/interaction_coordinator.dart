import 'dart:async';

import 'package:flutter/foundation.dart';

enum NexusActivity {
  idle,
  navigationTransition,
  storyRailInteraction,
  storyViewer,
  storyReactionPicker,
  storyReply,
  messageTextSelection,
  messageContextMenu,
  messageSwipeReply,
  threadTransition,
  quickForwardSheet,
  fullForwardPreview,
  notificationSheet,
  twitchFullscreenViewer,
  messageEditing,
  scheduledMessageSheet,
  replyNavigation,
  crossChatPicker,
  attachmentSheet,
  browserWorkspace,
  browserTabSwitcher,
  quickViewMenu,
  documentPasswordSheet,
  keyboardTransition,
  recordingVoice,
  recordingVideo,
  alert,
  criticalModal,
}

@immutable
class NexusInteractionSnapshot {
  const NexusInteractionSnapshot({required this.active, this.lastDenial});

  final Set<NexusActivity> active;
  final String? lastDenial;
}

class InteractionPermit {
  InteractionPermit._({
    required this.activity,
    required this.granted,
    required Future<void> Function(InteractionPermit permit) release,
    this.denialReason,
  }) : _release = release;

  final NexusActivity activity;
  final bool granted;
  final String? denialReason;
  final Future<void> Function(InteractionPermit permit) _release;
  final ValueNotifier<bool> revoked = ValueNotifier<bool>(false);
  bool _released = false;

  bool get isActive => granted && !_released && !revoked.value;

  Future<void> release() async {
    if (_released) return;
    _released = true;
    await _release(this);
  }

  void _revoke() {
    if (!revoked.value) revoked.value = true;
  }
}

/// Serialized interaction arbiter (the Dart equivalent of the requested actor).
class NexusInteractionCoordinator {
  NexusInteractionCoordinator();

  static final NexusInteractionCoordinator instance =
      NexusInteractionCoordinator();

  final ValueNotifier<NexusInteractionSnapshot> snapshot =
      ValueNotifier<NexusInteractionSnapshot>(
        const NexusInteractionSnapshot(active: <NexusActivity>{}),
      );
  final Map<NexusActivity, InteractionPermit> _active =
      <NexusActivity, InteractionPermit>{};
  Future<void> _tail = Future<void>.value();

  Future<InteractionPermit> request(NexusActivity activity) {
    return _serialized(() {
      if (activity == NexusActivity.idle) {
        return InteractionPermit._(
          activity: activity,
          granted: true,
          release: _release,
        );
      }

      final same = _active[activity];
      if (same != null && same.isActive) return same;

      if (activity == NexusActivity.criticalModal) {
        _revokeAll();
      } else if (_active.containsKey(NexusActivity.criticalModal)) {
        return _denied(activity, 'critical modal is active');
      }

      if (_active.containsKey(NexusActivity.alert) &&
          activity != NexusActivity.alert) {
        return _denied(activity, 'alert is active');
      }

      if (activity == NexusActivity.alert) {
        _revokeWhere(
          (value) =>
              value != NexusActivity.storyViewer &&
              value != NexusActivity.browserWorkspace &&
              value != NexusActivity.messageEditing &&
              value != NexusActivity.scheduledMessageSheet &&
              value != NexusActivity.attachmentSheet &&
              value != NexusActivity.documentPasswordSheet &&
              value != NexusActivity.alert,
        );
      }
      if (activity == NexusActivity.replyNavigation) {
        _revokeWhere((value) => value == NexusActivity.messageContextMenu);
      }

      final conflict = _active.keys
          .where((current) => !_compatible(current, activity))
          .firstOrNull;
      if (conflict != null) {
        return _denied(activity, 'conflicts with ${conflict.name}');
      }

      if (activity == NexusActivity.storyReactionPicker &&
          !_active.containsKey(NexusActivity.storyViewer)) {
        return _denied(activity, 'story viewer is not active');
      }
      if (activity == NexusActivity.browserTabSwitcher &&
          !_active.containsKey(NexusActivity.browserWorkspace)) {
        return _denied(activity, 'browser workspace is not active');
      }
      if ((activity == NexusActivity.quickViewMenu ||
              activity == NexusActivity.documentPasswordSheet) &&
          !_active.containsKey(NexusActivity.browserWorkspace)) {
        return _denied(activity, 'browser workspace is not active');
      }
      final permit = InteractionPermit._(
        activity: activity,
        granted: true,
        release: _release,
      );
      _active[activity] = permit;
      _publish();
      return permit;
    });
  }

  Future<void> release(NexusActivity activity) => _serialized(() {
    final removed = _active.remove(activity);
    if (removed == null) return;
    removed._revoke();
    _revokeDependents(activity);
    _publish();
  });

  Future<void> _release(InteractionPermit permit) => _serialized(() {
    if (identical(_active[permit.activity], permit)) {
      _active.remove(permit.activity);
      _revokeDependents(permit.activity);
      _publish();
    }
  });

  InteractionPermit _denied(NexusActivity activity, String reason) {
    snapshot.value = NexusInteractionSnapshot(
      active: Set<NexusActivity>.unmodifiable(_active.keys),
      lastDenial: reason,
    );
    return InteractionPermit._(
      activity: activity,
      granted: false,
      denialReason: reason,
      release: _release,
    );
  }

  bool _compatible(NexusActivity a, NexusActivity b) {
    if (a == b) return true;
    final pair = <NexusActivity>{a, b};
    if (pair.contains(NexusActivity.criticalModal)) return false;
    if (pair.contains(NexusActivity.alert)) {
      // An alert may cover an already-presented viewer. New interactions are
      // still rejected above while the alert permit is active.
      return pair.contains(NexusActivity.storyViewer) ||
          pair.contains(NexusActivity.browserWorkspace) ||
          pair.contains(NexusActivity.messageEditing) ||
          pair.contains(NexusActivity.scheduledMessageSheet) ||
          pair.contains(NexusActivity.attachmentSheet) ||
          pair.contains(NexusActivity.documentPasswordSheet);
    }

    if (pair.contains(NexusActivity.storyViewer)) {
      return pair.contains(NexusActivity.storyReactionPicker) ||
          pair.contains(NexusActivity.storyReply) ||
          pair.contains(NexusActivity.keyboardTransition);
    }
    if (pair.contains(NexusActivity.storyReactionPicker)) return false;
    if (pair.contains(NexusActivity.storyReply)) {
      return pair.contains(NexusActivity.keyboardTransition);
    }
    if (pair.contains(NexusActivity.messageTextSelection)) {
      return pair.contains(NexusActivity.keyboardTransition);
    }
    if (pair.contains(NexusActivity.messageSwipeReply)) return false;
    if (pair.contains(NexusActivity.messageContextMenu)) return false;
    if (pair.contains(NexusActivity.threadTransition)) return false;
    if (pair.contains(NexusActivity.quickForwardSheet) ||
        pair.contains(NexusActivity.fullForwardPreview)) {
      return pair.contains(NexusActivity.keyboardTransition);
    }
    if (pair.contains(NexusActivity.notificationSheet) ||
        pair.contains(NexusActivity.twitchFullscreenViewer)) {
      return false;
    }
    if (pair.contains(NexusActivity.scheduledMessageSheet)) return false;
    if (pair.contains(NexusActivity.documentPasswordSheet)) {
      return pair.contains(NexusActivity.browserWorkspace);
    }
    if (pair.contains(NexusActivity.browserTabSwitcher) ||
        pair.contains(NexusActivity.quickViewMenu)) {
      return pair.contains(NexusActivity.browserWorkspace);
    }
    if (pair.contains(NexusActivity.browserWorkspace)) {
      // Browser/document presentation must preserve an edit draft below it.
      return pair.contains(NexusActivity.messageEditing);
    }
    if (pair.contains(NexusActivity.attachmentSheet)) {
      // Media selection is part of message editing, not a competing flow.
      return pair.contains(NexusActivity.messageEditing);
    }
    if (pair.contains(NexusActivity.messageEditing)) {
      return pair.contains(NexusActivity.keyboardTransition);
    }
    if (pair.contains(NexusActivity.crossChatPicker)) return false;
    if (pair.contains(NexusActivity.navigationTransition)) return false;
    if (pair.contains(NexusActivity.replyNavigation)) return false;
    if (pair.contains(NexusActivity.recordingVoice) ||
        pair.contains(NexusActivity.recordingVideo)) {
      return false;
    }
    if (pair.contains(NexusActivity.storyRailInteraction)) {
      return !pair.contains(NexusActivity.keyboardTransition);
    }
    return true;
  }

  void _revokeWhere(bool Function(NexusActivity value) predicate) {
    final activities = _active.keys.where(predicate).toList(growable: false);
    for (final activity in activities) {
      _active.remove(activity)?._revoke();
    }
    if (activities.isNotEmpty) _publish();
  }

  /// Child activities are only valid while their presentation owner exists.
  /// Cascading here prevents an invisible reaction tray/tab switcher from
  /// keeping the global interaction graph locked after its viewer is closed.
  void _revokeDependents(NexusActivity parent) {
    final dependents = switch (parent) {
      NexusActivity.storyViewer => const <NexusActivity>{
        NexusActivity.storyReactionPicker,
        NexusActivity.storyReply,
      },
      NexusActivity.browserWorkspace => const <NexusActivity>{
        NexusActivity.browserTabSwitcher,
        NexusActivity.quickViewMenu,
        NexusActivity.documentPasswordSheet,
      },
      _ => const <NexusActivity>{},
    };
    for (final dependent in dependents) {
      _active.remove(dependent)?._revoke();
    }
  }

  void _revokeAll() {
    final permits = _active.values.toList(growable: false);
    _active.clear();
    for (final permit in permits) {
      permit._revoke();
    }
    _publish();
  }

  void _publish() {
    snapshot.value = NexusInteractionSnapshot(
      active: Set<NexusActivity>.unmodifiable(_active.keys),
    );
  }

  Future<T> _serialized<T>(FutureOr<T> Function() operation) {
    final completer = Completer<T>();
    _tail = _tail.catchError((Object _) {}).then<void>((_) {
      try {
        final result = operation();
        if (result is Future<T>) {
          return result.then<void>(
            completer.complete,
            onError: (Object error, StackTrace stackTrace) {
              completer.completeError(error, stackTrace);
            },
          );
        }
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
