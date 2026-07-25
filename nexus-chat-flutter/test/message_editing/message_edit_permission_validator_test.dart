import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';

import 'message_editing_test_fixtures.dart';

void main() {
  const validator = MessageEditPermissionValidator(maximumUploadBytes: 5000);

  group('MessageEditPermissionValidator', () {
    test('requires author and rejects immutable/system/consumed messages', () {
      for (final value in <MessageEditSubject>[
        const MessageEditSubject(currentUserId: 'other', authorId: 'author'),
        const MessageEditSubject(
          currentUserId: 'author',
          authorId: 'author',
          systemMessage: true,
        ),
        const MessageEditSubject(
          currentUserId: 'author',
          authorId: 'author',
          consumedEphemeral: true,
        ),
        const MessageEditSubject(
          currentUserId: 'author',
          authorId: 'author',
          cryptographicallyImmutable: true,
        ),
      ]) {
        expect(
          validator
              .canOpen(
                subject: value,
                capabilities: allCapabilities,
                now: fixedNow,
              )
              .allowed,
          isFalse,
        );
      }
    });

    test('edit capability expires at boundary', () {
      final capabilities = MessageEditCapabilities(
        canEditText: true,
        canAddMedia: false,
        canReplaceMedia: false,
        canRemoveMedia: false,
        canChangeCaptionPlacement: false,
        canEditLinkPreview: false,
        maximumMediaItems: 0,
        expiresAt: fixedNow,
      );

      final decision = validator.canOpen(
        subject: subject,
        capabilities: capabilities,
        now: fixedNow,
      );
      expect(decision.reason, MessageEditBlockReason.expired);
      expect(decision.throwIfDenied, throwsA(isA<MessageEditFailure>()));
    });

    test('allows atomic replacement without independent remove permission', () {
      final old = EditableMessageContent(
        media: MediaCollection(
          items: <MessageMediaItem>[photo('old', assetId: 'old-asset')],
        ),
      );
      final pending = upload(clientId: 'new');
      final changed = EditableMessageContent(
        media: MediaCollection(items: <MessageMediaItem>[photo('new')]),
      );
      const capabilities = MessageEditCapabilities(
        canEditText: false,
        canAddMedia: false,
        canReplaceMedia: true,
        canRemoveMedia: false,
        canChangeCaptionPlacement: false,
        canEditLinkPreview: false,
        maximumMediaItems: 1,
      );

      expect(
        validator
            .validateDraft(
              draft: draft(
                original: old,
                edited: changed,
                uploads: <PendingMediaUpload>[pending],
                removed: const <String>{'old-asset'},
              ),
              capabilities: capabilities,
              now: fixedNow,
            )
            .allowed,
        isTrue,
      );
    });

    test('blocks pure removal without remove capability', () {
      final old = EditableMessageContent(
        text: MessageTextDocument(plainText: 'caption'),
        media: MediaCollection(
          items: <MessageMediaItem>[photo('old', assetId: 'old-asset')],
        ),
      );
      const capabilities = MessageEditCapabilities(
        canEditText: true,
        canAddMedia: false,
        canReplaceMedia: true,
        canRemoveMedia: false,
        canChangeCaptionPlacement: false,
        canEditLinkPreview: false,
        maximumMediaItems: 1,
      );
      final decision = validator.validateDraft(
        draft: draft(
          original: old,
          edited: textContent('caption'),
          removed: const <String>{'old-asset'},
        ),
        capabilities: capabilities,
        now: fixedNow,
      );

      expect(decision.reason, MessageEditBlockReason.capabilityDenied);
    });

    test('blocks empty, mixed and oversized/unsafe content', () {
      final empty = draft(edited: const EditableMessageContent());
      expect(
        validator
            .validateDraft(
              draft: empty,
              capabilities: allCapabilities,
              now: fixedNow,
            )
            .reason,
        MessageEditBlockReason.emptyContent,
      );

      final unsafeUpload = PendingMediaUpload(
        id: 'unsafe',
        placeholderClientAssetId: 'unsafe',
        localUri: Uri.parse('https://private.example/token?secret=1'),
        metadata: const PendingMediaMetadata(
          kind: MessageMediaKind.photo,
          fileName: 'a.jpg',
          mimeType: 'image/jpeg',
          byteSize: 100,
        ),
      );
      expect(
        validator
            .validateDraft(
              draft: draft(
                edited: EditableMessageContent(
                  media: MediaCollection(
                    items: <MessageMediaItem>[photo('unsafe')],
                  ),
                ),
                uploads: <PendingMediaUpload>[unsafeUpload],
              ),
              capabilities: allCapabilities,
              now: fixedNow,
            )
            .reason,
        MessageEditBlockReason.unsafeLocalResource,
      );

      final tooLarge = upload().copyWith();
      final oversized = PendingMediaUpload(
        id: tooLarge.id,
        placeholderClientAssetId: tooLarge.placeholderClientAssetId,
        localUri: tooLarge.localUri,
        metadata: PendingMediaMetadata(
          kind: tooLarge.metadata.kind,
          fileName: tooLarge.metadata.fileName,
          mimeType: tooLarge.metadata.mimeType,
          byteSize: 5001,
        ),
      );
      expect(
        validator
            .validateDraft(
              draft: draft(
                edited: EditableMessageContent(
                  media: MediaCollection(
                    items: <MessageMediaItem>[photo('client-new-1')],
                  ),
                ),
                uploads: <PendingMediaUpload>[oversized],
              ),
              capabilities: allCapabilities,
              now: fixedNow,
            )
            .reason,
        MessageEditBlockReason.fileTooLarge,
      );
    });

    test('blocks adding an eleventh album item', () {
      final uploads = List<PendingMediaUpload>.generate(
        11,
        (index) => upload(id: 'u$index', clientId: 'c$index'),
      );
      final changed = EditableMessageContent(
        media: MediaCollection(
          items: uploads
              .map((item) => photo(item.placeholderClientAssetId))
              .toList(),
        ),
      );

      expect(
        validator
            .validateDraft(
              draft: draft(edited: changed, uploads: uploads),
              capabilities: allCapabilities,
              now: fixedNow,
            )
            .reason,
        MessageEditBlockReason.mediaLimit,
      );
    });
  });
}
