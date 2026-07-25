import 'package:flutter/foundation.dart';

import 'chat_notification_policy.dart';

enum NotificationReason {
  normalMessage,
  directMention,
  replyMention,
  threadFollowed,
}

@immutable
class NotificationReasonContext {
  const NotificationReasonContext({
    required this.policy,
    required this.serverNow,
    this.accountNotificationsEnabled = true,
    this.systemFocusAllowsDelivery = true,
    this.senderBlocked = false,
    this.recipientIsMember = true,
    this.moderationRestricted = false,
    this.isOwnMessage = false,
    this.hasDirectMention = false,
    this.isImmediateReplyAuthor = false,
    this.isFollowingThread = false,
    this.threadMuted = false,
  });

  final ChatNotificationPolicy policy;
  final DateTime serverNow;
  final bool accountNotificationsEnabled;
  final bool systemFocusAllowsDelivery;
  final bool senderBlocked;
  final bool recipientIsMember;
  final bool moderationRestricted;
  final bool isOwnMessage;
  final bool hasDirectMention;
  final bool isImmediateReplyAuthor;
  final bool isFollowingThread;
  final bool threadMuted;
}

@immutable
class NotificationReasonResolution {
  const NotificationReasonResolution._({
    required this.shouldNotify,
    this.reason,
    this.bypassesChatMute = false,
    required this.suppression,
  });

  const NotificationReasonResolution.notify(
    NotificationReason reason, {
    required bool bypassesChatMute,
  }) : this._(
         shouldNotify: true,
         reason: reason,
         bypassesChatMute: bypassesChatMute,
         suppression: null,
       );

  const NotificationReasonResolution.suppress(String reason)
    : this._(
        shouldNotify: false,
        reason: null,
        bypassesChatMute: false,
        suppression: reason,
      );

  final bool shouldNotify;
  final NotificationReason? reason;
  final bool bypassesChatMute;
  final String? suppression;

  bool get respectsOperatingSystemFocus => true;
}

/// The one resolver used by local previews and by the server contract.
///
/// A message that is simultaneously a direct mention, a reply and part of a
/// followed thread yields exactly one reason. iOS Focus remains above Nexus;
/// this resolver never attempts to bypass it.
class NotificationReasonResolver {
  const NotificationReasonResolver();

  NotificationReasonResolution resolve(NotificationReasonContext context) {
    if (!context.systemFocusAllowsDelivery) {
      return const NotificationReasonResolution.suppress('system_focus');
    }
    if (!context.accountNotificationsEnabled) {
      return const NotificationReasonResolution.suppress('account_policy');
    }
    if (context.senderBlocked) {
      return const NotificationReasonResolution.suppress('blocked_sender');
    }
    if (!context.recipientIsMember) {
      return const NotificationReasonResolution.suppress('not_a_member');
    }
    if (context.moderationRestricted || context.isOwnMessage) {
      return const NotificationReasonResolution.suppress('not_deliverable');
    }

    // Highest reason wins; lower reasons are not dispatched separately.
    if (context.hasDirectMention && context.policy.notifyOnDirectMentions) {
      return const NotificationReasonResolution.notify(
        NotificationReason.directMention,
        bypassesChatMute: true,
      );
    }
    if (context.isImmediateReplyAuthor && context.policy.notifyOnReplies) {
      return const NotificationReasonResolution.notify(
        NotificationReason.replyMention,
        bypassesChatMute: true,
      );
    }
    if (context.isFollowingThread &&
        !context.threadMuted &&
        context.policy.notifyOnFollowedThreads) {
      return const NotificationReasonResolution.notify(
        NotificationReason.threadFollowed,
        bypassesChatMute: true,
      );
    }

    if (context.policy.isMutedAt(context.serverNow) ||
        context.policy.mode != ChatNotificationMode.all) {
      return const NotificationReasonResolution.suppress('chat_policy');
    }
    return const NotificationReasonResolution.notify(
      NotificationReason.normalMessage,
      bypassesChatMute: false,
    );
  }
}
