import 'package:nexus_chat/replies/domain/message_reference.dart';

MessageReference testReference({
  String id = 'reference-1',
  String chatId = 'chat-1',
  String messageId = 'message-1',
  String authorId = 'author-1',
  String authorName = 'Иван',
  String? threadRootId,
  QuoteFragment? quote,
  MessageReferenceType? type,
}) => MessageReference(
  id: id,
  sourceChatId: chatId,
  sourceMessageId: messageId,
  sourceThreadId: threadRootId,
  sourceAuthorId: authorId,
  sourceRevision: 2,
  sourceTimestamp: DateTime.utc(2026, 7, 14, 12),
  sourceChatTitleSnapshot: 'Nexus',
  sourceAuthorNameSnapshot: authorName,
  quote: quote,
  referenceType:
      type ??
      (quote != null
          ? MessageReferenceType.quote
          : threadRootId != null
          ? MessageReferenceType.threadReply
          : MessageReferenceType.reply),
);
