import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

void main() {
  group('MessageReference', () {
    test('round-trips a complete reference without losing snapshots', () {
      final original = _reference();

      final decoded = MessageReference.fromJson(original.toJson());

      expect(decoded, original);
      expect(decoded.hashCode, original.hashCode);
      expect(decoded.isCrossChat, isTrue);
      expect(
        decoded.quote?.attributedSnapshot?.entities.single.isAtomic,
        isTrue,
      );
      expect(
        decoded.mediaPreview?.thumbnailUrl,
        Uri.parse('https://cdn.test/t.jpg'),
      );
    });

    test('accepts camel-case transport aliases', () {
      final decoded = MessageReference.fromJson(<String, dynamic>{
        'id': 'ref-1',
        'sourceChatId': 'chat-a',
        'sourceMessageId': 'message-a',
        'sourceThreadId': 'thread-a',
        'sourceAuthorId': 'user-a',
        'sourceRevision': 3,
        'sourceTimestamp': '2026-07-14T10:00:00.000Z',
        'sourceChatTitleSnapshot': 'Origin',
        'sourceAuthorNameSnapshot': 'Ada',
        'referenceType': 'reply',
      });

      expect(decoded.referenceType, MessageReferenceType.reply);
      expect(decoded.sourceThreadId, 'thread-a');
    });
  });

  group('ComposerDocument', () {
    test('preserves multiple ordered text and quote blocks', () {
      final original = ComposerDocument(
        blocks: <ComposerBlock>[
          ComposerTextBlock.plain('До цитаты'),
          ComposerQuoteBlock(reference: _reference()),
          ComposerTextBlock.plain('После цитаты'),
          ComposerQuoteBlock(
            reference: MessageReference(
              id: 'ref-2',
              sourceChatId: 'chat-b',
              sourceMessageId: 'message-b',
              sourceAuthorId: 'user-b',
              sourceRevision: 1,
              sourceTimestamp: DateTime.utc(2026, 7, 14, 12),
              sourceChatTitleSnapshot: 'Second',
              sourceAuthorNameSnapshot: 'Bob',
              referenceType: MessageReferenceType.quote,
            ),
          ),
        ],
      );

      final decoded = ComposerDocument.fromJson(original.toJson());

      expect(decoded, original);
      expect(decoded.references.map((item) => item.id), <String>[
        'ref-1',
        'ref-2',
      ]);
      expect(decoded.plainText, 'До цитатыПосле цитаты');
      expect(decoded.isEmpty, isFalse);
      expect(decoded.removeAt(1).blocks, hasLength(3));
    });

    test('plain empty document is effectively empty', () {
      expect(ComposerDocument.plain('').isEmpty, isTrue);
      expect(
        ComposerDocument(
          blocks: <ComposerBlock>[ComposerTextBlock.plain('')],
        ).isEmpty,
        isTrue,
      );
    });
  });
}

MessageReference _reference() {
  final quote = QuoteFragment(
    startUTF16: 4,
    lengthUTF16: 5,
    plainTextSnapshot: 'hello',
    attributedSnapshot: CodableAttributedText(
      plainText: 'hello',
      entities: <CodableTextEntity>[
        CodableTextEntity(
          type: 'mention',
          startUTF16: 0,
          lengthUTF16: 5,
          isAtomic: true,
          attributes: const <String, String>{'user_id': 'user-a'},
        ),
      ],
    ),
    sourceContentHash: 'hash',
    leadingContext: 'say ',
    trailingContext: ' world',
  );
  return MessageReference(
    id: 'ref-1',
    sourceChatId: 'chat-a',
    sourceMessageId: 'message-a',
    sourceThreadId: 'thread-a',
    sourceAuthorId: 'user-a',
    sourceRevision: 7,
    sourceTimestamp: DateTime.utc(2026, 7, 14, 10),
    sourceChatTitleSnapshot: 'Origin',
    sourceAuthorNameSnapshot: 'Ada',
    quote: quote,
    mediaPreview: QuotedMediaPreview(
      kind: MessageContentType.photo,
      thumbnailUrl: Uri.parse('https://cdn.test/t.jpg'),
      captionQuote: quote,
    ),
    referenceType: MessageReferenceType.crossChatReply,
  );
}
