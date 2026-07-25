import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/data/reply_service.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

void main() {
  test(
    'normal reply payload carries structured blocks and immutable reference',
    () {
      final request = SendReplyRequest(
        chatId: 'target',
        document: ComposerDocument(
          blocks: <ComposerBlock>[
            ComposerTextBlock.plain('before'),
            ComposerQuoteBlock(reference: _reference()),
            ComposerTextBlock.plain('after'),
          ],
        ),
        replyReference: _reference(),
        clientMessageId: 'client-1',
      );

      final payload = request.toJson();

      expect(payload['chat_id'], 'target');
      expect(payload['client_message_id'], 'client-1');
      expect(payload['text_blocks'], hasLength(3));
      expect(payload['reply_reference'], isA<Map<String, dynamic>>());
    },
  );

  test('cross-chat payload exposes validation-critical source fields', () {
    const quote = QuoteFragment(
      startUTF16: 1,
      lengthUTF16: 4,
      plainTextSnapshot: 'text',
      sourceContentHash: 'sha256',
    );
    final request = CrossChatReplyRequest(
      targetChatId: 'target',
      document: ComposerDocument.plain('answer'),
      sourceChatId: 'source',
      sourceMessageId: 'message',
      sourceThreadId: 'thread',
      sourceRevision: 7,
      quote: quote,
      clientMessageId: 'client-2',
    );

    final payload = request.toJson();

    expect(payload, containsPair('source_revision', 7));
    expect(payload, containsPair('source_thread_id', 'thread'));
    expect(payload['quote']['start_utf16'], 1);
    expect(payload['text_blocks'], hasLength(1));
  });

  test('contracts reject empty and same-chat cross-chat requests', () {
    expect(
      () => SendReplyRequest(
        chatId: 'chat',
        document: ComposerDocument(),
        clientMessageId: 'client',
      ),
      throwsArgumentError,
    );
    expect(
      () => CrossChatReplyRequest(
        targetChatId: 'same',
        document: ComposerDocument.plain('answer'),
        sourceChatId: 'same',
        sourceMessageId: 'message',
        sourceRevision: 1,
        clientMessageId: 'client',
      ),
      throwsArgumentError,
    );
  });

  test('typed service errors retain machine-readable security details', () {
    final error = ReplyServiceException(
      code: ReplyServiceErrorCode.protectedContent,
      message: 'blocked',
      retryable: false,
      statusCode: 403,
      details: const <String, String>{'policy': 'no_export'},
    );

    expect(error.code, ReplyServiceErrorCode.protectedContent);
    expect(error.retryable, isFalse);
    expect(error.details['policy'], 'no_export');
  });

  test('service response contracts round-trip typed context and receipts', () {
    final message = ReplyContextMessage(
      id: 'message',
      chatId: 'source',
      authorId: 'author',
      revision: 4,
      timestamp: DateTime.utc(2026, 7, 14, 10),
      text: CodableAttributedText.plain('hello'),
      deleted: false,
      quotingAllowed: true,
    );
    final context = ReplyMessageContext(
      messages: <ReplyContextMessage>[message],
      targetIndex: 0,
      hasPrevious: true,
      hasNext: false,
    );
    final receipt = ReplySendReceipt(
      messageId: 'sent',
      revision: 1,
      serverTimestamp: DateTime.utc(2026, 7, 14, 11),
    );

    expect(ReplyMessageContext.fromJson(context.toJson()), context);
    expect(ReplySendReceipt.fromJson(receipt.toJson()), receipt);
    expect(context.target, message);
  });

  test('reference validation response preserves canonical quote', () {
    const quote = QuoteFragment(
      startUTF16: 0,
      lengthUTF16: 4,
      plainTextSnapshot: 'text',
      sourceContentHash: 'hash',
    );
    const result = MessageReferenceValidationResult(
      allowed: true,
      availability: MessageReferenceAvailability.edited,
      currentRevision: 9,
      canonicalQuote: quote,
    );

    expect(MessageReferenceValidationResult.fromJson(result.toJson()), result);
  });
}

MessageReference _reference() => MessageReference(
  id: 'reference',
  sourceChatId: 'source',
  sourceMessageId: 'message',
  sourceAuthorId: 'author',
  sourceRevision: 2,
  sourceTimestamp: DateTime.utc(2026, 7, 14, 10),
  sourceChatTitleSnapshot: 'Origin',
  sourceAuthorNameSnapshot: 'Ada',
  referenceType: MessageReferenceType.reply,
);
