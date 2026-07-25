import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/integration/media_draft_reply_adapter.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';

void main() {
  MessageReference reference({
    MessageReferenceType type = MessageReferenceType.reply,
    Uri? thumbnail,
  }) => MessageReference(
    id: 'reference-1',
    sourceChatId: 'chat-1',
    sourceMessageId: 'message-1',
    sourceAuthorId: 'author-1',
    sourceRevision: 3,
    sourceTimestamp: DateTime.utc(2026, 7, 14),
    sourceChatTitleSnapshot: 'Nexus',
    sourceAuthorNameSnapshot: 'Amir',
    referenceType: type,
    mediaPreview: QuotedMediaPreview(
      kind: MessageContentType.photo,
      thumbnailUrl: thumbnail,
    ),
  );

  test('canonical reply round-trips through the neutral draft boundary', () {
    final original = reference(thumbnail: Uri.parse('https://cdn.test/a.jpg'));

    final decoded = decodeMediaDraftReplyReference(
      encodeMediaDraftReplyReference(original),
    );

    expect(decoded, original);
  });

  test('protected encoding retains media kind but removes thumbnail', () {
    final encoded = encodeProtectedMediaDraftReplyReference(
      reference(thumbnail: Uri.parse('https://cdn.test/private.jpg')),
      targetChatId: 'chat-1',
    )!;
    final decoded = decodeMediaDraftReplyReference(encoded)!;

    expect(decoded.mediaPreview?.kind, MessageContentType.photo);
    expect(decoded.mediaPreview?.thumbnailUrl, isNull);
  });
}
