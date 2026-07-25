import 'user.dart';
import '../services/api_config.dart';

class StoryItem {
  final String id;
  final String userId;
  final String? channelId;
  final String sourceType;
  final String? channelTitle;
  final String? channelAvatarUrl;
  final String? mediaUrl;
  final String mediaType;
  final String? caption;
  final String? backgroundColor;
  final int? durationSeconds;
  final String audience;
  final int includeUsersCount;
  final int excludeUsersCount;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool viewedByMe;
  final int viewsCount;
  final int reactionsCount;
  final Map<String, int> reactionCounts;
  final String? myReaction;

  const StoryItem({
    required this.id,
    required this.userId,
    required this.channelId,
    required this.sourceType,
    required this.channelTitle,
    required this.channelAvatarUrl,
    required this.mediaUrl,
    required this.mediaType,
    required this.caption,
    required this.backgroundColor,
    required this.durationSeconds,
    required this.audience,
    required this.includeUsersCount,
    required this.excludeUsersCount,
    required this.createdAt,
    required this.expiresAt,
    required this.viewedByMe,
    required this.viewsCount,
    required this.reactionsCount,
    required this.reactionCounts,
    required this.myReaction,
  });

  factory StoryItem.fromJson(Map<String, dynamic> json) {
    return StoryItem(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? json['userId']?.toString() ?? '',
      channelId: _cleanString(json['channel_id'] ?? json['channelId']),
      sourceType:
          (_cleanString(json['source_type'] ?? json['sourceType']) ??
                  (json['channel_id'] != null || json['channelId'] != null
                      ? 'channel'
                      : 'user'))
              .toLowerCase(),
      channelTitle: _cleanString(json['channel_title'] ?? json['channelTitle']),
      channelAvatarUrl: ApiConfig.absoluteUrl(
        _cleanString(json['channel_avatar_url'] ?? json['channelAvatarUrl']),
      ),
      mediaUrl: ApiConfig.absoluteUrl(
        _cleanString(json['media_url'] ?? json['mediaUrl']),
      ),
      mediaType: (json['media_type'] ?? json['mediaType'] ?? 'text')
          .toString()
          .trim()
          .toLowerCase(),
      caption: _cleanString(json['caption']),
      backgroundColor: _cleanString(
        json['background_color'] ?? json['backgroundColor'],
      ),
      durationSeconds: _toInt(
        json['duration_seconds'] ?? json['durationSeconds'],
      ),
      audience: (_cleanString(json['audience']) ?? 'contacts').toLowerCase(),
      includeUsersCount:
          _toInt(json['include_users_count'] ?? json['includeUsersCount']) ?? 0,
      excludeUsersCount:
          _toInt(json['exclude_users_count'] ?? json['excludeUsersCount']) ?? 0,
      createdAt: _parseDate(json['created_at'] ?? json['createdAt']),
      expiresAt: _parseDate(json['expires_at'] ?? json['expiresAt']),
      viewedByMe: json['viewed_by_me'] == true || json['viewedByMe'] == true,
      viewsCount: _toInt(json['views_count'] ?? json['viewsCount']) ?? 0,
      reactionsCount:
          _toInt(json['reactions_count'] ?? json['reactionsCount']) ?? 0,
      reactionCounts: _toIntMap(
        json['reaction_counts'] ?? json['reactionCounts'],
      ),
      myReaction: _cleanString(json['my_reaction'] ?? json['myReaction']),
    );
  }

  bool get isVideo => mediaType == 'video';
  bool get isImage => mediaType == 'image';
  bool get isText => mediaType == 'text';
  bool get isChannelStory => sourceType == 'channel' || channelId != null;
  bool get isActive => expiresAt.isAfter(DateTime.now());
  bool get isExpired => !isActive;
  bool get hasMedia => isImage || isVideo;
  bool get hasSelectedAudience => normalizedAudience == 'selected';
  bool get hasAudienceExclusions => excludeUsersCount > 0;
  bool get hasAudienceIncludes => includeUsersCount > 0;
  bool get hasCustomAudience =>
      hasSelectedAudience || hasAudienceExclusions || hasAudienceIncludes;
  String get normalizedAudience {
    final value = audience.trim().toLowerCase();
    return switch (value) {
      'global' => 'global',
      'public' || 'everyone' => 'public',
      'selected' || 'only_selected' => 'selected',
      _ => 'contacts',
    };
  }

  Duration get timeLeft {
    final remaining = expiresAt.difference(DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  int get effectiveDurationSeconds {
    final fallback = isVideo ? 30 : 7;
    final max = isVideo ? 30 : 30;
    return (durationSeconds ?? fallback).clamp(3, max).toInt();
  }

  StoryItem copyWith({
    bool? viewedByMe,
    int? viewsCount,
    int? reactionsCount,
    Map<String, int>? reactionCounts,
    String? myReaction,
    bool clearMyReaction = false,
  }) {
    return StoryItem(
      id: id,
      userId: userId,
      channelId: channelId,
      sourceType: sourceType,
      channelTitle: channelTitle,
      channelAvatarUrl: channelAvatarUrl,
      mediaUrl: mediaUrl,
      mediaType: mediaType,
      caption: caption,
      backgroundColor: backgroundColor,
      durationSeconds: durationSeconds,
      audience: audience,
      includeUsersCount: includeUsersCount,
      excludeUsersCount: excludeUsersCount,
      createdAt: createdAt,
      expiresAt: expiresAt,
      viewedByMe: viewedByMe ?? this.viewedByMe,
      viewsCount: viewsCount ?? this.viewsCount,
      reactionsCount: reactionsCount ?? this.reactionsCount,
      reactionCounts: Map<String, int>.unmodifiable(
        reactionCounts ?? this.reactionCounts,
      ),
      myReaction: clearMyReaction ? null : myReaction ?? this.myReaction,
    );
  }
}

class StoryAudienceDraft {
  final String audience;
  final List<String> includeUserIds;
  final List<String> excludeUserIds;
  final String? channelId;

  const StoryAudienceDraft({
    this.audience = 'contacts',
    this.includeUserIds = const [],
    this.excludeUserIds = const [],
    this.channelId,
  });

  const StoryAudienceDraft.contacts() : this();

  const StoryAudienceDraft.selected(List<String> userIds)
    : this(audience: 'selected', includeUserIds: userIds);

  const StoryAudienceDraft.contactsExcept(List<String> userIds)
    : this(audience: 'contacts', excludeUserIds: userIds);

  const StoryAudienceDraft.globalChannel(String channelId)
    : this(audience: 'global', channelId: channelId);

  bool get isSelected => audience == 'selected';
  bool get isContacts => audience == 'contacts';
  bool get isGlobal => audience == 'global';
  bool get isChannel => isGlobal && channelId != null && channelId!.isNotEmpty;
  bool get hasExclusions => excludeUserIds.isNotEmpty;

  StoryAudienceDraft copyWith({
    String? audience,
    List<String>? includeUserIds,
    List<String>? excludeUserIds,
    String? channelId,
  }) {
    return StoryAudienceDraft(
      audience: (audience ?? this.audience).trim().toLowerCase(),
      includeUserIds: List<String>.unmodifiable(
        includeUserIds ?? this.includeUserIds,
      ),
      excludeUserIds: List<String>.unmodifiable(
        excludeUserIds ?? this.excludeUserIds,
      ),
      channelId: channelId ?? this.channelId,
    );
  }
}

class StoryChannelInfo {
  final String id;
  final String title;
  final String? avatarUrl;
  final bool isPublic;
  final bool canPublish;

  const StoryChannelInfo({
    required this.id,
    required this.title,
    required this.avatarUrl,
    required this.isPublic,
    required this.canPublish,
  });

  factory StoryChannelInfo.fromJson(Map<String, dynamic> json) {
    final id = _cleanString(json['id'] ?? json['channel_id']) ?? '';
    return StoryChannelInfo(
      id: id,
      title:
          _cleanString(
            json['title'] ?? json['name'] ?? json['channel_title'],
          ) ??
          'Nexus',
      avatarUrl: ApiConfig.absoluteUrl(
        _cleanString(
          json['avatar_url'] ??
              json['avatarUrl'] ??
              json['channel_avatar_url'] ??
              json['channelAvatarUrl'],
        ),
      ),
      isPublic: json['is_public'] != false && json['isPublic'] != false,
      canPublish: json['can_publish'] == true || json['canPublish'] == true,
    );
  }
}

class StoryReaction {
  final String storyId;
  final User user;
  final String emoji;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StoryReaction({
    required this.storyId,
    required this.user,
    required this.emoji,
    required this.createdAt,
    required this.updatedAt,
  });

  factory StoryReaction.fromJson(Map<String, dynamic> json) {
    final userMap = json['user'] is Map
        ? (json['user'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    return StoryReaction(
      storyId:
          json['story_id']?.toString() ?? json['storyId']?.toString() ?? '',
      user: User.fromJson(userMap),
      emoji: _cleanString(json['emoji']) ?? '',
      createdAt: _parseDate(json['created_at'] ?? json['createdAt']),
      updatedAt: _parseDate(json['updated_at'] ?? json['updatedAt']),
    );
  }
}

class StoryGroup {
  final User user;
  final String sourceType;
  final StoryChannelInfo? channel;
  final List<StoryItem> stories;
  final DateTime latestAt;
  final bool hasUnviewed;

  const StoryGroup({
    required this.user,
    this.sourceType = 'user',
    this.channel,
    required this.stories,
    required this.latestAt,
    required this.hasUnviewed,
  });

  factory StoryGroup.fromJson(Map<String, dynamic> json) {
    final rawStories = json['stories'];
    final stories = rawStories is List
        ? rawStories
              .whereType<Map>()
              .map((item) => StoryItem.fromJson(item.cast<String, dynamic>()))
              .where((item) => item.id.isNotEmpty)
              .toList()
        : <StoryItem>[];
    final userMap = json['user'] is Map
        ? (json['user'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    final channelMap = json['channel'] is Map
        ? (json['channel'] as Map).cast<String, dynamic>()
        : <String, dynamic>{
            if (json['channel_id'] != null) 'id': json['channel_id'],
            if (json['channelId'] != null) 'id': json['channelId'],
            if (json['channel_title'] != null) 'title': json['channel_title'],
            if (json['channelTitle'] != null) 'title': json['channelTitle'],
            if (json['channel_avatar_url'] != null)
              'avatar_url': json['channel_avatar_url'],
            if (json['channelAvatarUrl'] != null)
              'avatar_url': json['channelAvatarUrl'],
            if (json['can_publish'] != null) 'can_publish': json['can_publish'],
            if (json['canPublish'] != null) 'can_publish': json['canPublish'],
          };
    StoryItem? firstChannelStory;
    for (final story in stories) {
      if (story.isChannelStory) {
        firstChannelStory = story;
        break;
      }
    }
    if (channelMap.isEmpty && firstChannelStory != null) {
      channelMap.addAll({
        if (firstChannelStory.channelId != null)
          'id': firstChannelStory.channelId,
        if (firstChannelStory.channelTitle != null)
          'title': firstChannelStory.channelTitle,
        if (firstChannelStory.channelAvatarUrl != null)
          'avatar_url': firstChannelStory.channelAvatarUrl,
      });
    }
    final channel = channelMap.isEmpty
        ? null
        : StoryChannelInfo.fromJson(channelMap);
    final sourceType =
        (_cleanString(json['source_type'] ?? json['sourceType']) ??
                (channel != null ? 'channel' : 'user'))
            .toLowerCase();
    return StoryGroup(
      user: User.fromJson(userMap),
      sourceType: sourceType,
      channel: channel,
      stories: stories,
      latestAt: _parseDate(json['latest_at'] ?? json['latestAt']),
      hasUnviewed: json['has_unviewed'] == true || json['hasUnviewed'] == true,
    );
  }

  bool get isChannel => sourceType == 'channel' || channel != null;
  bool get canManageChannelStories => channel?.canPublish == true;
  String get displayTitle {
    if (isChannel) {
      return channel?.title.trim().isNotEmpty == true
          ? channel!.title
          : 'Nexus';
    }
    final displayName = user.displayName.trim();
    if (displayName.isNotEmpty) return displayName;
    final username = user.username.trim();
    if (username.isNotEmpty) return username;
    return 'Пользователь';
  }

  String? get displayAvatarUrl =>
      isChannel ? channel?.avatarUrl : user.avatarUrl;
}

String? _cleanString(dynamic value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') return null;
  return text;
}

int? _toInt(dynamic value) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

Map<String, int> _toIntMap(dynamic value) {
  if (value is! Map) return const {};
  final result = <String, int>{};
  for (final entry in value.entries) {
    final key = entry.key?.toString().trim() ?? '';
    final count = _toInt(entry.value);
    if (key.isNotEmpty && count != null && count > 0) {
      result[key] = count;
    }
  }
  return Map<String, int>.unmodifiable(result);
}

DateTime _parseDate(dynamic value) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  return parsed?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0);
}
