import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/application/reply_permission_validator.dart';

void main() {
  const validator = ReplyPermissionValidator();

  test('allows same-chat reply for protected content', () {
    final result = validator.validate(
      _request(operation: ReplyOperation.inChatReply, sourceIsProtected: true),
    );

    expect(result.allowed, isTrue);
  });

  test('blocks protected content from crossing chat boundary', () {
    final result = validator.validate(
      _request(
        operation: ReplyOperation.crossChatReply,
        targetChatId: 'target',
        sourceIsProtected: true,
      ),
    );

    expect(result.allowed, isFalse);
    expect(result.denialReason, ReplyPermissionDenialReason.protectedContent);
  });

  test('blocks read-only and inaccessible targets', () {
    final readOnly = validator.validate(
      _request(
        operation: ReplyOperation.crossChatReply,
        targetChatId: 'target',
        canWriteTarget: false,
      ),
    );
    final inaccessible = validator.validate(
      _request(
        operation: ReplyOperation.crossChatReply,
        targetChatId: 'target',
        hasTargetAccess: false,
      ),
    );

    expect(readOnly.denialReason, ReplyPermissionDenialReason.targetReadOnly);
    expect(
      inaccessible.denialReason,
      ReplyPermissionDenialReason.targetAccessDenied,
    );
  });

  test('allows a secret reference only inside the same secret session', () {
    final sameSession = validator.validate(
      _request(
        operation: ReplyOperation.crossChatReply,
        targetChatId: 'secret-target',
        sourceIsSecret: true,
        targetIsSecret: true,
        sameSecretSession: true,
      ),
    );
    final cloudTarget = validator.validate(
      _request(
        operation: ReplyOperation.crossChatReply,
        targetChatId: 'cloud-target',
        sourceIsSecret: true,
      ),
    );

    expect(sameSession.allowed, isTrue);
    expect(
      cloudTarget.denialReason,
      ReplyPermissionDenialReason.secretChatBoundary,
    );
  });

  test('fails closed for deleted source and disabled quote permission', () {
    final deleted = validator.validate(_request(sourceMessageExists: false));
    final quoteDisabled = validator.validate(
      _request(
        operation: ReplyOperation.inChatQuote,
        includesQuoteFragment: true,
        canQuoteSource: false,
      ),
    );

    expect(deleted.denialReason, ReplyPermissionDenialReason.sourceDeleted);
    expect(
      quoteDisabled.denialReason,
      ReplyPermissionDenialReason.sourceQuoteDisabled,
    );
  });

  test('never exports quote snapshots from protected or secret chats', () {
    final protected = validator.validate(
      _request(
        operation: ReplyOperation.exportQuote,
        sourceIsProtected: true,
        targetChatId: null,
      ),
    );
    final secret = validator.validate(
      _request(
        operation: ReplyOperation.exportQuote,
        sourceIsSecret: true,
        targetChatId: null,
      ),
    );

    expect(
      protected.denialReason,
      ReplyPermissionDenialReason.protectedContent,
    );
    expect(secret.denialReason, ReplyPermissionDenialReason.secretChatBoundary);
  });

  test('rejects an operation whose declared boundary contradicts chat IDs', () {
    final result = validator.validate(
      _request(
        operation: ReplyOperation.crossChatReply,
        targetChatId: 'source',
      ),
    );

    expect(result.allowed, isFalse);
    expect(result.denialReason, ReplyPermissionDenialReason.invalidRequest);
  });
}

ReplyPermissionRequest _request({
  ReplyOperation operation = ReplyOperation.inChatReply,
  bool sourceMessageExists = true,
  bool hasSourceAccess = true,
  bool canReplyInSourceChat = true,
  bool canQuoteSource = true,
  bool sourceIsProtected = false,
  bool sourceIsSecret = false,
  bool includesQuoteFragment = false,
  String? targetChatId = 'source',
  bool targetExists = true,
  bool hasTargetAccess = true,
  bool canWriteTarget = true,
  bool targetIsSecret = false,
  bool sameSecretSession = false,
  bool crossChatReferencesAllowed = true,
}) {
  return ReplyPermissionRequest(
    operation: operation,
    sourceChatId: 'source',
    sourceMessageExists: sourceMessageExists,
    hasSourceAccess: hasSourceAccess,
    canReplyInSourceChat: canReplyInSourceChat,
    canQuoteSource: canQuoteSource,
    sourceIsProtected: sourceIsProtected,
    sourceIsSecret: sourceIsSecret,
    includesQuoteFragment: includesQuoteFragment,
    targetChatId: targetChatId,
    targetExists: targetExists,
    hasTargetAccess: hasTargetAccess,
    canWriteTarget: canWriteTarget,
    targetIsSecret: targetIsSecret,
    sameSecretSession: sameSecretSession,
    crossChatReferencesAllowed: crossChatReferencesAllowed,
  );
}
