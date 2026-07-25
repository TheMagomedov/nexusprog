import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../replies/domain/json_helpers.dart';

@immutable
class MessageThreadSummary {
  MessageThreadSummary({
    required this.rootMessageId,
    required this.replyCount,
    required this.unreadReplyCount,
    required Iterable<String> participantIds,
    this.mentionUnreadCount = 0,
    this.lastReadThreadSequence = 0,
    String? latestReplyMessageId,
    @Deprecated('Use latestReplyMessageId') String? latestReplyId,
    DateTime? latestReplyAt,
    @Deprecated('Use latestReplyAt') DateTime? latestReplyDate,
    bool? followed,
    @Deprecated('Use followed') bool? isFollowing,
    bool? muted,
    @Deprecated('Use muted') bool? isMuted,
    this.version = 0,
  }) : participantIds = List<String>.unmodifiable(
         LinkedHashSet<String>.of(
           participantIds.map((id) => id.trim()).where((id) => id.isNotEmpty),
         ),
       ),
       latestReplyMessageId = latestReplyMessageId ?? latestReplyId,
       latestReplyAt = latestReplyAt ?? latestReplyDate,
       followed = followed ?? isFollowing ?? false,
       muted = muted ?? isMuted ?? false {
    if (rootMessageId.trim().isEmpty) {
      throw ArgumentError.value(
        rootMessageId,
        'rootMessageId',
        'must not be empty',
      );
    }
    if (replyCount < 0 ||
        unreadReplyCount < 0 ||
        mentionUnreadCount < 0 ||
        lastReadThreadSequence < 0 ||
        version < 0) {
      throw ArgumentError('Thread counters must be non-negative');
    }
    if (unreadReplyCount > replyCount) {
      throw ArgumentError('Unread reply count cannot exceed reply count');
    }
    if (mentionUnreadCount > unreadReplyCount) {
      throw ArgumentError('Unread mention count cannot exceed unread replies');
    }
  }

  final String rootMessageId;
  final int replyCount;
  final int unreadReplyCount;
  final int mentionUnreadCount;
  final int lastReadThreadSequence;
  final List<String> participantIds;
  final String? latestReplyMessageId;
  final DateTime? latestReplyAt;
  final bool followed;
  final bool muted;
  final int version;

  @Deprecated('Use latestReplyMessageId')
  String? get latestReplyId => latestReplyMessageId;

  @Deprecated('Use latestReplyAt')
  DateTime? get latestReplyDate => latestReplyAt;

  @Deprecated('Use followed')
  bool get isFollowing => followed;

  @Deprecated('Use muted')
  bool get isMuted => muted;

  bool get isVisible => replyCount > 0;
  bool get hasUnread => unreadReplyCount > 0;

  factory MessageThreadSummary.empty(String rootMessageId) =>
      MessageThreadSummary(
        rootMessageId: rootMessageId,
        replyCount: 0,
        unreadReplyCount: 0,
        participantIds: const <String>[],
      );

  factory MessageThreadSummary.fromJson(JsonMap json) {
    final nested = jsonMapOrNull(
      firstJsonValue(json, const <String>['thread_summary', 'threadSummary']),
    );
    final source = nested ?? json;
    final rootId = requiredJsonString(source, const <String>[
      'root_message_id',
      'rootMessageId',
      'thread_root_message_id',
      'threadRootMessageId',
    ], field: 'threadSummary.rootMessageId');
    final replies =
        optionalJsonInt(source, const <String>[
          'reply_count',
          'replyCount',
          'replies_count',
        ]) ??
        0;
    final unread =
        optionalJsonInt(source, const <String>[
          'unread_reply_count',
          'unreadReplyCount',
          'unread_count',
        ]) ??
        0;
    final mentionUnread =
        optionalJsonInt(source, const <String>[
          'mention_unread_count',
          'mentionUnreadCount',
        ]) ??
        0;
    final lastReadSequence =
        optionalJsonInt(source, const <String>[
          'last_read_thread_sequence',
          'lastReadThreadSequence',
        ]) ??
        0;
    final version =
        optionalJsonInt(source, const <String>[
          'version',
          'summary_version',
          'summaryVersion',
        ]) ??
        0;
    if (replies < 0 ||
        unread < 0 ||
        unread > replies ||
        mentionUnread < 0 ||
        mentionUnread > unread ||
        lastReadSequence < 0 ||
        version < 0) {
      throw const FormatException('Invalid thread counters');
    }
    return MessageThreadSummary(
      rootMessageId: rootId,
      replyCount: replies,
      unreadReplyCount: unread,
      mentionUnreadCount: mentionUnread,
      lastReadThreadSequence: lastReadSequence,
      participantIds: jsonStringList(source, const <String>[
        'participant_ids',
        'participantIds',
        'participants',
      ]),
      latestReplyMessageId: optionalJsonString(source, const <String>[
        'latest_reply_message_id',
        'latestReplyMessageId',
        'latest_reply_id',
        'latestReplyId',
      ]),
      latestReplyAt: optionalJsonDate(source, const <String>[
        'latest_reply_at',
        'latestReplyAt',
        'latest_reply_date',
        'latestReplyDate',
        'latest_activity_at',
      ]),
      followed: jsonBool(source, const <String>[
        'followed',
        'is_following',
        'isFollowing',
        'following',
      ]),
      muted: jsonBool(source, const <String>['muted', 'is_muted', 'isMuted']),
      version: version,
    );
  }

  JsonMap toJson() => <String, dynamic>{
    'root_message_id': rootMessageId,
    'reply_count': replyCount,
    'unread_reply_count': unreadReplyCount,
    'mention_unread_count': mentionUnreadCount,
    'last_read_thread_sequence': lastReadThreadSequence,
    'participant_ids': participantIds,
    if (latestReplyMessageId != null) ...<String, dynamic>{
      'latest_reply_message_id': latestReplyMessageId,
      'latest_reply_id': latestReplyMessageId,
    },
    if (latestReplyAt != null) ...<String, dynamic>{
      'latest_reply_at': latestReplyAt!.toUtc().toIso8601String(),
      'latest_reply_date': latestReplyAt!.toUtc().toIso8601String(),
    },
    'followed': followed,
    'muted': muted,
    'is_following': followed,
    'is_muted': muted,
    'version': version,
  };

  MessageThreadSummary copyWith({
    int? replyCount,
    int? unreadReplyCount,
    int? mentionUnreadCount,
    int? lastReadThreadSequence,
    Iterable<String>? participantIds,
    Object? latestReplyMessageId = _unset,
    Object? latestReplyId = _unset,
    Object? latestReplyAt = _unset,
    Object? latestReplyDate = _unset,
    bool? followed,
    bool? isFollowing,
    bool? muted,
    bool? isMuted,
    int? version,
  }) {
    final nextLatestId = !identical(latestReplyMessageId, _unset)
        ? latestReplyMessageId
        : latestReplyId;
    final nextLatestAt = !identical(latestReplyAt, _unset)
        ? latestReplyAt
        : latestReplyDate;
    return MessageThreadSummary(
      rootMessageId: rootMessageId,
      replyCount: replyCount ?? this.replyCount,
      unreadReplyCount: unreadReplyCount ?? this.unreadReplyCount,
      mentionUnreadCount: mentionUnreadCount ?? this.mentionUnreadCount,
      lastReadThreadSequence:
          lastReadThreadSequence ?? this.lastReadThreadSequence,
      participantIds: participantIds ?? this.participantIds,
      latestReplyMessageId: identical(nextLatestId, _unset)
          ? this.latestReplyMessageId
          : nextLatestId as String?,
      latestReplyAt: identical(nextLatestAt, _unset)
          ? this.latestReplyAt
          : nextLatestAt as DateTime?,
      followed: followed ?? isFollowing ?? this.followed,
      muted: muted ?? isMuted ?? this.muted,
      version: version ?? this.version,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageThreadSummary &&
          other.rootMessageId == rootMessageId &&
          other.replyCount == replyCount &&
          other.unreadReplyCount == unreadReplyCount &&
          other.mentionUnreadCount == mentionUnreadCount &&
          other.lastReadThreadSequence == lastReadThreadSequence &&
          listEquals(other.participantIds, participantIds) &&
          other.latestReplyMessageId == latestReplyMessageId &&
          other.latestReplyAt == latestReplyAt &&
          other.followed == followed &&
          other.muted == muted &&
          other.version == version;

  @override
  int get hashCode => Object.hash(
    rootMessageId,
    replyCount,
    unreadReplyCount,
    mentionUnreadCount,
    lastReadThreadSequence,
    Object.hashAll(participantIds),
    latestReplyMessageId,
    latestReplyAt,
    followed,
    muted,
    version,
  );
}

const Object _unset = Object();
