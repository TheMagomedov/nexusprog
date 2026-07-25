import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/one_time_recorded_note_models.dart';

@immutable
final class OneTimeNoteDeletionEvent {
  OneTimeNoteDeletionEvent({
    required this.messageId,
    required this.state,
    required this.version,
  }) {
    if (messageId.trim().isEmpty) {
      throw ArgumentError.value(messageId, 'messageId');
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
    if (state != OneTimeNoteState.consumed &&
        state != OneTimeNoteState.deleting &&
        state != OneTimeNoteState.deleted &&
        state != OneTimeNoteState.revoked) {
      throw ArgumentError.value(state, 'state', 'Not a deletion event');
    }
  }

  final String messageId;
  final OneTimeNoteState state;
  final int version;
}

enum OneTimeDeletionDisposition { applied, confirmationOnly, duplicate, stale }

typedef OneTimeDeletionStep = Future<void> Function(String messageId);

/// Owns visual deletion so generic message deletion cannot start a second
/// effect. Events are serialized per message and versions are monotonic.
final class OneTimeNoteDeletionCoordinator {
  OneTimeNoteDeletionCoordinator({
    required OneTimeDeletionStep stopPlayback,
    required OneTimeDeletionStep releaseResources,
    required OneTimeDeletionStep runCompactDissolve,
    required OneTimeDeletionStep removeFromStore,
  }) : _stopPlayback = stopPlayback,
       _releaseResources = releaseResources,
       _runCompactDissolve = runCompactDissolve,
       _removeFromStore = removeFromStore;

  final OneTimeDeletionStep _stopPlayback;
  final OneTimeDeletionStep _releaseResources;
  final OneTimeDeletionStep _runCompactDissolve;
  final OneTimeDeletionStep _removeFromStore;

  final Map<String, Future<void>> _chains = <String, Future<void>>{};
  final Map<String, int> _versions = <String, int>{};
  final Set<String> _playbackStopped = <String>{};
  final Set<String> _resourcesReleased = <String>{};
  final Set<String> _dissolved = <String>{};
  final Set<String> _removed = <String>{};
  final Set<String> _deletedConfirmed = <String>{};

  Future<OneTimeDeletionDisposition> process(OneTimeNoteDeletionEvent event) {
    final result = Completer<OneTimeDeletionDisposition>();
    final previous = _chains[event.messageId] ?? Future<void>.value();
    final next = previous.catchError((Object _) {}).then((_) async {
      try {
        result.complete(await _apply(event));
      } on Object catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    late final Future<void> tracked;
    tracked = next.whenComplete(() {
      if (identical(_chains[event.messageId], tracked)) {
        _chains.remove(event.messageId);
      }
    });
    _chains[event.messageId] = tracked;
    return result.future;
  }

  Future<OneTimeDeletionDisposition> _apply(
    OneTimeNoteDeletionEvent event,
  ) async {
    final currentVersion = _versions[event.messageId];
    if (currentVersion != null) {
      if (event.version < currentVersion) {
        return OneTimeDeletionDisposition.stale;
      }
      if (event.version == currentVersion) {
        if ((event.state == OneTimeNoteState.deleted ||
                event.state == OneTimeNoteState.revoked) &&
            !_deletedConfirmed.contains(event.messageId)) {
          _deletedConfirmed.add(event.messageId);
          return OneTimeDeletionDisposition.confirmationOnly;
        }
        return OneTimeDeletionDisposition.duplicate;
      }
    }

    final alreadyRemoved = _removed.contains(event.messageId);
    if (!_playbackStopped.contains(event.messageId)) {
      await _stopPlayback(event.messageId);
      _playbackStopped.add(event.messageId);
    }
    if (!_resourcesReleased.contains(event.messageId)) {
      await _releaseResources(event.messageId);
      _resourcesReleased.add(event.messageId);
    }
    if (!_dissolved.contains(event.messageId)) {
      await _runCompactDissolve(event.messageId);
      _dissolved.add(event.messageId);
    }
    if (!alreadyRemoved) {
      await _removeFromStore(event.messageId);
      _removed.add(event.messageId);
    }
    if (event.state == OneTimeNoteState.deleted ||
        event.state == OneTimeNoteState.revoked) {
      _deletedConfirmed.add(event.messageId);
    }
    _versions[event.messageId] = event.version;
    return alreadyRemoved
        ? OneTimeDeletionDisposition.confirmationOnly
        : OneTimeDeletionDisposition.applied;
  }

  int? lastVersion(String messageId) => _versions[messageId];
  bool wasRemoved(String messageId) => _removed.contains(messageId);
  bool deletionConfirmed(String messageId) =>
      _deletedConfirmed.contains(messageId);

  void forget(String messageId) {
    _versions.remove(messageId);
    _playbackStopped.remove(messageId);
    _resourcesReleased.remove(messageId);
    _dissolved.remove(messageId);
    _removed.remove(messageId);
    _deletedConfirmed.remove(messageId);
  }
}
