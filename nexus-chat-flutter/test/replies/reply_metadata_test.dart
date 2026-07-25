import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/replies/domain/message_reference.dart';
import 'package:nexus_chat/replies/domain/reply_metadata.dart';

import 'test_reference_factory.dart';

void main() {
  group('ReplyMetadata', () {
    test('keeps immediate source distinct from thread root across a chain', () {
      final referenceA = testReference(messageId: 'A');
      final metadataB = ReplyMetadata.replyingTo(source: referenceA);
      expect(metadataB.replyToMessageId, 'A');
      expect(metadataB.threadRootMessageId, 'A');

      final referenceB = testReference(messageId: 'B', threadRootId: 'A');
      final metadataC = ReplyMetadata.replyingTo(source: referenceB);
      expect(metadataC.replyToMessageId, 'B');
      expect(metadataC.threadRootMessageId, 'A');
    });

    test('round-trips canonical reference JSON', () {
      final metadata = ReplyMetadata(
        replyToMessageId: 'B',
        threadRootMessageId: 'A',
        sourceReference: testReference(messageId: 'B', threadRootId: 'A'),
        threadPosition: 4,
      );
      expect(ReplyMetadata.fromJson(metadata.toJson()), metadata);
    });

    test('thread sequence uses canonical key and migrates old position', () {
      const canonical = ReplyMetadata(
        replyToMessageId: 'B',
        threadRootMessageId: 'A',
        threadSequence: 42,
      );
      expect(canonical.toJson()['thread_sequence'], 42);
      expect(canonical.threadSequence, 42);

      final migrated = ReplyMetadata.fromJson(<String, dynamic>{
        'reply_to_message_id': 'B',
        'thread_root_message_id': 'A',
        'thread_position': 7,
      });
      expect(migrated.threadSequence, 7);
    });

    test('migrates legacy embedded preview into canonical reference', () {
      final metadata = ReplyMetadata.fromJson(<String, dynamic>{
        'chat_id': 'chat-1',
        'reply_to': <String, dynamic>{
          'message_id': 'legacy-message',
          'chat_id': 'chat-1',
          'author_id': 'legacy-author',
          'author_name': 'Анна',
          'text': 'old preview',
          'quote': <String, dynamic>{
            'text': 'точная цитата',
            'start': 3,
            'length': 13,
          },
        },
      });
      expect(metadata.replyToMessageId, 'legacy-message');
      expect(metadata.sourceReference, isA<MessageReference>());
      expect(
        metadata.sourceReference!.quote!.plainTextSnapshot,
        'точная цитата',
      );
      expect(metadata.sourceReference!.quote!.startUTF16, 3);
    });

    test('rejects conflicting direct id and reference id', () {
      expect(
        () => ReplyMetadata.fromJson(<String, dynamic>{
          'reply_to_message_id': 'one',
          'source_reference': testReference(messageId: 'two').toJson(),
        }),
        throwsFormatException,
      );
    });

    test(
      'generic ephemeral reply remains generic and never joins a thread',
      () {
        final reference = testReference(
          type: MessageReferenceType.genericEphemeral,
        );
        final metadata = ReplyMetadata.replyingTo(source: reference);
        expect(metadata.replyToMessageId, reference.sourceMessageId);
        expect(metadata.threadRootMessageId, isNull);
        expect(reference.displayPreview(), 'Исчезающее фото');
      },
    );

    test('cross-chat reference never becomes a foreign reply or thread', () {
      final reference = testReference(
        chatId: 'source-chat',
        messageId: 'source-message',
        type: MessageReferenceType.crossChatReply,
      );

      final metadata = ReplyMetadata.replyingTo(source: reference);

      expect(metadata.replyToMessageId, isNull);
      expect(metadata.threadRootMessageId, isNull);
      expect(metadata.sourceReference, same(reference));
      expect(metadata.toJson().containsKey('reply_to_message_id'), isFalse);
      expect(metadata.toJson()['source_reference'], reference.toJson());
      expect(ReplyMetadata.fromJson(metadata.toJson()), metadata);
    });

    test('rejects a foreign reply id beside a cross-chat reference', () {
      final reference = testReference(
        chatId: 'source-chat',
        type: MessageReferenceType.crossChatReply,
      );

      expect(
        () => ReplyMetadata.fromJson(<String, dynamic>{
          'reply_to_message_id': reference.sourceMessageId,
          'source_reference': reference.toJson(),
        }),
        throwsFormatException,
      );
    });
  });
}
