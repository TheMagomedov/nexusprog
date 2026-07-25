import 'dart:convert';

import '../domain/reply_draft.dart';

enum ReplyDraftCodecError { malformedPayload, unsupportedVersion, chatMismatch }

class ReplyDraftCodecException implements Exception {
  const ReplyDraftCodecException(this.code, this.message, {this.cause});

  final ReplyDraftCodecError code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'ReplyDraftCodecException(${code.name}): $message';
}

abstract interface class ReplyDraftCodec {
  int get currentVersion;

  String encode(ReplyDraft draft);

  ReplyDraft decode(String storedValue, {required String chatId});
}

class JsonReplyDraftCodec implements ReplyDraftCodec {
  JsonReplyDraftCodec({DateTime Function()? clock}) : _clock = clock ?? _utcNow;

  static const int schemaVersion = 1;
  final DateTime Function() _clock;

  @override
  int get currentVersion => schemaVersion;

  @override
  String encode(ReplyDraft draft) => jsonEncode(<String, dynamic>{
    'schema_version': schemaVersion,
    'payload': draft.toJson(),
  });

  @override
  ReplyDraft decode(String storedValue, {required String chatId}) {
    if (chatId.isEmpty) {
      throw const ReplyDraftCodecException(
        ReplyDraftCodecError.chatMismatch,
        'Expected chat ID must not be empty',
      );
    }
    if (storedValue.isEmpty) {
      return ReplyDraft.empty(chatId, modifiedAt: _clock());
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(storedValue);
    } on FormatException {
      return _decodeLegacyText(storedValue, chatId);
    }

    if (decoded is String) {
      return _decodeLegacyText(decoded, chatId);
    }
    if (decoded is! Map) {
      return _decodeLegacyText(storedValue, chatId);
    }

    final map = Map<String, dynamic>.from(decoded);
    if (!map.containsKey('schema_version')) {
      if (map.containsKey('document') &&
          (map.containsKey('chat_id') || map.containsKey('chatId'))) {
        return _decodePayload(map, chatId);
      }
      // A legacy plain-text draft is allowed to contain JSON-looking text.
      return _decodeLegacyText(storedValue, chatId);
    }

    final rawVersion = map['schema_version'];
    final version = rawVersion is int
        ? rawVersion
        : int.tryParse(rawVersion?.toString() ?? '');
    if (version != schemaVersion) {
      throw ReplyDraftCodecException(
        ReplyDraftCodecError.unsupportedVersion,
        'Unsupported reply draft schema: $rawVersion',
      );
    }
    final rawPayload = map['payload'];
    if (rawPayload is! Map) {
      throw const ReplyDraftCodecException(
        ReplyDraftCodecError.malformedPayload,
        'Reply draft payload is missing',
      );
    }
    return _decodePayload(Map<String, dynamic>.from(rawPayload), chatId);
  }

  ReplyDraft _decodePayload(Map<String, dynamic> payload, String chatId) {
    try {
      final draft = ReplyDraft.fromJson(payload);
      if (draft.chatId != chatId) {
        throw ReplyDraftCodecException(
          ReplyDraftCodecError.chatMismatch,
          'Stored draft belongs to ${draft.chatId}, expected $chatId',
        );
      }
      return draft;
    } on ReplyDraftCodecException {
      rethrow;
    } catch (error) {
      throw ReplyDraftCodecException(
        ReplyDraftCodecError.malformedPayload,
        'Could not decode reply draft',
        cause: error,
      );
    }
  }

  ReplyDraft _decodeLegacyText(String text, String chatId) =>
      ReplyDraft.plainText(chatId, text, modifiedAt: _clock());
}

abstract interface class ReplyDraftKeyValueStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

abstract interface class ReplyDraftStore {
  Future<ReplyDraft?> load({required String accountId, required String chatId});

  Future<void> save({required String accountId, required ReplyDraft draft});

  Future<void> delete({required String accountId, required String chatId});
}

class CodecBackedReplyDraftStore implements ReplyDraftStore {
  CodecBackedReplyDraftStore({
    required ReplyDraftKeyValueStorage storage,
    ReplyDraftCodec? codec,
    this.keyPrefix = 'reply_draft_v1',
  }) : _storage = storage,
       _codec = codec ?? JsonReplyDraftCodec();

  final ReplyDraftKeyValueStorage _storage;
  final ReplyDraftCodec _codec;
  final String keyPrefix;

  @override
  Future<ReplyDraft?> load({
    required String accountId,
    required String chatId,
  }) async {
    final key = _key(accountId, chatId);
    final raw = await _storage.read(key);
    if (raw == null) return null;
    return _codec.decode(raw, chatId: chatId);
  }

  @override
  Future<void> save({
    required String accountId,
    required ReplyDraft draft,
  }) async {
    final key = _key(accountId, draft.chatId);
    await _storage.write(key, _codec.encode(draft));
  }

  @override
  Future<void> delete({required String accountId, required String chatId}) =>
      _storage.remove(_key(accountId, chatId));

  String _key(String accountId, String chatId) {
    if (accountId.trim().isEmpty || chatId.trim().isEmpty) {
      throw ArgumentError('Account and chat IDs must not be empty');
    }
    return '$keyPrefix:${Uri.encodeComponent(accountId)}:'
        '${Uri.encodeComponent(chatId)}';
  }
}

class InMemoryReplyDraftKeyValueStorage implements ReplyDraftKeyValueStorage {
  final Map<String, String> _values = <String, String>{};

  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_values);

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }
}

DateTime _utcNow() => DateTime.now().toUtc();
