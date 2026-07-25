import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/notifications/thread_notification_service.dart';

class _Sink implements NotificationSink {
  final List<NotificationEnvelope> sent = <NotificationEnvelope>[];

  @override
  Future<void> send(NotificationEnvelope envelope) async => sent.add(envelope);
}

NotificationEvaluationContext context({
  bool reply = false,
  bool mention = false,
  bool following = false,
  bool groupMuted = false,
  bool threadMuted = false,
  bool blocked = false,
  bool left = false,
  bool restricted = false,
  bool own = false,
  NotificationPreferences preferences = const NotificationPreferences(),
}) => NotificationEvaluationContext(
  isImmediateReplyAuthor: reply,
  hasDirectMention: mention,
  isFollowingThread: following,
  isGroupMuted: groupMuted,
  isThreadMuted: threadMuted,
  senderBlocked: blocked,
  recipientLeftChat: left,
  moderationRestricted: restricted,
  isOwnMessage: own,
  preferences: preferences,
);

void main() {
  const policy = ThreadNotificationPolicy();

  test('reply mention may bypass muted group but still respects OS Focus', () {
    final decision = policy.evaluate(context(reply: true, groupMuted: true));
    expect(decision.shouldNotify, isTrue);
    expect(decision.reason, NotificationReason.replyMention);
    expect(decision.bypassesChatMute, isTrue);
    expect(decision.respectsOperatingSystemFocus, isTrue);
  });

  test('reply plus @mention resolves once to the higher direct reason', () {
    final decision = policy.evaluate(
      context(reply: true, mention: true, groupMuted: true),
    );
    expect(decision.reason, NotificationReason.directMention);
  });

  test('individual reply preference can disable mute override', () {
    final decision = policy.evaluate(
      context(
        reply: true,
        groupMuted: true,
        preferences: const NotificationPreferences(
          replyNotificationsEnabled: false,
        ),
      ),
    );
    expect(decision.shouldNotify, isFalse);
  });

  test('blocked, left, or moderation-restricted recipient is suppressed', () {
    expect(
      policy.evaluate(context(reply: true, blocked: true)).shouldNotify,
      isFalse,
    );
    expect(
      policy.evaluate(context(reply: true, left: true)).shouldNotify,
      isFalse,
    );
    expect(
      policy.evaluate(context(reply: true, restricted: true)).shouldNotify,
      isFalse,
    );
  });

  test('dispatch de-duplicates reply and mention delivery', () async {
    final sink = _Sink();
    final service = ThreadNotificationService(sink: sink);
    final target = ReplyPushTarget(
      chatId: 'chat',
      messageId: 'reply',
      threadRootMessageId: 'root',
    );
    final request = NotificationDispatchRequest(
      eventId: 'event-1',
      recipientId: 'recipient',
      senderDisplayName: 'Иван',
      target: target,
      evaluation: context(reply: true, mention: true, groupMuted: true),
      replyPreview: 'Ответ',
    );
    await service.dispatch(request);
    await service.dispatch(request);
    expect(sink.sent, hasLength(1));
    expect(sink.sent.single.reason, NotificationReason.directMention);
  });

  test(
    'push target parses nested payload and routes thread before reply',
    () async {
      final target = ReplyPushTarget.fromData(<String, dynamic>{
        'target': <String, dynamic>{
          'chatId': 'chat',
          'replyMessageId': 'reply',
          'threadRootMessageId': 'root',
        },
      });
      final events = <String>[];
      final handler = ReplyPushDeepLinkHandler(
        openChat: (id) => events.add('chat:$id'),
        openThread: (chat, root) => events.add('thread:$chat:$root'),
        revealMessage: (id) => events.add('reveal:$id'),
        highlightMessage: (id) => events.add('highlight:$id'),
      );
      await handler.handle(target);
      expect(events, <String>[
        'chat:chat',
        'thread:chat:root',
        'reveal:reply',
        'highlight:reply',
      ]);
    },
  );

  test('normalizes JSON wrappers and camel-case reply notification fields', () {
    final payload = PushNotificationPayload.fromData(<String, dynamic>{
      'event': 'message',
      'notificationTap': 'true',
      'data': '''{
        "notificationReason": "replyMention",
        "target": {
          "chatId": "chat-1",
          "replyMessageId": "reply-9",
          "threadRootMessageId": "root-2",
          "replyToMessageId": "parent-7"
        }
      }''',
    });

    expect(payload.openedByTap, isTrue);
    expect(payload.notificationReason, 'reply_mention');
    expect(payload.isMessageNotification, isTrue);
    expect(payload.chatId, 'chat-1');
    expect(payload.messageId, 'reply-9');
    expect(payload.threadRootMessageId, 'root-2');
    expect(payload.replyTarget?.replyToMessageId, 'parent-7');
  });

  test('thread reply and reply mention share one stable route identity', () {
    final threadReply = PushNotificationPayload.fromData(<String, dynamic>{
      'type': 'thread_reply_added',
      'chat_id': 'chat',
      'message_id': 'reply',
      'thread_root_message_id': 'root',
    });
    final replyMention = PushNotificationPayload.fromData(<String, dynamic>{
      'event': 'message',
      'notification_reason': 'reply_mention',
      'target': <String, dynamic>{
        'chatId': 'chat',
        'replyMessageId': 'reply',
        'threadRootMessageId': 'root',
      },
    });

    expect(threadReply.isMessageNotification, isTrue);
    expect(replyMention.isMessageNotification, isTrue);
    expect(
      threadReply.replyTarget?.routeKey,
      replyMention.replyTarget?.routeKey,
    );
  });

  test('malformed or over-nested push data fails closed without throwing', () {
    final malformed = PushNotificationPayload.fromData(<String, dynamic>{
      'data': '{not-json',
      'notification_tap': false,
    });
    expect(malformed.replyTarget, isNull);
    expect(malformed.isMessageNotification, isFalse);

    Map<String, dynamic> nested = <String, dynamic>{
      'chat_id': 'too-deep',
      'message_id': 'message',
    };
    for (var i = 0; i < 8; i++) {
      nested = <String, dynamic>{'data': nested};
    }
    expect(PushNotificationPayload.fromData(nested).replyTarget, isNull);
  });

  test('auto-follow includes root author, replier, or explicit mention', () {
    const autoFollow = ThreadAutoFollowPolicy();
    expect(
      autoFollow.shouldFollow(
        isRootAuthor: true,
        didReply: false,
        explicitlyMentioned: false,
      ),
      isTrue,
    );
    expect(
      autoFollow.shouldFollow(
        isRootAuthor: false,
        didReply: false,
        explicitlyMentioned: false,
      ),
      isFalse,
    );
  });
}
