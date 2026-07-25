import 'package:flutter/foundation.dart';

/// Operations exposed by every message surface.
///
/// UI components must render from this value instead of re-deriving policy
/// from attachment names. This keeps the context menu, fullscreen viewers,
/// global player and native PiP on the same fail-closed policy.
@immutable
final class MessageCapabilities {
  const MessageCapabilities({
    required this.canPlay,
    required this.canReplay,
    required this.canSeek,
    required this.canChangeSpeed,
    required this.canUsePiP,
    required this.canUseGlobalPlayer,
    required this.canForward,
    required this.canSave,
    required this.canReply,
    required this.canQuote,
    required this.canShowReadDetails,
  });

  const MessageCapabilities.none()
    : canPlay = false,
      canReplay = false,
      canSeek = false,
      canChangeSpeed = false,
      canUsePiP = false,
      canUseGlobalPlayer = false,
      canForward = false,
      canSave = false,
      canReply = false,
      canQuote = false,
      canShowReadDetails = false;

  final bool canPlay;
  final bool canReplay;
  final bool canSeek;
  final bool canChangeSpeed;
  final bool canUsePiP;
  final bool canUseGlobalPlayer;
  final bool canForward;
  final bool canSave;
  final bool canReply;
  final bool canQuote;
  final bool canShowReadDetails;

  MessageCapabilities copyWith({
    bool? canPlay,
    bool? canReplay,
    bool? canSeek,
    bool? canChangeSpeed,
    bool? canUsePiP,
    bool? canUseGlobalPlayer,
    bool? canForward,
    bool? canSave,
    bool? canReply,
    bool? canQuote,
    bool? canShowReadDetails,
  }) => MessageCapabilities(
    canPlay: canPlay ?? this.canPlay,
    canReplay: canReplay ?? this.canReplay,
    canSeek: canSeek ?? this.canSeek,
    canChangeSpeed: canChangeSpeed ?? this.canChangeSpeed,
    canUsePiP: canUsePiP ?? this.canUsePiP,
    canUseGlobalPlayer: canUseGlobalPlayer ?? this.canUseGlobalPlayer,
    canForward: canForward ?? this.canForward,
    canSave: canSave ?? this.canSave,
    canReply: canReply ?? this.canReply,
    canQuote: canQuote ?? this.canQuote,
    canShowReadDetails: canShowReadDetails ?? this.canShowReadDetails,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageCapabilities &&
          other.canPlay == canPlay &&
          other.canReplay == canReplay &&
          other.canSeek == canSeek &&
          other.canChangeSpeed == canChangeSpeed &&
          other.canUsePiP == canUsePiP &&
          other.canUseGlobalPlayer == canUseGlobalPlayer &&
          other.canForward == canForward &&
          other.canSave == canSave &&
          other.canReply == canReply &&
          other.canQuote == canQuote &&
          other.canShowReadDetails == canShowReadDetails;

  @override
  int get hashCode => Object.hash(
    canPlay,
    canReplay,
    canSeek,
    canChangeSpeed,
    canUsePiP,
    canUseGlobalPlayer,
    canForward,
    canSave,
    canReply,
    canQuote,
    canShowReadDetails,
  );
}

enum NexusMessageMediaClass {
  text,
  normalVoice,
  oneTimeVoice,
  normalVideoNote,
  oneTimeVideoNote,
  normalVideo,
  ephemeralMedia,
  system,
}

/// Inputs that may change capabilities without changing message payload.
@immutable
final class MessageCapabilityContext {
  const MessageCapabilityContext({
    required this.mediaClass,
    this.isSender = false,
    this.serverCommitted = true,
    this.consumed = false,
    this.deleted = false,
    this.accessRevoked = false,
    this.protectedContent = false,
    this.pipPipelineCompatible = false,
    this.allowForward = true,
    this.allowSave = true,
    this.allowReply = true,
    this.allowQuote = true,
    this.allowReadDetails = false,
  });

  final NexusMessageMediaClass mediaClass;
  final bool isSender;
  final bool serverCommitted;
  final bool consumed;
  final bool deleted;
  final bool accessRevoked;
  final bool protectedContent;
  final bool pipPipelineCompatible;
  final bool allowForward;
  final bool allowSave;
  final bool allowReply;
  final bool allowQuote;
  final bool allowReadDetails;
}

abstract final class MessageCapabilityResolver {
  static MessageCapabilities resolve(MessageCapabilityContext context) {
    if (context.deleted || context.accessRevoked) {
      return const MessageCapabilities.none();
    }

    final readDetails =
        context.allowReadDetails &&
        context.isSender &&
        context.mediaClass != NexusMessageMediaClass.system &&
        context.mediaClass != NexusMessageMediaClass.ephemeralMedia &&
        context.mediaClass != NexusMessageMediaClass.oneTimeVoice &&
        context.mediaClass != NexusMessageMediaClass.oneTimeVideoNote;

    switch (context.mediaClass) {
      case NexusMessageMediaClass.text:
        return MessageCapabilities(
          canPlay: false,
          canReplay: false,
          canSeek: false,
          canChangeSpeed: false,
          canUsePiP: false,
          canUseGlobalPlayer: false,
          canForward: context.allowForward,
          canSave: false,
          canReply: context.allowReply,
          canQuote: context.allowReply && context.allowQuote,
          canShowReadDetails: readDetails,
        );
      case NexusMessageMediaClass.normalVoice:
        return MessageCapabilities(
          canPlay: true,
          canReplay: true,
          canSeek: true,
          canChangeSpeed: true,
          canUsePiP: false,
          canUseGlobalPlayer: true,
          canForward: context.allowForward,
          canSave: context.allowSave,
          canReply: context.allowReply,
          canQuote: context.allowReply && context.allowQuote,
          canShowReadDetails: readDetails,
        );
      case NexusMessageMediaClass.normalVideoNote:
        return MessageCapabilities(
          canPlay: true,
          canReplay: true,
          canSeek: true,
          canChangeSpeed: false,
          canUsePiP: false,
          canUseGlobalPlayer: false,
          canForward: context.allowForward,
          canSave: context.allowSave,
          canReply: context.allowReply,
          canQuote: context.allowReply && context.allowQuote,
          canShowReadDetails: readDetails,
        );
      case NexusMessageMediaClass.normalVideo:
        final pipAllowed =
            context.pipPipelineCompatible && !context.protectedContent;
        return MessageCapabilities(
          canPlay: true,
          canReplay: true,
          canSeek: true,
          canChangeSpeed: true,
          canUsePiP: pipAllowed,
          canUseGlobalPlayer: false,
          canForward: context.allowForward,
          canSave: context.allowSave && !context.protectedContent,
          canReply: context.allowReply,
          canQuote: context.allowReply && context.allowQuote,
          canShowReadDetails: readDetails,
        );
      case NexusMessageMediaClass.oneTimeVoice:
      case NexusMessageMediaClass.oneTimeVideoNote:
        // Author preview belongs exclusively to the recorder draft. As soon
        // as a message surface exists (including the optimistic uploading
        // bubble), it must never expose Play or request playback material for
        // the sender. A recipient can open only an unconsumed message.
        final playable = !context.isSender && !context.consumed;
        return MessageCapabilities(
          canPlay: playable,
          canReplay: false,
          canSeek: false,
          canChangeSpeed: false,
          canUsePiP: false,
          canUseGlobalPlayer: false,
          canForward: false,
          canSave: false,
          canReply: context.allowReply,
          canQuote: false,
          canShowReadDetails: false,
        );
      case NexusMessageMediaClass.ephemeralMedia:
        return MessageCapabilities(
          canPlay: !context.consumed,
          canReplay: false,
          canSeek: false,
          canChangeSpeed: false,
          canUsePiP: false,
          canUseGlobalPlayer: false,
          canForward: false,
          canSave: false,
          canReply: context.allowReply,
          canQuote: false,
          canShowReadDetails: false,
        );
      case NexusMessageMediaClass.system:
        return const MessageCapabilities.none();
    }
  }
}
