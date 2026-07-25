import 'dart:collection';

import 'package:flutter/foundation.dart';

enum NexusRealtimeEventKind {
  oneTimeNoteAvailable,
  oneTimeNoteClaimed,
  oneTimeNotePlaybackStarted,
  oneTimeNoteConsumed,
  oneTimeNoteDeleted,
  messageReadSummaryUpdated,
  groupReadReceiptAdded,
  mediaAccessRevoked,
  messageDeleted,
  messageEdited,
}

@immutable
final class NexusVersionedRealtimeEvent {
  NexusVersionedRealtimeEvent({
    required this.eventId,
    required this.streamId,
    required this.kind,
    required this.version,
    this.payload = const <String, Object?>{},
  }) {
    if (eventId.trim().isEmpty) throw ArgumentError.value(eventId, 'eventId');
    if (streamId.trim().isEmpty) {
      throw ArgumentError.value(streamId, 'streamId');
    }
    if (version <= 0) throw ArgumentError.value(version, 'version');
  }

  final String eventId;
  final String streamId;
  final NexusRealtimeEventKind kind;
  final int version;
  final Map<String, Object?> payload;
}

enum NexusEventApplyResult { applied, duplicate, stale }

/// Bounded idempotency/version gate shared by WebSocket feature adapters.
///
/// Effects (Dust Snap, viewer close, row insertion) are invoked only after an
/// [applied] result, so replayed or out-of-order events cannot animate twice.
final class NexusVersionedEventProcessor {
  NexusVersionedEventProcessor({this.maximumRememberedEventIds = 4096}) {
    if (maximumRememberedEventIds <= 0) {
      throw ArgumentError.value(
        maximumRememberedEventIds,
        'maximumRememberedEventIds',
      );
    }
  }

  final int maximumRememberedEventIds;
  final Map<String, int> _versions = <String, int>{};
  final LinkedHashSet<String> _eventIds = LinkedHashSet<String>();

  int versionFor(String streamId) => _versions[streamId] ?? 0;

  NexusEventApplyResult accept(NexusVersionedRealtimeEvent event) {
    if (_eventIds.contains(event.eventId)) {
      return NexusEventApplyResult.duplicate;
    }
    final current = _versions[event.streamId] ?? 0;
    if (event.version <= current) {
      _remember(event.eventId);
      return NexusEventApplyResult.stale;
    }
    _versions[event.streamId] = event.version;
    _remember(event.eventId);
    return NexusEventApplyResult.applied;
  }

  void clearStream(String streamId) => _versions.remove(streamId);

  void clear() {
    _versions.clear();
    _eventIds.clear();
  }

  void _remember(String id) {
    _eventIds.add(id);
    while (_eventIds.length > maximumRememberedEventIds) {
      _eventIds.remove(_eventIds.first);
    }
  }
}
