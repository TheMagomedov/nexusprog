import 'dart:async';
import 'dart:collection';

import '../data/scheduled_message_repository.dart';
import '../domain/scheduled_message_models.dart';

enum ScheduledWebSocketEventDisposition {
  applied,
  occurrenceObserved,
  duplicate,
  ignored,
  malformed,
  failed,
  disposed,
}

enum ScheduledOccurrenceEventKind { sent, failed }

/// A backend occurrence receipt, not a chat [Message].
///
/// Consumers may use this signal to refresh schedule UI or navigate to the
/// canonical message later delivered by the normal chat event pipeline. The
/// scheduling layer deliberately never constructs or inserts a message.
final class ScheduledOccurrenceSignal {
  const ScheduledOccurrenceSignal({
    required this.eventId,
    required this.kind,
    required this.scheduleId,
    required this.sequence,
    this.chatId,
    this.messageId,
    this.occurredAt,
    this.failureCode,
  });

  final String eventId;
  final ScheduledOccurrenceEventKind kind;
  final String scheduleId;
  final int sequence;
  final String? chatId;
  final String? messageId;
  final DateTime? occurredAt;
  final String? failureCode;
}

final class ScheduledWebSocketEventResult {
  const ScheduledWebSocketEventResult(
    this.disposition, {
    this.eventKey,
    this.occurrence,
    this.error,
  });

  final ScheduledWebSocketEventDisposition disposition;
  final String? eventKey;
  final ScheduledOccurrenceSignal? occurrence;
  final Object? error;
}

typedef ScheduledEventReadiness = Future<void> Function();

/// Account-scoped, serialized and idempotent WebSocket reducer.
///
/// Full schedule events are projected into [ScheduledMessageRepository] by
/// server version. Occurrence events only emit [occurrences]; the canonical
/// chat `message` event remains the sole path that can insert a message.
final class ScheduledMessageWebSocketEventProcessor {
  ScheduledMessageWebSocketEventProcessor({
    required this.repository,
    this.maximumEventIds = 2048,
    ScheduledEventReadiness? beforeProcessing,
  }) : assert(maximumEventIds > 0),
       _beforeProcessing = beforeProcessing;

  final ScheduledMessageRepository repository;
  final int maximumEventIds;
  final ScheduledEventReadiness? _beforeProcessing;
  final LinkedHashSet<String> _processedEventKeys = LinkedHashSet<String>();
  final StreamController<ScheduledOccurrenceSignal> _occurrences =
      StreamController<ScheduledOccurrenceSignal>.broadcast(sync: true);

  Future<void> _tail = Future<void>.value();
  Future<void>? _closeFuture;
  bool _accepting = true;
  bool _closed = false;

  Stream<ScheduledOccurrenceSignal> get occurrences => _occurrences.stream;

  Future<void> get idle => _tail;

  Future<ScheduledWebSocketEventResult> process(Map<String, dynamic> envelope) {
    if (!_accepting || _closed) {
      return Future<ScheduledWebSocketEventResult>.value(
        const ScheduledWebSocketEventResult(
          ScheduledWebSocketEventDisposition.disposed,
        ),
      );
    }
    final completer = Completer<ScheduledWebSocketEventResult>();
    _tail = _tail.then((_) async {
      if (!_accepting || _closed) {
        completer.complete(
          const ScheduledWebSocketEventResult(
            ScheduledWebSocketEventDisposition.disposed,
          ),
        );
        return;
      }
      try {
        await _beforeProcessing?.call();
        if (!_accepting || _closed) {
          completer.complete(
            const ScheduledWebSocketEventResult(
              ScheduledWebSocketEventDisposition.disposed,
            ),
          );
          return;
        }
        completer.complete(await _apply(envelope));
      } on Object catch (error) {
        // WebSocket listeners must remain alive when persistence is
        // temporarily unavailable. The event key is remembered only after a
        // successful projection, so the server may safely retry it.
        completer.complete(
          ScheduledWebSocketEventResult(
            ScheduledWebSocketEventDisposition.failed,
            error: error,
          ),
        );
      }
    });
    return completer.future;
  }

  Future<ScheduledWebSocketEventResult> _apply(
    Map<String, dynamic> envelope,
  ) async {
    final root = _objectMap(envelope);
    final data = _nullableMap(root['data']);
    final eventName =
        _string(root, const <String>['event', 'type']) ??
        _string(data, const <String>['event', 'type']);
    if (eventName == null) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.malformed,
      );
    }

    switch (eventName) {
      case 'scheduled_message_created':
      case 'scheduled_message_updated':
      case 'scheduled_message_paused':
      case 'scheduled_message_resumed':
      case 'scheduled_message_completed':
      case 'scheduled_message_failed':
        return _applyUpsert(root, data);
      case 'scheduled_message_deleted':
      case 'scheduled_message_cancelled':
        return _applyDelete(root, data);
      case 'scheduled_occurrence_sent':
        return _applyOccurrence(root, data, ScheduledOccurrenceEventKind.sent);
      case 'scheduled_occurrence_failed':
        return _applyOccurrence(
          root,
          data,
          ScheduledOccurrenceEventKind.failed,
        );
      default:
        return const ScheduledWebSocketEventResult(
          ScheduledWebSocketEventDisposition.ignored,
        );
    }
  }

  Future<ScheduledWebSocketEventResult> _applyUpsert(
    Map<String, Object?> root,
    Map<String, Object?>? data,
  ) async {
    final payload = _scheduledMessagePayload(root, data);
    if (payload == null) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.malformed,
      );
    }
    late final ScheduledMessage message;
    try {
      message = ScheduledMessage.fromJson(payload);
    } on Object {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.malformed,
      );
    }
    if (message.ownerId != repository.ownerId) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.ignored,
      );
    }
    final key =
        _explicitEventKey(root, data) ??
        'schedule:${message.id}:${message.version}';
    if (_processedEventKeys.contains(key)) {
      return ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.duplicate,
        eventKey: key,
      );
    }
    await repository.applyRemoteUpsert(message);
    _remember(key);
    return ScheduledWebSocketEventResult(
      ScheduledWebSocketEventDisposition.applied,
      eventKey: key,
    );
  }

  Future<ScheduledWebSocketEventResult> _applyDelete(
    Map<String, Object?> root,
    Map<String, Object?>? data,
  ) async {
    final payload = data ?? root;
    final ownerId = _string(payload, const <String>['owner_id', 'ownerId']);
    if (ownerId != null && ownerId != repository.ownerId) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.ignored,
      );
    }
    final scheduleId = _string(payload, const <String>[
      'schedule_id',
      'scheduleId',
      'id',
    ]);
    final version = _integer(payload, const <String>[
      'version',
      'schedule_version',
      'scheduleVersion',
    ]);
    if (scheduleId == null || version == null || version < 0) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.malformed,
      );
    }
    if (ownerId == null && !_repositoryContains(scheduleId)) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.ignored,
      );
    }
    final key =
        _explicitEventKey(root, data) ?? 'schedule-delete:$scheduleId:$version';
    if (_processedEventKeys.contains(key)) {
      return ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.duplicate,
        eventKey: key,
      );
    }
    await repository.applyRemoteDelete(scheduleId, version: version);
    _remember(key);
    return ScheduledWebSocketEventResult(
      ScheduledWebSocketEventDisposition.applied,
      eventKey: key,
    );
  }

  Future<ScheduledWebSocketEventResult> _applyOccurrence(
    Map<String, Object?> root,
    Map<String, Object?>? data,
    ScheduledOccurrenceEventKind kind,
  ) async {
    final payload = data ?? root;
    final ownerId = _string(payload, const <String>['owner_id', 'ownerId']);
    if (ownerId != null && ownerId != repository.ownerId) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.ignored,
      );
    }
    final scheduleId = _string(payload, const <String>[
      'schedule_id',
      'scheduleId',
    ]);
    final sequence = _integer(payload, const <String>[
      'occurrence_sequence',
      'occurrenceSequence',
      'sequence',
    ]);
    if (scheduleId == null || sequence == null || sequence < 0) {
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.malformed,
      );
    }
    if (ownerId == null && !_repositoryContains(scheduleId)) {
      // An account-less occurrence for an unknown schedule could belong to a
      // concurrently switching account. Fail closed instead of exposing its
      // canonical message id through the occurrence stream.
      return const ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.ignored,
      );
    }
    final key =
        _explicitEventKey(root, data) ??
        'occurrence:${kind.name}:$scheduleId:$sequence';
    if (_processedEventKeys.contains(key)) {
      return ScheduledWebSocketEventResult(
        ScheduledWebSocketEventDisposition.duplicate,
        eventKey: key,
      );
    }

    final embedded = _scheduledMessagePayload(root, data);
    if (embedded != null) {
      try {
        final message = ScheduledMessage.fromJson(embedded);
        if (message.ownerId == repository.ownerId) {
          await repository.applyRemoteUpsert(message);
        }
      } on Object {
        // The occurrence receipt remains useful even when an optional embedded
        // schedule projection was produced by a newer backend schema.
      }
    }

    final explicitId =
        _string(root, const <String>['event_id', 'eventId']) ??
        _string(data, const <String>['event_id', 'eventId']);
    final signal = ScheduledOccurrenceSignal(
      eventId: explicitId ?? key,
      kind: kind,
      scheduleId: scheduleId,
      sequence: sequence,
      chatId: _string(payload, const <String>['chat_id', 'chatId']),
      messageId: _string(payload, const <String>['message_id', 'messageId']),
      occurredAt: _date(payload, const <String>[
        'sent_at',
        'failed_at',
        'occurred_at',
        'occurredAt',
      ]),
      failureCode: _string(payload, const <String>[
        'failure_code',
        'failureCode',
        'error_code',
        'errorCode',
      ]),
    );
    _remember(key);
    if (!_closed) _occurrences.add(signal);
    return ScheduledWebSocketEventResult(
      ScheduledWebSocketEventDisposition.occurrenceObserved,
      eventKey: key,
      occurrence: signal,
    );
  }

  Map<String, Object?>? _scheduledMessagePayload(
    Map<String, Object?> root,
    Map<String, Object?>? data,
  ) {
    final candidates = <Map<String, Object?>?>[
      _nullableMap(data?['scheduled_message']),
      _nullableMap(data?['scheduledMessage']),
      _nullableMap(data?['schedule']),
      data,
      _nullableMap(root['scheduled_message']),
      _nullableMap(root['scheduledMessage']),
      _nullableMap(root['schedule']),
      _nullableMap(root['message']),
      root,
    ];
    for (final candidate in candidates) {
      if (_looksLikeScheduledMessage(candidate)) return candidate;
    }
    return null;
  }

  bool _looksLikeScheduledMessage(Map<String, Object?>? value) =>
      value != null &&
      value['id'] != null &&
      (value['owner_id'] != null || value['ownerId'] != null) &&
      (value['action_type'] != null || value['actionType'] != null) &&
      value['content'] is Map &&
      value['schedule'] is Map;

  String? _explicitEventKey(
    Map<String, Object?> root,
    Map<String, Object?>? data,
  ) {
    final id =
        _string(root, const <String>['event_id', 'eventId']) ??
        _string(data, const <String>['event_id', 'eventId']);
    return id == null ? null : 'event:$id';
  }

  void _remember(String key) {
    _processedEventKeys.add(key);
    while (_processedEventKeys.length > maximumEventIds) {
      _processedEventKeys.remove(_processedEventKeys.first);
    }
  }

  bool _repositoryContains(String scheduleId) =>
      repository.messages.any((message) => message.id == scheduleId);

  Future<void> close() {
    final existing = _closeFuture;
    if (existing != null) return existing;
    _accepting = false;
    final future = () async {
      await _tail;
      if (_closed) return;
      _closed = true;
      await _occurrences.close();
      _processedEventKeys.clear();
    }();
    _closeFuture = future;
    return future;
  }
}

Map<String, Object?> _objectMap(Map<dynamic, dynamic> value) =>
    <String, Object?>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };

Map<String, Object?>? _nullableMap(Object? value) => value is Map
    ? <String, Object?>{
        for (final entry in value.entries) entry.key.toString(): entry.value,
      }
    : null;

String? _string(Map<String, Object?>? value, List<String> keys) {
  if (value == null) return null;
  for (final key in keys) {
    final text = value[key]?.toString().trim();
    if (text != null && text.isNotEmpty && text != 'null') return text;
  }
  return null;
}

int? _integer(Map<String, Object?>? value, List<String> keys) {
  if (value == null) return null;
  for (final key in keys) {
    final raw = value[key];
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final parsed = int.tryParse(raw);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

DateTime? _date(Map<String, Object?>? value, List<String> keys) {
  final text = _string(value, keys);
  return text == null ? null : DateTime.tryParse(text)?.toUtc();
}
