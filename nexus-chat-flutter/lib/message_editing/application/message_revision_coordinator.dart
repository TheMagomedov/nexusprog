import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/media_editor/domain/media_editor_models.dart';
import '../data/message_edit_draft_store.dart';
import '../data/message_editing_service.dart';
import '../domain/message_editing_models.dart';
import 'message_edit_permission_validator.dart';

abstract interface class MessageEditProjection {
  void applyOptimistic({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent content,
    required int expectedRevision,
  });

  void confirm(EditableMessageSnapshot message);

  void rollback({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent originalContent,
    required int originalRevision,
  });
}

final class NoopMessageEditProjection implements MessageEditProjection {
  const NoopMessageEditProjection();

  @override
  void applyOptimistic({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent content,
    required int expectedRevision,
  }) {}

  @override
  void confirm(EditableMessageSnapshot message) {}

  @override
  void rollback({
    required MessageIdentitySnapshot identity,
    required EditableMessageContent originalContent,
    required int originalRevision,
  }) {}
}

typedef MessageEditClock = DateTime Function();
typedef MessageEditIdFactory = String Function(String namespace);

/// Owns exactly one edit transaction at a time.
///
/// Attachment pickers and media editors mutate only [MessageEditDraft]. Chat
/// list projection is touched after all new assets are durable, and every
/// projection can be rolled back until the atomic server commit is confirmed.
final class MessageRevisionCoordinator extends ChangeNotifier {
  MessageRevisionCoordinator({
    required this.service,
    required this.draftStore,
    this.permissionValidator = const MessageEditPermissionValidator(),
    this.projection = const NoopMessageEditProjection(),
    this.fileCleaner = const NoopMessageEditTemporaryFileCleaner(),
    MessageEditClock? clock,
    MessageEditIdFactory? idFactory,
  }) : _clock = clock ?? DateTime.now,
       _idFactory = idFactory ?? _defaultIdFactory;

  final MessageEditingService service;
  final MessageEditDraftStore draftStore;
  final MessageEditPermissionValidator permissionValidator;
  final MessageEditProjection projection;
  final MessageEditTemporaryFileCleaner fileCleaner;
  final MessageEditClock _clock;
  final MessageEditIdFactory _idFactory;

  MessageEditorState _state = const MessageEditorState.closed();
  MessageEditorState get state => _state;

  MessageEditCapabilities? _capabilities;
  MessageEditCapabilities? get capabilities => _capabilities;
  MessageIdentitySnapshot? _identity;
  MessageEditCancellation? _operation;
  bool _optimisticApplied = false;
  bool _disposed = false;

  final StreamController<MessageAssetReplacedEvent> _assetEvents =
      StreamController<MessageAssetReplacedEvent>.broadcast(sync: true);
  final StreamController<MessageLinkPreviewInvalidatedEvent> _linkEvents =
      StreamController<MessageLinkPreviewInvalidatedEvent>.broadcast(
        sync: true,
      );

  Stream<MessageAssetReplacedEvent> get assetReplacementEvents =>
      _assetEvents.stream;
  Stream<MessageLinkPreviewInvalidatedEvent>
  get linkPreviewInvalidationEvents => _linkEvents.stream;

  MessageEditDraft? get draft => _state.draft;
  bool get canCommit =>
      draft?.hasChanges == true &&
      _state.phase == MessageEditorPhase.editing &&
      _capabilities != null;

  Future<void> open({
    required String accountId,
    required EditableMessageSnapshot message,
    required MessageEditSubject subject,
  }) async {
    _ensureAlive();
    if (_state.phase != MessageEditorPhase.closed &&
        _state.phase != MessageEditorPhase.completed &&
        _state.phase != MessageEditorPhase.failed) {
      throw StateError('A message edit transaction is already open');
    }
    _setState(MessageEditorState.opening(message.identity.messageId));
    try {
      final caps = await service.fetchCapabilities(
        chatId: message.identity.chatId,
        messageId: message.identity.messageId,
      );
      permissionValidator
          .canOpen(subject: subject, capabilities: caps, now: _clock())
          .throwIfDenied();
      final restored = await draftStore.read(
        accountId: accountId,
        chatId: message.identity.chatId,
        messageId: message.identity.messageId,
      );
      final usableRestored =
          restored != null &&
          restored.baseRevision == message.revision.revision;
      if (restored != null && !usableRestored) {
        await draftStore.delete(
          accountId: accountId,
          chatId: message.identity.chatId,
          messageId: message.identity.messageId,
        );
      }
      final nextDraft = usableRestored
          ? restored
          : MessageEditDraft(
              id: _idFactory('draft'),
              accountId: accountId,
              chatId: message.identity.chatId,
              messageId: message.identity.messageId,
              baseRevision: message.revision.revision,
              originalContent: message.content,
              editedContent: message.content,
              updatedAt: _clock().toUtc(),
            );
      _capabilities = caps;
      _identity = message.identity;
      _optimisticApplied = false;
      await draftStore.save(nextDraft);
      _setState(MessageEditorState.editing(nextDraft));
    } on MessageEditFailure catch (failure) {
      _setState(MessageEditorState.failed(failure));
      rethrow;
    } catch (_) {
      final failure = const MessageEditFailure(
        MessageEditFailureCode.network,
        'Не удалось открыть редактор сообщения',
        retryable: true,
      );
      _setState(MessageEditorState.failed(failure));
      throw failure;
    }
  }

  Future<void> beginSelectingAttachment() async {
    final current = _editingDraft();
    _setState(MessageEditorState.selectingAttachment(current));
  }

  Future<void> resumeEditing() async {
    final current = draft;
    if (current == null) throw StateError('No message edit draft');
    _setState(MessageEditorState.editing(current));
  }

  Future<void> updateText(MessageTextDocument? text) async {
    final current = _editingDraft(allowAttachmentSelection: true);
    final oldPreview = current.editedContent.linkPreview;
    final links = extractHttpLinks(text?.plainText ?? '');
    EditableLinkPreview? nextPreview = oldPreview;
    if (oldPreview != null && !links.contains(oldPreview.url)) {
      nextPreview = null;
      _emitLinkInvalidation(oldPreview.url, links.firstOrNull);
    } else if (oldPreview != null && links.firstOrNull != oldPreview.url) {
      nextPreview = oldPreview.markStale();
      _emitLinkInvalidation(oldPreview.url, links.firstOrNull);
    }
    await _replaceDraft(
      current.copyWith(
        editedContent: current.editedContent.copyWith(
          text: text,
          clearText: text == null,
          linkPreview: nextPreview,
          clearLinkPreview: nextPreview == null,
        ),
      ),
    );
  }

  Future<void> setCaptionPlacement(MediaCaptionPlacement placement) async {
    final current = _editingDraft(allowAttachmentSelection: true);
    await _replaceDraft(
      current.copyWith(
        editedContent: current.editedContent.copyWith(
          captionPlacement: placement,
        ),
      ),
    );
  }

  Future<void> addVisualMedia(PendingMediaUpload upload) async {
    if (upload.metadata.kind == MessageMediaKind.document) {
      throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Для документа используйте добавление файла',
      );
    }
    final current = _editingDraft(allowAttachmentSelection: true);
    if (current.editedContent.file != null) {
      throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Сначала замените документ на фото или видео',
      );
    }
    final items = <MessageMediaItem>[
      ...?current.editedContent.media?.items,
      _placeholder(upload),
    ];
    await _replaceDraft(
      current.copyWith(
        editedContent: current.editedContent.copyWith(
          media: MediaCollection(items: items),
        ),
        newUploads: <PendingMediaUpload>[...current.newUploads, upload],
      ),
    );
  }

  Future<void> replaceVisualMedia({
    required String clientAssetId,
    required PendingMediaUpload replacement,
  }) async {
    if (replacement.metadata.kind == MessageMediaKind.document) {
      throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Документ нельзя поместить в фотоальбом',
      );
    }
    final current = _editingDraft(allowAttachmentSelection: true);
    final media = current.editedContent.media;
    if (media == null) throw StateError('Message has no visual media');
    final index = media.items.indexWhere(
      (item) => item.clientAssetId == clientAssetId,
    );
    if (index < 0) throw StateError('Media item not found');
    final oldItem = media.items[index];
    final replacedPending = current.newUploads
        .where((item) => item.placeholderClientAssetId == oldItem.clientAssetId)
        .toList(growable: false);
    for (final pending in replacedPending) {
      await _cancelAndCleanUpload(pending, releaseUploaded: true);
    }
    final items = media.items.toList()..[index] = _placeholder(replacement);
    final removed = current.removedAssetIds.toSet();
    final oldAssetId = oldItem.assetVersion?.assetId;
    if (oldAssetId != null) removed.add(oldAssetId);
    final uploads =
        current.newUploads
            .where((item) => item.placeholderClientAssetId != clientAssetId)
            .toList()
          ..add(replacement);
    await _replaceDraft(
      current.copyWith(
        editedContent: current.editedContent.copyWith(
          media: MediaCollection(items: items),
        ),
        newUploads: uploads,
        removedAssetIds: removed,
      ),
    );
  }

  Future<void> setDocument(
    PendingMediaUpload upload, {
    bool replaceVisualMedia = false,
  }) async {
    if (upload.metadata.kind != MessageMediaKind.document) {
      throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Выбранный файл не является документом',
      );
    }
    final current = _editingDraft(allowAttachmentSelection: true);
    if (current.editedContent.media != null && !replaceVisualMedia) {
      throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Фото и документ нельзя объединить в одном сообщении',
      );
    }
    final removed = current.removedAssetIds.toSet()
      ..addAll(_durableAssetIds(current.editedContent));
    for (final pending in current.newUploads) {
      if (pending.id == upload.id) continue;
      await _cancelAndCleanUpload(pending, releaseUploaded: true);
    }
    final placeholder = MessageFile(
      clientAssetId: upload.placeholderClientAssetId,
      fileName: upload.metadata.fileName,
      mimeType: upload.metadata.mimeType,
      byteSize: upload.metadata.byteSize,
      localPreviewUri: upload.localUri,
      encrypted: upload.metadata.encrypted,
      protected: upload.metadata.protected,
    );
    await _replaceDraft(
      current.copyWith(
        editedContent: current.editedContent.copyWith(
          media: null,
          clearMedia: true,
          file: placeholder,
        ),
        newUploads: <PendingMediaUpload>[upload],
        removedAssetIds: removed,
      ),
    );
  }

  Future<void> removeAsset(String clientAssetId) async {
    final current = _editingDraft(allowAttachmentSelection: true);
    var content = current.editedContent;
    final removed = current.removedAssetIds.toSet();
    final removedUploads = current.newUploads
        .where((upload) => upload.placeholderClientAssetId == clientAssetId)
        .toList(growable: false);
    final uploads = current.newUploads
        .where((upload) => upload.placeholderClientAssetId != clientAssetId)
        .toList(growable: false);
    if (content.file?.clientAssetId == clientAssetId) {
      final assetId = content.file?.assetVersion?.assetId;
      if (assetId != null) removed.add(assetId);
      content = content.copyWith(clearFile: true);
    } else if (content.media != null) {
      final matched = content.media!.items
          .where((item) => item.clientAssetId == clientAssetId)
          .firstOrNull;
      if (matched == null) throw StateError('Media item not found');
      final assetId = matched.assetVersion?.assetId;
      if (assetId != null) removed.add(assetId);
      final next = content.media!.items
          .where((item) => item.clientAssetId != clientAssetId)
          .toList(growable: false);
      content = content.copyWith(
        media: next.isEmpty ? null : MediaCollection(items: next),
        clearMedia: next.isEmpty,
      );
    } else {
      throw StateError('Media item not found');
    }
    for (final upload in removedUploads) {
      await _cancelAndCleanUpload(upload, releaseUploaded: true);
    }
    await _replaceDraft(
      current.copyWith(
        editedContent: content,
        newUploads: uploads,
        removedAssetIds: removed,
      ),
    );
  }

  Future<void> reorderMedia(int oldIndex, int newIndex) async {
    final current = _editingDraft(allowAttachmentSelection: true);
    final media = current.editedContent.media;
    if (media == null) throw StateError('Message has no album');
    await _replaceDraft(
      current.copyWith(
        editedContent: current.editedContent.copyWith(
          media: media.reordered(oldIndex, newIndex),
        ),
      ),
    );
  }

  Future<EditableMessageSnapshot> commit() async {
    final current = _editingDraft();
    final caps = _capabilities;
    final identity = _identity;
    if (caps == null || identity == null) {
      throw StateError('Message editor is not initialized');
    }
    if (!current.hasChanges) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidContent,
        'Нет изменений для сохранения',
      );
    }
    permissionValidator
        .validateDraft(draft: current, capabilities: caps, now: _clock())
        .throwIfDenied();

    final cancellation = MessageEditCancellation();
    _operation = cancellation;
    var working = current.copyWith(
      state: MessageEditDraftState.preparingMedia,
      updatedAt: _clock().toUtc(),
    );
    try {
      if (working.newUploads.isNotEmpty) {
        _setState(MessageEditorState.processingMedia(working, 0));
      }
      working = await _uploadPending(working, cancellation);
      cancellation.throwIfCancelled();
      permissionValidator
          .validateDraft(draft: working, capabilities: caps, now: _clock())
          .throwIfDenied();
      working = working.copyWith(
        state: MessageEditDraftState.committing,
        updatedAt: _clock().toUtc(),
      );
      await draftStore.save(working);
      _setState(MessageEditorState.committing(working));

      projection.applyOptimistic(
        identity: identity,
        content: working.editedContent,
        expectedRevision: working.baseRevision,
      );
      _optimisticApplied = true;
      final result = await service.commitEdit(
        request: CommitMessageEditRequest(
          chatId: working.chatId,
          messageId: working.messageId,
          content: working.editedContent,
          removedAssetIds: working.removedAssetIds,
          preserveIdentity: identity,
        ),
        expectedRevision: working.baseRevision,
        idempotencyKey: '${working.id}:revision:${working.baseRevision}',
      );
      cancellation.throwIfCancelled();
      _verifyCommit(result, identity, working.baseRevision);
      projection.confirm(result.message);
      _optimisticApplied = false;
      for (final event in result.assetEvents) {
        if (!_assetEvents.isClosed) _assetEvents.add(event);
      }
      await _finishSuccess(working);
      _setState(
        MessageEditorState.completed(
          result.message.identity.messageId,
          result.message.revision.revision,
        ),
      );
      return result.message;
    } on MessageEditFailure catch (failure) {
      _rollbackIfNeeded(identity, working);
      if (failure.code == MessageEditFailureCode.cancelled ||
          cancellation.isCancelled) {
        // [cancel] owns cleanup and the terminal closed state. Never let a
        // late upload/commit completion resurrect a cancelled editor.
        rethrow;
      }
      if (failure.code == MessageEditFailureCode.conflict &&
          failure.remoteMessage != null) {
        final conflict = MessageEditConflict(
          localDraft: working.copyWith(
            state: MessageEditDraftState.editing,
            updatedAt: _clock().toUtc(),
          ),
          remoteMessage: failure.remoteMessage!,
        );
        await draftStore.save(conflict.localDraft);
        _setState(MessageEditorState.conflict(conflict));
      } else {
        final failedDraft = working.copyWith(
          state: MessageEditDraftState.failed,
          updatedAt: _clock().toUtc(),
        );
        await draftStore.save(failedDraft);
        _setState(MessageEditorState.failed(failure, draft: failedDraft));
      }
      rethrow;
    } catch (_) {
      _rollbackIfNeeded(identity, working);
      if (cancellation.isCancelled) {
        throw const MessageEditFailure(
          MessageEditFailureCode.cancelled,
          'Редактирование отменено',
        );
      }
      final failure = const MessageEditFailure(
        MessageEditFailureCode.unknown,
        'Не удалось изменить сообщение',
        retryable: true,
      );
      final failedDraft = working.copyWith(
        state: MessageEditDraftState.failed,
        updatedAt: _clock().toUtc(),
      );
      await draftStore.save(failedDraft);
      _setState(MessageEditorState.failed(failure, draft: failedDraft));
      throw failure;
    } finally {
      if (identical(_operation, cancellation)) _operation = null;
    }
  }

  /// Explicit conflict action. [keepLocalChanges] never overwrites remotely;
  /// it merely rebases the draft and requires another expectedRevision commit.
  Future<void> resolveConflict({required bool keepLocalChanges}) async {
    final conflict = _state.conflict;
    if (conflict == null) throw StateError('No edit conflict');
    if (!keepLocalChanges) {
      await draftStore.delete(
        accountId: conflict.localDraft.accountId,
        chatId: conflict.localDraft.chatId,
        messageId: conflict.localDraft.messageId,
      );
      _identity = conflict.remoteMessage.identity;
      _setState(const MessageEditorState.closed());
      return;
    }
    final local = conflict.localDraft;
    final remote = conflict.remoteMessage;
    final remoteIds = _durableAssetIds(remote.content);
    final localIds = _durableAssetIds(local.editedContent);
    final rebased = local.copyWith(
      baseRevision: remote.revision.revision,
      originalContent: remote.content,
      removedAssetIds: remoteIds.difference(localIds),
      state: MessageEditDraftState.editing,
      updatedAt: _clock().toUtc(),
    );
    _identity = remote.identity;
    await draftStore.save(rebased);
    _setState(MessageEditorState.editing(rebased));
  }

  Future<void> retry() async {
    final current = draft;
    if (current == null) throw StateError('No failed edit draft');
    final editing = current.copyWith(
      state: MessageEditDraftState.editing,
      updatedAt: _clock().toUtc(),
    );
    await draftStore.save(editing);
    _setState(MessageEditorState.editing(editing));
  }

  Future<void> cancel() async {
    _operation?.cancel();
    final current = draft;
    final identity = _identity;
    if (current != null) {
      if (_optimisticApplied && identity != null) {
        projection.rollback(
          identity: identity,
          originalContent: current.originalContent,
          originalRevision: current.baseRevision,
        );
        _optimisticApplied = false;
      }
      for (final upload in current.newUploads) {
        await _cancelAndCleanUpload(upload, releaseUploaded: true);
      }
      await draftStore.delete(
        accountId: current.accountId,
        chatId: current.chatId,
        messageId: current.messageId,
      );
    }
    _clearSession();
    _setState(const MessageEditorState.closed());
  }

  Future<MessageEditDraft> _uploadPending(
    MessageEditDraft initial,
    MessageEditCancellation cancellation,
  ) async {
    var working = initial;
    final total = working.newUploads.length;
    for (var index = 0; index < total; index++) {
      cancellation.throwIfCancelled();
      var upload = working.newUploads[index];
      if (upload.uploadedItem?.isDurable == true) {
        working = _installUploadedItem(working, upload.uploadedItem!);
        continue;
      }
      final session = await service.prepareMediaUpload(
        PrepareMessageEditUploadRequest(
          chatId: working.chatId,
          messageId: working.messageId,
          clientAssetId: upload.placeholderClientAssetId,
          metadata: upload.metadata,
          idempotencyKey: '${working.id}:upload:${upload.id}',
        ),
      );
      cancellation.throwIfCancelled();
      if (upload.metadata.byteSize > session.maximumBytes) {
        throw const MessageEditFailure(
          MessageEditFailureCode.invalidAsset,
          'Файл превышает лимит сервера',
        );
      }
      upload = upload.copyWith(
        state: PendingMediaUploadState.uploading,
        uploadSessionId: session.id,
      );
      working = _replaceUpload(working, index, upload);
      await draftStore.save(working);
      final uploaded = await service.uploadMedia(
        session: session,
        localUri: upload.localUri,
        metadata: upload.metadata,
        clientAssetId: upload.placeholderClientAssetId,
        onProgress: (value) {
          if (cancellation.isCancelled || _disposed) return;
          final overall = (index + value.clamp(0.0, 1.0)) / total;
          _setState(MessageEditorState.uploading(working, overall));
        },
      );
      if (cancellation.isCancelled) {
        final lateAssetId = uploaded.assetVersion?.assetId;
        if (lateAssetId != null) {
          try {
            await service.releaseUncommittedAsset(assetId: lateAssetId);
          } catch (_) {}
        }
        cancellation.throwIfCancelled();
      }
      _validateUploadedItem(upload, uploaded);
      upload = upload.copyWith(
        state: PendingMediaUploadState.uploaded,
        progress: 1,
        uploadedItem: uploaded,
      );
      working = _replaceUpload(working, index, upload);
      working = _installUploadedItem(working, uploaded);
      working = working.copyWith(
        state: MessageEditDraftState.uploading,
        updatedAt: _clock().toUtc(),
      );
      await draftStore.save(working);
      _setState(MessageEditorState.uploading(working, (index + 1) / total));
    }
    return working;
  }

  MessageEditDraft _installUploadedItem(
    MessageEditDraft draft,
    MessageMediaItem uploaded,
  ) {
    var content = draft.editedContent;
    if (content.file?.clientAssetId == uploaded.clientAssetId) {
      content = content.copyWith(
        file: MessageFile(
          clientAssetId: uploaded.clientAssetId,
          fileName: uploaded.fileName ?? content.file!.fileName,
          mimeType: uploaded.mimeType ?? content.file!.mimeType,
          byteSize: uploaded.byteSize ?? content.file!.byteSize,
          assetVersion: uploaded.assetVersion,
          remoteReference: uploaded.remoteReference,
          encrypted: uploaded.encrypted,
          protected: uploaded.protected,
        ),
      );
    } else if (content.media != null) {
      final items = content.media!.items
          .map(
            (item) => item.clientAssetId == uploaded.clientAssetId
                ? uploaded.copyWith(clearLocalPreview: true)
                : item,
          )
          .toList(growable: false);
      content = content.copyWith(media: MediaCollection(items: items));
    } else {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Загруженное вложение потеряло связь с черновиком',
      );
    }
    return draft.copyWith(editedContent: content);
  }

  static MessageEditDraft _replaceUpload(
    MessageEditDraft draft,
    int index,
    PendingMediaUpload upload,
  ) {
    final uploads = draft.newUploads.toList()..[index] = upload;
    return draft.copyWith(newUploads: uploads);
  }

  static void _validateUploadedItem(
    PendingMediaUpload pending,
    MessageMediaItem uploaded,
  ) {
    if (!uploaded.isDurable ||
        uploaded.clientAssetId != pending.placeholderClientAssetId ||
        uploaded.kind != pending.metadata.kind) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Сервер вернул неверное вложение',
      );
    }
    if (pending.metadata.encrypted && !uploaded.encrypted) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Нельзя понизить защиту зашифрованного вложения',
      );
    }
    if (pending.metadata.protected && !uploaded.protected) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Нельзя понизить защиту вложения',
      );
    }
  }

  static void _verifyCommit(
    MessageEditCommitResult result,
    MessageIdentitySnapshot expectedIdentity,
    int expectedRevision,
  ) {
    if (result.message.identity != expectedIdentity ||
        result.message.revision.revision <= expectedRevision) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Сервер нарушил целостность редактирования',
      );
    }
    for (final event in result.assetEvents) {
      if (event.chatId != expectedIdentity.chatId ||
          event.messageId != expectedIdentity.messageId) {
        throw const MessageEditFailure(
          MessageEditFailureCode.invariantViolation,
          'Событие замены относится к другому сообщению',
        );
      }
    }
  }

  Future<void> _finishSuccess(MessageEditDraft draft) async {
    await draftStore.delete(
      accountId: draft.accountId,
      chatId: draft.chatId,
      messageId: draft.messageId,
    );
    for (final upload in draft.newUploads) {
      if (upload.ownsTemporaryFile) {
        await fileCleaner.deleteOwnedFile(upload.localUri);
      }
    }
  }

  Future<void> _cancelAndCleanUpload(
    PendingMediaUpload upload, {
    bool releaseUploaded = false,
  }) async {
    final session = upload.uploadSessionId;
    if (session != null) {
      try {
        await service.cancelUpload(sessionId: session);
      } catch (_) {
        // Best-effort idempotent cleanup. Server upload TTL remains the safety
        // net; no sensitive transport detail is surfaced or logged.
      }
    }
    if (releaseUploaded) {
      final assetId = upload.uploadedItem?.assetVersion?.assetId;
      if (assetId != null) {
        try {
          await service.releaseUncommittedAsset(assetId: assetId);
        } catch (_) {}
      }
    }
    if (upload.ownsTemporaryFile) {
      try {
        await fileCleaner.deleteOwnedFile(upload.localUri);
      } catch (_) {}
    }
  }

  void _rollbackIfNeeded(
    MessageIdentitySnapshot identity,
    MessageEditDraft draft,
  ) {
    if (!_optimisticApplied) return;
    projection.rollback(
      identity: identity,
      originalContent: draft.originalContent,
      originalRevision: draft.baseRevision,
    );
    _optimisticApplied = false;
  }

  Future<void> _replaceDraft(MessageEditDraft next) async {
    final normalized = next.copyWith(
      state: MessageEditDraftState.editing,
      updatedAt: _clock().toUtc(),
    );
    await draftStore.save(normalized);
    _setState(MessageEditorState.editing(normalized));
  }

  MessageEditDraft _editingDraft({bool allowAttachmentSelection = false}) {
    final allowed =
        _state.phase == MessageEditorPhase.editing ||
        (allowAttachmentSelection &&
            _state.phase == MessageEditorPhase.selectingAttachment);
    final current = draft;
    if (!allowed || current == null) {
      throw StateError('Message editor is busy');
    }
    return current;
  }

  void _emitLinkInvalidation(Uri? previous, Uri? current) {
    final identity = _identity;
    if (identity == null || _linkEvents.isClosed) return;
    _linkEvents.add(
      MessageLinkPreviewInvalidatedEvent(
        chatId: identity.chatId,
        messageId: identity.messageId,
        previousUrl: previous,
        currentUrl: current,
      ),
    );
  }

  void _setState(MessageEditorState value) {
    if (_disposed) return;
    _state = value;
    notifyListeners();
  }

  void _clearSession() {
    _capabilities = null;
    _identity = null;
    _operation = null;
    _optimisticApplied = false;
  }

  void _ensureAlive() {
    if (_disposed) throw StateError('MessageRevisionCoordinator is disposed');
  }

  @override
  void dispose() {
    _disposed = true;
    _operation?.cancel();
    _assetEvents.close();
    _linkEvents.close();
    super.dispose();
  }

  static MessageMediaItem _placeholder(PendingMediaUpload upload) =>
      MessageMediaItem(
        clientAssetId: upload.placeholderClientAssetId,
        kind: upload.metadata.kind,
        mimeType: upload.metadata.mimeType,
        fileName: upload.metadata.fileName,
        byteSize: upload.metadata.byteSize,
        width: upload.metadata.width,
        height: upload.metadata.height,
        durationMilliseconds: upload.metadata.durationMilliseconds,
        localPreviewUri: upload.localUri,
        encrypted: upload.metadata.encrypted,
        protected: upload.metadata.protected,
      );

  static Set<String> _durableAssetIds(EditableMessageContent content) {
    final ids = <String>{};
    for (final item in content.media?.items ?? const <MessageMediaItem>[]) {
      final id = item.assetVersion?.assetId;
      if (id != null) ids.add(id);
    }
    final fileId = content.file?.assetVersion?.assetId;
    if (fileId != null) ids.add(fileId);
    return ids;
  }

  static String _defaultIdFactory(String namespace) =>
      '$namespace-${DateTime.now().microsecondsSinceEpoch}';
}

extension<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
