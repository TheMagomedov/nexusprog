import 'package:flutter/foundation.dart';

enum EphemeralConversationKind {
  direct,
  secret,
  bot,
  group,
  channel,
  publicComments,
  savedMessages,
  unknown,
}

enum EphemeralDenialReason {
  none,
  mediaPermissionDenied,
  notOneToOne,
  secretSessionUnavailable,
  botPolicyDisabled,
  unsupportedConversation,
  albumNotSupported,
}

@immutable
final class EphemeralEligibilityContext {
  const EphemeralEligibilityContext({
    required this.conversationKind,
    required this.participantCount,
    required this.canSendMedia,
    this.secretSessionAuthorized = false,
    this.botEphemeralMediaEnabled = false,
    this.backendSupportsAtomicAlbums = false,
  });

  final EphemeralConversationKind conversationKind;
  final int participantCount;
  final bool canSendMedia;
  final bool secretSessionAuthorized;
  final bool botEphemeralMediaEnabled;
  final bool backendSupportsAtomicAlbums;
}

/// A single policy object shared by the editor, send pipeline, bubble gestures
/// and context menu. Keeping these decisions centralized prevents UI-only
/// security checks from drifting apart.
@immutable
final class EphemeralMediaCapabilities {
  const EphemeralMediaCapabilities._({
    required this.canSend,
    required this.denialReason,
    required this.canSendAlbum,
  });

  factory EphemeralMediaCapabilities.evaluate(
    EphemeralEligibilityContext context, {
    int itemCount = 1,
  }) {
    if (itemCount <= 0) {
      throw ArgumentError.value(itemCount, 'itemCount', 'Must be positive');
    }
    if (!context.canSendMedia) {
      return const EphemeralMediaCapabilities._(
        canSend: false,
        denialReason: EphemeralDenialReason.mediaPermissionDenied,
        canSendAlbum: false,
      );
    }

    final eligibleConversation = switch (context.conversationKind) {
      EphemeralConversationKind.direct => context.participantCount == 2,
      EphemeralConversationKind.secret =>
        context.participantCount == 2 && context.secretSessionAuthorized,
      EphemeralConversationKind.bot =>
        context.participantCount == 2 && context.botEphemeralMediaEnabled,
      EphemeralConversationKind.group ||
      EphemeralConversationKind.channel ||
      EphemeralConversationKind.publicComments ||
      EphemeralConversationKind.savedMessages ||
      EphemeralConversationKind.unknown => false,
    };

    if (!eligibleConversation) {
      final reason = switch (context.conversationKind) {
        EphemeralConversationKind.direct => EphemeralDenialReason.notOneToOne,
        EphemeralConversationKind.secret =>
          context.participantCount != 2
              ? EphemeralDenialReason.notOneToOne
              : EphemeralDenialReason.secretSessionUnavailable,
        EphemeralConversationKind.bot =>
          EphemeralDenialReason.botPolicyDisabled,
        _ => EphemeralDenialReason.unsupportedConversation,
      };
      return EphemeralMediaCapabilities._(
        canSend: false,
        denialReason: reason,
        canSendAlbum: false,
      );
    }

    if (itemCount > 1 && !context.backendSupportsAtomicAlbums) {
      return const EphemeralMediaCapabilities._(
        canSend: false,
        denialReason: EphemeralDenialReason.albumNotSupported,
        canSendAlbum: false,
      );
    }

    return EphemeralMediaCapabilities._(
      canSend: true,
      denialReason: EphemeralDenialReason.none,
      canSendAlbum: context.backendSupportsAtomicAlbums,
    );
  }

  final bool canSend;
  final EphemeralDenialReason denialReason;
  final bool canSendAlbum;

  /// Ephemeral content is never exported. A reply may retain only the generic
  /// media kind and the source message identifier.
  bool get canForward => false;
  bool get canSave => false;
  bool get canShare => false;
  bool get canCopyContent => false;
  bool get canCrossChatReply => false;
  bool get canQuoteContent => false;
  bool get canAddToFavorites => false;
  bool get canReplyWithGenericReference => canSend;
}
