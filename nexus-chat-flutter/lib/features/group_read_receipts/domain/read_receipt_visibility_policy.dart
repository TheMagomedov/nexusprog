import 'package:flutter/foundation.dart';

import 'group_read_receipt_models.dart';

enum ReadReceiptChatScope {
  direct,
  group,
  forumTopic,
  thread,
  channel,
  comments,
}

enum ReadReceiptViewerRole {
  member,
  administrator,
  anonymousAdministrator,
  serviceAccount,
  bot,
}

enum ReadReceiptDetailLevel { hidden, aggregate, exact }

@immutable
class ReadReceiptVisibilityContext {
  const ReadReceiptVisibilityContext({
    required this.capability,
    required this.groupPolicy,
    required this.chatScope,
    required this.currentEligibleMemberCount,
    required this.viewerRole,
    required this.isOwnMessage,
    required this.isSystemMessage,
    required this.isDeleted,
    this.currentGroupMemberCount,
    this.viewerHasDetailsPermission = true,
  });

  final GroupReadReceiptCapability capability;
  final GroupReadReceiptPolicy groupPolicy;
  final ReadReceiptChatScope chatScope;
  final int currentEligibleMemberCount;
  final ReadReceiptViewerRole viewerRole;
  final bool isOwnMessage;
  final bool isSystemMessage;
  final bool isDeleted;

  /// Authoritative current group size, including the author. Product limits
  /// are phrased in terms of group size, while [currentEligibleMemberCount]
  /// intentionally excludes the author and non-reading service accounts.
  final int? currentGroupMemberCount;
  final bool viewerHasDetailsPermission;
}

@immutable
class ReadReceiptVisibilityDecision {
  const ReadReceiptVisibilityDecision._(this.level, this.reason);

  const ReadReceiptVisibilityDecision.exact()
    : this._(ReadReceiptDetailLevel.exact, null);

  const ReadReceiptVisibilityDecision.aggregate(
    ReadReceiptUnavailableReason reason,
  ) : this._(ReadReceiptDetailLevel.aggregate, reason);

  const ReadReceiptVisibilityDecision.hidden(
    ReadReceiptUnavailableReason reason,
  ) : this._(ReadReceiptDetailLevel.hidden, reason);

  final ReadReceiptDetailLevel level;
  final ReadReceiptUnavailableReason? reason;

  bool get canShowEntryPoint => level != ReadReceiptDetailLevel.hidden;
  bool get canFetchParticipantList => level == ReadReceiptDetailLevel.exact;
}

/// Pure product/privacy gate. It deliberately does not inspect cached members:
/// the backend capability and recipient snapshot are the authority.
abstract final class ReadReceiptVisibilityPolicy {
  static ReadReceiptVisibilityDecision evaluate(
    ReadReceiptVisibilityContext context,
  ) {
    if (!context.capability.enabled ||
        context.groupPolicy == GroupReadReceiptPolicy.disabled) {
      return const ReadReceiptVisibilityDecision.hidden(
        ReadReceiptUnavailableReason.featureDisabled,
      );
    }
    if (!_isSupportedGroupScope(context.chatScope)) {
      return const ReadReceiptVisibilityDecision.hidden(
        ReadReceiptUnavailableReason.unsupportedChat,
      );
    }
    if (context.isDeleted) {
      return const ReadReceiptVisibilityDecision.hidden(
        ReadReceiptUnavailableReason.sourceDeleted,
      );
    }
    if (context.isSystemMessage) {
      return const ReadReceiptVisibilityDecision.hidden(
        ReadReceiptUnavailableReason.systemMessage,
      );
    }
    if (!context.viewerHasDetailsPermission ||
        context.viewerRole == ReadReceiptViewerRole.bot ||
        context.viewerRole == ReadReceiptViewerRole.serviceAccount ||
        !_allowedByGroupPolicy(context)) {
      return const ReadReceiptVisibilityDecision.hidden(
        ReadReceiptUnavailableReason.notAuthorized,
      );
    }
    final sizeForLimit =
        context.currentGroupMemberCount ?? context.currentEligibleMemberCount;
    if (sizeForLimit > context.capability.memberLimit) {
      return const ReadReceiptVisibilityDecision.aggregate(
        ReadReceiptUnavailableReason.memberLimitExceeded,
      );
    }
    if (!context.capability.exactTimesEnabled) {
      return const ReadReceiptVisibilityDecision.aggregate(
        ReadReceiptUnavailableReason.exactTimesDisabled,
      );
    }
    return const ReadReceiptVisibilityDecision.exact();
  }

  static bool _isSupportedGroupScope(ReadReceiptChatScope scope) =>
      switch (scope) {
        ReadReceiptChatScope.group ||
        ReadReceiptChatScope.forumTopic ||
        ReadReceiptChatScope.thread => true,
        _ => false,
      };

  static bool _allowedByGroupPolicy(ReadReceiptVisibilityContext context) {
    return switch (context.groupPolicy) {
      GroupReadReceiptPolicy.disabled => false,
      GroupReadReceiptPolicy.authorsOnly => context.isOwnMessage,
      GroupReadReceiptPolicy.allMembers => true,
      GroupReadReceiptPolicy.adminsOnly =>
        context.viewerRole == ReadReceiptViewerRole.administrator ||
            context.viewerRole == ReadReceiptViewerRole.anonymousAdministrator,
    };
  }
}
