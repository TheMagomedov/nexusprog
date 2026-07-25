import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_models.dart';
import 'package:nexus_chat/message_editing/message_editing.dart';

import 'message_editing_test_fixtures.dart';

final class _FakeService implements MessageEditingService {
  MessageEditCapabilities capabilities = allCapabilities;
  CommitMessageEditRequest? commitRequest;
  int? expectedRevision;
  String? commitIdempotencyKey;
  int prepareCalls = 0;
  int uploadCalls = 0;
  final List<String> cancelledSessions = <String>[];
  final List<String> releasedAssets = <String>[];
  MessageEditFailure? commitFailure;
  bool mutateIdentity = false;
  bool downgradeEncryption = false;
  Completer<void>? uploadGate;
  List<MessageAssetReplacedEvent> assetEvents =
      const <MessageAssetReplacedEvent>[];

  @override
  Future<void> cancelUpload({required String sessionId}) async {
    cancelledSessions.add(sessionId);
  }

  @override
  Future<MessageEditCommitResult> commitEdit({
    required CommitMessageEditRequest request,
    required int expectedRevision,
    required String idempotencyKey,
  }) async {
    commitRequest = request;
    this.expectedRevision = expectedRevision;
    commitIdempotencyKey = idempotencyKey;
    // Ensure transport DTO cannot leak a local URI.
    final wire = request.toJson().toString();
    if (wire.contains('/private/nexus')) {
      throw StateError('Local URI leaked into commit payload');
    }
    if (commitFailure case final failure?) throw failure;
    final committedIdentity = mutateIdentity
        ? identity(reactionHash: 'mutated-reactions')
        : request.preserveIdentity;
    return MessageEditCommitResult(
      message: EditableMessageSnapshot(
        identity: committedIdentity,
        content: request.content,
        revision: MessageRevision(
          revision: expectedRevision + 1,
          editedAt: fixedNow.add(const Duration(minutes: 1)),
          editorUserId: 'user-1',
          contentHash: 'committed',
        ),
      ),
      assetEvents: assetEvents,
    );
  }

  @override
  Future<MessageEditCapabilities> fetchCapabilities({
    required String chatId,
    required String messageId,
  }) async => capabilities;

  @override
  Future<MessageEditUploadSession> prepareMediaUpload(
    PrepareMessageEditUploadRequest request,
  ) async {
    prepareCalls += 1;
    return MessageEditUploadSession(
      id: 'session-${request.clientAssetId}',
      uploadUrl: Uri.https('upload.nexus.test', '/opaque'),
      expiresAt: fixedNow.add(const Duration(hours: 1)),
      maximumBytes: 100000,
      encryptedUpload: request.metadata.encrypted,
    );
  }

  @override
  Future<void> releaseUncommittedAsset({required String assetId}) async {
    releasedAssets.add(assetId);
  }

  @override
  Future<MessageMediaItem> uploadMedia({
    required MessageEditUploadSession session,
    required Uri localUri,
    required PendingMediaMetadata metadata,
    required String clientAssetId,
    MessageEditUploadProgressCallback? onProgress,
  }) async {
    uploadCalls += 1;
    onProgress?.call(.45);
    await uploadGate?.future;
    onProgress?.call(1);
    return MessageMediaItem(
      clientAssetId: clientAssetId,
      kind: metadata.kind,
      assetVersion: asset('server-$clientAssetId'),
      mimeType: metadata.mimeType,
      fileName: metadata.fileName,
      byteSize: metadata.byteSize,
      width: metadata.width,
      height: metadata.height,
      encrypted: downgradeEncryption ? false : metadata.encrypted,
      protected: metadata.protected,
    );
  }
}

final class _Projection implements MessageEditProjection {
  int optimistic = 0;
  int confirmed = 0;
  int rollbacks = 0;
  EditableMessageContent? lastContent;

  @override
  void applyOptimistic({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent content,
    required int expectedRevision,
  }) {
    optimistic += 1;
    lastContent = content;
  }

  @override
  void confirm(EditableMessageSnapshot message) {
    confirmed += 1;
    lastContent = message.content;
  }

  @override
  void rollback({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent originalContent,
    required int originalRevision,
  }) {
    rollbacks += 1;
    lastContent = originalContent;
  }
}

final class _Cleaner implements MessageEditTemporaryFileCleaner {
  final List<Uri> cleaned = <Uri>[];

  @override
  Future<void> deleteOwnedFile(Uri uri) async => cleaned.add(uri);
}

MessageRevisionCoordinator _coordinator({
  required _FakeService service,
  _Projection? projection,
  _Cleaner? cleaner,
  MemoryMessageEditDraftStore? store,
}) => MessageRevisionCoordinator(
  service: service,
  draftStore: store ?? MemoryMessageEditDraftStore(),
  projection: projection ?? _Projection(),
  fileCleaner: cleaner ?? _Cleaner(),
  clock: () => fixedNow,
  idFactory: (namespace) => '$namespace-fixed',
);

void main() {
  group('MessageRevisionCoordinator', () {
    test(
      'text commit preserves message identity and increments revision',
      () async {
        final service = _FakeService();
        final projection = _Projection();
        final value = _coordinator(service: service, projection: projection);
        addTearDown(value.dispose);
        await value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        );
        await value.updateText(MessageTextDocument(plainText: 'Новый текст'));

        final result = await value.commit();

        expect(result.identity, identity());
        expect(result.identity.messageId, 'message-1');
        expect(result.revision.revision, 4);
        expect(service.expectedRevision, 3);
        expect(service.commitIdempotencyKey, 'draft-fixed:revision:3');
        expect(service.commitRequest?.preserveIdentity, identity());
        expect(projection.optimistic, 1);
        expect(projection.confirmed, 1);
        expect(projection.rollbacks, 0);
        expect(value.state.phase, MessageEditorPhase.completed);
      },
    );

    test('text to photo uploads durable asset before atomic commit', () async {
      final service = _FakeService();
      final cleaner = _Cleaner();
      final value = _coordinator(service: service, cleaner: cleaner);
      addTearDown(value.dispose);
      await value.open(
        accountId: 'account-1',
        message: snapshot(),
        subject: subject,
      );
      final pending = upload();
      await value.addVisualMedia(pending);

      final result = await value.commit();

      expect(service.prepareCalls, 1);
      expect(service.uploadCalls, 1);
      expect(service.commitRequest?.content.media?.isDurable, isTrue);
      expect(result.content.text?.plainText, 'Исходный текст');
      expect(
        result.content.media?.items.single.assetVersion?.assetId,
        'server-client-new-1',
      );
      expect(cleaner.cleaned, <Uri>[pending.localUri]);
    });

    test(
      'replacement retains old asset until commit and emits document event',
      () async {
        final service = _FakeService();
        final oldVersion = asset('old-asset');
        final newVersion = asset('server-new', revision: 2);
        service.assetEvents = <MessageAssetReplacedEvent>[
          MessageAssetReplacedEvent(
            chatId: 'chat-1',
            messageId: 'message-1',
            oldVersion: oldVersion,
            newVersion: newVersion,
            protected: false,
          ),
        ];
        final value = _coordinator(service: service);
        addTearDown(value.dispose);
        final events = <MessageAssetReplacedEvent>[];
        final subscription = value.assetReplacementEvents.listen(events.add);
        addTearDown(subscription.cancel);
        await value.open(
          accountId: 'account-1',
          message: snapshot(
            content: EditableMessageContent(
              text: MessageTextDocument(plainText: 'caption'),
              media: MediaCollection(
                items: <MessageMediaItem>[photo('old', assetId: 'old-asset')],
              ),
            ),
          ),
          subject: subject,
        );

        await value.replaceVisualMedia(
          clientAssetId: 'old',
          replacement: upload(clientId: 'new'),
        );
        expect(value.draft?.removedAssetIds, contains('old-asset'));
        expect(service.releasedAssets, isEmpty);
        await value.commit();

        expect(service.commitRequest?.removedAssetIds, {'old-asset'});
        expect(events, hasLength(1));
        expect(events.single.oldVersion, oldVersion);
        expect(events.single.newVersion, newVersion);
      },
    );

    test('removing final media turns caption back into text', () async {
      final service = _FakeService();
      final value = _coordinator(service: service);
      addTearDown(value.dispose);
      await value.open(
        accountId: 'account-1',
        message: snapshot(
          content: EditableMessageContent(
            text: MessageTextDocument(plainText: 'Подпись'),
            media: MediaCollection(
              items: <MessageMediaItem>[photo('old', assetId: 'old-asset')],
            ),
          ),
        ),
        subject: subject,
      );

      await value.removeAsset('old');
      expect(value.draft?.editedContent.media, isNull);
      expect(value.draft?.editedContent.text?.plainText, 'Подпись');
      await value.commit();
      expect(service.commitRequest?.content.media, isNull);
      expect(service.commitRequest?.removedAssetIds, {'old-asset'});
    });

    test(
      'revision conflict rolls back and explicitly rebases local draft',
      () async {
        final service = _FakeService();
        final projection = _Projection();
        final remote = snapshot(content: textContent('remote'), revision: 4);
        service.commitFailure = MessageEditFailure(
          MessageEditFailureCode.conflict,
          'Сообщение изменено на другом устройстве',
          remoteMessage: remote,
        );
        final value = _coordinator(service: service, projection: projection);
        addTearDown(value.dispose);
        await value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        );
        await value.updateText(MessageTextDocument(plainText: 'local'));

        await expectLater(value.commit(), throwsA(isA<MessageEditFailure>()));
        expect(value.state.phase, MessageEditorPhase.conflict);
        expect(projection.rollbacks, 1);

        await value.resolveConflict(keepLocalChanges: true);
        expect(value.draft?.baseRevision, 4);
        expect(value.draft?.originalContent.text?.plainText, 'remote');
        expect(value.draft?.editedContent.text?.plainText, 'local');
      },
    );

    test(
      'identity mutation is rejected and optimistic content rolled back',
      () async {
        final service = _FakeService()..mutateIdentity = true;
        final projection = _Projection();
        final value = _coordinator(service: service, projection: projection);
        addTearDown(value.dispose);
        await value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        );
        await value.updateText(MessageTextDocument(plainText: 'new'));

        await expectLater(
          value.commit(),
          throwsA(
            isA<MessageEditFailure>().having(
              (failure) => failure.code,
              'code',
              MessageEditFailureCode.invariantViolation,
            ),
          ),
        );
        expect(projection.rollbacks, 1);
        expect(projection.lastContent?.text?.plainText, 'Исходный текст');
      },
    );

    test(
      'cancel releases uploaded uncommitted asset and owned temp file',
      () async {
        final service = _FakeService();
        final cleaner = _Cleaner();
        service.commitFailure = const MessageEditFailure(
          MessageEditFailureCode.network,
          'offline',
          retryable: true,
        );
        final value = _coordinator(service: service, cleaner: cleaner);
        addTearDown(value.dispose);
        final pending = upload();
        await value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        );
        await value.addVisualMedia(pending);
        await expectLater(value.commit(), throwsA(isA<MessageEditFailure>()));

        await value.cancel();
        expect(service.cancelledSessions, contains('session-client-new-1'));
        expect(service.releasedAssets, contains('server-client-new-1'));
        expect(cleaner.cleaned, contains(pending.localUri));
        expect(value.state.phase, MessageEditorPhase.closed);
      },
    );

    test(
      'late upload completion cannot resurrect a cancelled editor',
      () async {
        final service = _FakeService()..uploadGate = Completer<void>();
        final store = MemoryMessageEditDraftStore();
        final value = _coordinator(service: service, store: store);
        addTearDown(value.dispose);
        await value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        );
        await value.addVisualMedia(upload());

        final commit = value.commit();
        while (service.uploadCalls == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        await value.cancel();
        service.uploadGate!.complete();

        await expectLater(
          commit,
          throwsA(
            isA<MessageEditFailure>().having(
              (failure) => failure.code,
              'code',
              MessageEditFailureCode.cancelled,
            ),
          ),
        );
        expect(value.state.phase, MessageEditorPhase.closed);
        expect(
          await store.read(
            accountId: 'account-1',
            chatId: 'chat-1',
            messageId: 'message-1',
          ),
          isNull,
        );
      },
    );

    test('E2EE upload cannot silently downgrade encryption', () async {
      final service = _FakeService()..downgradeEncryption = true;
      final value = _coordinator(service: service);
      addTearDown(value.dispose);
      await value.open(
        accountId: 'account-1',
        message: snapshot(),
        subject: subject,
      );
      await value.addVisualMedia(upload(encrypted: true));

      await expectLater(
        value.commit(),
        throwsA(
          isA<MessageEditFailure>().having(
            (failure) => failure.code,
            'code',
            MessageEditFailureCode.invariantViolation,
          ),
        ),
      );
      expect(value.state.phase, MessageEditorPhase.failed);
    });

    test(
      'changing link emits cache invalidation and clears stale preview',
      () async {
        final service = _FakeService();
        final value = _coordinator(service: service);
        addTearDown(value.dispose);
        final events = <MessageLinkPreviewInvalidatedEvent>[];
        final subscription = value.linkPreviewInvalidationEvents.listen(
          events.add,
        );
        addTearDown(subscription.cancel);
        await value.open(
          accountId: 'account-1',
          message: snapshot(
            content: textContent(
              'https://old.example/article',
              linkPreview: EditableLinkPreview(
                url: Uri.https('old.example', '/article'),
                contentHash: 'old-hash',
              ),
            ),
          ),
          subject: subject,
        );

        await value.updateText(
          MessageTextDocument(plainText: 'https://new.example/article'),
        );

        expect(value.draft?.editedContent.linkPreview, isNull);
        expect(events, hasLength(1));
        expect(events.single.previousUrl?.host, 'old.example');
        expect(events.single.currentUrl?.host, 'new.example');
      },
    );

    test('unsupported backend never falls back to delete and resend', () async {
      final value = MessageRevisionCoordinator(
        service: const UnsupportedMessageEditingService(),
        draftStore: MemoryMessageEditDraftStore(),
      );
      addTearDown(value.dispose);

      await expectLater(
        value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        ),
        throwsA(isA<MessageEditFailure>()),
      );
      expect(value.state.phase, MessageEditorPhase.failed);
    });

    test(
      'Attachment Hub bridge edits draft and returns stable message id',
      () async {
        final service = _FakeService();
        final value = _coordinator(service: service);
        addTearDown(value.dispose);
        await value.open(
          accountId: 'account-1',
          message: snapshot(),
          subject: subject,
        );
        await value.beginSelectingAttachment();
        final bridge = MessageEditAttachmentHubBridge(
          coordinator: value,
          convert: (attachment) async =>
              upload(id: attachment.id, clientId: 'picked-${attachment.id}'),
        );
        final result = await bridge.accept(
          AttachmentSendRequest(
            chatId: 'chat-1',
            category: AttachmentCategory.gallery,
            attachments: <PreparedAttachment>[
              PreparedAttachment(
                id: 'photo-1',
                category: AttachmentCategory.gallery,
                preview: AttachmentPreview(
                  kind: AttachmentPreviewKind.image,
                  title: 'Photo',
                ),
                sendPayload: AttachmentSendPayload(type: 'photo'),
              ),
            ],
          ),
        );

        expect(result.accepted, isTrue);
        expect(result.clientMessageId, 'message-1');
        expect(
          value.draft?.editedContent.media?.items.single.clientAssetId,
          'picked-photo-1',
        );
        expect(value.state.phase, MessageEditorPhase.editing);

        final committed = await value.commit();
        expect(committed.identity.messageId, 'message-1');
        expect(committed.revision.revision, 4);
        expect(service.expectedRevision, 3);
        expect(
          service.commitRequest?.content.media?.items.single.isDurable,
          isTrue,
        );
      },
    );
  });
}
