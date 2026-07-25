import 'package:dio/dio.dart';

import '../models/story.dart';
import '../models/user.dart';
import 'api_client.dart';

class StoryService {
  StoryService({Dio? dio}) : _dio = dio ?? ApiClient.I.dio;

  final Dio _dio;

  Future<List<StoryGroup>> getStories({int limit = 250}) async {
    final response = await _dio.get<dynamic>(
      '/stories/',
      queryParameters: {'limit': limit},
    );
    final data = response.data;
    if (response.statusCode != 200 || data is! List) return const [];
    return data
        .whereType<Map>()
        .map((item) => StoryGroup.fromJson(item.cast<String, dynamic>()))
        .where(
          (group) =>
              group.stories.isNotEmpty &&
              (group.user.id.isNotEmpty ||
                  (group.channel?.id.isNotEmpty ?? false)),
        )
        .toList();
  }

  Future<StoryChannelInfo?> getNewsChannel() async {
    final response = await _dio.get<dynamic>('/stories/news-channel');
    if (response.statusCode != 200 || response.data is! Map) return null;
    final channel = StoryChannelInfo.fromJson(
      (response.data as Map).cast<String, dynamic>(),
    );
    return channel.id.isEmpty ? null : channel;
  }

  Future<StoryGroup?> getUserStories(String userId) async {
    if (userId.trim().isEmpty) return null;
    final response = await _dio.get<dynamic>('/stories/users/$userId');
    if (response.statusCode != 200 || response.data is! Map) return null;
    return StoryGroup.fromJson((response.data as Map).cast<String, dynamic>());
  }

  Future<List<StoryItem>> getMyStoryArchive({
    int days = 30,
    int limit = 100,
  }) async {
    final response = await _dio.get<dynamic>(
      '/stories/me/archive',
      queryParameters: {'days': days, 'limit': limit},
    );
    final data = response.data;
    if (response.statusCode != 200 || data is! List) return const [];
    return data
        .whereType<Map>()
        .map((item) => StoryItem.fromJson(item.cast<String, dynamic>()))
        .where((story) => story.id.isNotEmpty)
        .toList();
  }

  Future<StoryItem?> createStory({
    String? mediaUrl,
    required String mediaType,
    String? caption,
    String? backgroundColor,
    int? durationSeconds,
    bool muted = false,
    double? coverTimeSeconds,
    int? expiresInHours = 24,
    bool profilePermanent = false,
    bool pinToProfile = false,
    bool allowReplies = true,
    bool allowSharing = true,
    List<Map<String, dynamic>> overlays = const <Map<String, dynamic>>[],
    StoryAudienceDraft audience = const StoryAudienceDraft.contacts(),
  }) async {
    final cleanMediaUrl = mediaUrl?.trim();
    final cleanCaption = caption?.trim();
    final cleanBackgroundColor = backgroundColor?.trim();
    final data = <String, dynamic>{
      'media_type': mediaType.trim().toLowerCase(),
      'audience': audience.audience,
      'allow_replies': allowReplies,
      'allow_sharing': allowSharing,
      'pin_to_profile': pinToProfile || profilePermanent,
      'profile_permanent': profilePermanent,
      'muted': muted,
    };
    if (!profilePermanent && expiresInHours != null) {
      data['expires_in_hours'] = expiresInHours.clamp(6, 48);
    }
    if (cleanMediaUrl != null && cleanMediaUrl.isNotEmpty) {
      data['media_url'] = cleanMediaUrl;
    }
    if (cleanCaption != null && cleanCaption.isNotEmpty) {
      data['caption'] = cleanCaption;
    }
    if (cleanBackgroundColor != null && cleanBackgroundColor.isNotEmpty) {
      data['background_color'] = cleanBackgroundColor;
    }
    if (durationSeconds != null) {
      data['duration_seconds'] = durationSeconds;
    }
    if (coverTimeSeconds != null) {
      data['cover_time_seconds'] = coverTimeSeconds;
    }
    if (audience.includeUserIds.isNotEmpty) {
      data['include_user_ids'] = audience.includeUserIds;
    }
    if (audience.excludeUserIds.isNotEmpty) {
      data['exclude_user_ids'] = audience.excludeUserIds;
    }
    if (overlays.isNotEmpty) data['overlays'] = overlays;
    final channelId = audience.channelId?.trim() ?? '';
    if (channelId.isNotEmpty) {
      data['channel_id'] = channelId;
    }
    final response = await _dio.post<dynamic>('/stories/', data: data);
    if ((response.statusCode == 200 || response.statusCode == 201) &&
        response.data is Map) {
      return StoryItem.fromJson((response.data as Map).cast<String, dynamic>());
    }
    return null;
  }

  Future<bool> markViewed(String storyId) async {
    if (storyId.trim().isEmpty) return false;
    final response = await _dio.post<dynamic>('/stories/$storyId/view');
    return response.statusCode == 200 || response.statusCode == 201;
  }

  Future<bool> deleteStory(String storyId) async {
    if (storyId.trim().isEmpty) return false;
    final response = await _dio.delete<dynamic>('/stories/$storyId');
    return response.statusCode == 200 || response.statusCode == 204;
  }

  Future<List<User>> getStoryViews(String storyId, {int limit = 200}) async {
    if (storyId.trim().isEmpty) return const [];
    final response = await _dio.get<dynamic>(
      '/stories/$storyId/views',
      queryParameters: {'limit': limit},
    );
    final data = response.data;
    if (response.statusCode != 200 || data is! List) return const [];
    return data
        .whereType<Map>()
        .map((item) => User.fromJson(item.cast<String, dynamic>()))
        .where((user) => user.id.isNotEmpty)
        .toList();
  }

  Future<List<StoryReaction>> getStoryReactions(
    String storyId, {
    int limit = 200,
  }) async {
    if (storyId.trim().isEmpty) return const [];
    final response = await _dio.get<dynamic>(
      '/stories/$storyId/reactions',
      queryParameters: {'limit': limit},
    );
    final data = response.data;
    if (response.statusCode != 200 || data is! List) return const [];
    return data
        .whereType<Map>()
        .map((item) => StoryReaction.fromJson(item.cast<String, dynamic>()))
        .where((reaction) => reaction.storyId.isNotEmpty)
        .toList();
  }

  Future<StoryItem?> setReaction(String storyId, String emoji) async {
    if (storyId.trim().isEmpty || emoji.trim().isEmpty) return null;
    final response = await _dio.post<dynamic>(
      '/stories/$storyId/reaction',
      data: {'emoji': emoji.trim()},
    );
    if (response.statusCode == 200 && response.data is Map) {
      return StoryItem.fromJson((response.data as Map).cast<String, dynamic>());
    }
    return null;
  }

  Future<StoryItem?> deleteReaction(String storyId) async {
    if (storyId.trim().isEmpty) return null;
    final response = await _dio.delete<dynamic>('/stories/$storyId/reaction');
    if (response.statusCode == 200 && response.data is Map) {
      return StoryItem.fromJson((response.data as Map).cast<String, dynamic>());
    }
    return null;
  }

  Future<bool> replyToStory(String storyId, String text) async {
    final cleanText = text.trim();
    if (storyId.trim().isEmpty || cleanText.isEmpty) return false;
    final response = await _dio.post<dynamic>(
      '/stories/$storyId/reply',
      data: {'text': cleanText},
    );
    return response.statusCode == 200 || response.statusCode == 201;
  }
}
