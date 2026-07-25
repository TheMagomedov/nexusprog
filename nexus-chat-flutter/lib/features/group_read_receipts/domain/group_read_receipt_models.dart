import 'package:flutter/foundation.dart';

const int defaultExactReadReceiptMemberLimit = 100;

enum GroupReadReceiptPolicy {
  disabled,
  authorsOnly,
  allMembers,
  adminsOnly;

  static GroupReadReceiptPolicy fromWire(String? value) {
    return switch (value) {
      'authors_only' => authorsOnly,
      'all_members' => allMembers,
      'admins_only' => adminsOnly,
      _ => disabled,
    };
  }

  String get wireValue => switch (this) {
    disabled => 'disabled',
    authorsOnly => 'authors_only',
    allMembers => 'all_members',
    adminsOnly => 'admins_only',
  };
}

enum MembershipState {
  active,
  left,
  removed;

  static MembershipState fromWire(String? value) => switch (value) {
    'left' => left,
    'removed' => removed,
    _ => active,
  };

  String get wireValue => name;
}

enum ReadReceiptSort {
  newest,
  earliest,
  name;

  String get wireValue => switch (this) {
    newest => 'newest',
    earliest => 'earliest',
    name => 'name',
  };
}

@immutable
class GroupReadReceiptCapability {
  const GroupReadReceiptCapability({
    required this.enabled,
    required this.exactTimesEnabled,
    this.memberLimit = defaultExactReadReceiptMemberLimit,
    this.retentionDays,
  }) : assert(memberLimit >= 0);

  final bool enabled;
  final bool exactTimesEnabled;
  final int memberLimit;
  final int? retentionDays;

  factory GroupReadReceiptCapability.fromJson(Map<String, dynamic> json) {
    return GroupReadReceiptCapability(
      enabled: _bool(json, const ['enabled']),
      exactTimesEnabled: _bool(json, const [
        'exact_times_enabled',
        'exactTimesEnabled',
      ]),
      memberLimit: _integer(json, const [
        'member_limit',
        'memberLimit',
      ], fallback: defaultExactReadReceiptMemberLimit),
      retentionDays: _nullableInteger(json, const [
        'retention_days',
        'retentionDays',
      ]),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'exact_times_enabled': exactTimesEnabled,
    'member_limit': memberLimit,
    if (retentionDays != null) 'retention_days': retentionDays,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GroupReadReceiptCapability &&
          enabled == other.enabled &&
          exactTimesEnabled == other.exactTimesEnabled &&
          memberLimit == other.memberLimit &&
          retentionDays == other.retentionDays;

  @override
  int get hashCode =>
      Object.hash(enabled, exactTimesEnabled, memberLimit, retentionDays);
}

@immutable
class MessageReadReceiptSummary {
  const MessageReadReceiptSummary({
    required this.chatId,
    required this.messageId,
    required this.messageSequence,
    required this.eligibleMemberCount,
    required this.readCount,
    required this.unreadCount,
    required this.latestReadAt,
    required this.fullyReadAt,
    required this.version,
  }) : assert(messageSequence >= 0),
       assert(eligibleMemberCount >= 0),
       assert(readCount >= 0),
       assert(unreadCount >= 0),
       assert(version >= 0);

  final String chatId;
  final String messageId;
  final int messageSequence;
  final int eligibleMemberCount;
  final int readCount;
  final int unreadCount;
  final DateTime? latestReadAt;
  final DateTime? fullyReadAt;
  final int version;

  bool get isFullyRead =>
      eligibleMemberCount > 0 && readCount >= eligibleMemberCount;

  factory MessageReadReceiptSummary.fromJson(Map<String, dynamic> json) {
    final chatId = _string(json, const ['chat_id', 'chatId']);
    final messageId = _string(json, const ['message_id', 'messageId']);
    final messageSequence = _integer(json, const [
      'message_sequence',
      'messageSequence',
    ]);
    final eligibleMemberCount = _integer(json, const [
      'eligible_member_count',
      'eligibleMemberCount',
      'eligible_count',
    ]);
    final readCount = _integer(json, const ['read_count', 'readCount']);
    final unreadCount =
        _nullableInteger(json, const ['unread_count', 'unreadCount']) ??
        (eligibleMemberCount - readCount).clamp(0, eligibleMemberCount).toInt();
    final version = _integer(json, const ['version']);
    if (chatId.isEmpty ||
        messageId.isEmpty ||
        messageSequence < 0 ||
        eligibleMemberCount < 0 ||
        readCount < 0 ||
        readCount > eligibleMemberCount ||
        unreadCount < 0 ||
        unreadCount > eligibleMemberCount ||
        version < 0) {
      throw const FormatException('Invalid read-receipt summary counters');
    }
    return MessageReadReceiptSummary(
      chatId: chatId,
      messageId: messageId,
      messageSequence: messageSequence,
      eligibleMemberCount: eligibleMemberCount,
      readCount: readCount,
      unreadCount: unreadCount,
      latestReadAt: _nullableDate(json, const [
        'latest_read_at',
        'latestReadAt',
      ]),
      fullyReadAt: _nullableDate(json, const ['fully_read_at', 'fullyReadAt']),
      version: version,
    );
  }

  MessageReadReceiptSummary copyWith({
    int? eligibleMemberCount,
    int? readCount,
    int? unreadCount,
    DateTime? latestReadAt,
    bool clearLatestReadAt = false,
    DateTime? fullyReadAt,
    bool clearFullyReadAt = false,
    int? version,
  }) {
    return MessageReadReceiptSummary(
      chatId: chatId,
      messageId: messageId,
      messageSequence: messageSequence,
      eligibleMemberCount: eligibleMemberCount ?? this.eligibleMemberCount,
      readCount: readCount ?? this.readCount,
      unreadCount: unreadCount ?? this.unreadCount,
      latestReadAt: clearLatestReadAt
          ? null
          : latestReadAt ?? this.latestReadAt,
      fullyReadAt: clearFullyReadAt ? null : fullyReadAt ?? this.fullyReadAt,
      version: version ?? this.version,
    );
  }

  /// Merges the compact websocket event (`read_count`, `eligible_count`,
  /// `latest_read_at`, `version`) without erasing sequence or full-read data
  /// omitted by that event shape.
  MessageReadReceiptSummary applyingRealtimeJson(Map<String, dynamic> json) {
    final eventChatId = _nullableString(json, const ['chat_id', 'chatId']);
    final eventMessageId = _nullableString(json, const [
      'message_id',
      'messageId',
    ]);
    if ((eventChatId != null && eventChatId != chatId) ||
        (eventMessageId != null && eventMessageId != messageId)) {
      throw const FormatException('Read summary event targets another message');
    }
    final nextEligible =
        _nullableInteger(json, const [
          'eligible_member_count',
          'eligibleMemberCount',
          'eligible_count',
        ]) ??
        eligibleMemberCount;
    final nextRead =
        _nullableInteger(json, const ['read_count', 'readCount']) ?? readCount;
    final nextUnread =
        _nullableInteger(json, const ['unread_count', 'unreadCount']) ??
        (nextEligible - nextRead).clamp(0, nextEligible).toInt();
    final hasLatest =
        json.containsKey('latest_read_at') || json.containsKey('latestReadAt');
    final hasFully =
        json.containsKey('fully_read_at') || json.containsKey('fullyReadAt');
    return copyWith(
      eligibleMemberCount: nextEligible,
      readCount: nextRead,
      unreadCount: nextUnread,
      latestReadAt: hasLatest
          ? _nullableDate(json, const ['latest_read_at', 'latestReadAt'])
          : latestReadAt,
      clearLatestReadAt:
          hasLatest &&
          _nullableDate(json, const ['latest_read_at', 'latestReadAt']) == null,
      fullyReadAt: hasFully
          ? _nullableDate(json, const ['fully_read_at', 'fullyReadAt'])
          : fullyReadAt,
      clearFullyReadAt:
          hasFully &&
          _nullableDate(json, const ['fully_read_at', 'fullyReadAt']) == null,
      version: _nullableInteger(json, const ['version']) ?? version,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chat_id': chatId,
    'message_id': messageId,
    'message_sequence': messageSequence,
    'eligible_member_count': eligibleMemberCount,
    'read_count': readCount,
    'unread_count': unreadCount,
    if (latestReadAt != null)
      'latest_read_at': latestReadAt!.toUtc().toIso8601String(),
    if (fullyReadAt != null)
      'fully_read_at': fullyReadAt!.toUtc().toIso8601String(),
    'version': version,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageReadReceiptSummary &&
          chatId == other.chatId &&
          messageId == other.messageId &&
          messageSequence == other.messageSequence &&
          eligibleMemberCount == other.eligibleMemberCount &&
          readCount == other.readCount &&
          unreadCount == other.unreadCount &&
          latestReadAt == other.latestReadAt &&
          fullyReadAt == other.fullyReadAt &&
          version == other.version;

  @override
  int get hashCode => Object.hash(
    chatId,
    messageId,
    messageSequence,
    eligibleMemberCount,
    readCount,
    unreadCount,
    latestReadAt,
    fullyReadAt,
    version,
  );
}

@immutable
class ParticipantReadReceipt {
  const ParticipantReadReceipt({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.readAt,
    required this.membershipState,
    this.username,
    this.avatarUrl,
  });

  final String id;
  final String userId;
  final String displayName;
  final String? username;
  final String? avatarUrl;
  final DateTime readAt;
  final MembershipState membershipState;

  factory ParticipantReadReceipt.fromJson(Map<String, dynamic> json) {
    final user = _map(json['user']);
    return ParticipantReadReceipt(
      id: _string(json, const [
        'id',
      ], fallback: _string(json, const ['user_id', 'userId'])),
      userId: _string(json, const [
        'user_id',
        'userId',
      ], fallback: _string(user, const ['id'])),
      displayName: _string(
        json,
        const ['display_name', 'displayName'],
        fallback: _string(user, const [
          'display_name',
          'displayName',
          'name',
        ], fallback: 'Удалённый пользователь'),
      ),
      username:
          _nullableString(json, const ['username']) ??
          _nullableString(user, const ['username']),
      avatarUrl:
          _nullableString(json, const ['avatar_url', 'avatarUrl']) ??
          _nullableString(user, const ['avatar_url', 'avatarUrl']),
      readAt: _date(json, const ['read_at', 'readAt']),
      membershipState: MembershipState.fromWire(
        _nullableString(json, const ['membership_state', 'membershipState']),
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'user_id': userId,
    'display_name': displayName,
    if (username != null) 'username': username,
    if (avatarUrl != null) 'avatar_url': avatarUrl,
    'read_at': readAt.toUtc().toIso8601String(),
    'membership_state': membershipState.wireValue,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParticipantReadReceipt &&
          id == other.id &&
          userId == other.userId &&
          displayName == other.displayName &&
          username == other.username &&
          avatarUrl == other.avatarUrl &&
          readAt == other.readAt &&
          membershipState == other.membershipState;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    displayName,
    username,
    avatarUrl,
    readAt,
    membershipState,
  );
}

@immutable
class UnreadParticipant {
  const UnreadParticipant({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.membershipState,
    this.username,
    this.avatarUrl,
  });

  final String id;
  final String userId;
  final String displayName;
  final String? username;
  final String? avatarUrl;
  final MembershipState membershipState;

  factory UnreadParticipant.fromJson(Map<String, dynamic> json) {
    final user = _map(json['user']);
    final userId = _string(json, const [
      'user_id',
      'userId',
    ], fallback: _string(user, const ['id']));
    return UnreadParticipant(
      id: _string(json, const ['id'], fallback: userId),
      userId: userId,
      displayName: _string(
        json,
        const ['display_name', 'displayName'],
        fallback: _string(user, const [
          'display_name',
          'displayName',
          'name',
        ], fallback: 'Удалённый пользователь'),
      ),
      username:
          _nullableString(json, const ['username']) ??
          _nullableString(user, const ['username']),
      avatarUrl:
          _nullableString(json, const ['avatar_url', 'avatarUrl']) ??
          _nullableString(user, const ['avatar_url', 'avatarUrl']),
      membershipState: MembershipState.fromWire(
        _nullableString(json, const ['membership_state', 'membershipState']),
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'user_id': userId,
    'display_name': displayName,
    if (username != null) 'username': username,
    if (avatarUrl != null) 'avatar_url': avatarUrl,
    'membership_state': membershipState.wireValue,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnreadParticipant &&
          id == other.id &&
          userId == other.userId &&
          displayName == other.displayName &&
          username == other.username &&
          avatarUrl == other.avatarUrl &&
          membershipState == other.membershipState;

  @override
  int get hashCode => Object.hash(
    id,
    userId,
    displayName,
    username,
    avatarUrl,
    membershipState,
  );
}

@immutable
class ParticipantReadReceiptPage {
  const ParticipantReadReceiptPage({
    required this.items,
    required this.nextCursor,
    this.totalCount,
  });

  final List<ParticipantReadReceipt> items;
  final String? nextCursor;
  final int? totalCount;

  factory ParticipantReadReceiptPage.fromJson(Map<String, dynamic> json) {
    final rawItems = _list(json, const ['items', 'readers']);
    return ParticipantReadReceiptPage(
      items: List<ParticipantReadReceipt>.unmodifiable(
        rawItems.map((entry) => ParticipantReadReceipt.fromJson(_map(entry))),
      ),
      nextCursor: _nullableString(json, const ['next_cursor', 'nextCursor']),
      totalCount: _nullableInteger(json, const ['total_count', 'totalCount']),
    );
  }
}

@immutable
class UnreadMemberPage {
  const UnreadMemberPage({
    required this.items,
    required this.nextCursor,
    this.totalCount,
  });

  final List<UnreadParticipant> items;
  final String? nextCursor;
  final int? totalCount;

  factory UnreadMemberPage.fromJson(Map<String, dynamic> json) {
    final rawItems = _list(json, const ['items', 'members']);
    return UnreadMemberPage(
      items: List<UnreadParticipant>.unmodifiable(
        rawItems.map((entry) => UnreadParticipant.fromJson(_map(entry))),
      ),
      nextCursor: _nullableString(json, const ['next_cursor', 'nextCursor']),
      totalCount: _nullableInteger(json, const ['total_count', 'totalCount']),
    );
  }
}

@immutable
class GroupReadAdvanceEvent {
  const GroupReadAdvanceEvent({
    required this.chatId,
    required this.userId,
    required this.fromSequenceExclusive,
    required this.toSequenceInclusive,
    required this.readAt,
  });

  final String chatId;
  final String userId;
  final int fromSequenceExclusive;
  final int toSequenceInclusive;
  final DateTime readAt;
}

@immutable
class ReadCursorAdvanceReceipt {
  const ReadCursorAdvanceReceipt({
    required this.chatId,
    required this.threadId,
    required this.acceptedUpToSequence,
    required this.serverReadAt,
    required this.idempotencyKey,
    this.version,
  });

  final String chatId;
  final String? threadId;
  final int acceptedUpToSequence;
  final DateTime serverReadAt;
  final String idempotencyKey;
  final int? version;

  factory ReadCursorAdvanceReceipt.fromJson(
    Map<String, dynamic> json, {
    required String fallbackChatId,
    required String? fallbackThreadId,
    required int fallbackSequence,
    required String fallbackIdempotencyKey,
  }) {
    return ReadCursorAdvanceReceipt(
      chatId: _string(json, const [
        'chat_id',
        'chatId',
      ], fallback: fallbackChatId),
      threadId:
          _nullableString(json, const ['thread_id', 'threadId']) ??
          fallbackThreadId,
      acceptedUpToSequence: _integer(json, const [
        'accepted_up_to_sequence',
        'read_up_to_sequence',
        'up_to_sequence',
      ], fallback: fallbackSequence),
      serverReadAt: _date(json, const [
        'server_read_at',
        'read_at',
        'server_time',
      ]),
      idempotencyKey: _string(json, const [
        'idempotency_key',
      ], fallback: fallbackIdempotencyKey),
      version: _nullableInteger(json, const ['version']),
    );
  }
}

enum ReadReceiptUnavailableReason {
  featureDisabled,
  exactTimesDisabled,
  unsupportedChat,
  memberLimitExceeded,
  notAuthorized,
  notOutgoing,
  systemMessage,
  sourceDeleted,
}

enum ReadReceiptErrorCode {
  offline,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  invalidResponse,
  cancelled,
  server,
  unknown,
}

@immutable
class ReadReceiptException implements Exception {
  const ReadReceiptException(
    this.code,
    this.message, {
    this.statusCode,
    this.retryable = false,
  });

  final ReadReceiptErrorCode code;
  final String message;
  final int? statusCode;
  final bool retryable;

  bool get isCancelled => code == ReadReceiptErrorCode.cancelled;

  @override
  String toString() => 'ReadReceiptException($code): $message';
}

enum MessageReadDetailsPhase {
  closed,
  loadingSummary,
  presenting,
  loadingReaders,
  ready,
  loadingMore,
  searching,
  sourceDeleted,
  unavailable,
  failed,
}

@immutable
class MessageReadDetailsState {
  const MessageReadDetailsState._({
    required this.phase,
    this.messageId,
    this.progress,
    this.summary,
    this.readers = const <ParticipantReadReceipt>[],
    this.unreadMembers = const <UnreadParticipant>[],
    this.visibleReaders = const <ParticipantReadReceipt>[],
    this.query = '',
    this.sort = ReadReceiptSort.newest,
    this.nextReadersCursor,
    this.nextUnreadCursor,
    this.unreadExpanded = false,
    this.unavailableReason,
    this.error,
  });

  const MessageReadDetailsState.closed()
    : this._(phase: MessageReadDetailsPhase.closed);

  const MessageReadDetailsState.loadingSummary(String messageId)
    : this._(
        phase: MessageReadDetailsPhase.loadingSummary,
        messageId: messageId,
      );

  const MessageReadDetailsState.sourceDeleted(String messageId)
    : this._(
        phase: MessageReadDetailsPhase.sourceDeleted,
        messageId: messageId,
      );

  const MessageReadDetailsState.unavailable(
    String messageId,
    ReadReceiptUnavailableReason reason,
  ) : this._(
        phase: MessageReadDetailsPhase.unavailable,
        messageId: messageId,
        unavailableReason: reason,
      );

  const MessageReadDetailsState.failed(
    String messageId,
    ReadReceiptException error,
  ) : this._(
        phase: MessageReadDetailsPhase.failed,
        messageId: messageId,
        error: error,
      );

  final MessageReadDetailsPhase phase;
  final String? messageId;
  final double? progress;
  final MessageReadReceiptSummary? summary;
  final List<ParticipantReadReceipt> readers;
  final List<UnreadParticipant> unreadMembers;
  final List<ParticipantReadReceipt> visibleReaders;
  final String query;
  final ReadReceiptSort sort;
  final String? nextReadersCursor;
  final String? nextUnreadCursor;
  final bool unreadExpanded;
  final ReadReceiptUnavailableReason? unavailableReason;
  final ReadReceiptException? error;

  MessageReadDetailsState copyWith({
    MessageReadDetailsPhase? phase,
    double? progress,
    MessageReadReceiptSummary? summary,
    List<ParticipantReadReceipt>? readers,
    List<UnreadParticipant>? unreadMembers,
    List<ParticipantReadReceipt>? visibleReaders,
    String? query,
    ReadReceiptSort? sort,
    String? nextReadersCursor,
    bool clearNextReadersCursor = false,
    String? nextUnreadCursor,
    bool clearNextUnreadCursor = false,
    bool? unreadExpanded,
    ReadReceiptUnavailableReason? unavailableReason,
    ReadReceiptException? error,
  }) {
    return MessageReadDetailsState._(
      phase: phase ?? this.phase,
      messageId: messageId,
      progress: progress ?? this.progress,
      summary: summary ?? this.summary,
      readers: List<ParticipantReadReceipt>.unmodifiable(
        readers ?? this.readers,
      ),
      unreadMembers: List<UnreadParticipant>.unmodifiable(
        unreadMembers ?? this.unreadMembers,
      ),
      visibleReaders: List<ParticipantReadReceipt>.unmodifiable(
        visibleReaders ?? this.visibleReaders,
      ),
      query: query ?? this.query,
      sort: sort ?? this.sort,
      nextReadersCursor: clearNextReadersCursor
          ? null
          : nextReadersCursor ?? this.nextReadersCursor,
      nextUnreadCursor: clearNextUnreadCursor
          ? null
          : nextUnreadCursor ?? this.nextUnreadCursor,
      unreadExpanded: unreadExpanded ?? this.unreadExpanded,
      unavailableReason: unavailableReason ?? this.unavailableReason,
      error: error ?? this.error,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MessageReadDetailsState &&
          phase == other.phase &&
          messageId == other.messageId &&
          progress == other.progress &&
          summary == other.summary &&
          listEquals(readers, other.readers) &&
          listEquals(unreadMembers, other.unreadMembers) &&
          listEquals(visibleReaders, other.visibleReaders) &&
          query == other.query &&
          sort == other.sort &&
          nextReadersCursor == other.nextReadersCursor &&
          nextUnreadCursor == other.nextUnreadCursor &&
          unreadExpanded == other.unreadExpanded &&
          unavailableReason == other.unavailableReason &&
          error == other.error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    phase,
    messageId,
    progress,
    summary,
    Object.hashAll(readers),
    Object.hashAll(unreadMembers),
    Object.hashAll(visibleReaders),
    query,
    sort,
    nextReadersCursor,
    nextUnreadCursor,
    unreadExpanded,
    unavailableReason,
    error,
  ]);
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const <String, dynamic>{};
}

List<dynamic> _list(Map<String, dynamic> json, List<String> keys) {
  final value = _first(json, keys);
  return value is List ? value : const <dynamic>[];
}

Object? _first(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    if (json.containsKey(key)) return json[key];
  }
  return null;
}

String _string(
  Map<String, dynamic> json,
  List<String> keys, {
  String fallback = '',
}) {
  final value = _first(json, keys);
  if (value is String && value.isNotEmpty) return value;
  if (value != null) return value.toString();
  return fallback;
}

String? _nullableString(Map<String, dynamic> json, List<String> keys) {
  final value = _first(json, keys);
  if (value == null) return null;
  final result = value.toString();
  return result.isEmpty ? null : result;
}

int _integer(Map<String, dynamic> json, List<String> keys, {int fallback = 0}) {
  final value = _first(json, keys);
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

int? _nullableInteger(Map<String, dynamic> json, List<String> keys) {
  final value = _first(json, keys);
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

bool _bool(Map<String, dynamic> json, List<String> keys) {
  final value = _first(json, keys);
  if (value is bool) return value;
  if (value is num) return value != 0;
  return value?.toString().toLowerCase() == 'true';
}

DateTime _date(Map<String, dynamic> json, List<String> keys) {
  final parsed = _nullableDate(json, keys);
  if (parsed == null) {
    throw const FormatException('Required server timestamp is missing');
  }
  return parsed;
}

DateTime? _nullableDate(Map<String, dynamic> json, List<String> keys) {
  final value = _first(json, keys);
  if (value is DateTime) return value;
  if (value is int) {
    final milliseconds = value.abs() < 100000000000 ? value * 1000 : value;
    return DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
  }
  if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
  return null;
}
