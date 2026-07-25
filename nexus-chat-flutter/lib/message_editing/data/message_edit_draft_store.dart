import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/message_editing_models.dart';

abstract interface class MessageEditDraftStore {
  Future<void> save(MessageEditDraft draft);

  Future<MessageEditDraft?> read({
    required String accountId,
    required String chatId,
    required String messageId,
  });

  Future<void> delete({
    required String accountId,
    required String chatId,
    required String messageId,
  });
}

final class MemoryMessageEditDraftStore implements MessageEditDraftStore {
  final Map<String, MessageEditDraft> _drafts = <String, MessageEditDraft>{};

  @override
  Future<void> delete({
    required String accountId,
    required String chatId,
    required String messageId,
  }) async {
    _drafts.remove(_scope(accountId, chatId, messageId));
  }

  @override
  Future<MessageEditDraft?> read({
    required String accountId,
    required String chatId,
    required String messageId,
  }) async => _drafts[_scope(accountId, chatId, messageId)];

  @override
  Future<void> save(MessageEditDraft draft) async {
    _validateDraftScope(draft);
    _drafts[_scope(draft.accountId, draft.chatId, draft.messageId)] = draft;
  }
}

abstract interface class MessageEditSecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

final class FlutterSecureMessageEditStore
    implements MessageEditSecureKeyValueStore {
  const FlutterSecureMessageEditStore([
    this.storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage storage;

  @override
  Future<void> delete(String key) => storage.delete(key: key);

  @override
  Future<String?> read(String key) => storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      storage.write(key: key, value: value);
}

/// Encrypted, account-scoped persistence for interrupted editors.
///
/// This store deliberately keeps no global index, so account switches cannot
/// enumerate drafts belonging to another account. Callers address the exact
/// account/chat/message scope they are restoring.
final class SecureMessageEditDraftStore implements MessageEditDraftStore {
  const SecureMessageEditDraftStore({
    this.keyValueStore = const FlutterSecureMessageEditStore(),
  });

  static const String _prefix = 'nexus.message_edit.v1.';
  final MessageEditSecureKeyValueStore keyValueStore;

  @override
  Future<void> delete({
    required String accountId,
    required String chatId,
    required String messageId,
  }) => keyValueStore.delete(_key(accountId, chatId, messageId));

  @override
  Future<MessageEditDraft?> read({
    required String accountId,
    required String chatId,
    required String messageId,
  }) async {
    _validateScope(accountId, chatId, messageId);
    final raw = await keyValueStore.read(_key(accountId, chatId, messageId));
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException('Invalid edit draft');
      final draft = MessageEditDraft.fromJson(
        decoded.map((key, value) => MapEntry(key.toString(), value)),
      );
      if (draft.accountId != accountId ||
          draft.chatId != chatId ||
          draft.messageId != messageId) {
        // Treat scope mismatch as tampering/corruption and destroy it.
        await delete(
          accountId: accountId,
          chatId: chatId,
          messageId: messageId,
        );
        return null;
      }
      return draft;
    } on Object {
      await delete(accountId: accountId, chatId: chatId, messageId: messageId);
      return null;
    }
  }

  @override
  Future<void> save(MessageEditDraft draft) {
    _validateDraftScope(draft);
    // No encryption key, auth token or remote upload URL is part of the model.
    return keyValueStore.write(
      _key(draft.accountId, draft.chatId, draft.messageId),
      jsonEncode(draft.toJson()),
    );
  }

  static String _key(String accountId, String chatId, String messageId) {
    _validateScope(accountId, chatId, messageId);
    final scope = utf8.encode('$accountId\u0000$chatId\u0000$messageId');
    return '$_prefix${sha256.convert(scope)}';
  }
}

String _scope(String accountId, String chatId, String messageId) {
  _validateScope(accountId, chatId, messageId);
  return '$accountId\u0000$chatId\u0000$messageId';
}

void _validateDraftScope(MessageEditDraft draft) {
  _validateScope(draft.accountId, draft.chatId, draft.messageId);
  for (final upload in draft.newUploads) {
    final uri = upload.localUri;
    if (uri.scheme != 'file' && uri.scheme != 'content') {
      throw const FormatException('Draft media must be a local resource');
    }
    if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) {
      throw const FormatException('Unsafe local media URI');
    }
  }
}

void _validateScope(String accountId, String chatId, String messageId) {
  if (accountId.trim().isEmpty ||
      chatId.trim().isEmpty ||
      messageId.trim().isEmpty) {
    throw const FormatException('Invalid message edit draft scope');
  }
}
