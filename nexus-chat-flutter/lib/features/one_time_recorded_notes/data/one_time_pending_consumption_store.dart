import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../ephemeral_media/application/ephemeral_crash_recovery.dart';
import '../domain/one_time_recorded_note_models.dart';
import 'one_time_recorded_note_service.dart';

@immutable
final class PendingOneTimeConsumption {
  PendingOneTimeConsumption({
    required this.messageId,
    required this.leaseId,
    required this.reason,
    required this.idempotencyKey,
    required this.updatedAt,
    this.lastKnownVersion,
  }) {
    if (messageId.trim().isEmpty || leaseId.trim().isEmpty) {
      throw ArgumentError('Message and lease identifiers are required');
    }
    if (idempotencyKey.trim().length < 12) {
      throw ArgumentError.value(idempotencyKey, 'idempotencyKey');
    }
    if (lastKnownVersion != null && lastKnownVersion! <= 0) {
      throw ArgumentError.value(lastKnownVersion, 'lastKnownVersion');
    }
  }

  factory PendingOneTimeConsumption.fromJson(Object? value) {
    if (value is! Map) {
      throw const OneTimeNoteProtocolException('invalid_pending_consumption');
    }
    final json = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw const OneTimeNoteProtocolException('invalid_pending_consumption');
      }
      json[entry.key as String] = entry.value;
    }
    final messageId = json['message_id'];
    final leaseId = json['lease_id'];
    final idempotencyKey = json['idempotency_key'];
    final updatedAtValue = json['updated_at'];
    final updatedAt = updatedAtValue is String
        ? DateTime.tryParse(updatedAtValue)
        : null;
    final version = json['last_known_version'];
    if (messageId is! String ||
        leaseId is! String ||
        idempotencyKey is! String ||
        updatedAt == null ||
        (version != null && (version is! int || version <= 0))) {
      throw const OneTimeNoteProtocolException('invalid_pending_consumption');
    }
    return PendingOneTimeConsumption(
      messageId: messageId,
      leaseId: leaseId,
      reason: OneTimeConsumptionReason.fromWire(json['reason']),
      idempotencyKey: idempotencyKey,
      updatedAt: updatedAt.toUtc(),
      lastKnownVersion: version as int?,
    );
  }

  final String messageId;
  final String leaseId;
  final OneTimeConsumptionReason reason;
  final String idempotencyKey;
  final DateTime updatedAt;
  final int? lastKnownVersion;

  Map<String, Object?> toJson() => <String, Object?>{
    'message_id': messageId,
    'lease_id': leaseId,
    'reason': reason.wireName,
    'idempotency_key': idempotencyKey,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'last_known_version': ?lastKnownVersion,
  };
}

abstract interface class OneTimePendingConsumptionSink {
  Future<List<PendingOneTimeConsumption>> loadAll();
  Future<void> upsert(PendingOneTimeConsumption pending);
  Future<void> remove(String messageId);
}

/// Account-scoped durable metadata queue. It deliberately persists no URL,
/// wrapped key, waveform, thumbnail, duration or protected file identifier.
final class JsonOneTimePendingConsumptionSink
    implements OneTimePendingConsumptionSink {
  JsonOneTimePendingConsumptionSink({
    required EphemeralRecoveryJournalStorage storage,
    required String accountScope,
  }) : _storage = storage,
       _key = 'one_time_note_consume_v1_${_safeScope(accountScope)}';

  final EphemeralRecoveryJournalStorage _storage;
  final String _key;
  Future<void> _writes = Future<void>.value();

  @override
  Future<List<PendingOneTimeConsumption>> loadAll() async {
    await _writes;
    return _loadNow();
  }

  @override
  Future<void> upsert(PendingOneTimeConsumption pending) => _serialize(
    () async {
      final values = await _loadNow();
      final index = values.indexWhere(
        (candidate) => candidate.messageId == pending.messageId,
      );
      if (index == -1) {
        values.add(pending);
      } else {
        values[index] = pending;
      }
      await _storage.write(
        _key,
        jsonEncode(values.map((item) => item.toJson()).toList(growable: false)),
      );
    },
  );

  @override
  Future<void> remove(String messageId) => _serialize(() async {
    final values = await _loadNow();
    values.removeWhere((candidate) => candidate.messageId == messageId);
    if (values.isEmpty) {
      await _storage.delete(_key);
    } else {
      await _storage.write(
        _key,
        jsonEncode(values.map((item) => item.toJson()).toList(growable: false)),
      );
    }
  });

  Future<List<PendingOneTimeConsumption>> _loadNow() async {
    final raw = await _storage.read(_key);
    if (raw == null || raw.isEmpty) return <PendingOneTimeConsumption>[];
    try {
      final value = jsonDecode(raw);
      if (value is! List) {
        throw const OneTimeNoteProtocolException(
          'invalid_pending_consumption_queue',
        );
      }
      return value.map(PendingOneTimeConsumption.fromJson).toList();
    } on OneTimeNoteProtocolException {
      rethrow;
    } on Object {
      throw const OneTimeNoteProtocolException(
        'invalid_pending_consumption_queue',
      );
    }
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.catchError((Object _) {});
    return next;
  }
}

@immutable
final class OneTimeConsumptionRecoveryReport {
  const OneTimeConsumptionRecoveryReport({
    required this.completedMessageIds,
    required this.pendingMessageIds,
  });

  final List<String> completedMessageIds;
  final List<String> pendingMessageIds;
}

final class OneTimePendingConsumptionRunner {
  const OneTimePendingConsumptionRunner({
    required OneTimePendingConsumptionSink sink,
    required OneTimeRecordedNoteService service,
  }) : _sink = sink,
       _service = service;

  final OneTimePendingConsumptionSink _sink;
  final OneTimeRecordedNoteService _service;

  Future<OneTimeConsumptionRecoveryReport> flush() async {
    final completed = <String>[];
    final pending = <String>[];
    for (final record in await _sink.loadAll()) {
      try {
        await _service.consume(
          messageId: record.messageId,
          leaseId: record.leaseId,
          reason: record.reason,
          idempotencyKey: record.idempotencyKey,
          lastKnownVersion: record.lastKnownVersion,
        );
        await _sink.remove(record.messageId);
        completed.add(record.messageId);
      } on OneTimeNoteProtocolException catch (error) {
        if (error.code == 'already_consumed' || error.code == 'not_found') {
          await _sink.remove(record.messageId);
          completed.add(record.messageId);
        } else {
          pending.add(record.messageId);
        }
      } on Object {
        pending.add(record.messageId);
      }
    }
    return OneTimeConsumptionRecoveryReport(
      completedMessageIds: List<String>.unmodifiable(completed),
      pendingMessageIds: List<String>.unmodifiable(pending),
    );
  }
}

String _safeScope(String value) {
  if (value.trim().isEmpty || value.contains('\u0000')) {
    throw ArgumentError.value(value, 'accountScope');
  }
  return base64UrlEncode(utf8.encode(value)).replaceAll('=', '');
}
