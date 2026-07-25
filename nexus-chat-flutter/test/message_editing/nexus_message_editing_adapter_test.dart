import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/replies/domain/reply_metadata.dart';
import 'package:nexus_chat/threads/domain/message_thread_summary.dart';

import 'message_editing_test_fixtures.dart';

MessageAttachment confirmedPhoto({String assetId = 'asset-original'}) {
  return MessageAttachment(
    url: 'https://cdn.test/$assetId.jpg?display=1',
    type: 'image',
    assetId: assetId,
    assetRevision: 2,
    checksum: 'sha256-$assetId',
    mimeType: 'image/jpeg',
    assetCreatedAt: fixedNow.subtract(const Duration(days: 2)),
    malwareScanComplete: true,
    name: '$assetId.jpg',
    size: 4096,
    width: 1200,
    height: 800,
  );
}

Message baseMessage({
  List<MessageAttachment>? attachments,
  String text = 'Исходная подпись',
}) {
  return Message(
    id: 'message-1',
    clientMessageId: 'client-message-1',
    chatId: 'chat-1',
    text: text,
    attachments: attachments ?? <MessageAttachment>[confirmedPhoto()],
    senderId: 'user-1',
    senderName: 'Amir',
    timestamp: fixedNow.subtract(const Duration(days: 3)),
    updatedAt: fixedNow.subtract(const Duration(days: 2)),
    readAt: fixedNow.subtract(const Duration(days: 1)),
    isMe: true,
    isEdited: true,
    isPinned: true,
    status: MessageStatus.read,
    replyToId: 'reply-1',
    replyMetadata: const ReplyMetadata(
      replyToMessageId: 'reply-1',
      threadRootMessageId: 'thread-root',
      threadSequence: 4,
    ),
    threadSummary: MessageThreadSummary(
      rootMessageId: 'thread-root',
      replyCount: 3,
      unreadReplyCount: 1,
      participantIds: const <String>['user-2', 'user-3'],
    ),
    reactions: const <MessageReaction>[
      MessageReaction(
        emoji: '❤️',
        count: 2,
        userIds: <String>['user-2', 'user-3'],
        isMine: false,
      ),
    ],
    viewsCount: 12,
    mediaCaption: CaptionDocument(plainText: text),
    captionPlacement: MediaCaptionPlacement.above,
    revision: 7,
    serverSequence: 88,
    clientSequence: 9,
  );
}

void main() {
  group('NexusMessageEditingAdapter', () {
    const adapter = NexusMessageEditingAdapter();

    test('snapshots confirmed assets and immutable message relationships', () {
      final message = baseMessage();

      final request = adapter.beginRequest(
        accountId: 'account-1',
        currentUserId: 'user-1',
        message: message,
      );

      final identity = request.snapshot.identity;
      final item = request.snapshot.content.media!.items.single;
      expect(identity.messageId, message.id);
      expect(identity.originalSentAt, message.timestamp.toUtc());
      expect(identity.threadRootMessageId, 'thread-root');
      expect(identity.replyReferenceIds, <String>['reply-1']);
      expect(identity.pinnedReference, 'pin:message-1');
      expect(
        request.snapshot.content.captionPlacement,
        MediaCaptionPlacement.above,
      );
      expect(item.assetVersion?.assetId, 'asset-original');
      expect(item.assetVersion?.revision, 2);
      expect(item.assetVersion?.checksum, 'sha256-asset-original');
      expect(item.remoteReference, contains('cdn.test'));
      expect(item.mimeType, 'image/jpeg');
    });

    test(
      'default resolver rejects incomplete or unverified asset metadata',
      () {
        final message = baseMessage(
          attachments: const <MessageAttachment>[
            MessageAttachment(
              url: 'https://signed.test/file.jpg?secret=1',
              type: 'image',
              assetId: 'asset-unverified',
              assetRevision: 1,
              checksum: 'sha256-unverified',
              mimeType: 'image/jpeg',
            ),
          ],
        );

        expect(
          () => adapter.beginRequest(
            accountId: 'account-1',
            currentUserId: 'user-1',
            message: message,
          ),
          throwsA(
            isA<MessageEditFailure>().having(
              (failure) => failure.code,
              'code',
              MessageEditFailureCode.invalidAsset,
            ),
          ),
        );
      },
    );

    test(
      'projection changes revision content but preserves message identity',
      () {
        final original = baseMessage();
        final identity = adapter.identityOf(original);
        final replacementVersion = DocumentAssetVersion(
          assetId: 'asset-new',
          revision: 4,
          checksum: 'sha256-new',
          createdAt: fixedNow,
        );
        final edited = EditableMessageSnapshot(
          identity: identity,
          content: EditableMessageContent(
            text: MessageTextDocument(plainText: 'Новая подпись'),
            media: MediaCollection(
              items: <MessageMediaItem>[
                MessageMediaItem(
                  clientAssetId: 'client-new',
                  kind: MessageMediaKind.video,
                  assetVersion: replacementVersion,
                  mimeType: 'video/mp4',
                  fileName: 'new.mp4',
                  byteSize: 9000,
                  width: 1920,
                  height: 1080,
                  durationMilliseconds: 2500,
                  remoteReference: 'https://cdn.test/new.mp4',
                  encrypted: true,
                  protected: false,
                ),
              ],
            ),
            captionPlacement: MediaCaptionPlacement.below,
          ),
          revision: MessageRevision(
            revision: 8,
            editedAt: fixedNow,
            editorUserId: 'user-1',
            contentHash: 'server-hash',
          ),
        );

        final projected = adapter.project(original, edited);

        expect(projected.id, original.id);
        expect(projected.clientMessageId, original.clientMessageId);
        expect(projected.timestamp, original.timestamp);
        expect(
          identical(projected.replyMetadata, original.replyMetadata),
          isTrue,
        );
        expect(
          identical(projected.threadSummary, original.threadSummary),
          isTrue,
        );
        expect(identical(projected.reactions, original.reactions), isTrue);
        expect(projected.isPinned, isTrue);
        expect(projected.readAt, original.readAt);
        expect(projected.status, original.status);
        expect(projected.serverSequence, original.serverSequence);
        expect(projected.text, 'Новая подпись');
        expect(projected.revision, 8);
        expect(projected.captionPlacement, MediaCaptionPlacement.below);
        final attachment = projected.attachments.single;
        expect(attachment.assetId, 'asset-new');
        expect(attachment.assetRevision, 4);
        expect(attachment.checksum, 'sha256-new');
        expect(attachment.mimeType, 'video/mp4');
        expect(attachment.assetCreatedAt, fixedNow);
        expect(attachment.encrypted, isTrue);
        expect(attachment.malwareScanComplete, isTrue);
      },
    );

    test('maps a confirmed document without visual album coercion', () {
      final createdAt = fixedNow.subtract(const Duration(hours: 2));
      final message = baseMessage(
        attachments: <MessageAttachment>[
          MessageAttachment(
            url: 'https://cdn.test/report.pdf',
            type: 'file',
            assetId: 'document-1',
            assetRevision: 5,
            checksum: 'sha256-document-1',
            mimeType: 'application/pdf',
            assetCreatedAt: createdAt,
            encrypted: true,
            malwareScanComplete: true,
            name: 'report.pdf',
            size: 12000,
          ),
        ],
      );

      final content = adapter.contentOf(message);

      expect(content.media, isNull);
      expect(content.file?.assetVersion?.assetId, 'document-1');
      expect(content.file?.assetVersion?.revision, 5);
      expect(content.file?.mimeType, 'application/pdf');
      expect(content.file?.encrypted, isTrue);
      expect(content.captionPlacement, MediaCaptionPlacement.above);
    });

    test('callback projection rolls optimistic content back exactly', () {
      var stored = baseMessage();
      final original = stored;
      final projection = NexusMessageEditProjection(
        adapter: adapter,
        currentMessage: () => stored,
        replaceMessage: (message) => stored = message,
      );
      final content = EditableMessageContent(
        text: MessageTextDocument(plainText: 'Оптимистичный текст'),
      );

      projection.applyOptimistic(
        identity: adapter.identityOf(original),
        content: content,
        expectedRevision: original.revision,
      );
      expect(stored.text, 'Оптимистичный текст');
      expect(stored.id, original.id);

      projection.rollback(
        identity: adapter.identityOf(original),
        originalContent: adapter.contentOf(original),
        originalRevision: original.revision,
      );
      expect(identical(stored, original), isTrue);
    });

    test('does not treat voice and service media as editable documents', () {
      final message = baseMessage(
        attachments: <MessageAttachment>[
          confirmedPhoto().copyWith(type: 'voice', mimeType: 'audio/ogg'),
        ],
      );

      expect(
        () => adapter.contentOf(message),
        throwsA(
          isA<MessageEditFailure>().having(
            (failure) => failure.code,
            'code',
            MessageEditFailureCode.incompatibleMedia,
          ),
        ),
      );
    });
  });
}
