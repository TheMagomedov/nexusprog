import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/serialized_write_queue.dart';
import '../domain/message_transfer_models.dart';

abstract interface class MessageTransferDatabase {
  Future<List<MessageTransfer>> load(String accountId);
  Future<void> upsert(MessageTransfer transfer);
  Future<void> remove(String accountId, String transferId);
}

class MemoryMessageTransferDatabase implements MessageTransferDatabase {
  final Map<String, MessageTransfer> _items = <String, MessageTransfer>{};

  @override
  Future<List<MessageTransfer>> load(String accountId) async => _items.values
      .where((item) => item.accountId == accountId)
      .toList(growable: false);

  @override
  Future<void> upsert(MessageTransfer transfer) async {
    _items[transfer.id] = transfer;
  }

  @override
  Future<void> remove(String accountId, String transferId) async {
    final item = _items[transferId];
    if (item?.accountId == accountId) _items.remove(transferId);
  }
}

/// Durable, account-scoped transfer journal. The single-writer queue prevents
/// progress callbacks from losing a concurrent pause/cancel update.
class SharedPreferencesMessageTransferDatabase
    implements MessageTransferDatabase {
  SharedPreferencesMessageTransferDatabase({SerializedWriteQueue? writeQueue})
    : _writeQueue = writeQueue ?? SerializedWriteQueue();

  static const _prefix = 'nexus.message-transfers.v1.';
  final SerializedWriteQueue _writeQueue;

  String _key(String accountId) => '$_prefix${accountId.trim()}';

  @override
  Future<List<MessageTransfer>> load(String accountId) async {
    await _writeQueue.wait(accountId);
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_key(accountId));
    if (raw == null || raw.isEmpty) return const <MessageTransfer>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <MessageTransfer>[];
      return decoded
          .whereType<Map>()
          .map(
            (item) => MessageTransfer.fromJson(Map<String, Object?>.from(item)),
          )
          .where((item) => item.id.isNotEmpty && item.accountId == accountId)
          .toList(growable: false);
    } catch (_) {
      return const <MessageTransfer>[];
    }
  }

  @override
  Future<void> upsert(MessageTransfer transfer) => _writeQueue.run(
    transfer.accountId,
    () async {
      final preferences = await SharedPreferences.getInstance();
      final items = await _loadWithoutWaiting(preferences, transfer.accountId);
      final index = items.indexWhere((item) => item.id == transfer.id);
      if (index < 0) {
        items.add(transfer);
      } else {
        items[index] = transfer;
      }
      await preferences.setString(
        _key(transfer.accountId),
        jsonEncode(items.map((item) => item.toJson()).toList()),
      );
    },
  );

  @override
  Future<void> remove(String accountId, String transferId) =>
      _writeQueue.run(accountId, () async {
        final preferences = await SharedPreferences.getInstance();
        final items = await _loadWithoutWaiting(preferences, accountId)
          ..removeWhere((item) => item.id == transferId);
        await preferences.setString(
          _key(accountId),
          jsonEncode(items.map((item) => item.toJson()).toList()),
        );
      });

  Future<List<MessageTransfer>> _loadWithoutWaiting(
    SharedPreferences preferences,
    String accountId,
  ) async {
    final raw = preferences.getString(_key(accountId));
    if (raw == null || raw.isEmpty) return <MessageTransfer>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <MessageTransfer>[];
      return decoded
          .whereType<Map>()
          .map(
            (item) => MessageTransfer.fromJson(Map<String, Object?>.from(item)),
          )
          .where((item) => item.accountId == accountId)
          .toList();
    } catch (_) {
      return <MessageTransfer>[];
    }
  }
}
