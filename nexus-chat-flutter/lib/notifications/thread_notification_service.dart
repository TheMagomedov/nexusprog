import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'chat_notification_policy.dart';
import 'notification_reason_resolver.dart';

export 'notification_reason_resolver.dart' show NotificationReason;

/// A bounded, deterministic view of the routing fields carried by FCM/APNs.
///
/// Depending on the delivery path, Firebase, the native hand-off, and the
/// backend can wrap custom data in `data`, `payload`, `route`, or `target` and
/// can encode those wrappers as JSON strings. Routing must not depend on which
/// path delivered the notification. Deeper route-specific wrappers win over
/// envelope fields, while a tap marker is combined with OR semantics so it
/// cannot be accidentally erased by a nested payload.
@immutable
class PushNotificationPayload {
  PushNotificationPayload._(Map<String, dynamic> data)
    : data = Map<String, dynamic>.unmodifiable(data);

  factory PushNotificationPayload.fromData(Map<String, dynamic> rawData) {
    final flattened = <String, dynamic>{};
    var openedByTap = false;
    var visitedEntries = 0;

    void merge(dynamic raw, int depth) {
      if (depth > _maximumWrapperDepth ||
          visitedEntries >= _maximumVisitedEntries) {
        return;
      }
      final source = _decodeMap(raw);
      if (source == null) return;

      // Copy envelope scalars first. Nested wrappers below intentionally
      // overwrite these values because they describe the concrete target.
      for (final entry in source.entries) {
        if (visitedEntries++ >= _maximumVisitedEntries) break;
        final key = entry.key.toString();
        if (_wrapperKeys.contains(key)) continue;
        final canonicalKey = _canonicalPushKey(key);
        final value = entry.value;
        if (canonicalKey == 'notification_tap') {
          openedByTap = openedByTap || _pushBool(value);
          continue;
        }
        // Do not preserve arbitrary nested objects. Apart from avoiding a
        // large attacker-controlled routing map, none are valid route values.
        if (value is Map || value is Iterable) continue;
        flattened[canonicalKey] = value;
      }

      for (final wrapper in _wrapperKeys) {
        if (source.containsKey(wrapper)) {
          merge(source[wrapper], depth + 1);
        }
      }
    }

    merge(rawData, 0);
    if (openedByTap) flattened['notification_tap'] = true;
    return PushNotificationPayload._(flattened);
  }

  static const int _maximumWrapperDepth = 5;
  static const int _maximumVisitedEntries = 256;
  static const int _maximumJsonWrapperLength = 64 * 1024;
  static const List<String> _wrapperKeys = <String>[
    'data',
    'payload',
    'route',
    'deep_link',
    'deepLink',
    'target',
  ];

  final Map<String, dynamic> data;

  String? get event => _normalizedPushToken(
    _optional(data, const <String>['event', 'type', 'action']),
  );

  String? get notificationReason => _normalizedPushToken(
    _optional(data, const <String>['notification_reason']),
  );

  bool get openedByTap => _pushBool(data['notification_tap']);

  String? get chatId => _optional(data, const <String>['chat_id']);

  String? get messageId =>
      _optional(data, const <String>['reply_message_id', 'message_id']);

  String? get threadRootMessageId =>
      _optional(data, const <String>['thread_root_message_id']);

  /// A reply reason and a generic message event intentionally collapse into
  /// one route. This prevents reply + @mention payloads from opening two paths.
  bool get isMessageNotification {
    const messageEvents = <String>{
      'message',
      'message_created',
      'new_message',
      'reply',
      'reply_added',
      'reply_mention',
      'thread_reply',
      'thread_reply_added',
    };
    const messageReasons = <String>{
      'direct_mention',
      'reply_mention',
      'thread_followed',
    };
    return messageEvents.contains(event) ||
        messageReasons.contains(notificationReason);
  }

  ReplyPushTarget? get replyTarget => ReplyPushTarget.tryFromData(data);

  static Map<String, dynamic>? _decodeMap(dynamic raw) {
    if (raw is Map) {
      return raw.map((key, value) => MapEntry(key.toString(), value));
    }
    if (raw is! String ||
        raw.isEmpty ||
        raw.length > _maximumJsonWrapperLength) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    } on FormatException {
      return null;
    }
  }
}

@immutable
class NotificationPreferences {
  const NotificationPreferences({
    this.replyNotificationsEnabled = true,
    this.mentionNotificationsEnabled = true,
    this.followedThreadNotificationsEnabled = true,
  });

  final bool replyNotificationsEnabled;
  final bool mentionNotificationsEnabled;
  final bool followedThreadNotificationsEnabled;
}

@immutable
class NotificationEvaluationContext {
  const NotificationEvaluationContext({
    required this.isImmediateReplyAuthor,
    required this.hasDirectMention,
    required this.isFollowingThread,
    required this.isGroupMuted,
    required this.isThreadMuted,
    required this.senderBlocked,
    required this.recipientLeftChat,
    required this.moderationRestricted,
    required this.isOwnMessage,
    required this.preferences,
  });

  final bool isImmediateReplyAuthor;
  final bool hasDirectMention;
  final bool isFollowingThread;
  final bool isGroupMuted;
  final bool isThreadMuted;
  final bool senderBlocked;
  final bool recipientLeftChat;
  final bool moderationRestricted;
  final bool isOwnMessage;
  final NotificationPreferences preferences;
}

@immutable
class NotificationDecision {
  const NotificationDecision._({
    required this.shouldNotify,
    this.reason,
    this.bypassesChatMute = false,
  });

  const NotificationDecision.suppress() : this._(shouldNotify: false);

  const NotificationDecision.notify(
    NotificationReason reason, {
    required bool bypassesChatMute,
  }) : this._(
         shouldNotify: true,
         reason: reason,
         bypassesChatMute: bypassesChatMute,
       );

  final bool shouldNotify;
  final NotificationReason? reason;
  final bool bypassesChatMute;

  /// App notification policy never claims to bypass iOS Focus / DND.
  bool get respectsOperatingSystemFocus => true;
}

class ThreadNotificationPolicy {
  const ThreadNotificationPolicy();

  NotificationDecision evaluate(NotificationEvaluationContext context) {
    final policy =
        ChatNotificationPolicy.defaults(
          accountId: 'notification-evaluation',
          chatId: 'notification-evaluation',
          now: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        ).copyWith(
          mode: context.isGroupMuted
              ? ChatNotificationMode.none
              : ChatNotificationMode.all,
          permanentlyMuted: context.isGroupMuted,
          notifyOnDirectMentions:
              context.preferences.mentionNotificationsEnabled,
          notifyOnReplies: context.preferences.replyNotificationsEnabled,
          notifyOnFollowedThreads:
              context.preferences.followedThreadNotificationsEnabled,
        );
    final resolution = const NotificationReasonResolver().resolve(
      NotificationReasonContext(
        policy: policy,
        serverNow: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        senderBlocked: context.senderBlocked,
        recipientIsMember: !context.recipientLeftChat,
        moderationRestricted: context.moderationRestricted,
        isOwnMessage: context.isOwnMessage,
        hasDirectMention: context.hasDirectMention,
        isImmediateReplyAuthor: context.isImmediateReplyAuthor,
        isFollowingThread: context.isFollowingThread,
        threadMuted: context.isThreadMuted,
      ),
    );
    if (!resolution.shouldNotify || resolution.reason == null) {
      return const NotificationDecision.suppress();
    }
    return NotificationDecision.notify(
      resolution.reason!,
      bypassesChatMute: resolution.bypassesChatMute,
    );
  }
}

class ThreadAutoFollowPolicy {
  const ThreadAutoFollowPolicy();

  bool shouldFollow({
    required bool isRootAuthor,
    required bool didReply,
    required bool explicitlyMentioned,
  }) => isRootAuthor || didReply || explicitlyMentioned;
}

@immutable
class ReplyPushTarget {
  const ReplyPushTarget({
    required this.chatId,
    required this.messageId,
    this.threadRootMessageId,
    this.replyToMessageId,
  });

  final String chatId;
  final String messageId;
  final String? threadRootMessageId;
  final String? replyToMessageId;

  bool get opensThread => threadRootMessageId?.isNotEmpty == true;

  /// Stable across `replyMention` + `directMention` variants of the same push.
  /// Notification reason is deliberately excluded from this identity.
  String get routeKey =>
      <String>[chatId, threadRootMessageId ?? '', messageId].join(':');

  factory ReplyPushTarget.fromData(Map<String, dynamic> data) {
    final source = PushNotificationPayload.fromData(data).data;
    final chatId = _required(source, const <String>['chat_id', 'chatId']);
    final messageId = _required(source, const <String>[
      'reply_message_id',
      'replyMessageId',
      'message_id',
      'messageId',
    ]);
    return ReplyPushTarget(
      chatId: chatId,
      messageId: messageId,
      threadRootMessageId: _optional(source, const <String>[
        'thread_root_message_id',
        'threadRootMessageId',
        'thread_id',
      ]),
      replyToMessageId: _optional(source, const <String>[
        'reply_to_message_id',
        'replyToMessageId',
      ]),
    );
  }

  static ReplyPushTarget? tryFromData(Map<String, dynamic> data) {
    try {
      return ReplyPushTarget.fromData(data);
    } on FormatException {
      return null;
    }
  }
}

typedef PushChatOpener = FutureOr<void> Function(String chatId);
typedef PushThreadOpener =
    FutureOr<void> Function(String chatId, String rootMessageId);
typedef PushMessageRevealer = FutureOr<void> Function(String messageId);

/// Executes push routing in the required order: chat, optional thread, exact
/// reply, then highlight. Loading/navigation implementations remain injected.
class ReplyPushDeepLinkHandler {
  const ReplyPushDeepLinkHandler({
    required this.openChat,
    required this.openThread,
    required this.revealMessage,
    required this.highlightMessage,
  });

  final PushChatOpener openChat;
  final PushThreadOpener openThread;
  final PushMessageRevealer revealMessage;
  final PushMessageRevealer highlightMessage;

  Future<void> handle(ReplyPushTarget target) async {
    await openChat(target.chatId);
    final rootId = target.threadRootMessageId;
    if (rootId != null && rootId.isNotEmpty) {
      await openThread(target.chatId, rootId);
    }
    await revealMessage(target.messageId);
    await highlightMessage(target.messageId);
  }
}

@immutable
class NotificationDispatchRequest {
  const NotificationDispatchRequest({
    required this.eventId,
    required this.recipientId,
    required this.senderDisplayName,
    required this.target,
    required this.evaluation,
    required this.replyPreview,
    this.protectedContent = false,
  });

  final String eventId;
  final String recipientId;
  final String senderDisplayName;
  final ReplyPushTarget target;
  final NotificationEvaluationContext evaluation;
  final String replyPreview;
  final bool protectedContent;

  String get dedupeKey => '${target.chatId}:${target.messageId}:$recipientId';
}

@immutable
class NotificationEnvelope {
  const NotificationEnvelope({
    required this.reason,
    required this.title,
    required this.body,
    required this.target,
    required this.collapseKey,
  });

  final NotificationReason reason;
  final String title;
  final String body;
  final ReplyPushTarget target;
  final String collapseKey;
}

abstract interface class NotificationSink {
  Future<void> send(NotificationEnvelope envelope);
}

class NotificationDedupeCache {
  NotificationDedupeCache({
    this.ttl = const Duration(minutes: 10),
    this.maximumEntries = 2048,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration ttl;
  final int maximumEntries;
  final DateTime Function() _clock;
  final Map<String, DateTime> _sent = <String, DateTime>{};

  bool claim(String key) {
    final now = _clock();
    _sent.removeWhere((_, time) => now.difference(time) > ttl);
    if (_sent.containsKey(key)) return false;
    if (_sent.length >= maximumEntries && _sent.isNotEmpty) {
      final oldest = _sent.entries.reduce(
        (a, b) => a.value.isBefore(b.value) ? a : b,
      );
      _sent.remove(oldest.key);
    }
    _sent[key] = now;
    return true;
  }

  void release(String key) => _sent.remove(key);
}

class ThreadNotificationService {
  ThreadNotificationService({
    required NotificationSink sink,
    this.policy = const ThreadNotificationPolicy(),
    NotificationDedupeCache? dedupe,
  }) : _sink = sink,
       _dedupe = dedupe ?? NotificationDedupeCache();

  final NotificationSink _sink;
  final ThreadNotificationPolicy policy;
  final NotificationDedupeCache _dedupe;

  Future<NotificationDecision> dispatch(
    NotificationDispatchRequest request,
  ) async {
    final decision = policy.evaluate(request.evaluation);
    if (!decision.shouldNotify || decision.reason == null) return decision;
    if (!_dedupe.claim(request.dedupeKey)) {
      return const NotificationDecision.suppress();
    }
    try {
      await _sink.send(
        NotificationEnvelope(
          reason: decision.reason!,
          title: decision.reason == NotificationReason.replyMention
              ? '${request.senderDisplayName} ответил(а) на ваше сообщение'
              : request.senderDisplayName,
          body: request.protectedContent || request.replyPreview.trim().isEmpty
              ? 'Медиа'
              : request.replyPreview.trim(),
          target: request.target,
          collapseKey: request.dedupeKey,
        ),
      );
      return decision;
    } catch (_) {
      _dedupe.release(request.dedupeKey);
      rethrow;
    }
  }
}

String _required(Map<String, dynamic> data, List<String> keys) {
  final value = _optional(data, keys);
  if (value == null) throw FormatException('Missing push key: ${keys.first}');
  return value;
}

String? _optional(Map<String, dynamic> data, List<String> keys) {
  for (final key in keys) {
    final raw = data[key];
    if (raw != null && raw.toString().trim().isNotEmpty) {
      return raw.toString().trim();
    }
  }
  return null;
}

String _canonicalPushKey(String key) {
  return switch (key) {
    'chatId' ||
    'conversation_id' ||
    'conversationId' ||
    'room_id' ||
    'roomId' => 'chat_id',
    'messageId' => 'message_id',
    'replyMessageId' => 'reply_message_id',
    'threadRootMessageId' ||
    'thread_id' ||
    'threadId' => 'thread_root_message_id',
    'replyToMessageId' => 'reply_to_message_id',
    'notificationReason' => 'notification_reason',
    'notificationTap' => 'notification_tap',
    _ => key,
  };
}

String? _normalizedPushToken(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return trimmed
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match.group(1)}_${match.group(2)}',
      )
      .replaceAll('-', '_')
      .replaceAll(' ', '_')
      .toLowerCase();
}

bool _pushBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  final normalized = value?.toString().trim().toLowerCase();
  return normalized == 'true' || normalized == '1' || normalized == 'yes';
}
