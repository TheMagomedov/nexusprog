import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../ephemeral_media/application/ephemeral_crash_recovery.dart';

enum OneTimeSendRecoveryPhase {
  preparing('preparing'),
  encrypted('encrypted'),
  committed('committed');

  const OneTimeSendRecoveryPhase(this.wireName);
  final String wireName;

  static OneTimeSendRecoveryPhase fromWire(Object? value) {
    for (final phase in values) {
      if (phase.wireName == value) return phase;
    }
    throw const OneTimeSendRecoveryException('invalid_phase');
  }
}

/// Metadata-only marker for a sender transaction that may own plaintext,
/// ciphertext or a native content key after an abnormal process exit.
///
/// Paths, opaque file handles, wrapped/raw keys, upload URLs and media
/// metadata are deliberately excluded. The account scope lives in the
/// journal key rather than each record.
@immutable
final class PendingOneTimeSendCleanup {
  PendingOneTimeSendCleanup({
    required this.draftId,
    required this.chatId,
    required this.phase,
    required this.updatedAt,
  }) {
    _validateIdentifier(draftId, 'draftId');
    _validateIdentifier(chatId, 'chatId');
  }

  factory PendingOneTimeSendCleanup.fromJson(Object? value) {
    if (value is! Map) {
      throw const OneTimeSendRecoveryException('invalid_record');
    }
    final json = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw const OneTimeSendRecoveryException('invalid_record');
      }
      json[entry.key as String] = entry.value;
    }
    final draftId = json['draft_id'];
    final chatId = json['chat_id'];
    final updatedAtText = json['updated_at'];
    final updatedAt = updatedAtText is String
        ? DateTime.tryParse(updatedAtText)
        : null;
    if (draftId is! String || chatId is! String || updatedAt == null) {
      throw const OneTimeSendRecoveryException('invalid_record');
    }
    try {
      return PendingOneTimeSendCleanup(
        draftId: draftId,
        chatId: chatId,
        phase: OneTimeSendRecoveryPhase.fromWire(json['phase']),
        updatedAt: updatedAt.toUtc(),
      );
    } on OneTimeSendRecoveryException {
      rethrow;
    } on Object {
      throw const OneTimeSendRecoveryException('invalid_record');
    }
  }

  final String draftId;
  final String chatId;
  final OneTimeSendRecoveryPhase phase;
  final DateTime updatedAt;

  Map<String, Object> toJson() => <String, Object>{
    'draft_id': draftId,
    'chat_id': chatId,
    'phase': phase.wireName,
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  PendingOneTimeSendCleanup copyWith({
    OneTimeSendRecoveryPhase? phase,
    DateTime? updatedAt,
  }) => PendingOneTimeSendCleanup(
    draftId: draftId,
    chatId: chatId,
    phase: phase ?? this.phase,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

abstract interface class OneTimeSendRecoverySink {
  Future<List<PendingOneTimeSendCleanup>> loadAll();
  Future<void> upsert(PendingOneTimeSendCleanup pending);
  Future<void> remove(String draftId);
}

/// Account-scoped secure journal. It contains enough identity to remove a
/// recorder draft and deterministic composition output, but nothing that can
/// locate, decrypt, download or reconstruct the media outside the app.
final class JsonOneTimeSendRecoverySink implements OneTimeSendRecoverySink {
  JsonOneTimeSendRecoverySink({
    required EphemeralRecoveryJournalStorage storage,
    required String accountScope,
  }) : _storage = storage,
       _key = 'one_time_note_send_cleanup_v1_${_safeScope(accountScope)}';

  final EphemeralRecoveryJournalStorage _storage;
  final String _key;
  Future<void> _writes = Future<void>.value();

  @override
  Future<List<PendingOneTimeSendCleanup>> loadAll() async {
    await _writes;
    return _loadNow();
  }

  @override
  Future<void> upsert(PendingOneTimeSendCleanup pending) =>
      _serialize(() async {
        final records = await _loadNow();
        final index = records.indexWhere(
          (candidate) => candidate.draftId == pending.draftId,
        );
        if (index == -1) {
          records.add(pending);
        } else {
          records[index] = pending;
        }
        await _storage.write(
          _key,
          jsonEncode(records.map((item) => item.toJson()).toList()),
        );
      });

  @override
  Future<void> remove(String draftId) => _serialize(() async {
    _validateIdentifier(draftId, 'draftId');
    final records = await _loadNow()
      ..removeWhere((candidate) => candidate.draftId == draftId);
    if (records.isEmpty) {
      await _storage.delete(_key);
    } else {
      await _storage.write(
        _key,
        jsonEncode(records.map((item) => item.toJson()).toList()),
      );
    }
  });

  Future<List<PendingOneTimeSendCleanup>> _loadNow() async {
    final raw = await _storage.read(_key);
    if (raw == null || raw.isEmpty) return <PendingOneTimeSendCleanup>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        throw const OneTimeSendRecoveryException('invalid_journal');
      }
      return decoded.map(PendingOneTimeSendCleanup.fromJson).toList();
    } on OneTimeSendRecoveryException {
      rethrow;
    } on Object {
      throw const OneTimeSendRecoveryException('invalid_journal');
    }
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.catchError((Object _) {});
    return next;
  }
}

/// Removes all clear resources addressable only by metadata in the journal.
/// Native protected ciphertext and keys are purged separately by the runtime.
abstract interface class OneTimeSendPlaintextRecoveryCleaner {
  /// Covers the tiny crash window before the first journal upsert.
  Future<void> cleanupUnjournaledResidue({required bool includeAuthorDrafts});

  Future<void> cleanup(PendingOneTimeSendCleanup pending);
}

@immutable
final class OneTimeSendRecoveryReport {
  const OneTimeSendRecoveryReport({
    required this.cleanedDraftIds,
    required this.pendingDraftIds,
  });

  final List<String> cleanedDraftIds;
  final List<String> pendingDraftIds;
}

final class OneTimeSendRecoveryRunner {
  const OneTimeSendRecoveryRunner({
    required OneTimeSendRecoverySink sink,
    required OneTimeSendPlaintextRecoveryCleaner cleaner,
  }) : _sink = sink,
       _cleaner = cleaner;

  final OneTimeSendRecoverySink _sink;
  final OneTimeSendPlaintextRecoveryCleaner _cleaner;

  Future<OneTimeSendRecoveryReport> cleanupAll({
    bool includeAuthorDrafts = false,
  }) async {
    // Failure is surfaced to the runtime: unlike journaled records there is no
    // stable per-draft marker whose pending state could be returned safely.
    await _cleaner.cleanupUnjournaledResidue(
      includeAuthorDrafts: includeAuthorDrafts,
    );
    final cleaned = <String>[];
    final pending = <String>[];
    for (final record in await _sink.loadAll()) {
      try {
        await _cleaner.cleanup(record);
        await _sink.remove(record.draftId);
        cleaned.add(record.draftId);
      } on Object {
        // Leave the stable marker for the next startup/logout attempt. Clear
        // media is never restored to a player from this state.
        pending.add(record.draftId);
      }
    }
    return OneTimeSendRecoveryReport(
      cleanedDraftIds: List<String>.unmodifiable(cleaned),
      pendingDraftIds: List<String>.unmodifiable(pending),
    );
  }
}

final class OneTimeSendRecoveryException implements Exception {
  const OneTimeSendRecoveryException(this.code);
  final String code;

  @override
  String toString() => 'OneTimeSendRecoveryException: $code';
}

String _safeScope(String value) {
  _validateIdentifier(value, 'accountScope');
  return base64UrlEncode(utf8.encode(value.trim())).replaceAll('=', '');
}

void _validateIdentifier(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty ||
      normalized.length > 512 ||
      normalized.contains('\u0000')) {
    throw ArgumentError.value(value, name);
  }
}
