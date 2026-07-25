import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/ephemeral_media_services.dart';

enum EphemeralRecoveryPhase {
  leaseIssued('lease_issued'),
  mediaPrepared('media_prepared'),
  viewing('viewing'),
  pendingConsume('pending_consume');

  const EphemeralRecoveryPhase(this.wireName);
  final String wireName;

  static EphemeralRecoveryPhase fromWire(Object? value) {
    for (final phase in values) {
      if (phase.wireName == value) return phase;
    }
    throw const EphemeralRecoveryException('invalid_phase');
  }
}

@immutable
final class EphemeralRecoveryRecord {
  EphemeralRecoveryRecord({
    required this.messageId,
    required this.leaseId,
    required this.phase,
    required this.consumeIdempotencyKey,
    required this.updatedAt,
  }) {
    if (messageId.trim().isEmpty || leaseId.trim().isEmpty) {
      throw ArgumentError('Message and lease identifiers are required');
    }
    if (consumeIdempotencyKey.trim().isEmpty) {
      throw ArgumentError('A stable consume idempotency key is required');
    }
  }

  factory EphemeralRecoveryRecord.fromJson(Object? value) {
    if (value is! Map) {
      throw const EphemeralRecoveryException('invalid_record');
    }
    final json = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw const EphemeralRecoveryException('invalid_record');
      }
      json[entry.key as String] = entry.value;
    }
    final messageId = json['message_id'];
    final leaseId = json['lease_id'];
    final idempotencyKey = json['consume_idempotency_key'];
    final updatedAtText = json['updated_at'];
    final updatedAt = updatedAtText is String
        ? DateTime.tryParse(updatedAtText)
        : null;
    if (messageId is! String ||
        messageId.trim().isEmpty ||
        leaseId is! String ||
        leaseId.trim().isEmpty ||
        idempotencyKey is! String ||
        idempotencyKey.trim().isEmpty ||
        updatedAt == null) {
      throw const EphemeralRecoveryException('invalid_record');
    }
    return EphemeralRecoveryRecord(
      messageId: messageId,
      leaseId: leaseId,
      phase: EphemeralRecoveryPhase.fromWire(json['phase']),
      consumeIdempotencyKey: idempotencyKey,
      updatedAt: updatedAt.toUtc(),
    );
  }

  final String messageId;
  final String leaseId;
  final EphemeralRecoveryPhase phase;
  final String consumeIdempotencyKey;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'message_id': messageId,
    'lease_id': leaseId,
    'phase': phase.wireName,
    'consume_idempotency_key': consumeIdempotencyKey,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  EphemeralRecoveryRecord copyWith({
    EphemeralRecoveryPhase? phase,
    DateTime? updatedAt,
  }) => EphemeralRecoveryRecord(
    messageId: messageId,
    leaseId: leaseId,
    phase: phase ?? this.phase,
    consumeIdempotencyKey: consumeIdempotencyKey,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

abstract interface class EphemeralCrashRecoveryJournal {
  Future<List<EphemeralRecoveryRecord>> loadAll();
  Future<void> upsert(EphemeralRecoveryRecord record);
  Future<void> remove(String messageId);
}

/// Minimal encrypted key-value driver. The host app may back it with Keychain,
/// encrypted preferences, or another account-scoped secure store.
abstract interface class EphemeralRecoveryJournalStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Stores only lease identifiers and retry metadata. URLs, wrapped keys,
/// captions and filesystem paths are never journaled.
final class JsonEphemeralCrashRecoveryJournal
    implements EphemeralCrashRecoveryJournal {
  JsonEphemeralCrashRecoveryJournal({
    required EphemeralRecoveryJournalStorage storage,
    required String accountScope,
  }) : _storage = storage,
       _key = 'ephemeral_recovery_v1_${_safeScope(accountScope)}';

  final EphemeralRecoveryJournalStorage _storage;
  final String _key;
  Future<void> _writes = Future<void>.value();

  @override
  Future<List<EphemeralRecoveryRecord>> loadAll() async {
    await _writes;
    final raw = await _storage.read(_key);
    if (raw == null || raw.isEmpty) return const <EphemeralRecoveryRecord>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const EphemeralRecoveryException('invalid_journal');
      }
      return decoded
          .map(EphemeralRecoveryRecord.fromJson)
          .toList(growable: false);
    } on EphemeralRecoveryException {
      rethrow;
    } on Object {
      throw const EphemeralRecoveryException('invalid_journal');
    }
  }

  @override
  Future<void> upsert(EphemeralRecoveryRecord record) => _serialize(() async {
    final records = await _loadWithoutWaiting();
    final index = records.indexWhere(
      (candidate) => candidate.messageId == record.messageId,
    );
    if (index == -1) {
      records.add(record);
    } else {
      records[index] = record;
    }
    await _storage.write(
      _key,
      jsonEncode(records.map((item) => item.toJson()).toList(growable: false)),
    );
  });

  @override
  Future<void> remove(String messageId) => _serialize(() async {
    final records = await _loadWithoutWaiting();
    records.removeWhere((record) => record.messageId == messageId);
    if (records.isEmpty) {
      await _storage.delete(_key);
    } else {
      await _storage.write(
        _key,
        jsonEncode(
          records.map((item) => item.toJson()).toList(growable: false),
        ),
      );
    }
  });

  Future<List<EphemeralRecoveryRecord>> _loadWithoutWaiting() async {
    final raw = await _storage.read(_key);
    if (raw == null || raw.isEmpty) return <EphemeralRecoveryRecord>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const EphemeralRecoveryException('invalid_journal');
      }
      return decoded.map(EphemeralRecoveryRecord.fromJson).toList();
    } on EphemeralRecoveryException {
      rethrow;
    } on Object {
      throw const EphemeralRecoveryException('invalid_journal');
    }
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.catchError((Object _) {});
    return next;
  }
}

@immutable
final class EphemeralRecoveryReport {
  const EphemeralRecoveryReport({
    required this.recoveredMessageIds,
    required this.pendingMessageIds,
  });

  final List<String> recoveredMessageIds;
  final List<String> pendingMessageIds;
}

final class EphemeralCrashRecoveryRunner {
  const EphemeralCrashRecoveryRunner({
    required EphemeralCrashRecoveryJournal journal,
    required EphemeralMediaLeaseService leaseService,
  }) : _journal = journal,
       _leaseService = leaseService;

  final EphemeralCrashRecoveryJournal _journal;
  final EphemeralMediaLeaseService _leaseService;

  Future<EphemeralRecoveryReport> recover() async {
    final records = await _journal.loadAll();
    final recovered = <String>[];
    final pending = <String>[];
    for (final record in records) {
      try {
        await _leaseService.markConsumed(
          messageId: record.messageId,
          leaseId: record.leaseId,
          reason: EphemeralConsumeReason.crashRecovery,
          idempotencyKey: record.consumeIdempotencyKey,
        );
        await _journal.remove(record.messageId);
        recovered.add(record.messageId);
      } on Object {
        // Fail closed locally but preserve the stable retry operation. The
        // caller may retry recovery when connectivity returns.
        pending.add(record.messageId);
      }
    }
    return EphemeralRecoveryReport(
      recoveredMessageIds: List<String>.unmodifiable(recovered),
      pendingMessageIds: List<String>.unmodifiable(pending),
    );
  }
}

final class EphemeralRecoveryException implements Exception {
  const EphemeralRecoveryException(this.code);
  final String code;

  @override
  String toString() => 'EphemeralRecoveryException: $code';
}

String _safeScope(String value) {
  final trimmed = value.trim();
  if (!RegExp(r'^[A-Za-z0-9._\-]{1,128}$').hasMatch(trimmed)) {
    throw ArgumentError.value(value, 'accountScope');
  }
  return trimmed;
}
