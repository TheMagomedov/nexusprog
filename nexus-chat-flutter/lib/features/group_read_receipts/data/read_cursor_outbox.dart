import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/group_read_receipt_models.dart';

typedef ReadCursorIdGenerator = String Function();
typedef ReadCursorOutboxSender =
    Future<ReadCursorAdvanceReceipt> Function(ReadCursorOutboxEntry entry);

@immutable
class ReadCursorOutboxEntry {
  const ReadCursorOutboxEntry({
    required this.accountId,
    required this.chatId,
    required this.threadId,
    required this.upToSequence,
    required this.clientObservedAt,
    required this.idempotencyKey,
  });

  final String accountId;
  final String chatId;
  final String? threadId;
  final int upToSequence;
  final DateTime clientObservedAt;
  final String idempotencyKey;

  String get scopeKey => '$chatId\u001f${threadId ?? ''}';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'account_id': accountId,
    'chat_id': chatId,
    'thread_id': threadId,
    'up_to_sequence': upToSequence,
    'client_observed_at': clientObservedAt.toUtc().toIso8601String(),
    'idempotency_key': idempotencyKey,
  };

  factory ReadCursorOutboxEntry.fromJson(Map<String, dynamic> json) {
    final observedAt = DateTime.tryParse(
      json['client_observed_at']?.toString() ?? '',
    );
    if (observedAt == null) {
      throw const FormatException('Invalid client_observed_at');
    }
    return ReadCursorOutboxEntry(
      accountId: json['account_id']?.toString() ?? '',
      chatId: json['chat_id']?.toString() ?? '',
      threadId: json['thread_id']?.toString(),
      upToSequence: (json['up_to_sequence'] as num?)?.toInt() ?? 0,
      clientObservedAt: observedAt,
      idempotencyKey: json['idempotency_key']?.toString() ?? '',
    );
  }
}

abstract interface class ReadCursorOutboxPersistence {
  Future<List<ReadCursorOutboxEntry>> load(String accountId);

  Future<void> save(String accountId, List<ReadCursorOutboxEntry> entries);
}

/// Optional marker for persistence adapters whose separate Dart instances
/// address the same underlying storage.
///
/// [serializationScope] must identify the storage itself, not an account. The
/// outbox adds the account identifier to the lock key so work for different
/// signed-in accounts never shares a queue.
abstract interface class ReadCursorOutboxScopedPersistence {
  Object get serializationScope;
}

class SharedPreferencesReadCursorOutboxPersistence
    implements ReadCursorOutboxPersistence, ReadCursorOutboxScopedPersistence {
  SharedPreferencesReadCursorOutboxPersistence({
    this.namespace = 'nexus.group_read_receipts.outbox.v1',
  });

  final String namespace;

  @override
  Object get serializationScope => _SharedPreferencesStorageScope(namespace);

  @override
  Future<List<ReadCursorOutboxEntry>> load(String accountId) async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = preferences.getString(_key(accountId));
    if (encoded == null || encoded.isEmpty) {
      return const <ReadCursorOutboxEntry>[];
    }
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! List) return const <ReadCursorOutboxEntry>[];
      return decoded
          .whereType<Map>()
          .map(
            (entry) => ReadCursorOutboxEntry.fromJson(
              Map<String, dynamic>.from(entry),
            ),
          )
          .where(
            (entry) =>
                entry.accountId == accountId &&
                entry.chatId.isNotEmpty &&
                entry.idempotencyKey.isNotEmpty,
          )
          .toList(growable: false);
    } catch (_) {
      // Corrupt local metadata must never synthesize a read event.
      await preferences.remove(_key(accountId));
      return const <ReadCursorOutboxEntry>[];
    }
  }

  @override
  Future<void> save(
    String accountId,
    List<ReadCursorOutboxEntry> entries,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final key = _key(accountId);
    if (entries.isEmpty) {
      await preferences.remove(key);
      return;
    }
    await preferences.setString(
      key,
      jsonEncode(entries.map((entry) => entry.toJson()).toList()),
    );
  }

  String _key(String accountId) =>
      '$namespace.${base64Url.encode(utf8.encode(accountId)).replaceAll('=', '')}';
}

@immutable
class ReadCursorFlushReport {
  const ReadCursorFlushReport({
    required this.sentCount,
    required this.remainingCount,
    this.lastError,
  });

  final int sentCount;
  final int remainingCount;
  final Object? lastError;
}

/// Durable account-scoped outbox. At most one unsent cursor exists for each
/// chat/thread pair and it always contains the greatest observed sequence.
class ReadCursorOutbox {
  ReadCursorOutbox({
    required ReadCursorOutboxPersistence persistence,
    ReadCursorIdGenerator? idGenerator,
  }) : _persistence = persistence,
       _idGenerator = idGenerator ?? _secureId;

  final ReadCursorOutboxPersistence _persistence;
  final ReadCursorIdGenerator _idGenerator;

  Future<ReadCursorOutboxEntry> enqueue({
    required String accountId,
    required String chatId,
    required String? threadId,
    required int upToSequence,
    required DateTime clientObservedAt,
  }) {
    if (accountId.isEmpty || chatId.isEmpty || upToSequence < 0) {
      return Future<ReadCursorOutboxEntry>.error(
        ArgumentError('A valid account, chat and sequence are required'),
      );
    }
    return _runSerialized(accountId, () async {
      final entries = (await _persistence.load(accountId)).toList();
      final scopeKey = '$chatId\u001f${threadId ?? ''}';
      final index = entries.indexWhere((entry) => entry.scopeKey == scopeKey);
      if (index >= 0 && entries[index].upToSequence >= upToSequence) {
        return entries[index];
      }
      final replacement = ReadCursorOutboxEntry(
        accountId: accountId,
        chatId: chatId,
        threadId: threadId,
        upToSequence: upToSequence,
        clientObservedAt: clientObservedAt,
        idempotencyKey: _idGenerator(),
      );
      if (index >= 0) {
        entries[index] = replacement;
      } else {
        entries.add(replacement);
      }
      await _persistence.save(accountId, entries);
      return replacement;
    });
  }

  Future<List<ReadCursorOutboxEntry>> entries(String accountId) {
    return _runSerialized(
      accountId,
      () async => List<ReadCursorOutboxEntry>.unmodifiable(
        await _persistence.load(accountId),
      ),
    );
  }

  Future<ReadCursorFlushReport> flush({
    required String accountId,
    required ReadCursorOutboxSender sender,
  }) async {
    final pendingEntries = await _runSerialized(accountId, () async {
      return (await _persistence.load(accountId)).toList()
        ..sort((a, b) => a.clientObservedAt.compareTo(b.clientObservedAt));
    });
    var sentCount = 0;
    Object? lastError;

    for (final pending in pendingEntries) {
      try {
        final receipt = await sender(pending);
        if (receipt.acceptedUpToSequence < pending.upToSequence) {
          throw const ReadReceiptException(
            ReadReceiptErrorCode.invalidResponse,
            'Server accepted an older read cursor',
          );
        }
        await _runSerialized(accountId, () async {
          final currentEntries = (await _persistence.load(accountId)).toList();
          final previousLength = currentEntries.length;
          currentEntries.removeWhere(
            (entry) =>
                entry.scopeKey == pending.scopeKey &&
                entry.upToSequence <= pending.upToSequence &&
                entry.idempotencyKey == pending.idempotencyKey,
          );
          // A newer enqueue has a different idempotency key and must survive
          // this acknowledgement. Avoid an unnecessary write when another
          // idempotent flush already removed the exact entry.
          if (currentEntries.length != previousLength) {
            await _persistence.save(accountId, currentEntries);
          }
        });
        sentCount += 1;
      } catch (error) {
        lastError = error;
        break;
      }
    }

    final remainingCount = await _runSerialized(
      accountId,
      () async => (await _persistence.load(accountId)).length,
    );
    return ReadCursorFlushReport(
      sentCount: sentCount,
      remainingCount: remainingCount,
      lastError: lastError,
    );
  }

  Future<void> clear(String accountId) {
    return _runSerialized(
      accountId,
      () => _persistence.save(accountId, const <ReadCursorOutboxEntry>[]),
    );
  }

  Future<T> _runSerialized<T>(
    String accountId,
    Future<T> Function() operation,
  ) {
    final storageScope = switch (_persistence) {
      final ReadCursorOutboxScopedPersistence scoped =>
        scoped.serializationScope,
      _ => _persistence,
    };
    return _ReadCursorOutboxSerialRegistry.run<T>(
      _ReadCursorSerializationKey(storageScope, accountId),
      operation,
    );
  }

  static String _secureId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    final millis = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    return '$millis-${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}';
  }
}

@immutable
class _SharedPreferencesStorageScope {
  const _SharedPreferencesStorageScope(this.namespace);

  final String namespace;

  @override
  bool operator ==(Object other) =>
      other is _SharedPreferencesStorageScope && other.namespace == namespace;

  @override
  int get hashCode => Object.hash(_SharedPreferencesStorageScope, namespace);
}

@immutable
class _ReadCursorSerializationKey {
  const _ReadCursorSerializationKey(this.storageScope, this.accountId);

  final Object storageScope;
  final String accountId;

  @override
  bool operator ==(Object other) =>
      other is _ReadCursorSerializationKey &&
      other.storageScope == storageScope &&
      other.accountId == accountId;

  @override
  int get hashCode => Object.hash(storageScope, accountId);
}

class _ReadCursorSerialLane {
  Future<void> tail = Future<void>.value();
  int pendingOperations = 0;
}

/// Isolate-local transaction lane for a single storage/account pair.
///
/// SharedPreferences does not expose compare-and-swap. Serializing each
/// load/modify/save transaction prevents two ChatScreens from overwriting each
/// other's durable cursor. Network delivery happens outside the lane; the
/// acknowledgement then conditionally removes only its exact idempotency key.
/// Idle lanes are removed immediately so account identifiers are not retained
/// for the lifetime of the process.
abstract final class _ReadCursorOutboxSerialRegistry {
  static final Map<_ReadCursorSerializationKey, _ReadCursorSerialLane> _lanes =
      <_ReadCursorSerializationKey, _ReadCursorSerialLane>{};

  static Future<T> run<T>(
    _ReadCursorSerializationKey key,
    Future<T> Function() operation,
  ) {
    final lane = _lanes.putIfAbsent(key, _ReadCursorSerialLane.new);
    lane.pendingOperations += 1;

    final result = lane.tail.then<T>((_) => operation());
    lane.tail = result.then<void>((_) {}, onError: (_, _) {});
    unawaited(
      result.then<void>(
        (_) => _release(key, lane),
        onError: (_, _) => _release(key, lane),
      ),
    );
    return result;
  }

  static void _release(
    _ReadCursorSerializationKey key,
    _ReadCursorSerialLane lane,
  ) {
    lane.pendingOperations -= 1;
    if (lane.pendingOperations == 0 && identical(_lanes[key], lane)) {
      _lanes.remove(key);
    }
  }
}
