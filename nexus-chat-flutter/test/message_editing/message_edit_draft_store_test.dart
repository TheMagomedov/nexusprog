import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';

import 'message_editing_test_fixtures.dart';

final class _FakeKeyValueStore implements MessageEditSecureKeyValueStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  group('MessageEditDraftStore', () {
    test('memory store is account/chat/message scoped', () async {
      final store = MemoryMessageEditDraftStore();
      final value = draft();
      await store.save(value);

      expect(
        await store.read(
          accountId: 'account-1',
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
        value,
      );
      expect(
        await store.read(
          accountId: 'other-account',
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
        isNull,
      );
    });

    test('secure store hashes scope and restores a pending upload', () async {
      final keyValues = _FakeKeyValueStore();
      final store = SecureMessageEditDraftStore(keyValueStore: keyValues);
      final value = draft(
        edited: EditableMessageContent(
          media: MediaCollection(items: <MessageMediaItem>[photo('new')]),
        ),
        uploads: <PendingMediaUpload>[upload(clientId: 'new')],
      );

      await store.save(value);
      expect(keyValues.values, hasLength(1));
      final key = keyValues.values.keys.single;
      expect(key, isNot(contains('account-1')));
      expect(key, isNot(contains('chat-1')));
      expect(key, isNot(contains('message-1')));
      expect(
        await store.read(
          accountId: 'account-1',
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
        value,
      );
    });

    test('corrupt or scope-mismatched record is destroyed', () async {
      final keyValues = _FakeKeyValueStore();
      final store = SecureMessageEditDraftStore(keyValueStore: keyValues);
      await store.save(draft());
      final key = keyValues.values.keys.single;
      keyValues.values[key] = '{broken';

      expect(
        await store.read(
          accountId: 'account-1',
          chatId: 'chat-1',
          messageId: 'message-1',
        ),
        isNull,
      );
      expect(keyValues.values, isEmpty);
    });

    test(
      'rejects remote URL and sensitive query in persisted local resource',
      () async {
        final store = SecureMessageEditDraftStore(
          keyValueStore: _FakeKeyValueStore(),
        );
        final unsafe = PendingMediaUpload(
          id: 'unsafe',
          placeholderClientAssetId: 'unsafe',
          localUri: Uri.parse('file:///private/a.jpg?token=secret'),
          metadata: const PendingMediaMetadata(
            kind: MessageMediaKind.photo,
            fileName: 'a.jpg',
            mimeType: 'image/jpeg',
            byteSize: 1,
          ),
        );

        expect(
          () => store.save(draft(uploads: <PendingMediaUpload>[unsafe])),
          throwsFormatException,
        );
      },
    );
  });
}
