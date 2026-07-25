part of 'chat_screen.dart';

enum _MessageEditConflictChoice { useRemote, rebaseLocal }

extension _ChatScreenMessageEditing on _ChatScreenState {
  Future<void> _beginMessageEdit(Message message) async {
    if (message.isEphemeral || _messageEditOpening) return;

    // Message-edit and regular composer drafts have separate ownership. Flush
    // the latest regular draft before replacing the field contents so a quick
    // long-press cannot lose text that was still inside the debounce window.
    _draftSaveTimer?.cancel();
    final hasComposerDraft =
        _controller.text.isNotEmpty ||
        _replyReference != null ||
        _composerDocument.blocks.isNotEmpty;
    if (hasComposerDraft) {
      try {
        await _persistReplyDraft(_controller.text);
      } on Object {
        // Draft persistence is best-effort here; edit permission remains a
        // server decision and must not be masked by a local storage failure.
      }
    }
    if (!mounted) return;

    final generation = ++_messageEditGeneration;
    _messageEditTextTimer?.cancel();
    final initialText = message.mediaCaption?.plainText ?? message.text;
    _mutateMessageEditUi(() {
      _editingMessage = message;
      _messageEditOpening = true;
      _messageEditProductionReady = false;
      _messageEditAttachmentMode = MessageEditAttachmentMode.add;
      _messageEditReplacementTarget = null;
      _replyReference = null;
      _composerDocument = ComposerDocument();
    });
    _controller.value = TextEditingValue(
      text: initialText,
      selection: TextSelection.collapsed(offset: initialText.length),
    );
    _focusNode.requestFocus();

    try {
      await _messageRevisionCoordinator.begin<Message>(
        accountId: _cacheAccountId,
        currentUserId: _currentUserId,
        message: message,
        adapter: _messageEditingAdapter,
      );
      if (!mounted || generation != _messageEditGeneration) {
        await _messageRevisionCoordinator.cancel();
        return;
      }
      final restoredText =
          _messageRevisionCoordinator.draft?.editedContent.text?.plainText ??
          '';
      _controller.value = TextEditingValue(
        text: restoredText,
        selection: TextSelection.collapsed(offset: restoredText.length),
      );
      _mutateMessageEditUi(() {
        _messageEditOpening = false;
        _messageEditProductionReady = true;
      });
    } on MessageEditFailure catch (failure) {
      if (!mounted || generation != _messageEditGeneration) return;
      final fallback = _canUseLegacyTextEditFallback(failure);
      _mutateMessageEditUi(() {
        _messageEditOpening = false;
        _messageEditProductionReady = false;
        if (!fallback) _editingMessage = null;
      });
      if (!fallback) {
        _controller.clear();
        unawaited(_loadDraft());
      }
      _showSnackBar(
        fallback
            ? (_isRu
                  ? 'Медиа-редактор недоступен, можно изменить текст'
                  : 'Media editing is unavailable; text editing remains available')
            : failure.userMessage,
        isError: !fallback,
      );
    } catch (_) {
      if (!mounted || generation != _messageEditGeneration) return;
      _mutateMessageEditUi(() {
        _messageEditOpening = false;
        _messageEditProductionReady = false;
      });
    }
  }

  bool _canUseLegacyTextEditFallback(MessageEditFailure failure) =>
      switch (failure.code) {
        MessageEditFailureCode.unsupportedBackend ||
        MessageEditFailureCode.network ||
        MessageEditFailureCode.unknown ||
        MessageEditFailureCode.invalidAsset => true,
        _ => false,
      };

  Future<void> _commitMessageEdit(String newText) async {
    final message = _editingMessage;
    if (message == null || _messageEditOpening) return;
    if (!_messageEditProductionReady) {
      await _commitLegacyTextEdit(message, newText);
      return;
    }

    final generation = _messageEditGeneration;
    _messageEditTextTimer?.cancel();
    _messageEditTextTimer = null;
    try {
      if (_messageRevisionCoordinator.state.phase ==
              MessageEditorPhase.failed &&
          _messageRevisionCoordinator.draft != null) {
        await _messageRevisionCoordinator.retry();
      }
      await _messageRevisionCoordinator.updateText(
        newText.trim().isEmpty
            ? null
            : MessageTextDocument(plainText: newText.trim()),
      );
      if (!_messageRevisionCoordinator.canCommit) {
        _showSnackBar(
          _isRu
              ? 'Нет изменений для сохранения'
              : 'There are no changes to save',
        );
        return;
      }
      await HapticFeedback.mediumImpact();
      await _messageRevisionCoordinator.commit();
      if (!mounted || generation != _messageEditGeneration) return;
      final committed = _findMessageById(message.id);
      if (committed != null) {
        await MessageCacheService.updateMessage(
          widget.chat.id,
          committed,
          accountId: _cacheAccountId,
        );
      }
      _finishMessageEditUi();
      if (mounted && MediaQuery.supportsAnnounceOf(context)) {
        unawaited(
          SemanticsService.sendAnnouncement(
            View.of(context),
            _isRu ? 'Сообщение изменено' : 'Message edited',
            Directionality.of(context),
          ),
        );
      }
    } on MessageEditFailure catch (failure) {
      if (!mounted || generation != _messageEditGeneration) return;
      if (failure.code == MessageEditFailureCode.cancelled) return;
      if (failure.code == MessageEditFailureCode.conflict &&
          _messageRevisionCoordinator.state.conflict != null) {
        await _resolveMessageEditConflict();
        return;
      }
      _showSnackBar(failure.userMessage, isError: true);
    } catch (_) {
      if (!mounted || generation != _messageEditGeneration) return;
      _showSnackBar(
        _isRu ? 'Не удалось изменить сообщение' : 'Failed to edit message',
        isError: true,
      );
    }
  }

  Future<void> _commitLegacyTextEdit(Message message, String text) async {
    if (text.trim().isEmpty && message.attachments.isEmpty) {
      _showSnackBar(
        _isRu ? 'Сообщение не может быть пустым' : 'Message cannot be empty',
        isError: true,
      );
      return;
    }
    final normalized = text.trim();
    final optimistic = message.copyWith(
      text: normalized,
      isEdited: true,
      updatedAt: DateTime.now(),
    );
    _replaceMessageFromEditProjection(optimistic);
    _finishMessageEditUi();
    final ok = await _chatService.editMessage(message.id, normalized);
    if (!ok && mounted) {
      _replaceMessageFromEditProjection(message);
      _showSnackBar(
        _isRu ? 'Не удалось изменить сообщение' : 'Failed to edit message',
        isError: true,
      );
      return;
    }
    if (ok) {
      await MessageCacheService.updateMessage(
        widget.chat.id,
        optimistic,
        accountId: _cacheAccountId,
      );
    }
  }

  Future<void> _cancelMessageEdit() async {
    ++_messageEditGeneration;
    _messageEditTextTimer?.cancel();
    _messageEditTextTimer = null;
    _messageEditAttachmentCoordinator.requestClose();
    final shouldCancelRevision =
        _messageRevisionCoordinator.state.phase != MessageEditorPhase.closed &&
        _messageRevisionCoordinator.state.phase != MessageEditorPhase.completed;
    if (mounted) _finishMessageEditUi();
    if (shouldCancelRevision) {
      try {
        await _messageRevisionCoordinator.cancel();
      } catch (_) {}
    }
  }

  void _finishMessageEditUi() {
    if (!mounted) return;
    _mutateMessageEditUi(() {
      _editingMessage = null;
      _messageEditOpening = false;
      _messageEditProductionReady = false;
      _messageEditAttachmentMode = MessageEditAttachmentMode.add;
      _messageEditReplacementTarget = null;
    });
    _controller.clear();
    unawaited(_loadDraft());
  }

  void _queueMessageEditTextUpdate(String value) {
    if (!_messageEditProductionReady) return;
    final generation = _messageEditGeneration;
    _messageEditTextTimer?.cancel();
    _messageEditTextTimer = Timer(const Duration(milliseconds: 190), () async {
      if (!mounted ||
          generation != _messageEditGeneration ||
          !_messageEditProductionReady) {
        return;
      }
      try {
        if (_messageRevisionCoordinator.state.phase ==
                MessageEditorPhase.failed &&
            _messageRevisionCoordinator.draft != null) {
          await _messageRevisionCoordinator.retry();
        }
        await _messageRevisionCoordinator.updateText(
          value.trim().isEmpty ? null : MessageTextDocument(plainText: value),
        );
      } on MessageEditFailure catch (failure) {
        if (mounted && failure.code != MessageEditFailureCode.cancelled) {
          _showSnackBar(failure.userMessage, isError: true);
        }
      } catch (_) {}
    });
  }

  void _handleMessageRevisionStateChanged() {
    if (!mounted || _editingMessage == null) return;
    _mutateMessageEditUi(() {});
  }

  Message _currentMessageForEditProjection() {
    final id =
        _messageRevisionCoordinator.draft?.messageId ?? _editingMessage?.id;
    final message = id == null ? null : _findMessageById(id);
    if (message == null) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Редактируемое сообщение больше недоступно',
      );
    }
    return message;
  }

  void _replaceMessageFromEditProjection(Message message) {
    final index = _messages.indexWhere((item) => item.id == message.id);
    if (index < 0) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Редактируемое сообщение больше недоступно',
      );
    }
    _setStatePreservingMessageViewport(() {
      _messages[index] = message;
      _messages = _applyGrouping(_messages);
      if (_editingMessage?.id == message.id) _editingMessage = message;
    });
    unawaited(
      MessageCacheService.updateMessage(
        widget.chat.id,
        message,
        accountId: _cacheAccountId,
      ),
    );
  }

  Future<AttachmentSendResult> _handleMessageEditAttachmentSend(
    AttachmentSendRequest request,
  ) async {
    final bridge = MessageEditAttachmentHubBridge(
      coordinator: _messageRevisionCoordinator,
      convert: _preparedAttachmentToMessageEditUpload,
      mode: _messageEditAttachmentMode,
      targetClientAssetId: _messageEditReplacementTarget,
    );
    final result = await bridge.accept(request);
    if (result.accepted) {
      _messageEditAttachmentMode = MessageEditAttachmentMode.add;
      _messageEditReplacementTarget = null;
    }
    return result;
  }

  Future<PendingMediaUpload> _preparedAttachmentToMessageEditUpload(
    PreparedAttachment attachment,
  ) async {
    final file = _attachmentLocalFile(attachment);
    if (file == null || !await file.exists()) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Выбранное вложение больше недоступно',
      );
    }
    final byteSize = attachment.estimatedUploadSize > 0
        ? attachment.estimatedUploadSize
        : await file.length();
    final kind = switch (attachment.preview.kind) {
      AttachmentPreviewKind.image => MessageMediaKind.photo,
      AttachmentPreviewKind.video => MessageMediaKind.video,
      AttachmentPreviewKind.document => MessageMediaKind.document,
      _ => throw const MessageEditFailure(
        MessageEditFailureCode.incompatibleMedia,
        'Этот тип вложения нельзя добавить при редактировании',
      ),
    };
    final extension = _extFromPath(file.path).toLowerCase();
    final explicitMime =
        attachment.metadata.values['mimeType']?.toString().trim() ??
        attachment.metadata.values['mime_type']?.toString().trim();
    final mimeType = explicitMime?.contains('/') == true
        ? explicitMime!
        : _mimeFromExt(extension);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return PendingMediaUpload(
      id: 'edit-upload-${attachment.id}-$stamp',
      placeholderClientAssetId: 'edit-local-${attachment.id}-$stamp',
      localUri: Uri.file(file.path),
      metadata: PendingMediaMetadata(
        kind: kind,
        fileName: attachment.preview.title.trim().isEmpty
            ? file.uri.pathSegments.last
            : attachment.preview.title.trim(),
        mimeType: mimeType,
        byteSize: byteSize,
        width: _messageEditMetadataInt(attachment, 'width'),
        height: _messageEditMetadataInt(attachment, 'height'),
        durationMilliseconds:
            _messageEditMetadataInt(attachment, 'durationMilliseconds') ??
            _messageEditMetadataInt(attachment, 'duration_ms'),
        checksum: attachment.metadata.values['checksum']?.toString(),
        encrypted: attachment.metadata.values['encrypted'] == true,
        protected: attachment.metadata.values['protected'] == true,
      ),
      ownsTemporaryFile:
          attachment.metadata.values['ownsTemporaryLocalResource'] == true,
    );
  }

  int? _messageEditMetadataInt(PreparedAttachment attachment, String key) {
    final value =
        attachment.metadata.values[key] ?? attachment.preview.data[key];
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  Future<void> _openMessageEditAttachmentHub(
    Rect sourceFrame, {
    MessageEditAttachmentMode mode = MessageEditAttachmentMode.add,
    String? targetClientAssetId,
    AttachmentCategory category = AttachmentCategory.gallery,
  }) async {
    final capabilities = _messageRevisionCoordinator.capabilities;
    if (!_messageEditProductionReady || capabilities == null) return;
    final canAttach = capabilities.canAddMedia || capabilities.canReplaceMedia;
    if (!canAttach) {
      _showSnackBar(
        _isRu
            ? 'Для этого сообщения нельзя менять вложения'
            : 'Attachments cannot be changed for this message',
        isError: true,
      );
      return;
    }
    _messageEditAttachmentMode = mode;
    _messageEditReplacementTarget = targetClientAssetId;
    try {
      await _messageRevisionCoordinator.beginSelectingAttachment();
      await _messageEditAttachmentCoordinator.open(
        sourceFrame: sourceFrame,
        category: category,
        allowedCategories: const <AttachmentCategory>{
          AttachmentCategory.gallery,
          AttachmentCategory.file,
        },
      );
    } on MessageEditFailure catch (failure) {
      _showSnackBar(failure.userMessage, isError: true);
    }
  }

  void _resumeMessageEditAfterAttachmentHub() {
    if (!_messageEditProductionReady ||
        _messageRevisionCoordinator.state.phase !=
            MessageEditorPhase.selectingAttachment) {
      return;
    }
    unawaited(_messageRevisionCoordinator.resumeEditing());
  }

  Future<void> _removeMessageEditAsset(String clientAssetId) async {
    final capabilities = _messageRevisionCoordinator.capabilities;
    if (capabilities?.canRemoveMedia != true) {
      _showSnackBar(
        _isRu ? 'Вложение нельзя удалить' : 'This attachment cannot be removed',
        isError: true,
      );
      return;
    }
    try {
      await _messageRevisionCoordinator.removeAsset(clientAssetId);
    } on MessageEditFailure catch (failure) {
      _showSnackBar(failure.userMessage, isError: true);
    }
  }

  Future<void> _reorderMessageEditMedia(int oldIndex, int newIndex) async {
    try {
      await _messageRevisionCoordinator.reorderMedia(oldIndex, newIndex);
    } on Object {
      _showSnackBar(
        _isRu ? 'Не удалось изменить порядок' : 'Could not reorder attachments',
        isError: true,
      );
    }
  }

  Future<void> _setMessageEditCaptionPlacement(
    MediaCaptionPlacement placement,
  ) async {
    if (_messageRevisionCoordinator.capabilities?.canChangeCaptionPlacement !=
        true) {
      return;
    }
    await _messageRevisionCoordinator.setCaptionPlacement(placement);
  }

  Widget _buildProductionMessageEditComposer({
    required bool isRu,
    required bool isDark,
  }) {
    final state = _messageRevisionCoordinator.state;
    final draft = state.draft ?? _messageRevisionCoordinator.draft!;
    final capabilities = _messageRevisionCoordinator.capabilities;
    final loading = switch (state.phase) {
      MessageEditorPhase.processingMedia ||
      MessageEditorPhase.uploading ||
      MessageEditorPhase.committing => true,
      _ => false,
    };
    final canRetry =
        state.phase == MessageEditorPhase.failed &&
        state.failure?.retryable == true &&
        draft.hasChanges;
    return NexusMessageEditComposer(
      controller: _controller,
      focusNode: _focusNode,
      content: draft.editedContent,
      onChanged: _queueMessageEditTextUpdate,
      onSave: _sendOrEditMessage,
      onCancel: _cancelEdit,
      onAttachment: () {
        final source = Rect.fromLTWH(
          MediaQuery.sizeOf(context).width - 58,
          MediaQuery.sizeOf(context).height - 70,
          44,
          44,
        );
        unawaited(_openMessageEditAttachmentHub(source));
      },
      onAttachmentOpen: (source) =>
          unawaited(_openMessageEditAttachmentHub(source)),
      onRemoveMedia: (id) => unawaited(_removeMessageEditAsset(id)),
      onReorderMedia: (oldIndex, newIndex) =>
          unawaited(_reorderMessageEditMedia(oldIndex, newIndex)),
      onReplaceMedia: capabilities?.canReplaceMedia == true
          ? (id) {
              final item = draft.editedContent.media?.items
                  .where((candidate) => candidate.clientAssetId == id)
                  .firstOrNull;
              final category = item?.kind == MessageMediaKind.document
                  ? AttachmentCategory.file
                  : AttachmentCategory.gallery;
              final source = Rect.fromLTWH(
                MediaQuery.sizeOf(context).width - 58,
                MediaQuery.sizeOf(context).height - 70,
                44,
                44,
              );
              unawaited(
                _openMessageEditAttachmentHub(
                  source,
                  mode: MessageEditAttachmentMode.replace,
                  targetClientAssetId: id,
                  category: category,
                ),
              );
            }
          : null,
      onTapSource: () => unawaited(_scrollToMessage(draft.messageId)),
      onCaptionPlacementChanged: capabilities?.canChangeCaptionPlacement == true
          ? (placement) => unawaited(_setMessageEditCaptionPlacement(placement))
          : null,
      mediaBuilder: _buildMessageEditMediaPreview,
      enabled: !loading,
      canSave: _messageRevisionCoordinator.canCommit || canRetry,
      canEditText: capabilities?.canEditText ?? false,
      canAttachMedia:
          (capabilities?.canAddMedia ?? false) ||
          (capabilities?.canReplaceMedia ?? false),
      canRemoveMedia: capabilities?.canRemoveMedia ?? false,
      canReorderMedia: (draft.editedContent.media?.items.length ?? 0) > 1,
      loading: loading,
      progress: state.progress,
      newClientAssetIds: draft.newUploads
          .map((upload) => upload.placeholderClientAssetId)
          .toSet(),
    );
  }

  Widget _buildMessageEditMediaPreview(
    BuildContext context,
    MessageMediaItem item,
  ) {
    final local = item.localPreviewUri;
    if (item.kind == MessageMediaKind.photo && local?.scheme == 'file') {
      return Image.file(
        File.fromUri(local!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) =>
            const Icon(Icons.image_not_supported_outlined),
      );
    }
    final previewUrl =
        item.thumbnailReference ??
        (item.kind == MessageMediaKind.photo ? item.remoteReference : null);
    if (previewUrl?.isNotEmpty == true) {
      return CachedNetworkImage(
        imageUrl: previewUrl!,
        fit: BoxFit.cover,
        fadeInDuration: const Duration(milliseconds: 120),
        errorWidget: (_, _, _) => Icon(
          item.kind == MessageMediaKind.video
              ? Icons.play_circle_outline_rounded
              : Icons.image_not_supported_outlined,
        ),
      );
    }
    return Icon(
      switch (item.kind) {
        MessageMediaKind.photo => Icons.photo_outlined,
        MessageMediaKind.video => Icons.play_circle_outline_rounded,
        MessageMediaKind.document => Icons.description_outlined,
      },
      color: Theme.of(context).brightness == Brightness.dark
          ? Colors.white70
          : Colors.black54,
    );
  }

  Future<void> _resolveMessageEditConflict() async {
    final conflict = _messageRevisionCoordinator.state.conflict;
    if (conflict == null || !mounted) return;
    final choice = await showNexusGlassAlert<_MessageEditConflictChoice>(
      context: context,
      title: _isRu
          ? 'Сообщение изменено на другом устройстве'
          : 'Message changed on another device',
      message: _isRu
          ? 'Откройте новую версию или примените свои изменения поверх неё.'
          : 'Open the newest version or rebase your changes onto it.',
      barrierDismissible: false,
      actions: const <NexusGlassAction<_MessageEditConflictChoice>>[
        NexusGlassAction<_MessageEditConflictChoice>(
          label: 'Открыть новую версию',
          value: _MessageEditConflictChoice.useRemote,
          role: NexusGlassActionRole.preferred,
        ),
        NexusGlassAction<_MessageEditConflictChoice>(
          label: 'Применить мои изменения',
          value: _MessageEditConflictChoice.rebaseLocal,
        ),
      ],
      icon: CupertinoIcons.arrow_2_circlepath,
    );
    if (!mounted || choice == null) return;
    if (choice == _MessageEditConflictChoice.useRemote) {
      final current = _currentMessageForEditProjection();
      final remote = _messageEditingAdapter.project(
        current,
        conflict.remoteMessage,
      );
      _replaceMessageFromEditProjection(remote);
      await _messageRevisionCoordinator.resolveConflict(
        keepLocalChanges: false,
      );
      _finishMessageEditUi();
      return;
    }
    await _messageRevisionCoordinator.resolveConflict(keepLocalChanges: true);
    final rebasedText =
        _messageRevisionCoordinator.draft?.editedContent.text?.plainText ?? '';
    _controller.value = TextEditingValue(
      text: rebasedText,
      selection: TextSelection.collapsed(offset: rebasedText.length),
    );
  }
}

/// Deletes only files explicitly marked as owned by the edit draft and only
/// when their resolved path is inside the app's temporary directory.
final class _OwnedMessageEditTemporaryFileCleaner
    implements MessageEditTemporaryFileCleaner {
  const _OwnedMessageEditTemporaryFileCleaner();

  @override
  Future<void> deleteOwnedFile(Uri uri) async {
    if (uri.scheme != 'file' || uri.hasQuery || uri.hasFragment) return;
    final root = await getTemporaryDirectory();
    final file = File.fromUri(uri);
    if (!await file.exists()) return;
    final rootPath = await root.resolveSymbolicLinks();
    final filePath = await file.resolveSymbolicLinks();
    final separator = Platform.pathSeparator;
    if (filePath == rootPath || !filePath.startsWith('$rootPath$separator')) {
      return;
    }
    await file.delete();
  }
}
