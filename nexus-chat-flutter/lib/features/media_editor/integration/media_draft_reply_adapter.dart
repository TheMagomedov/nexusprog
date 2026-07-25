import '../../replies/domain/message_reference.dart';
import '../domain/media_editor_models.dart';

/// The single boundary between Replies 2.0 and the dependency-neutral media
/// draft model. Callers must not hand-build reply JSON in editor flows.
NeutralReplyReference? encodeMediaDraftReplyReference(
  MessageReference? reference,
) {
  if (reference == null) return null;
  return <String, Object?>{
    for (final entry in reference.toJson().entries) entry.key: entry.value,
  };
}

MessageReference? decodeMediaDraftReplyReference(
  NeutralReplyReference? reference,
) {
  if (reference == null) return null;
  return MessageReference.fromJson(<String, dynamic>{
    for (final entry in reference.entries) entry.key: entry.value,
  });
}

/// Converts the canonical reply to its protected representation before an
/// ephemeral policy is committed to the draft.
NeutralReplyReference? encodeProtectedMediaDraftReplyReference(
  MessageReference? reference, {
  required String targetChatId,
}) => sanitizeReplyReferenceForEphemeralMedia(
  encodeMediaDraftReplyReference(reference),
  targetChatId: targetChatId,
);
