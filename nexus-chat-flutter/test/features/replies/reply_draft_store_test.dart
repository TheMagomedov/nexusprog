import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/data/reply_draft_store.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';
import 'package:nexus_chat/features/replies/domain/reply_draft.dart';

void main() {
  final now = DateTime.utc(2026, 7, 14, 12);

  group('JsonReplyDraftCodec', () {
    test('round-trips a complete versioned draft', () {
      final codec = JsonReplyDraftCodec(clock: () => now);
      final original = ReplyDraft(
        chatId: 'chat-a',
        document: ComposerDocument(
          blocks: <ComposerBlock>[
            ComposerTextBlock.plain('hello'),
            ComposerQuoteBlock(reference: _reference()),
          ],
        ),
        replyReference: _reference(),
        transferredReference: _reference(id: 'transferred'),
        cursor: const ReplyDraftCursor(baseOffset: 2, extentOffset: 4),
        attachments: <ReplyDraftAttachment>[
          ReplyDraftAttachment(
            id: 'attachment-1',
            type: 'image',
            localUri: Uri.file('/tmp/photo.jpg'),
            metadata: const <String, String>{'width': '1200'},
          ),
        ],
        modifiedAt: now,
      );

      final encoded = codec.encode(original);
      final decoded = codec.decode(encoded, chatId: 'chat-a');

      expect(jsonDecode(encoded)['schema_version'], 1);
      expect(decoded, original);
      expect(decoded.hashCode, original.hashCode);
    });

    test('migrates legacy raw text and JSON-looking text safely', () {
      final codec = JsonReplyDraftCodec(clock: () => now);

      final plain = codec.decode('old draft', chatId: 'chat-a');
      final jsonLooking = codec.decode('{"hello":"world"}', chatId: 'chat-a');

      expect(plain.document.plainText, 'old draft');
      expect(plain.cursor, const ReplyDraftCursor.collapsed(9));
      expect(jsonLooking.document.plainText, '{"hello":"world"}');
      expect(plain.modifiedAt, now);
    });

    test('rejects unsupported schemas and chat mismatches', () {
      final codec = JsonReplyDraftCodec(clock: () => now);
      expect(
        () => codec.decode(
          '{"schema_version":99,"payload":{}}',
          chatId: 'chat-a',
        ),
        throwsA(
          isA<ReplyDraftCodecException>().having(
            (error) => error.code,
            'code',
            ReplyDraftCodecError.unsupportedVersion,
          ),
        ),
      );

      final encoded = codec.encode(ReplyDraft.empty('chat-a', modifiedAt: now));
      expect(
        () => codec.decode(encoded, chatId: 'chat-b'),
        throwsA(
          isA<ReplyDraftCodecException>().having(
            (error) => error.code,
            'code',
            ReplyDraftCodecError.chatMismatch,
          ),
        ),
      );
    });
  });

  test('codec-backed store isolates accounts and chats', () async {
    final storage = InMemoryReplyDraftKeyValueStorage();
    final store = CodecBackedReplyDraftStore(
      storage: storage,
      codec: JsonReplyDraftCodec(clock: () => now),
    );
    final aliceDraft = ReplyDraft.plainText(
      'same-chat',
      'alice',
      modifiedAt: now,
    );
    final bobDraft = ReplyDraft.plainText('same-chat', 'bob', modifiedAt: now);

    await store.save(accountId: 'alice', draft: aliceDraft);
    await store.save(accountId: 'bob', draft: bobDraft);

    expect(
      (await store.load(
        accountId: 'alice',
        chatId: 'same-chat',
      ))?.document.plainText,
      'alice',
    );
    expect(
      (await store.load(
        accountId: 'bob',
        chatId: 'same-chat',
      ))?.document.plainText,
      'bob',
    );
    expect(storage.snapshot, hasLength(2));

    await store.delete(accountId: 'alice', chatId: 'same-chat');
    expect(await store.load(accountId: 'alice', chatId: 'same-chat'), isNull);
    expect(await store.load(accountId: 'bob', chatId: 'same-chat'), bobDraft);
  });
}

MessageReference _reference({String id = 'reference'}) => MessageReference(
  id: id,
  sourceChatId: 'origin',
  sourceMessageId: 'message',
  sourceAuthorId: 'author',
  sourceRevision: 2,
  sourceTimestamp: DateTime.utc(2026, 7, 14, 10),
  sourceChatTitleSnapshot: 'Origin',
  sourceAuthorNameSnapshot: 'Ada',
  referenceType: MessageReferenceType.quote,
);
