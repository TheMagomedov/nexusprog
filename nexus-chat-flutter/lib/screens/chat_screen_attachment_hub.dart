// ignore_for_file: invalid_use_of_protected_member
part of 'chat_screen.dart';

/// Bridges the plug-in based Attachment Hub to the existing optimistic chat
/// store and the shared composer-to-bubble transition coordinator.
extension _ChatScreenAttachmentHub on _ChatScreenState {
  String get _attachmentSendTransitionSourceId =>
      'chat:${widget.chat.id}:attachment-selection';

  Future<AttachmentSendResult> _handleAttachmentHubSend(
    AttachmentSendRequest request,
  ) async {
    if (!mounted || request.attachments.isEmpty || !_canSendMessages) {
      return const AttachmentSendResult.rejected(
        AttachmentError('send_unavailable', 'Attachment send is unavailable'),
      );
    }
    if (!_ensureSecretChatSendingReady()) {
      return const AttachmentSendResult.rejected(
        AttachmentError(
          'secret_chat_unavailable',
          'Protected attachment sending is not available yet',
        ),
      );
    }
    if (_replyReference?.isCrossChat == true) {
      return const AttachmentSendResult.rejected(
        AttachmentError(
          'cross_chat_attachment_unsupported',
          'Finish or cancel the cross-chat reply before sending attachments',
        ),
      );
    }

    // Capture composer context before opening the shared editor. The user may
    // keep editing the chat while the full-screen route is active, but this
    // send must retain exactly the reference visible when it began.
    final capturedReply = _replyingMessage;
    final capturedReplyReference = _replyReference;

    _MediaDraftSendSelection? mediaSelection;
    final editorEligible = request.attachments.every(
      (attachment) =>
          attachment.preview.kind == AttachmentPreviewKind.image ||
          attachment.preview.kind == AttachmentPreviewKind.video,
    );
    if (editorEligible) {
      final picked = <_PickedChatMedia>[];
      for (final attachment in request.attachments) {
        final file = _attachmentLocalFile(attachment);
        if (file == null) {
          return const AttachmentSendResult.rejected(
            AttachmentError(
              'attachment_resource_unavailable',
              'The selected attachment is no longer available',
            ),
          );
        }
        final isVideo = attachment.preview.kind == AttachmentPreviewKind.video;
        final extension = _extFromPath(file.path).toLowerCase();
        picked.add(
          _PickedChatMedia(
            file: file,
            type: isVideo ? 'video' : 'image',
            mimeType: _mimeFromExt(extension),
            displayName: attachment.preview.title,
            sizeBytes: attachment.estimatedUploadSize > 0
                ? attachment.estimatedUploadSize
                : null,
            isVideo: isVideo,
          ),
        );
      }
      mediaSelection = await _confirmMediaBeforeSend(
        picked,
        replyReference: capturedReplyReference,
      );
      if (!mounted || mediaSelection == null) {
        return const AttachmentSendResult.rejected(
          AttachmentError('send_cancelled', 'Media editor was closed'),
        );
      }
      try {
        validateUnifiedMediaDraftForSend(mediaSelection.draft);
      } on UnifiedMediaDraftValidationException catch (error) {
        return AttachmentSendResult.rejected(
          AttachmentError('invalid_media_draft', error.message, cause: error),
        );
      }
    }

    final structuredAttachments = request.attachments
        .where((attachment) => _attachmentLocalFile(attachment) == null)
        .toList(growable: false);
    if (structuredAttachments.isNotEmpty) {
      final clientMessageId =
          'temp_typed_attachment_${DateTime.now().microsecondsSinceEpoch}';
      try {
        await const UnsupportedAttachmentTypedTransport().send(
          AttachmentTypedTransportRequest(
            chatId: request.chatId,
            clientMessageId: clientMessageId,
            attachments: structuredAttachments,
          ),
        );
      } on AttachmentError catch (error) {
        return AttachmentSendResult.rejected(error);
      }
      return const AttachmentSendResult.rejected(
        AttachmentError(
          'typed_attachment_transport_unintegrated',
          'Structured attachment transport did not return a chat message',
        ),
      );
    }

    final reply = capturedReply;
    final replyReference =
        mediaSelection?.replyReference ?? capturedReplyReference;
    final mediaDraft = mediaSelection?.draft;
    final now = DateTime.now();
    final pending = <_AttachmentHubPendingSend>[];
    for (var index = 0; index < request.attachments.length; index++) {
      final attachment = request.attachments[index];
      final clientMessageId =
          'temp_attachment_${now.microsecondsSinceEpoch}_$index';
      final localFile = _attachmentLocalFile(attachment);
      if (localFile == null) {
        return const AttachmentSendResult.rejected(
          AttachmentError(
            'attachment_resource_unavailable',
            'The selected attachment is no longer available',
          ),
        );
      }
      final type = attachment.sendPayload.type.trim().isEmpty
          ? 'file'
          : attachment.sendPayload.type.trim().toLowerCase();
      final policy = mediaDraft?.sendPolicy ?? const MediaSendPolicy.normal();
      final viewOnce = policy.kind != MediaSendPolicyKind.normal;
      final viewOnceTtlSeconds = switch (policy.kind) {
        MediaSendPolicyKind.normal || MediaSendPolicyKind.viewOnce => null,
        MediaSendPolicyKind.timed => policy.seconds,
      };
      final caption = index == 0
          ? mediaDraft?.captionDocument.plainText.trim() ?? ''
          : '';
      final messageAttachment = MessageAttachment(
        url: '',
        type: type,
        name: attachment.preview.title,
        size: attachment.estimatedUploadSize > 0
            ? attachment.estimatedUploadSize
            : null,
        localPath: localFile.path,
        viewOnce: viewOnce,
        viewOnceTtlSeconds: viewOnceTtlSeconds,
      );
      final replyForMessage = index == 0 ? reply : null;
      final referenceForMessage = index == 0 ? replyReference : null;
      final replyMetadata = referenceForMessage == null
          ? null
          : ReplyMetadata.replyingTo(source: referenceForMessage);
      final optimistic = Message(
        id: clientMessageId,
        clientMessageId: clientMessageId,
        chatId: widget.chat.id,
        text: viewOnce ? '' : caption,
        attachments: <MessageAttachment>[messageAttachment],
        senderId: _currentUserId,
        senderName:
            _authService.currentUser?.displayName ??
            _authService.currentUser?.username ??
            '',
        timestamp: now.add(Duration(milliseconds: index)),
        isMe: true,
        status: MessageStatus.sending,
        ttlSeconds: viewOnceTtlSeconds,
        mediaCaption: viewOnce || caption.isEmpty
            ? null
            : CaptionDocument(plainText: caption),
        captionPlacement:
            mediaDraft?.captionPlacement ?? MediaCaptionPlacement.below,
        replyMetadata: replyMetadata,
        replyToId: referenceForMessage?.sourceMessageId ?? replyForMessage?.id,
        replyTo: replyForMessage == null
            ? null
            : MessageReply(
                messageId: replyForMessage.id,
                senderName: replyForMessage.senderName,
                text: replyForMessage.text,
                attachmentType: _replyAttachmentTypeForMessage(replyForMessage),
              ),
      );
      pending.add(
        _AttachmentHubPendingSend(
          attachment: attachment,
          clientMessageId: clientMessageId,
          optimisticMessage: optimistic,
          localFile: localFile,
          reply: replyForMessage,
          replyReference: referenceForMessage,
          caption: caption,
          captionPlacement:
              mediaDraft?.captionPlacement ?? MediaCaptionPlacement.below,
          viewOnce: viewOnce,
          viewOnceTtlSeconds: viewOnceTtlSeconds,
          sendPolicy: policy,
        ),
      );
    }

    var destinationInserted = false;
    Future<void> reserveDestinations() async {
      if (destinationInserted || !mounted) return;
      destinationInserted = true;
      setState(() {
        _messages = _applyGrouping(<Message>[
          ..._messages,
          for (final item in pending) item.optimisticMessage,
        ]);
        for (final item in pending) {
          _messageIds.add(item.clientMessageId);
          _uploadProgress[item.clientMessageId] = 0;
        }
        _replyReference = null;
        _replyingMessage = null;
      });
      _persistChatPreviewFromMessage(
        pending.last.optimisticMessage,
        unreadCount: 0,
      );
      _scrollToBottom();
    }

    Future<void> startTransport() async {
      for (var index = 0; index < pending.length; index++) {
        final item = pending[index];
        if (index > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 55));
        }
        final file = item.localFile;
        if (!await file.exists()) {
          _markError(item.clientMessageId);
          continue;
        }
        final type = item.attachment.sendPayload.type.toLowerCase();
        final extension = _extFromPath(file.path).toLowerCase();
        unawaited(
          _uploadAndSendFile(
            file,
            type: type.isEmpty ? 'file' : type,
            mimeType: _mimeFromExt(extension),
            displayName: item.attachment.preview.title,
            sizeBytes: item.attachment.estimatedUploadSize > 0
                ? item.attachment.estimatedUploadSize
                : null,
            compressBeforeUpload: type != 'file',
            caption: item.caption,
            captionPlacement: item.captionPlacement,
            viewOnce: item.viewOnce,
            viewOnceTtlSeconds: item.viewOnceTtlSeconds,
            mediaSendPolicy: item.sendPolicy,
            clientMessageId: item.clientMessageId,
            optimisticAlreadyInserted: true,
            replyOverride: item.reply,
            replyReferenceOverride: item.replyReference,
            useReplyOverrideExactly: true,
            ownsTemporaryLocalFile:
                item.attachment.metadata.values['ownsTemporaryLocalResource'] ==
                true,
          ),
        );
      }
    }

    try {
      final first = pending.first;
      final handle = _sendTransitionCoordinator.begin(
        context,
        MessageSendTransitionRequest(
          sourceId: _attachmentSendTransitionSourceId,
          clientMessageId: first.clientMessageId,
          content: _attachmentTransitionContent(first.attachment),
          onReserveDestination: reserveDestinations,
          onStartNetworkSend: startTransport,
          sourceCornerRadius: request.sourceFrame == null
              ? 14
              : math.min(14, request.sourceFrame!.shortestSide / 4),
          destinationCornerRadius: 16,
          snapshotPolicy: first.viewOnce
              ? MessageTransitionSnapshotPolicy.protectedBlurred
              : MessageTransitionSnapshotPolicy.normal,
        ),
      );
      // The hub clears its selection after this callback resolves. Retain it
      // just long enough for the coordinator to capture one immutable frame.
      await handle.sourceCaptured.timeout(
        const Duration(milliseconds: 230),
        onTimeout: () {},
      );
    } catch (_) {
      // Visual preparation is optional; optimistic insertion and transport
      // are not. This also covers hosts without a root Overlay.
      await reserveDestinations();
      unawaited(startTransport());
    }

    return AttachmentSendResult.accepted(
      clientMessageId: pending.first.clientMessageId,
    );
  }

  File? _attachmentLocalFile(PreparedAttachment attachment) {
    for (final uri in attachment.localResources) {
      if (uri.scheme == 'file' || uri.scheme.isEmpty) {
        final path = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
        if (path.trim().isNotEmpty) return File(path);
      }
    }
    final payloadPath = attachment.sendPayload.data['local_path']
        ?.toString()
        .trim();
    return payloadPath == null || payloadPath.isEmpty
        ? null
        : File(payloadPath);
  }

  MessageTransitionContent _attachmentTransitionContent(
    PreparedAttachment attachment,
  ) => switch (attachment.preview.kind) {
    AttachmentPreviewKind.image => MessageTransitionContent.photo,
    AttachmentPreviewKind.video => MessageTransitionContent.video,
    AttachmentPreviewKind.document => MessageTransitionContent.file,
    AttachmentPreviewKind.map => MessageTransitionContent.location,
    AttachmentPreviewKind.poll => MessageTransitionContent.poll,
    AttachmentPreviewKind.checklist => MessageTransitionContent.mixed,
    AttachmentPreviewKind.contact => MessageTransitionContent.contact,
  };
}

class _AttachmentHubPendingSend {
  const _AttachmentHubPendingSend({
    required this.attachment,
    required this.clientMessageId,
    required this.optimisticMessage,
    required this.localFile,
    required this.reply,
    required this.replyReference,
    required this.caption,
    required this.captionPlacement,
    required this.viewOnce,
    required this.viewOnceTtlSeconds,
    required this.sendPolicy,
  });

  final PreparedAttachment attachment;
  final String clientMessageId;
  final Message optimisticMessage;
  final File localFile;
  final Message? reply;
  final MessageReference? replyReference;
  final String caption;
  final MediaCaptionPlacement captionPlacement;
  final bool viewOnce;
  final int? viewOnceTtlSeconds;
  final MediaSendPolicy sendPolicy;
}
