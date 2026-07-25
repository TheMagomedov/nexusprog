import '../../replies/domain/message_reference.dart';
import '../domain/ephemeral_media_models.dart';

/// Builds the canonical Replies 2.0 reference. No second reference model is
/// introduced, and protected caption/thumbnail/URL data never crosses this
/// boundary.
MessageReference buildGenericEphemeralMessageReference({
  required String referenceId,
  required EphemeralMediaMessage source,
  required String sourceChatTitleSnapshot,
  required String sourceAuthorNameSnapshot,
}) => MessageReference(
  id: referenceId,
  sourceChatId: source.chatId,
  sourceMessageId: source.id,
  sourceAuthorId: source.senderId,
  sourceRevision: source.version,
  sourceTimestamp: source.createdAt,
  sourceChatTitleSnapshot: sourceChatTitleSnapshot,
  sourceAuthorNameSnapshot: sourceAuthorNameSnapshot,
  referenceType: MessageReferenceType.genericEphemeral,
  quote: null,
  mediaPreview: QuotedMediaPreview(
    kind: switch (source.mediaType) {
      EphemeralMediaType.photo => MessageContentType.photo,
      EphemeralMediaType.video => MessageContentType.video,
    },
    thumbnailUrl: null,
    captionQuote: null,
  ),
);
