import 'dart:async';

import '../../../models/chat.dart';
import '../../../models/message.dart';
import '../../../replies/domain/reply_metadata.dart' as legacy_reply;
import '../../../replies/message_reference_factory.dart';
import '../../media_editor/domain/media_editor_models.dart'
    show CaptionEntityKindCodec;
import '../application/quote_fragment_builder.dart';
import '../application/quote_range_reconciler.dart';
import '../application/reply_permission_validator.dart';
import '../data/reply_draft_store.dart';
import '../data/reply_service.dart';
import '../domain/composer_document.dart';
import '../domain/message_reference.dart';
import '../domain/reply_draft.dart';

enum NexusReplyBridgeErrorCode {
  chatMismatch,
  emptySourceChat,
  unquotableContent,
  protectedExactQuote,
  protectedCrossChatReference,
  invalidComposerState,
  navigationCallbacksUnavailable,
}

class NexusReplyBridgeException implements Exception {
  const NexusReplyBridgeException(this.code, this.message);

  final NexusReplyBridgeErrorCode code;
  final String message;

  @override
  String toString() => 'NexusReplyBridgeException(${code.name}): $message';
}

enum NexusLegacyQuoteSource { automatic, messageText, mediaCaption }

enum ReplyComposerPhase {
  idle,
  replying,
  composing,
  selectingTargetChat,
  transferring,
  sending,
  failed,
}

/// Canonical state exposed to a legacy chat screen. It deliberately owns no
/// TextEditingController, BuildContext, or screen state, so it can be restored
/// from [ReplyDraftStore] after process death.
class ReplyComposerState {
  ReplyComposerState({
    required this.phase,
    required this.chatId,
    required this.document,
    this.replyReference,
    this.transferredReference,
    this.cursor,
    List<ReplyDraftAttachment> attachments = const <ReplyDraftAttachment>[],
    this.clientMessageId,
    this.errorMessage,
  }) : attachments = List<ReplyDraftAttachment>.unmodifiable(attachments) {
    if (chatId.trim().isEmpty) {
      throw ArgumentError.value(chatId, 'chatId', 'Chat ID must not be empty');
    }
  }

  factory ReplyComposerState.idle(String chatId) => ReplyComposerState(
    phase: ReplyComposerPhase.idle,
    chatId: chatId,
    document: ComposerDocument(),
  );

  factory ReplyComposerState.fromDraft(ReplyDraft draft) => ReplyComposerState(
    phase: draft.isEmpty
        ? ReplyComposerPhase.idle
        : ReplyComposerPhase.composing,
    chatId: draft.chatId,
    document: draft.document,
    replyReference: draft.replyReference,
    transferredReference: draft.transferredReference,
    cursor: draft.cursor,
    attachments: draft.attachments,
  );

  final ReplyComposerPhase phase;
  final String chatId;
  final ComposerDocument document;
  final MessageReference? replyReference;
  final MessageReference? transferredReference;
  final ReplyDraftCursor? cursor;
  final List<ReplyDraftAttachment> attachments;
  final String? clientMessageId;
  final String? errorMessage;

  bool get isEmpty =>
      document.isEmpty &&
      replyReference == null &&
      transferredReference == null &&
      attachments.isEmpty;

  bool get hasCrossChatReference {
    final reference = transferredReference ?? replyReference;
    return reference != null && reference.sourceChatId != chatId;
  }

  ReplyDraft toDraft({required DateTime modifiedAt}) => ReplyDraft(
    chatId: chatId,
    document: document,
    replyReference: replyReference,
    transferredReference: transferredReference,
    cursor: cursor,
    attachments: attachments,
    modifiedAt: modifiedAt,
  );

  ReplyComposerState copyWith({
    ReplyComposerPhase? phase,
    String? chatId,
    ComposerDocument? document,
    Object? replyReference = _bridgeUnset,
    Object? transferredReference = _bridgeUnset,
    Object? cursor = _bridgeUnset,
    List<ReplyDraftAttachment>? attachments,
    Object? clientMessageId = _bridgeUnset,
    Object? errorMessage = _bridgeUnset,
  }) {
    return ReplyComposerState(
      phase: phase ?? this.phase,
      chatId: chatId ?? this.chatId,
      document: document ?? this.document,
      replyReference: identical(replyReference, _bridgeUnset)
          ? this.replyReference
          : replyReference as MessageReference?,
      transferredReference: identical(transferredReference, _bridgeUnset)
          ? this.transferredReference
          : transferredReference as MessageReference?,
      cursor: identical(cursor, _bridgeUnset)
          ? this.cursor
          : cursor as ReplyDraftCursor?,
      attachments: attachments ?? this.attachments,
      clientMessageId: identical(clientMessageId, _bridgeUnset)
          ? this.clientMessageId
          : clientMessageId as String?,
      errorMessage: identical(errorMessage, _bridgeUnset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

class LegacyReplyProjection {
  const LegacyReplyProjection({
    required this.replyToMessageId,
    required this.preview,
    required this.metadata,
  });

  final String replyToMessageId;
  final MessageReply preview;
  final legacy_reply.ReplyMetadata metadata;
}

/// A transport value that can feed the canonical ReplyService and, during the
/// migration window, produce the redundant fields expected by ChatService.
class StructuredReplySendPayload {
  StructuredReplySendPayload._({
    required this.targetChatId,
    required this.document,
    required this.reference,
    required this.clientMessageId,
  });

  final String targetChatId;
  final ComposerDocument document;
  final MessageReference? reference;
  final String clientMessageId;

  bool get isCrossChat =>
      reference != null && reference!.sourceChatId != targetChatId;

  Object toServiceRequest() {
    final source = reference;
    if (source != null && isCrossChat) {
      return CrossChatReplyRequest(
        targetChatId: targetChatId,
        document: document,
        sourceChatId: source.sourceChatId,
        sourceMessageId: source.sourceMessageId,
        sourceThreadId: source.sourceThreadId,
        sourceRevision: source.sourceRevision,
        quote: source.quote,
        clientMessageId: clientMessageId,
      );
    }
    return SendReplyRequest(
      chatId: targetChatId,
      document: document,
      replyReference: source,
      clientMessageId: clientMessageId,
    );
  }

  Map<String, dynamic> toCanonicalJson() {
    final request = toServiceRequest();
    return switch (request) {
      SendReplyRequest request => request.toJson(),
      CrossChatReplyRequest request => request.toJson(),
      _ => throw StateError('Unsupported reply request'),
    };
  }

  /// Compatibility projection for the current HTTP/outbox path. Structured
  /// blocks remain authoritative; [text] is only a fallback for old servers.
  Map<String, dynamic> toLegacyCompatibleJson() {
    final source = reference;
    return <String, dynamic>{
      'chat_id': targetChatId,
      if (isCrossChat) 'target_chat_id': targetChatId,
      'text': document.plainText,
      'text_blocks': document.blocks.map((block) => block.toJson()).toList(),
      'content': <String, dynamic>{
        'type': 'structured_reply',
        'text': document.plainText,
        'blocks': document.blocks.map((block) => block.toJson()).toList(),
      },
      if (source != null) ...<String, dynamic>{
        if (!isCrossChat) ...<String, dynamic>{
          'reply_to': source.sourceMessageId,
          'reply_to_message_id': source.sourceMessageId,
        },
        if (isCrossChat) ...<String, dynamic>{
          'source_chat_id': source.sourceChatId,
          'source_message_id': source.sourceMessageId,
          'source_revision': source.sourceRevision,
          if (source.sourceThreadId != null)
            'source_thread_id': source.sourceThreadId,
        },
        'source_reference': source.toJson(),
        'reply_reference': source.toJson(),
        if (source.quote != null) 'quote': source.quote!.toJson(),
      },
      'client_message_id': clientMessageId,
      'client_temp_id': clientMessageId,
    };
  }
}

enum CrossChatDraftMergePolicy { add, replace, cancel }

enum CrossChatDraftMergeStatus { added, replaced, cancelled, denied }

class CrossChatDraftMergeResult {
  const CrossChatDraftMergeResult({
    required this.status,
    required this.state,
    required this.access,
  });

  final CrossChatDraftMergeStatus status;
  final ReplyComposerState state;
  final NexusReplyAccessOutcome access;
}

enum NexusReplyAccessStatus {
  allowed,
  sourceEdited,
  invalidRequest,
  sourceDeleted,
  sourceAccessDenied,
  sourceReplyDisabled,
  sourceQuoteDisabled,
  targetUnavailable,
  targetAccessDenied,
  targetReadOnly,
  protectedContent,
  secretChatBoundary,
  crossChatReferencesDisabled,
}

class NexusReplyAccessOutcome {
  const NexusReplyAccessOutcome({
    required this.status,
    this.denialReason,
    this.currentRevision,
    this.canonicalQuote,
  });

  const NexusReplyAccessOutcome.allowed()
    : this(status: NexusReplyAccessStatus.allowed);

  final NexusReplyAccessStatus status;
  final ReplyPermissionDenialReason? denialReason;
  final int? currentRevision;
  final QuoteFragment? canonicalQuote;

  bool get allowed =>
      status == NexusReplyAccessStatus.allowed ||
      status == NexusReplyAccessStatus.sourceEdited;

  factory NexusReplyAccessOutcome.fromValidation(
    MessageReferenceValidationResult validation,
  ) {
    return NexusReplyAccessOutcome(
      status: switch (validation.availability) {
        MessageReferenceAvailability.deleted =>
          NexusReplyAccessStatus.sourceDeleted,
        MessageReferenceAvailability.inaccessible =>
          NexusReplyAccessStatus.sourceAccessDenied,
        MessageReferenceAvailability.edited =>
          validation.allowed
              ? NexusReplyAccessStatus.sourceEdited
              : NexusReplyAccessStatus.sourceAccessDenied,
        MessageReferenceAvailability.available =>
          validation.allowed
              ? NexusReplyAccessStatus.allowed
              : NexusReplyAccessStatus.sourceAccessDenied,
      },
      currentRevision: validation.currentRevision,
      canonicalQuote: validation.canonicalQuote,
    );
  }
}

class NexusReplyAccessOverrides {
  const NexusReplyAccessOverrides({
    this.sourceMessageExists,
    this.hasSourceAccess,
    this.canReplyInSourceChat,
    this.canQuoteSource,
    this.sourceIsProtected,
    this.targetExists,
    this.hasTargetAccess,
    this.canWriteTarget,
    this.sameSecretSession,
    this.crossChatReferencesAllowed,
  });

  final bool? sourceMessageExists;
  final bool? hasSourceAccess;
  final bool? canReplyInSourceChat;
  final bool? canQuoteSource;
  final bool? sourceIsProtected;
  final bool? targetExists;
  final bool? hasTargetAccess;
  final bool? canWriteTarget;
  final bool? sameSecretSession;
  final bool? crossChatReferencesAllowed;
}

class NexusReplyNavigationTarget {
  const NexusReplyNavigationTarget(this.reference);

  final MessageReference reference;

  String get chatId => reference.sourceChatId;
  String get messageId => reference.sourceMessageId;
  String? get threadId => reference.sourceThreadId;
}

enum NexusReplyContextStatus { available, deleted, inaccessible, notFound }

class NexusReplyContextResult {
  const NexusReplyContextResult._({required this.status, this.message});

  const NexusReplyContextResult.available(Message message)
    : this._(status: NexusReplyContextStatus.available, message: message);

  const NexusReplyContextResult.deleted()
    : this._(status: NexusReplyContextStatus.deleted);

  const NexusReplyContextResult.inaccessible()
    : this._(status: NexusReplyContextStatus.inaccessible);

  const NexusReplyContextResult.notFound()
    : this._(status: NexusReplyContextStatus.notFound);

  final NexusReplyContextStatus status;
  final Message? message;
}

enum NexusReplyHighlightMode { bubble, exactQuote }

class NexusReplyHighlightRequest {
  const NexusReplyHighlightRequest({
    required this.reference,
    required this.mode,
    this.range,
    this.quoteSource = NexusLegacyQuoteSource.automatic,
  }) : assert(mode != NexusReplyHighlightMode.exactQuote || range != null);

  final MessageReference reference;
  final NexusReplyHighlightMode mode;
  final Utf16TextRange? range;
  final NexusLegacyQuoteSource quoteSource;
}

typedef NexusReplyLoadContextCallback =
    Future<NexusReplyContextResult> Function(NexusReplyNavigationTarget target);
typedef NexusReplyJumpCallback =
    Future<void> Function(NexusReplyNavigationTarget target);
typedef NexusReplyHighlightCallback =
    Future<void> Function(NexusReplyHighlightRequest request);

class NexusReplyNavigationCallbacks {
  const NexusReplyNavigationCallbacks({
    required this.loadContext,
    required this.jump,
    required this.highlight,
  });

  final NexusReplyLoadContextCallback loadContext;
  final NexusReplyJumpCallback jump;
  final NexusReplyHighlightCallback highlight;
}

enum NexusReplyNavigationStatus {
  completed,
  sourceDeleted,
  sourceInaccessible,
  sourceNotFound,
  cancelled,
  failed,
}

class NexusReplyNavigationResult {
  const NexusReplyNavigationResult({
    required this.status,
    this.highlightMode,
    this.range,
    this.quoteSource,
    this.error,
  });

  final NexusReplyNavigationStatus status;
  final NexusReplyHighlightMode? highlightMode;
  final Utf16TextRange? range;
  final NexusLegacyQuoteSource? quoteSource;
  final Object? error;
}

typedef NexusLegacyDraftTextLoader = Future<String?> Function(String chatId);
typedef NexusLegacyDraftClearer = Future<void> Function(String chatId);

/// Boundary object used by legacy chat screens. All backend-sensitive values
/// remain canonical and all screen behavior is injected through callbacks.
class NexusRepliesChatBridge {
  NexusRepliesChatBridge({
    required ReplyDraftStore draftStore,
    QuoteFragmentBuilder quoteBuilder = const QuoteFragmentBuilder(),
    QuoteRangeReconciler rangeReconciler = const QuoteRangeReconciler(),
    ReplyPermissionValidator permissionValidator =
        const ReplyPermissionValidator(),
    DateTime Function()? clock,
    this.navigationCallbacks,
    this.legacyDraftTextLoader,
    this.legacyDraftClearer,
  }) : _draftStore = draftStore,
       _quoteBuilder = quoteBuilder,
       _rangeReconciler = rangeReconciler,
       _permissionValidator = permissionValidator,
       _clock = clock ?? _utcNow;

  final ReplyDraftStore _draftStore;
  final QuoteFragmentBuilder _quoteBuilder;
  final QuoteRangeReconciler _rangeReconciler;
  final ReplyPermissionValidator _permissionValidator;
  final DateTime Function() _clock;
  final NexusReplyNavigationCallbacks? navigationCallbacks;
  final NexusLegacyDraftTextLoader? legacyDraftTextLoader;
  final NexusLegacyDraftClearer? legacyDraftClearer;
  final Map<String, Future<void>> _draftTails = <String, Future<void>>{};
  int _navigationGeneration = 0;

  MessageReference wholeReplyReference({
    required Message message,
    required Chat sourceChat,
    Chat? targetChat,
  }) {
    final normalized = _normalizeMessageChat(message, sourceChat);
    if (normalized.isEphemeral &&
        targetChat != null &&
        targetChat.id != sourceChat.id) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.protectedCrossChatReference,
        'Ephemeral content cannot be referenced outside its source chat',
      );
    }
    return messageReferenceFor(
      normalized,
      sourceChatTitle: sourceChat.name,
      targetChatId: targetChat?.id,
    );
  }

  MessageReference exactReplyReference({
    required Message message,
    required Chat sourceChat,
    required Utf16TextRange selectedRange,
    Chat? targetChat,
    NexusLegacyQuoteSource quoteSource = NexusLegacyQuoteSource.automatic,
  }) {
    final normalized = _normalizeMessageChat(message, sourceChat);
    if (normalized.isEphemeral) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.protectedExactQuote,
        'Protected or ephemeral content cannot export an exact quote',
      );
    }
    final content = _quoteableContent(normalized, quoteSource);
    if (content.text.isEmpty) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.unquotableContent,
        'The message has no quoteable text or caption',
      );
    }
    final quote = _quoteBuilder.build(
      sourceText: content.text,
      selectedRange: selectedRange,
      entities: content.entities,
    );
    return messageReferenceFor(
      normalized,
      quote: quote,
      sourceChatTitle: sourceChat.name,
      targetChatId: targetChat?.id,
    );
  }

  ReplyComposerState startWholeReply({
    required Message message,
    required Chat sourceChat,
    ReplyComposerState? currentState,
  }) {
    final state = currentState ?? ReplyComposerState.idle(sourceChat.id);
    _requireComposerChat(state, sourceChat.id);
    return state.copyWith(
      phase: ReplyComposerPhase.replying,
      replyReference: wholeReplyReference(
        message: message,
        sourceChat: sourceChat,
      ),
      transferredReference: null,
      errorMessage: null,
    );
  }

  ReplyComposerState startExactReply({
    required Message message,
    required Chat sourceChat,
    required Utf16TextRange selectedRange,
    ReplyComposerState? currentState,
    NexusLegacyQuoteSource quoteSource = NexusLegacyQuoteSource.automatic,
  }) {
    final state = currentState ?? ReplyComposerState.idle(sourceChat.id);
    _requireComposerChat(state, sourceChat.id);
    return state.copyWith(
      phase: ReplyComposerPhase.replying,
      replyReference: exactReplyReference(
        message: message,
        sourceChat: sourceChat,
        selectedRange: selectedRange,
        quoteSource: quoteSource,
      ),
      transferredReference: null,
      errorMessage: null,
    );
  }

  LegacyReplyProjection legacyReplyProjection({
    required MessageReference reference,
    Message? sourceMessage,
    String fallbackText = 'Message',
  }) {
    if (sourceMessage != null &&
        sourceMessage.id != reference.sourceMessageId) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.chatMismatch,
        'Legacy preview message does not match the canonical reference',
      );
    }
    final previewText = _legacyPreviewText(
      reference,
      sourceMessage: sourceMessage,
      fallbackText: fallbackText,
    );
    final preview = MessageReply(
      messageId: reference.sourceMessageId,
      senderName: reference.sourceAuthorNameSnapshot,
      text: previewText,
      attachmentType: reference.mediaPreview?.kind.wireName,
    );
    return LegacyReplyProjection(
      replyToMessageId: reference.sourceMessageId,
      preview: preview,
      metadata: legacy_reply.ReplyMetadata(
        replyToMessageId: reference.isCrossChat
            ? null
            : reference.sourceMessageId,
        threadRootMessageId: reference.isCrossChat
            ? null
            : reference.sourceThreadId,
        sourceReference: reference,
      ),
    );
  }

  StructuredReplySendPayload structuredSendPayload({
    required ReplyComposerState state,
    required String clientMessageId,
  }) {
    final trimmedClientId = clientMessageId.trim();
    if (trimmedClientId.isEmpty || state.chatId.trim().isEmpty) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.invalidComposerState,
        'A structured send requires chat and client message IDs',
      );
    }
    final reference = state.transferredReference ?? state.replyReference;
    var document = state.document;
    if (reference != null && reference.sourceChatId != state.chatId) {
      final crossReference = _asCrossChatReference(reference);
      document = _documentContainingReference(document, crossReference);
      if (document.isEmpty) {
        throw const NexusReplyBridgeException(
          NexusReplyBridgeErrorCode.invalidComposerState,
          'A cross-chat reply must contain a structured reference block',
        );
      }
      return StructuredReplySendPayload._(
        targetChatId: state.chatId,
        document: document,
        reference: crossReference,
        clientMessageId: trimmedClientId,
      );
    }
    if (document.isEmpty && reference == null) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.invalidComposerState,
        'The composer has no sendable content',
      );
    }
    return StructuredReplySendPayload._(
      targetChatId: state.chatId,
      document: document,
      reference: reference,
      clientMessageId: trimmedClientId,
    );
  }

  Future<ReplyComposerState> loadComposerState({
    required String accountId,
    required String chatId,
  }) {
    return _withDraftLock(accountId, chatId, () async {
      final draft = await _loadDraftUnlocked(
        accountId: accountId,
        chatId: chatId,
        migrateLegacy: true,
      );
      return ReplyComposerState.fromDraft(
        draft ?? ReplyDraft.empty(chatId, modifiedAt: _clock()),
      );
    });
  }

  Future<void> persistComposerState({
    required String accountId,
    required ReplyComposerState state,
  }) {
    return _withDraftLock(accountId, state.chatId, () async {
      if (state.isEmpty) {
        await _draftStore.delete(accountId: accountId, chatId: state.chatId);
        return;
      }
      await _draftStore.save(
        accountId: accountId,
        draft: state.toDraft(modifiedAt: _clock()),
      );
    });
  }

  Future<CrossChatDraftMergeResult> mergeCrossChatDraft({
    required String accountId,
    required MessageReference reference,
    required Chat sourceChat,
    required Chat targetChat,
    required CrossChatDraftMergePolicy policy,
    NexusReplyAccessOverrides accessOverrides =
        const NexusReplyAccessOverrides(),
  }) {
    return _withDraftLock(accountId, targetChat.id, () async {
      final existing =
          await _loadDraftUnlocked(
            accountId: accountId,
            chatId: targetChat.id,
            migrateLegacy: true,
          ) ??
          ReplyDraft.empty(targetChat.id, modifiedAt: _clock());
      final existingState = ReplyComposerState.fromDraft(existing);
      if (policy == CrossChatDraftMergePolicy.cancel) {
        return CrossChatDraftMergeResult(
          status: CrossChatDraftMergeStatus.cancelled,
          state: existingState,
          access: const NexusReplyAccessOutcome.allowed(),
        );
      }
      final access = evaluateAccess(
        operation: ReplyOperation.crossChatReply,
        sourceChat: sourceChat,
        targetChat: targetChat,
        reference: reference,
        overrides: accessOverrides,
      );
      if (!access.allowed) {
        return CrossChatDraftMergeResult(
          status: CrossChatDraftMergeStatus.denied,
          state: existingState,
          access: access,
        );
      }

      final crossReference = _asCrossChatReference(reference);
      final next = switch (policy) {
        CrossChatDraftMergePolicy.add => ReplyDraft(
          chatId: targetChat.id,
          document: _documentContainingReference(
            existing.document,
            crossReference,
          ),
          replyReference: existing.replyReference,
          transferredReference: crossReference,
          cursor: existing.cursor,
          attachments: existing.attachments,
          modifiedAt: _clock(),
        ),
        CrossChatDraftMergePolicy.replace => ReplyDraft(
          chatId: targetChat.id,
          document: ComposerDocument(
            blocks: <ComposerBlock>[
              ComposerQuoteBlock(reference: crossReference),
            ],
          ),
          transferredReference: crossReference,
          modifiedAt: _clock(),
        ),
        CrossChatDraftMergePolicy.cancel => throw StateError(
          'Cancel is handled before merge',
        ),
      };
      await _draftStore.save(accountId: accountId, draft: next);
      return CrossChatDraftMergeResult(
        status: policy == CrossChatDraftMergePolicy.add
            ? CrossChatDraftMergeStatus.added
            : CrossChatDraftMergeStatus.replaced,
        state: ReplyComposerState.fromDraft(next),
        access: access,
      );
    });
  }

  NexusReplyAccessOutcome evaluateAccess({
    required ReplyOperation operation,
    required Chat sourceChat,
    Chat? targetChat,
    Message? sourceMessage,
    MessageReference? reference,
    NexusReplyAccessOverrides overrides = const NexusReplyAccessOverrides(),
  }) {
    final effectiveTarget = targetChat ?? sourceChat;
    if (reference != null && reference.sourceChatId != sourceChat.id) {
      return const NexusReplyAccessOutcome(
        status: NexusReplyAccessStatus.invalidRequest,
        denialReason: ReplyPermissionDenialReason.invalidRequest,
      );
    }
    final sourceProtected =
        overrides.sourceIsProtected ??
        sourceMessage?.isEphemeral == true ||
            reference?.isGenericEphemeral == true ||
            _permission(sourceChat, 'protected_content', fallback: false) ||
            !_permission(sourceChat, 'can_forward_messages', fallback: true);
    final crossReferencesAllowed =
        overrides.crossChatReferencesAllowed ??
        (_permission(
              sourceChat,
              'cross_chat_references_allowed',
              fallback: true,
            ) &&
            _permission(
              effectiveTarget,
              'cross_chat_references_allowed',
              fallback: true,
            ));
    final request = ReplyPermissionRequest(
      operation: operation,
      sourceChatId: sourceChat.id,
      sourceMessageExists:
          overrides.sourceMessageExists ??
          (sourceMessage?.id.isNotEmpty == true ||
              reference?.sourceMessageId.isNotEmpty == true),
      hasSourceAccess: overrides.hasSourceAccess ?? true,
      canReplyInSourceChat:
          overrides.canReplyInSourceChat ??
          (sourceChat.canSendMessages &&
              _permission(sourceChat, 'can_reply_messages', fallback: true)),
      canQuoteSource:
          overrides.canQuoteSource ??
          _permission(sourceChat, 'can_quote_messages', fallback: true),
      sourceIsProtected: sourceProtected,
      sourceIsSecret: sourceChat.isSecret,
      includesQuoteFragment:
          reference?.quote != null || operation == ReplyOperation.inChatQuote,
      targetChatId: effectiveTarget.id,
      targetExists: overrides.targetExists ?? effectiveTarget.id.isNotEmpty,
      hasTargetAccess: overrides.hasTargetAccess ?? true,
      canWriteTarget:
          overrides.canWriteTarget ?? effectiveTarget.canSendMessages,
      targetIsSecret: effectiveTarget.isSecret,
      sameSecretSession:
          overrides.sameSecretSession ?? sourceChat.id == effectiveTarget.id,
      crossChatReferencesAllowed: crossReferencesAllowed,
    );
    final decision = _permissionValidator.validate(request);
    if (decision.allowed) return const NexusReplyAccessOutcome.allowed();
    final reason = decision.denialReason!;
    return NexusReplyAccessOutcome(
      status: _accessStatus(reason),
      denialReason: reason,
    );
  }

  Future<NexusReplyNavigationResult> navigateToReference(
    MessageReference reference, {
    NexusReplyNavigationCallbacks? callbacks,
  }) async {
    final activeCallbacks = callbacks ?? navigationCallbacks;
    if (activeCallbacks == null) {
      return const NexusReplyNavigationResult(
        status: NexusReplyNavigationStatus.failed,
        error: NexusReplyBridgeException(
          NexusReplyBridgeErrorCode.navigationCallbacksUnavailable,
          'Reply navigation callbacks were not configured',
        ),
      );
    }
    final generation = ++_navigationGeneration;
    final target = NexusReplyNavigationTarget(reference);
    try {
      final context = await activeCallbacks.loadContext(target);
      if (generation != _navigationGeneration) {
        return const NexusReplyNavigationResult(
          status: NexusReplyNavigationStatus.cancelled,
        );
      }
      final unavailable = _navigationUnavailable(context.status);
      if (unavailable != null) return unavailable;
      final message = context.message!;
      if (message.id != reference.sourceMessageId ||
          (message.chatId.isNotEmpty &&
              message.chatId != reference.sourceChatId)) {
        return const NexusReplyNavigationResult(
          status: NexusReplyNavigationStatus.sourceNotFound,
        );
      }

      await activeCallbacks.jump(target);
      if (generation != _navigationGeneration) {
        return const NexusReplyNavigationResult(
          status: NexusReplyNavigationStatus.cancelled,
        );
      }

      final quote = reference.quote;
      if (quote != null) {
        for (final content in _quoteableCandidates(message)) {
          final reconciled = _rangeReconciler.reconcile(
            quote: quote,
            quotedSourceRevision: reference.sourceRevision,
            currentText: content.text,
            currentRevision: message.revision,
          );
          final range = reconciled.range;
          if (range != null) {
            await activeCallbacks.highlight(
              NexusReplyHighlightRequest(
                reference: reference,
                mode: NexusReplyHighlightMode.exactQuote,
                range: range,
                quoteSource: content.source,
              ),
            );
            if (generation != _navigationGeneration) {
              return const NexusReplyNavigationResult(
                status: NexusReplyNavigationStatus.cancelled,
              );
            }
            return NexusReplyNavigationResult(
              status: NexusReplyNavigationStatus.completed,
              highlightMode: NexusReplyHighlightMode.exactQuote,
              range: range,
              quoteSource: content.source,
            );
          }
        }
      }

      await activeCallbacks.highlight(
        NexusReplyHighlightRequest(
          reference: reference,
          mode: NexusReplyHighlightMode.bubble,
        ),
      );
      if (generation != _navigationGeneration) {
        return const NexusReplyNavigationResult(
          status: NexusReplyNavigationStatus.cancelled,
        );
      }
      return const NexusReplyNavigationResult(
        status: NexusReplyNavigationStatus.completed,
        highlightMode: NexusReplyHighlightMode.bubble,
      );
    } catch (error) {
      if (generation != _navigationGeneration) {
        return const NexusReplyNavigationResult(
          status: NexusReplyNavigationStatus.cancelled,
        );
      }
      return NexusReplyNavigationResult(
        status: NexusReplyNavigationStatus.failed,
        error: error,
      );
    }
  }

  void cancelNavigation() {
    _navigationGeneration++;
  }

  Message _normalizeMessageChat(Message message, Chat sourceChat) {
    if (sourceChat.id.trim().isEmpty) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.emptySourceChat,
        'A source chat ID is required to create a reply reference',
      );
    }
    if (message.chatId.isNotEmpty && message.chatId != sourceChat.id) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.chatMismatch,
        'The message does not belong to the supplied source chat',
      );
    }
    return message.chatId.isEmpty
        ? message.copyWith(chatId: sourceChat.id)
        : message;
  }

  void _requireComposerChat(ReplyComposerState state, String chatId) {
    if (state.chatId != chatId) {
      throw const NexusReplyBridgeException(
        NexusReplyBridgeErrorCode.chatMismatch,
        'The composer draft belongs to another chat',
      );
    }
  }

  Future<ReplyDraft?> _loadDraftUnlocked({
    required String accountId,
    required String chatId,
    required bool migrateLegacy,
  }) async {
    final existing = await _draftStore.load(
      accountId: accountId,
      chatId: chatId,
    );
    if (existing != null || !migrateLegacy || legacyDraftTextLoader == null) {
      return existing;
    }
    final legacyText = (await legacyDraftTextLoader!(chatId))?.trimRight();
    if (legacyText == null || legacyText.isEmpty) return null;
    final migrated = ReplyDraft.plainText(
      chatId,
      legacyText,
      modifiedAt: _clock(),
    );
    await _draftStore.save(accountId: accountId, draft: migrated);
    try {
      await legacyDraftClearer?.call(chatId);
    } catch (_) {
      // The structured draft is already durable and takes precedence. A
      // failed best-effort cleanup must not make the composer unavailable.
    }
    return migrated;
  }

  Future<T> _withDraftLock<T>(
    String accountId,
    String chatId,
    Future<T> Function() operation,
  ) {
    final key = '$accountId\u0000$chatId';
    final previous = _draftTails[key] ?? Future<void>.value();
    final result = Completer<T>();
    late final Future<void> tail;
    tail = previous
        .catchError((Object _) {})
        .then((_) async {
          try {
            result.complete(await operation());
          } catch (error, stackTrace) {
            result.completeError(error, stackTrace);
          }
        })
        .whenComplete(() {
          if (identical(_draftTails[key], tail)) _draftTails.remove(key);
        });
    _draftTails[key] = tail;
    return result.future;
  }
}

class _QuoteableContent {
  const _QuoteableContent(this.text, this.entities, this.source);

  final String text;
  final List<CodableTextEntity> entities;
  final NexusLegacyQuoteSource source;
}

_QuoteableContent _quoteableContent(
  Message message,
  NexusLegacyQuoteSource source,
) {
  final messageText = message.text;
  final caption = message.mediaCaption;
  final useCaption = switch (source) {
    NexusLegacyQuoteSource.messageText => false,
    NexusLegacyQuoteSource.mediaCaption => true,
    NexusLegacyQuoteSource.automatic =>
      messageText.isEmpty && caption?.plainText.isNotEmpty == true,
  };
  if (!useCaption) {
    return _QuoteableContent(
      messageText,
      const [],
      NexusLegacyQuoteSource.messageText,
    );
  }
  if (caption == null) {
    return const _QuoteableContent('', [], NexusLegacyQuoteSource.mediaCaption);
  }
  return _QuoteableContent(
    caption.plainText,
    caption.entities
        .where((entity) => entity.lengthUtf16 > 0)
        .map(
          (entity) => CodableTextEntity(
            type: entity.kind.wireValue,
            startUTF16: entity.startUtf16,
            lengthUTF16: entity.lengthUtf16,
            isAtomic:
                entity.kind.name == 'mention' ||
                entity.kind.name == 'link' ||
                entity.kind.name == 'customEmoji',
            attributes: <String, String>{
              for (final entry in entity.data.entries)
                entry.key: entry.value.toString(),
            },
          ),
        )
        .toList(growable: false),
    NexusLegacyQuoteSource.mediaCaption,
  );
}

List<_QuoteableContent> _quoteableCandidates(Message message) {
  final result = <_QuoteableContent>[];
  if (message.text.isNotEmpty) {
    result.add(_quoteableContent(message, NexusLegacyQuoteSource.messageText));
  }
  final caption = message.mediaCaption?.plainText;
  if (caption?.isNotEmpty == true && caption != message.text) {
    result.add(_quoteableContent(message, NexusLegacyQuoteSource.mediaCaption));
  }
  return result;
}

String _legacyPreviewText(
  MessageReference reference, {
  required Message? sourceMessage,
  required String fallbackText,
}) {
  final exact = reference.quote?.plainTextSnapshot.trim();
  if (exact != null && exact.isNotEmpty) return exact;
  if (reference.isGenericEphemeral) {
    return switch (reference.mediaPreview?.kind) {
      MessageContentType.voice => 'One-time voice message',
      MessageContentType.other => 'One-time video message',
      MessageContentType.video => 'Disappearing video',
      _ => 'Disappearing photo',
    };
  }
  final sourceText = sourceMessage?.text.trim();
  if (sourceText?.isNotEmpty == true) return sourceText!;
  final caption = sourceMessage?.mediaCaption?.plainText.trim();
  if (caption?.isNotEmpty == true) return caption!;
  return switch (reference.mediaPreview?.kind) {
    MessageContentType.photo => 'Photo',
    MessageContentType.video => 'Video',
    MessageContentType.voice => 'Voice message',
    MessageContentType.file => 'File',
    MessageContentType.sticker => 'Sticker',
    MessageContentType.animatedImage => 'GIF',
    _ => fallbackText,
  };
}

MessageReference _asCrossChatReference(MessageReference reference) {
  if (reference.isGenericEphemeral) {
    throw const NexusReplyBridgeException(
      NexusReplyBridgeErrorCode.protectedCrossChatReference,
      'A generic ephemeral reference cannot cross chat boundaries',
    );
  }
  if (reference.referenceType == MessageReferenceType.crossChatReply) {
    return reference;
  }
  return MessageReference(
    id: reference.id,
    sourceChatId: reference.sourceChatId,
    sourceMessageId: reference.sourceMessageId,
    sourceThreadId: reference.sourceThreadId,
    sourceAuthorId: reference.sourceAuthorId,
    sourceRevision: reference.sourceRevision,
    sourceTimestamp: reference.sourceTimestamp,
    sourceChatTitleSnapshot: reference.sourceChatTitleSnapshot,
    sourceAuthorNameSnapshot: reference.sourceAuthorNameSnapshot,
    quote: reference.quote,
    mediaPreview: reference.mediaPreview,
    referenceType: MessageReferenceType.crossChatReply,
  );
}

ComposerDocument _documentContainingReference(
  ComposerDocument document,
  MessageReference reference,
) {
  final alreadyPresent = document.references.any(
    (candidate) => _sameLogicalReference(candidate, reference),
  );
  return alreadyPresent
      ? document
      : document.append(ComposerQuoteBlock(reference: reference));
}

bool _sameLogicalReference(MessageReference first, MessageReference second) {
  return first.sourceChatId == second.sourceChatId &&
      first.sourceMessageId == second.sourceMessageId &&
      first.sourceRevision == second.sourceRevision &&
      first.quote?.range == second.quote?.range;
}

bool _permission(Chat chat, String key, {required bool fallback}) {
  final direct = chat.myPermissions[key];
  if (direct != null) return direct;
  final camel = key.replaceAllMapped(
    RegExp(r'_([a-z])'),
    (match) => match.group(1)!.toUpperCase(),
  );
  return chat.myPermissions[camel] ?? fallback;
}

NexusReplyAccessStatus _accessStatus(ReplyPermissionDenialReason reason) {
  return switch (reason) {
    ReplyPermissionDenialReason.invalidRequest =>
      NexusReplyAccessStatus.invalidRequest,
    ReplyPermissionDenialReason.sourceDeleted =>
      NexusReplyAccessStatus.sourceDeleted,
    ReplyPermissionDenialReason.sourceAccessDenied =>
      NexusReplyAccessStatus.sourceAccessDenied,
    ReplyPermissionDenialReason.sourceReplyDisabled =>
      NexusReplyAccessStatus.sourceReplyDisabled,
    ReplyPermissionDenialReason.sourceQuoteDisabled =>
      NexusReplyAccessStatus.sourceQuoteDisabled,
    ReplyPermissionDenialReason.targetUnavailable =>
      NexusReplyAccessStatus.targetUnavailable,
    ReplyPermissionDenialReason.targetAccessDenied =>
      NexusReplyAccessStatus.targetAccessDenied,
    ReplyPermissionDenialReason.targetReadOnly =>
      NexusReplyAccessStatus.targetReadOnly,
    ReplyPermissionDenialReason.protectedContent =>
      NexusReplyAccessStatus.protectedContent,
    ReplyPermissionDenialReason.secretChatBoundary =>
      NexusReplyAccessStatus.secretChatBoundary,
    ReplyPermissionDenialReason.crossChatReferencesDisabled =>
      NexusReplyAccessStatus.crossChatReferencesDisabled,
  };
}

NexusReplyNavigationResult? _navigationUnavailable(
  NexusReplyContextStatus status,
) {
  return switch (status) {
    NexusReplyContextStatus.available => null,
    NexusReplyContextStatus.deleted => const NexusReplyNavigationResult(
      status: NexusReplyNavigationStatus.sourceDeleted,
    ),
    NexusReplyContextStatus.inaccessible => const NexusReplyNavigationResult(
      status: NexusReplyNavigationStatus.sourceInaccessible,
    ),
    NexusReplyContextStatus.notFound => const NexusReplyNavigationResult(
      status: NexusReplyNavigationStatus.sourceNotFound,
    ),
  };
}

DateTime _utcNow() => DateTime.now().toUtc();

const Object _bridgeUnset = Object();
