import '../domain/composer_document.dart';
import '../domain/message_reference.dart';
import '../domain/value_equality.dart';

enum ReplyServiceErrorCode {
  network,
  cancelled,
  unauthenticated,
  sourceNotFound,
  sourceDeleted,
  sourceAccessDenied,
  targetNotFound,
  targetAccessDenied,
  targetReadOnly,
  protectedContent,
  secretChatBoundary,
  invalidQuoteRange,
  revisionConflict,
  rateLimited,
  malformedResponse,
  server,
}

class ReplyServiceException implements Exception {
  ReplyServiceException({
    required this.code,
    required this.message,
    required this.retryable,
    this.statusCode,
    this.cause,
    Map<String, String> details = const <String, String>{},
  }) : details = Map<String, String>.unmodifiable(details);

  final ReplyServiceErrorCode code;
  final String message;
  final bool retryable;
  final int? statusCode;
  final Object? cause;
  final Map<String, String> details;

  @override
  String toString() => 'ReplyServiceException(${code.name}): $message';
}

class SendReplyRequest {
  SendReplyRequest({
    required this.chatId,
    required this.document,
    required this.clientMessageId,
    this.replyReference,
  }) {
    if (chatId.trim().isEmpty || clientMessageId.trim().isEmpty) {
      throw ArgumentError('Chat and client message IDs must not be empty');
    }
    if (document.isEmpty && replyReference == null) {
      throw ArgumentError('Reply request has no content or reference');
    }
  }

  final String chatId;
  final ComposerDocument document;
  final MessageReference? replyReference;
  final String clientMessageId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chat_id': chatId,
    'text_blocks': document.blocks.map((block) => block.toJson()).toList(),
    if (replyReference != null) 'reply_reference': replyReference!.toJson(),
    'client_message_id': clientMessageId,
  };
}

class CrossChatReplyRequest {
  CrossChatReplyRequest({
    required this.targetChatId,
    required this.document,
    required this.sourceChatId,
    required this.sourceMessageId,
    required this.sourceRevision,
    required this.clientMessageId,
    this.sourceThreadId,
    this.quote,
  }) {
    if (targetChatId.trim().isEmpty ||
        sourceChatId.trim().isEmpty ||
        sourceMessageId.trim().isEmpty ||
        clientMessageId.trim().isEmpty) {
      throw ArgumentError('Cross-chat request IDs must not be empty');
    }
    if (targetChatId == sourceChatId) {
      throw ArgumentError('Cross-chat target must differ from source chat');
    }
    if (sourceRevision < 0) {
      throw ArgumentError.value(sourceRevision, 'sourceRevision');
    }
    if (document.isEmpty) {
      throw ArgumentError('Cross-chat reply must contain a composer block');
    }
  }

  final String targetChatId;
  final ComposerDocument document;
  final String sourceChatId;
  final String sourceMessageId;
  final String? sourceThreadId;
  final int sourceRevision;
  final QuoteFragment? quote;
  final String clientMessageId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'target_chat_id': targetChatId,
    'text_blocks': document.blocks.map((block) => block.toJson()).toList(),
    'source_chat_id': sourceChatId,
    'source_message_id': sourceMessageId,
    if (sourceThreadId != null) 'source_thread_id': sourceThreadId,
    'source_revision': sourceRevision,
    if (quote != null) 'quote': quote!.toJson(),
    'client_message_id': clientMessageId,
  };
}

class ValidateMessageReferenceRequest {
  ValidateMessageReferenceRequest({
    required this.reference,
    required this.targetChatId,
  }) {
    if (targetChatId.trim().isEmpty) {
      throw ArgumentError('Target chat ID must not be empty');
    }
  }

  final MessageReference reference;
  final String targetChatId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'target_chat_id': targetChatId,
    'reference': reference.toJson(),
  };
}

enum MessageReferenceAvailability { available, edited, deleted, inaccessible }

extension MessageReferenceAvailabilityWire on MessageReferenceAvailability {
  String get wireName => name;

  static MessageReferenceAvailability parse(Object? raw) {
    return switch (raw?.toString()) {
      'available' => MessageReferenceAvailability.available,
      'edited' => MessageReferenceAvailability.edited,
      'deleted' => MessageReferenceAvailability.deleted,
      'inaccessible' => MessageReferenceAvailability.inaccessible,
      final value => throw FormatException(
        'Unsupported reference availability: $value',
      ),
    };
  }
}

class MessageReferenceValidationResult {
  const MessageReferenceValidationResult({
    required this.allowed,
    required this.availability,
    this.currentRevision,
    this.canonicalQuote,
  });

  final bool allowed;
  final MessageReferenceAvailability availability;
  final int? currentRevision;
  final QuoteFragment? canonicalQuote;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'allowed': allowed,
    'availability': availability.wireName,
    if (currentRevision != null) 'current_revision': currentRevision,
    if (canonicalQuote != null) 'canonical_quote': canonicalQuote!.toJson(),
  };

  factory MessageReferenceValidationResult.fromJson(Map<String, dynamic> json) {
    final rawQuote = json['canonical_quote'] ?? json['canonicalQuote'];
    final rawRevision = json['current_revision'] ?? json['currentRevision'];
    return MessageReferenceValidationResult(
      allowed: json['allowed'] == true,
      availability: MessageReferenceAvailabilityWire.parse(
        json['availability'],
      ),
      currentRevision: rawRevision == null
          ? null
          : _requiredNonNegativeInt(rawRevision, 'current_revision'),
      canonicalQuote: rawQuote is Map
          ? QuoteFragment.fromJson(Map<String, dynamic>.from(rawQuote))
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageReferenceValidationResult &&
          allowed == other.allowed &&
          availability == other.availability &&
          currentRevision == other.currentRevision &&
          canonicalQuote == other.canonicalQuote;

  @override
  int get hashCode =>
      Object.hash(allowed, availability, currentRevision, canonicalQuote);
}

class ReplyContextRequest {
  ReplyContextRequest({
    required this.chatId,
    required this.messageId,
    this.threadId,
    this.beforeCount = 30,
    this.afterCount = 30,
  }) {
    if (chatId.trim().isEmpty || messageId.trim().isEmpty) {
      throw ArgumentError('Context chat and message IDs must not be empty');
    }
    if (beforeCount < 0 || afterCount < 0) {
      throw ArgumentError('Context page sizes must not be negative');
    }
  }

  final String chatId;
  final String messageId;
  final String? threadId;
  final int beforeCount;
  final int afterCount;

  Map<String, dynamic> toQueryParameters() => <String, dynamic>{
    'message_id': messageId,
    if (threadId != null) 'thread_id': threadId,
    'before': beforeCount,
    'after': afterCount,
  };
}

class ReplyContextMessage {
  const ReplyContextMessage({
    required this.id,
    required this.chatId,
    required this.authorId,
    required this.revision,
    required this.timestamp,
    required this.text,
    required this.deleted,
    required this.quotingAllowed,
  });

  final String id;
  final String chatId;
  final String authorId;
  final int revision;
  final DateTime timestamp;
  final CodableAttributedText text;
  final bool deleted;
  final bool quotingAllowed;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'chat_id': chatId,
    'author_id': authorId,
    'revision': revision,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'text': text.toJson(),
    'deleted': deleted,
    'quoting_allowed': quotingAllowed,
  };

  factory ReplyContextMessage.fromJson(Map<String, dynamic> json) {
    final rawText = json['text'];
    if (rawText is! Map) {
      throw const FormatException('Context message text is missing');
    }
    return ReplyContextMessage(
      id: _requiredString(json['id'], 'id'),
      chatId: _requiredString(json['chat_id'] ?? json['chatId'], 'chat_id'),
      authorId: _requiredString(
        json['author_id'] ?? json['authorId'],
        'author_id',
      ),
      revision: _requiredNonNegativeInt(json['revision'], 'revision'),
      timestamp: _requiredDateTime(json['timestamp'], 'timestamp'),
      text: CodableAttributedText.fromJson(Map<String, dynamic>.from(rawText)),
      deleted: json['deleted'] == true,
      quotingAllowed:
          json['quoting_allowed'] == true || json['quotingAllowed'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyContextMessage &&
          id == other.id &&
          chatId == other.chatId &&
          authorId == other.authorId &&
          revision == other.revision &&
          timestamp == other.timestamp &&
          text == other.text &&
          deleted == other.deleted &&
          quotingAllowed == other.quotingAllowed;

  @override
  int get hashCode => Object.hash(
    id,
    chatId,
    authorId,
    revision,
    timestamp,
    text,
    deleted,
    quotingAllowed,
  );
}

class ReplyMessageContext {
  ReplyMessageContext({
    required List<ReplyContextMessage> messages,
    required this.targetIndex,
    required this.hasPrevious,
    required this.hasNext,
  }) : messages = List<ReplyContextMessage>.unmodifiable(messages) {
    if (targetIndex < 0 || targetIndex >= messages.length) {
      throw RangeError.range(targetIndex, 0, messages.length - 1);
    }
  }

  final List<ReplyContextMessage> messages;
  final int targetIndex;
  final bool hasPrevious;
  final bool hasNext;

  ReplyContextMessage get target => messages[targetIndex];

  Map<String, dynamic> toJson() => <String, dynamic>{
    'messages': messages.map((message) => message.toJson()).toList(),
    'target_index': targetIndex,
    'has_previous': hasPrevious,
    'has_next': hasNext,
  };

  factory ReplyMessageContext.fromJson(Map<String, dynamic> json) {
    final rawMessages = json['messages'];
    if (rawMessages is! List || rawMessages.any((item) => item is! Map)) {
      throw const FormatException('Context messages are malformed');
    }
    return ReplyMessageContext(
      messages: rawMessages
          .map(
            (item) => ReplyContextMessage.fromJson(
              Map<String, dynamic>.from(item as Map),
            ),
          )
          .toList(growable: false),
      targetIndex: _requiredNonNegativeInt(
        json['target_index'] ?? json['targetIndex'],
        'target_index',
      ),
      hasPrevious: json['has_previous'] == true || json['hasPrevious'] == true,
      hasNext: json['has_next'] == true || json['hasNext'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyMessageContext &&
          orderedListEquals(messages, other.messages) &&
          targetIndex == other.targetIndex &&
          hasPrevious == other.hasPrevious &&
          hasNext == other.hasNext;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(messages), targetIndex, hasPrevious, hasNext);
}

class ReplySendReceipt {
  const ReplySendReceipt({
    required this.messageId,
    required this.revision,
    required this.serverTimestamp,
  });

  final String messageId;
  final int revision;
  final DateTime serverTimestamp;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'message_id': messageId,
    'revision': revision,
    'server_timestamp': serverTimestamp.toUtc().toIso8601String(),
  };

  factory ReplySendReceipt.fromJson(Map<String, dynamic> json) {
    return ReplySendReceipt(
      messageId: _requiredString(
        json['message_id'] ?? json['messageId'],
        'message_id',
      ),
      revision: _requiredNonNegativeInt(json['revision'], 'revision'),
      serverTimestamp: _requiredDateTime(
        json['server_timestamp'] ?? json['serverTimestamp'],
        'server_timestamp',
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplySendReceipt &&
          messageId == other.messageId &&
          revision == other.revision &&
          serverTimestamp == other.serverTimestamp;

  @override
  int get hashCode => Object.hash(messageId, revision, serverTimestamp);
}

abstract interface class ReplyService {
  Future<ReplySendReceipt> sendReply(SendReplyRequest request);

  Future<ReplySendReceipt> sendCrossChatReply(CrossChatReplyRequest request);

  Future<MessageReferenceValidationResult> validateReference(
    ValidateMessageReferenceRequest request,
  );

  Future<ReplyMessageContext> fetchMessageContext(ReplyContextRequest request);
}

String _requiredString(Object? raw, String field) {
  final value = raw?.toString() ?? '';
  if (value.isEmpty) throw FormatException('Missing string field: $field');
  return value;
}

int _requiredNonNegativeInt(Object? raw, String field) {
  final value = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
  if (value == null || value < 0) {
    throw FormatException('Invalid integer field: $field');
  }
  return value;
}

DateTime _requiredDateTime(Object? raw, String field) {
  final value = DateTime.tryParse(raw?.toString() ?? '');
  if (value == null) throw FormatException('Invalid date field: $field');
  return value;
}
