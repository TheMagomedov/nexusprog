import 'package:dio/dio.dart';

import 'api_client.dart';
import 'user_scoped_prefs.dart';

class NotificationSettings {
  final bool messages;
  final bool calls;
  final bool channels;
  final bool mentions;
  final bool replies;
  final bool followedThreads;

  const NotificationSettings({
    this.messages = true,
    this.calls = true,
    this.channels = true,
    this.mentions = true,
    this.replies = true,
    this.followedThreads = true,
  });

  factory NotificationSettings.fromJson(Map<String, dynamic> json) {
    bool read(String key) => json[key] is bool
        ? json[key] as bool
        : (json[key]?.toString().toLowerCase() != 'false');
    return NotificationSettings(
      messages: read('messages'),
      calls: read('calls'),
      channels: read('channels'),
      mentions: read('mentions'),
      replies: read('replies'),
      followedThreads: read('followed_threads'),
    );
  }

  bool get anyEnabled =>
      messages || calls || channels || mentions || replies || followedThreads;

  bool isEnabled(String category) {
    switch (category) {
      case 'calls':
        return calls;
      case 'channels':
        return channels;
      case 'mentions':
        return mentions;
      case 'replies':
        return replies;
      case 'followed_threads':
        return followedThreads;
      case 'messages':
      default:
        return messages;
    }
  }

  NotificationSettings copyWith({
    bool? messages,
    bool? calls,
    bool? channels,
    bool? mentions,
    bool? replies,
    bool? followedThreads,
  }) {
    return NotificationSettings(
      messages: messages ?? this.messages,
      calls: calls ?? this.calls,
      channels: channels ?? this.channels,
      mentions: mentions ?? this.mentions,
      replies: replies ?? this.replies,
      followedThreads: followedThreads ?? this.followedThreads,
    );
  }

  Map<String, dynamic> toJson() => {
    'messages': messages,
    'calls': calls,
    'channels': channels,
    'mentions': mentions,
    'replies': replies,
    'followed_threads': followedThreads,
  };
}

class NotificationSettingsService {
  NotificationSettingsService._();
  static final NotificationSettingsService instance =
      NotificationSettingsService._();

  static const _messagesKey = 'notifications_messages';
  static const _callsKey = 'notifications_calls';
  static const _channelsKey = 'notifications_channels';
  static const _mentionsKey = 'notifications_mentions';
  static const _repliesKey = 'notifications_replies';
  static const _followedThreadsKey = 'notifications_followed_threads';

  Future<NotificationSettings> load({bool sync = false}) async {
    final local = await _loadLocal();
    if (!sync) return local;
    try {
      final response = await ApiClient.I.dio.get<dynamic>(
        '/users/me/notification-settings',
      );
      if (response.statusCode == 200 && response.data is Map) {
        final settings = NotificationSettings.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        await _saveLocal(settings);
        return settings;
      }
    } catch (_) {
      // Local settings keep the app usable when the network is unavailable.
    }
    return local;
  }

  Future<NotificationSettings> save(NotificationSettings settings) async {
    await _saveLocal(settings);
    try {
      final response = await ApiClient.I.dio.put<dynamic>(
        '/users/me/notification-settings',
        data: settings.toJson(),
        options: Options(contentType: Headers.jsonContentType),
      );
      if (response.statusCode == 200 && response.data is Map) {
        final server = NotificationSettings.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
        await _saveLocal(server);
        return server;
      }
    } catch (_) {}
    return settings;
  }

  Future<bool> isCategoryEnabled(String category) async {
    final prefs = await UserScopedPrefs.instance();
    final master = prefs.getBool('notifications') ?? true;
    if (!master) return false;
    return (await _loadLocal()).isEnabled(category);
  }

  String categoryFromPushData(Map<String, dynamic> data) {
    final nested = data['data'];
    final source = nested is Map
        ? nested.map((key, value) => MapEntry(key.toString(), value))
        : data;
    final explicit =
        source['notification_category']?.toString() ??
        data['notification_category']?.toString();
    if (explicit == 'calls' ||
        explicit == 'channels' ||
        explicit == 'mentions' ||
        explicit == 'replies' ||
        explicit == 'followed_threads' ||
        explicit == 'messages') {
      return explicit!;
    }
    final event = source['event']?.toString() ?? source['type']?.toString();
    if (event == 'incoming_call') return 'calls';
    final reason =
        source['notification_reason']?.toString() ??
        source['notificationReason']?.toString() ??
        data['notification_reason']?.toString();
    if (reason == 'reply_mention' || reason == 'replyMention') {
      return 'replies';
    }
    if (reason == 'direct_mention' || reason == 'directMention') {
      return 'mentions';
    }
    if (reason == 'thread_followed' || reason == 'threadFollowed') {
      return 'followed_threads';
    }
    final channelId =
        source['channel_id']?.toString() ?? data['channel_id']?.toString();
    if (channelId == 'nexus_mentions') return 'mentions';
    if (channelId == 'nexus_channels' ||
        source['chat_type']?.toString() == 'channel') {
      return 'channels';
    }
    return 'messages';
  }

  Future<NotificationSettings> _loadLocal() async {
    final prefs = await UserScopedPrefs.instance();
    return NotificationSettings(
      messages: prefs.getBool(_messagesKey) ?? true,
      calls: prefs.getBool(_callsKey) ?? true,
      channels: prefs.getBool(_channelsKey) ?? true,
      mentions: prefs.getBool(_mentionsKey) ?? true,
      replies: prefs.getBool(_repliesKey) ?? true,
      followedThreads: prefs.getBool(_followedThreadsKey) ?? true,
    );
  }

  Future<void> _saveLocal(NotificationSettings settings) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setBool(_messagesKey, settings.messages);
    await prefs.setBool(_callsKey, settings.calls);
    await prefs.setBool(_channelsKey, settings.channels);
    await prefs.setBool(_mentionsKey, settings.mentions);
    await prefs.setBool(_repliesKey, settings.replies);
    await prefs.setBool(_followedThreadsKey, settings.followedThreads);
    await prefs.setBool('notifications', settings.anyEnabled);
  }
}
