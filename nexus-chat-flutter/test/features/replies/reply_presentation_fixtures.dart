import 'package:nexus_chat/features/replies/domain/message_reference.dart';

MessageReference replyTestReference({
  String id = 'reference-1',
  String sourceChatId = 'source-chat',
  String sourceMessageId = 'source-message',
  int sourceRevision = 1,
  QuoteFragment? quote,
  MessageReferenceType referenceType = MessageReferenceType.quote,
}) {
  return MessageReference(
    id: id,
    sourceChatId: sourceChatId,
    sourceMessageId: sourceMessageId,
    sourceAuthorId: 'author-$id',
    sourceRevision: sourceRevision,
    sourceTimestamp: DateTime.utc(2026, 7, 14, 12),
    sourceChatTitleSnapshot: 'Origin $sourceChatId',
    sourceAuthorNameSnapshot: 'Author $id',
    quote: quote,
    referenceType: referenceType,
  );
}

QuoteFragment replyTestQuote({
  int start = 6,
  int length = 4,
  String snapshot = 'beta',
  String hash = 'test-hash',
  String? leadingContext = 'alpha ',
  String? trailingContext = ' gamma',
}) {
  return QuoteFragment(
    startUTF16: start,
    lengthUTF16: length,
    plainTextSnapshot: snapshot,
    sourceContentHash: hash,
    leadingContext: leadingContext,
    trailingContext: trailingContext,
  );
}
