import 'package:flutter/foundation.dart';

import '../application/one_time_note_deletion_coordinator.dart';
import '../domain/one_time_recorded_note_models.dart';

enum OneTimeNoteRealtimeEventType {
  available('one_time_note_available'),
  claimed('one_time_note_claimed'),
  playbackStarted('one_time_note_playback_started'),
  consumed('one_time_note_consumed'),
  deleted('one_time_note_deleted'),
  accessRevoked('media_access_revoked');

  const OneTimeNoteRealtimeEventType(this.wireName);
  final String wireName;

  static OneTimeNoteRealtimeEventType? tryFromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wireName == value) return candidate;
    }
    return null;
  }
}

@immutable
final class OneTimeNoteRealtimeEvent {
  OneTimeNoteRealtimeEvent({
    required this.type,
    required this.messageId,
    required this.version,
    this.message,
  }) {
    if (messageId.trim().isEmpty || version <= 0) {
      throw ArgumentError('Invalid one-time realtime event');
    }
    if (message != null &&
        (message!.id != messageId || message!.version != version)) {
      throw ArgumentError('Realtime payload identity mismatch');
    }
  }

  final OneTimeNoteRealtimeEventType type;
  final String messageId;
  final int version;
  final OneTimeRecordedNoteMessage? message;

  OneTimeNoteDeletionEvent? get deletionEvent {
    final state = switch (type) {
      OneTimeNoteRealtimeEventType.consumed => OneTimeNoteState.consumed,
      OneTimeNoteRealtimeEventType.deleted => OneTimeNoteState.deleted,
      OneTimeNoteRealtimeEventType.accessRevoked => OneTimeNoteState.revoked,
      _ => null,
    };
    return state == null
        ? null
        : OneTimeNoteDeletionEvent(
            messageId: messageId,
            state: state,
            version: version,
          );
  }
}

/// Fail-closed parser used at the existing Message/ChatScreen boundary.
final class OneTimeRecordedNoteBoundary {
  const OneTimeRecordedNoteBoundary._();

  static OneTimeRecordedNoteMessage? parseMessage(Object? envelope) {
    final json = _stringMapOrNull(envelope);
    if (json == null) return null;
    final nested =
        json['one_time_recorded_note'] ??
        json['oneTimeRecordedNote'] ??
        _stringMapOrNull(json['content'])?['one_time_recorded_note'];
    final candidate =
        nested ??
        (json.containsKey('encrypted_asset') && json.containsKey('kind')
            ? json
            : null);
    if (candidate == null) return null;
    return OneTimeRecordedNoteMessage.fromJson(candidate);
  }

  static OneTimeNoteRealtimeEvent? parseRealtimeEvent(Object? envelope) {
    final json = _stringMapOrNull(envelope);
    if (json == null) return null;
    final type = OneTimeNoteRealtimeEventType.tryFromWire(
      json['event'] ?? json['type'],
    );
    if (type == null) return null;
    final data = _stringMapOrNull(json['data']);
    final message = parseMessage(data?['message'] ?? data ?? json);
    final messageId =
        message?.id ??
        _nonEmptyString(
          data?['message_id'] ?? json['message_id'] ?? json['messageId'],
        );
    final version =
        message?.version ?? _positiveInt(data?['version'] ?? json['version']);
    if (messageId == null || version == null) {
      throw const OneTimeNoteProtocolException('invalid_realtime_event');
    }
    return OneTimeNoteRealtimeEvent(
      type: type,
      messageId: messageId,
      version: version,
      message: message,
    );
  }
}

Map<String, Object?>? _stringMapOrNull(Object? value) {
  if (value is! Map) return null;
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) return null;
    result[entry.key as String] = entry.value;
  }
  return result;
}

String? _nonEmptyString(Object? value) =>
    value is String && value.trim().isNotEmpty && !value.contains('\u0000')
    ? value
    : null;

int? _positiveInt(Object? value) => value is int && value > 0 ? value : null;
