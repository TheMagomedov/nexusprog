import 'package:flutter/foundation.dart';

enum OneTimeNoteConversationKind {
  direct,
  protectedDirect,
  group,
  channel,
  comments,
  publicRoom,
  bot,
  savedMessages,
  unknown,
}

enum OneTimeNoteEligibilityDenial {
  none,
  notOneToOne,
  cannotSend,
  protectedSessionUnavailable,
  backendUnavailable,
  botNotSupported,
  scheduledSendNotSupported,
  forwardingNotSupported,
  crossChatReplyNotSupported,
  unsupportedConversation,
}

@immutable
final class OneTimeNoteEligibilityContext {
  const OneTimeNoteEligibilityContext({
    required this.conversationKind,
    required this.memberCount,
    required this.canSendMessages,
    required this.backendServiceAvailable,
    this.protectedSessionAvailable = false,
    this.isScheduledSend = false,
    this.isForward = false,
    this.isCrossChatReply = false,
  });

  final OneTimeNoteConversationKind conversationKind;
  final int memberCount;
  final bool canSendMessages;
  final bool backendServiceAvailable;
  final bool protectedSessionAvailable;
  final bool isScheduledSend;
  final bool isForward;
  final bool isCrossChatReply;
}

@immutable
final class OneTimeNoteEligibility {
  const OneTimeNoteEligibility._({required this.canSend, required this.denial});

  final bool canSend;
  final OneTimeNoteEligibilityDenial denial;

  bool get canForward => false;
  bool get canSave => false;
  bool get canExport => false;
  bool get canAddToFavorites => false;
  bool get canUseGlobalPlayer => false;
  bool get canUsePictureInPicture => false;
  bool get canTranscribe => false;
  bool get canIndexForSearch => false;
  bool get canCreatePublicLink => false;
  bool get canSchedule => false;
  bool get canSeek => false;
  bool get canChangeSpeed => false;
  bool get canReplay => false;
  bool get canReplyWithGenericReference => true;
  bool get canQuoteContent => false;
  bool get canDeleteBeforeOpening => true;
  bool get canReport => true;
}

final class OneTimeRecordedNoteEligibilityPolicy {
  const OneTimeRecordedNoteEligibilityPolicy();

  OneTimeNoteEligibility evaluate(OneTimeNoteEligibilityContext context) {
    if (!context.canSendMessages) {
      return const OneTimeNoteEligibility._(
        canSend: false,
        denial: OneTimeNoteEligibilityDenial.cannotSend,
      );
    }
    if (!context.backendServiceAvailable) {
      return const OneTimeNoteEligibility._(
        canSend: false,
        denial: OneTimeNoteEligibilityDenial.backendUnavailable,
      );
    }
    if (context.isScheduledSend) {
      return const OneTimeNoteEligibility._(
        canSend: false,
        denial: OneTimeNoteEligibilityDenial.scheduledSendNotSupported,
      );
    }
    if (context.isForward) {
      return const OneTimeNoteEligibility._(
        canSend: false,
        denial: OneTimeNoteEligibilityDenial.forwardingNotSupported,
      );
    }
    if (context.isCrossChatReply) {
      return const OneTimeNoteEligibility._(
        canSend: false,
        denial: OneTimeNoteEligibilityDenial.crossChatReplyNotSupported,
      );
    }
    if (context.memberCount != 2) {
      return const OneTimeNoteEligibility._(
        canSend: false,
        denial: OneTimeNoteEligibilityDenial.notOneToOne,
      );
    }

    final denial = switch (context.conversationKind) {
      OneTimeNoteConversationKind.direct => OneTimeNoteEligibilityDenial.none,
      OneTimeNoteConversationKind.protectedDirect =>
        context.protectedSessionAvailable
            ? OneTimeNoteEligibilityDenial.none
            : OneTimeNoteEligibilityDenial.protectedSessionUnavailable,
      OneTimeNoteConversationKind.bot =>
        OneTimeNoteEligibilityDenial.botNotSupported,
      OneTimeNoteConversationKind.group ||
      OneTimeNoteConversationKind.channel ||
      OneTimeNoteConversationKind.comments ||
      OneTimeNoteConversationKind.publicRoom ||
      OneTimeNoteConversationKind.savedMessages ||
      OneTimeNoteConversationKind.unknown =>
        OneTimeNoteEligibilityDenial.unsupportedConversation,
    };
    return OneTimeNoteEligibility._(
      canSend: denial == OneTimeNoteEligibilityDenial.none,
      denial: denial,
    );
  }
}
