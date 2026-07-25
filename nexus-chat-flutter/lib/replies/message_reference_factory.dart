import '../models/message.dart';
import 'domain/message_reference.dart';

/// The only adapter from the legacy chat [Message] into the canonical
/// Replies 2.0 reference. Protected media is deliberately reduced to a
/// generic, non-exportable reference at this boundary.
MessageReference messageReferenceFor(
  Message message, {
  QuoteFragment? quote,
  String sourceChatTitle = '',
  String? targetChatId,
}) {
  final crossChat = targetChatId != null && targetChatId != message.chatId;
  if (message.isEphemeral && crossChat) {
    throw ArgumentError('Ephemeral references cannot cross chat boundaries');
  }

  final kind = _contentType(message);
  final isThreadReply = message.threadRootMessageId?.isNotEmpty == true;
  final referenceType = message.isEphemeral
      ? MessageReferenceType.genericEphemeral
      : crossChat
      ? MessageReferenceType.crossChatReply
      : quote != null
      ? MessageReferenceType.quote
      : isThreadReply
      ? MessageReferenceType.threadReply
      : MessageReferenceType.reply;

  final thumbnail = message.isEphemeral ? null : _firstSafeThumbnail(message);
  return MessageReference(
    id: 'ref:${message.chatId}:${message.id}:${message.revision}',
    sourceChatId: message.chatId,
    sourceMessageId: message.id,
    sourceThreadId: message.isEphemeral ? null : message.threadRootMessageId,
    sourceAuthorId: message.senderId.isEmpty
        ? 'unknown-author'
        : message.senderId,
    sourceRevision: message.revision,
    sourceTimestamp: message.timestamp.toUtc(),
    sourceChatTitleSnapshot: sourceChatTitle,
    sourceAuthorNameSnapshot: message.senderName,
    quote: message.isEphemeral ? null : quote,
    mediaPreview: kind == MessageContentType.text
        ? null
        : QuotedMediaPreview(kind: kind, thumbnailUrl: thumbnail),
    referenceType: referenceType,
  );
}

MessageContentType _contentType(Message message) {
  // Keep one-time replies generic while preserving only enough type
  // information for the non-content label. `other` is deliberately used for
  // a one-time video note so it cannot be confused with an ordinary protected
  // video snapshot by downstream renderers.
  if (message.isOneTimeVoice) return MessageContentType.voice;
  if (message.isOneTimeVideoNote) return MessageContentType.other;
  final protectedType = message.ephemeralMedia?.mediaType.wireName;
  if (protectedType == 'video') return MessageContentType.video;
  if (protectedType == 'photo' ||
      (message.isEphemeral && message.attachments.isEmpty)) {
    return MessageContentType.photo;
  }
  if (message.attachments.isEmpty) return MessageContentType.text;
  final raw = message.attachments.first.type.trim().toLowerCase();
  if (raw.contains('image') || raw == 'photo') {
    return MessageContentType.photo;
  }
  if (raw.contains('video')) return MessageContentType.video;
  if (raw.contains('voice') || raw.contains('audio')) {
    return MessageContentType.voice;
  }
  if (raw.contains('sticker')) return MessageContentType.sticker;
  if (raw.contains('file') || raw.contains('document')) {
    return MessageContentType.file;
  }
  return MessageContentType.other;
}

Uri? _firstSafeThumbnail(Message message) {
  if (message.attachments.isEmpty) return null;
  final attachment = message.attachments.first;
  final raw = attachment.thumbnail?.trim();
  if (raw == null || raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  return uri?.hasScheme == true ? uri : null;
}
