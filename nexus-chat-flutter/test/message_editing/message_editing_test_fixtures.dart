import 'package:nexus_chat/message_editing/message_editing.dart';

final fixedNow = DateTime.utc(2026, 7, 14, 9);

DocumentAssetVersion asset(String id, {int revision = 1, String? checksum}) =>
    DocumentAssetVersion(
      assetId: id,
      revision: revision,
      checksum: checksum ?? 'sha256-$id-$revision',
      createdAt: fixedNow,
    );

MessageMediaItem photo(
  String clientId, {
  String? assetId,
  bool encrypted = false,
  bool protected = false,
}) => MessageMediaItem(
  clientAssetId: clientId,
  kind: MessageMediaKind.photo,
  assetVersion: assetId == null ? null : asset(assetId),
  mimeType: 'image/jpeg',
  fileName: '$clientId.jpg',
  byteSize: 1024,
  width: 100,
  height: 100,
  encrypted: encrypted,
  protected: protected,
);

MessageMediaItem video(String clientId, {String? assetId}) => MessageMediaItem(
  clientAssetId: clientId,
  kind: MessageMediaKind.video,
  assetVersion: assetId == null ? null : asset(assetId),
  mimeType: 'video/mp4',
  fileName: '$clientId.mp4',
  byteSize: 2048,
  width: 1920,
  height: 1080,
  durationMilliseconds: 1000,
);

EditableMessageContent textContent(
  String value, {
  EditableLinkPreview? linkPreview,
}) => EditableMessageContent(
  text: MessageTextDocument(plainText: value),
  linkPreview: linkPreview,
);

MessageIdentitySnapshot identity({
  String messageId = 'message-1',
  String reactionHash = 'reactions-v4',
}) => MessageIdentitySnapshot(
  chatId: 'chat-1',
  messageId: messageId,
  authorId: 'user-1',
  originalSentAt: fixedNow.subtract(const Duration(days: 1)),
  threadRootMessageId: 'thread-root',
  replyReferenceIds: const <String>['reply-1', 'reply-2'],
  reactionStateHash: reactionHash,
  readStateToken: 'read-v2',
  pinnedReference: 'pin-7',
  deepLinkKey: 'deep-message-1',
);

EditableMessageSnapshot snapshot({
  EditableMessageContent? content,
  int revision = 3,
  MessageIdentitySnapshot? messageIdentity,
}) => EditableMessageSnapshot(
  identity: messageIdentity ?? identity(),
  content: content ?? textContent('Исходный текст'),
  revision: MessageRevision(
    revision: revision,
    editedAt: fixedNow.subtract(const Duration(hours: 1)),
    editorUserId: 'user-1',
    contentHash: 'hash-$revision',
  ),
);

const allCapabilities = MessageEditCapabilities(
  canEditText: true,
  canAddMedia: true,
  canReplaceMedia: true,
  canRemoveMedia: true,
  canChangeCaptionPlacement: true,
  canEditLinkPreview: true,
  maximumMediaItems: 10,
);

const subject = MessageEditSubject(currentUserId: 'user-1', authorId: 'user-1');

PendingMediaUpload upload({
  String id = 'upload-1',
  String clientId = 'client-new-1',
  MessageMediaKind kind = MessageMediaKind.photo,
  bool encrypted = false,
  bool protected = false,
}) => PendingMediaUpload(
  id: id,
  placeholderClientAssetId: clientId,
  localUri: Uri.file('/private/nexus/edit/$id.bin'),
  metadata: PendingMediaMetadata(
    kind: kind,
    fileName: kind == MessageMediaKind.document ? '$id.pdf' : '$id.jpg',
    mimeType: kind == MessageMediaKind.document
        ? 'application/pdf'
        : kind == MessageMediaKind.video
        ? 'video/mp4'
        : 'image/jpeg',
    byteSize: 1000,
    width: kind == MessageMediaKind.document ? null : 100,
    height: kind == MessageMediaKind.document ? null : 100,
    encrypted: encrypted,
    protected: protected,
  ),
);

MessageEditDraft draft({
  EditableMessageContent? original,
  EditableMessageContent? edited,
  List<PendingMediaUpload> uploads = const <PendingMediaUpload>[],
  Set<String> removed = const <String>{},
}) {
  final base = original ?? textContent('old');
  return MessageEditDraft(
    id: 'draft-1',
    accountId: 'account-1',
    chatId: 'chat-1',
    messageId: 'message-1',
    baseRevision: 3,
    originalContent: base,
    editedContent: edited ?? base,
    newUploads: uploads,
    removedAssetIds: removed,
    updatedAt: fixedNow,
  );
}
