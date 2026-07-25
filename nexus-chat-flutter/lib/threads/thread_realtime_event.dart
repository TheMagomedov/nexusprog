import '../replies/domain/json_helpers.dart';
import 'domain/message_thread_summary.dart';

enum ThreadRealtimeEventType {
  replyAdded,
  replyEdited,
  replyDeleted,
  summaryUpdated,
  readUpdated,
  followingUpdated,
  notificationUpdated,
}

class ThreadRealtimeEvent {
  const ThreadRealtimeEvent({
    required this.type,
    required this.chatId,
    required this.rootMessageId,
    this.accountId,
    this.eventId,
    this.version = 0,
    this.messageId,
    this.messagePayload,
    this.summary,
    this.upToSequence,
    this.following,
    this.muted,
  });

  final ThreadRealtimeEventType type;
  final String chatId;
  final String rootMessageId;
  final String? accountId;
  final String? eventId;
  final int version;
  final String? messageId;
  final JsonMap? messagePayload;
  final MessageThreadSummary? summary;
  final int? upToSequence;
  final bool? following;
  final bool? muted;

  factory ThreadRealtimeEvent.fromJson(JsonMap json) {
    final rawType = requiredJsonString(json, const <String>[
      'type',
      'event',
    ], field: 'threadEvent.type');
    final type = switch (rawType) {
      'thread_reply_added' => ThreadRealtimeEventType.replyAdded,
      'thread_reply_edited' => ThreadRealtimeEventType.replyEdited,
      'thread_reply_deleted' => ThreadRealtimeEventType.replyDeleted,
      'thread_summary_updated' => ThreadRealtimeEventType.summaryUpdated,
      'thread_read_updated' => ThreadRealtimeEventType.readUpdated,
      'thread_following_updated' => ThreadRealtimeEventType.followingUpdated,
      'thread_notification_updated' =>
        ThreadRealtimeEventType.notificationUpdated,
      _ => throw FormatException('Unsupported thread event: $rawType'),
    };
    final rootId = requiredJsonString(json, const <String>[
      'thread_root_message_id',
      'root_message_id',
      'rootMessageId',
    ], field: 'threadEvent.rootMessageId');
    final version =
        optionalJsonInt(json, const <String>['version', 'event_version']) ?? 0;
    if (version < 0) {
      throw const FormatException('threadEvent.version must be non-negative');
    }
    final summaryPayload = jsonMapOrNull(
      firstJsonValue(json, const <String>['summary', 'thread_summary']),
    );
    return ThreadRealtimeEvent(
      type: type,
      accountId: optionalJsonString(json, const <String>[
        'account_id',
        'accountId',
      ]),
      eventId: optionalJsonString(json, const <String>['event_id', 'eventId']),
      version: version,
      chatId: requiredJsonString(json, const <String>[
        'chat_id',
        'chatId',
      ], field: 'threadEvent.chatId'),
      rootMessageId: rootId,
      messageId: optionalJsonString(json, const <String>[
        'message_id',
        'messageId',
        'reply_id',
      ]),
      messagePayload: jsonMapOrNull(json['message']),
      summary: summaryPayload == null
          ? null
          : MessageThreadSummary.fromJson(<String, dynamic>{
              ...summaryPayload,
              'root_message_id': rootId,
            }),
      upToSequence: optionalJsonInt(json, const <String>[
        'up_to_sequence',
        'last_read_thread_sequence',
      ]),
      following: _optionalBool(json, const <String>[
        'following',
        'is_following',
      ]),
      muted: _optionalBool(json, const <String>['muted', 'is_muted']),
    );
  }
}

bool? _optionalBool(JsonMap json, List<String> keys) {
  final value = firstJsonValue(json, keys);
  return switch (value) {
    bool flag => flag,
    num number when number == 0 || number == 1 => number == 1,
    String text when text.trim().toLowerCase() == 'true' => true,
    String text when text.trim().toLowerCase() == 'false' => false,
    _ => null,
  };
}
