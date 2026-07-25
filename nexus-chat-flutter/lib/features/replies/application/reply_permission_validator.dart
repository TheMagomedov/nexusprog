enum ReplyOperation { inChatReply, inChatQuote, crossChatReply, exportQuote }

enum ReplyPermissionDenialReason {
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

class ReplyPermissionRequest {
  const ReplyPermissionRequest({
    required this.operation,
    required this.sourceChatId,
    required this.sourceMessageExists,
    required this.hasSourceAccess,
    required this.canReplyInSourceChat,
    required this.canQuoteSource,
    required this.sourceIsProtected,
    required this.sourceIsSecret,
    required this.includesQuoteFragment,
    required this.targetChatId,
    required this.targetExists,
    required this.hasTargetAccess,
    required this.canWriteTarget,
    required this.targetIsSecret,
    required this.sameSecretSession,
    required this.crossChatReferencesAllowed,
  });

  final ReplyOperation operation;
  final String sourceChatId;
  final bool sourceMessageExists;
  final bool hasSourceAccess;
  final bool canReplyInSourceChat;
  final bool canQuoteSource;
  final bool sourceIsProtected;
  final bool sourceIsSecret;
  final bool includesQuoteFragment;
  final String? targetChatId;
  final bool targetExists;
  final bool hasTargetAccess;
  final bool canWriteTarget;
  final bool targetIsSecret;
  final bool sameSecretSession;
  final bool crossChatReferencesAllowed;

  bool get isCrossChat => operation == ReplyOperation.crossChatReply;
}

class ReplyPermissionDecision {
  const ReplyPermissionDecision._({required this.allowed, this.denialReason});

  const ReplyPermissionDecision.allow() : this._(allowed: true);

  const ReplyPermissionDecision.deny(ReplyPermissionDenialReason reason)
    : this._(allowed: false, denialReason: reason);

  final bool allowed;
  final ReplyPermissionDenialReason? denialReason;
}

/// Pure, fail-closed client-side capability validator.
///
/// The backend must repeat the same checks atomically when sending. This
/// validator exists to hide impossible actions and avoid accidental leakage
/// before a request is issued.
class ReplyPermissionValidator {
  const ReplyPermissionValidator();

  ReplyPermissionDecision validate(ReplyPermissionRequest request) {
    if (!request.sourceMessageExists) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.sourceDeleted,
      );
    }
    if (!request.hasSourceAccess) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.sourceAccessDenied,
      );
    }

    final requiresQuotePermission =
        request.operation == ReplyOperation.inChatQuote ||
        request.operation == ReplyOperation.exportQuote ||
        request.includesQuoteFragment;
    if (requiresQuotePermission && !request.canQuoteSource) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.sourceQuoteDisabled,
      );
    }

    if (request.operation == ReplyOperation.exportQuote) {
      if (request.sourceIsProtected) {
        return const ReplyPermissionDecision.deny(
          ReplyPermissionDenialReason.protectedContent,
        );
      }
      if (request.sourceIsSecret) {
        return const ReplyPermissionDecision.deny(
          ReplyPermissionDenialReason.secretChatBoundary,
        );
      }
      return const ReplyPermissionDecision.allow();
    }

    final targetChatId = request.targetChatId;
    final crossesActualBoundary =
        targetChatId != null && targetChatId != request.sourceChatId;
    if (request.isCrossChat != crossesActualBoundary) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.invalidRequest,
      );
    }

    if (targetChatId == null || targetChatId.isEmpty || !request.targetExists) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.targetUnavailable,
      );
    }
    if (!request.hasTargetAccess) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.targetAccessDenied,
      );
    }
    if (!request.canWriteTarget) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.targetReadOnly,
      );
    }

    if (!request.isCrossChat) {
      if (!request.canReplyInSourceChat) {
        return const ReplyPermissionDecision.deny(
          ReplyPermissionDenialReason.sourceReplyDisabled,
        );
      }
      return const ReplyPermissionDecision.allow();
    }

    if (!request.crossChatReferencesAllowed) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.crossChatReferencesDisabled,
      );
    }
    if (request.sourceIsProtected) {
      return const ReplyPermissionDecision.deny(
        ReplyPermissionDenialReason.protectedContent,
      );
    }
    if (request.sourceIsSecret || request.targetIsSecret) {
      final staysInsideSecretBoundary =
          request.sourceIsSecret &&
          request.targetIsSecret &&
          request.sameSecretSession;
      if (!staysInsideSecretBoundary) {
        return const ReplyPermissionDecision.deny(
          ReplyPermissionDenialReason.secretChatBoundary,
        );
      }
    }
    return const ReplyPermissionDecision.allow();
  }
}
