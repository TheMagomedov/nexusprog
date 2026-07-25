import '../../../models/story.dart' as legacy;
import '../../../models/user.dart' as legacy;
import '../domain/nexus_story_models.dart';

/// Temporary boundary between the shipped `/stories/` response model and the
/// typed Stories 2.0 domain. It can be removed once the backend always returns
/// the new nested media/privacy/lifetime payload.
abstract final class NexusLegacyStoryAdapter {
  static NexusStoryOwnerSummary ownerFromUser(legacy.User user) {
    final name = _firstNonEmpty(<String>[user.displayName, user.username]);
    return NexusStoryOwnerSummary(
      id: user.id.trim().isEmpty ? 'legacy-current-user' : user.id,
      displayName: name.isEmpty ? 'Пользователь' : name,
      avatarUri: _uri(user.avatarUrl),
    );
  }

  static List<NexusStoryOwnerGroup> groups(Iterable<legacy.StoryGroup> source) {
    return source.map(group).toList(growable: false);
  }

  static NexusStoryOwnerGroup group(legacy.StoryGroup source) {
    final ownerId = ownerIdFor(source);
    final owner = NexusStoryOwnerSummary(
      id: ownerId,
      displayName: source.displayTitle,
      avatarUri: _uri(source.displayAvatarUrl),
    );
    final stories = source.stories
        .map((story) => item(story, ownerId: ownerId))
        .toList(growable: false);
    return NexusStoryOwnerGroup(
      owner: owner,
      stories: stories,
      unseenCount: stories
          .where((story) => !story.viewerState.hasViewed)
          .length,
      latestStoryDate: source.latestAt,
      isMuted: false,
    );
  }

  static NexusStoryItem item(
    legacy.StoryItem source, {
    required String ownerId,
  }) {
    final mediaUri = _uri(source.mediaUrl) ?? _placeholderUri(source.id);
    final lifetimeHours = source.expiresAt
        .difference(source.createdAt)
        .inHours
        .clamp(6, 48);
    return NexusStoryItem(
      id: source.id,
      ownerId: ownerId,
      media: source.isVideo
          ? NexusStoryVideo(
              remoteUri: mediaUri,
              previewUri: mediaUri,
              thumbnailUri: mediaUri,
              duration: Duration(seconds: source.effectiveDurationSeconds),
              width: 1,
              height: 1,
              mutedByDefault: true,
              coverTime: Duration.zero,
            )
          : NexusStoryPhoto(
              remoteUri: mediaUri,
              previewUri: mediaUri,
              thumbnailUri: mediaUri,
              width: 1,
              height: 1,
            ),
      createdAt: source.createdAt,
      expiresAt: source.expiresAt,
      caption: source.caption == null
          ? null
          : NexusAttributedTextSnapshot(plainText: source.caption!),
      privacy: NexusStoryPrivacyRule(
        audience: _audience(source.normalizedAudience),
      ),
      lifetime: NexusStoryHoursLifetime(lifetimeHours),
      isPinnedToProfile: false,
      isArchived: source.isExpired,
      uploadState: const NexusStoryUploadState.published(),
      viewCount: source.viewsCount,
      reactionCount: source.reactionsCount,
      viewerState: NexusStoryItemViewerState(
        hasViewed: source.viewedByMe,
        reaction: source.myReaction,
      ),
      version: 0,
    );
  }

  static String ownerIdFor(legacy.StoryGroup group) {
    final channelId = group.channel?.id.trim() ?? '';
    if (group.isChannel && channelId.isNotEmpty) return 'channel:$channelId';
    final userId = group.user.id.trim();
    return userId.isEmpty ? 'legacy:${group.displayTitle}' : userId;
  }

  static legacy.StoryGroup? findLegacyGroup(
    Iterable<legacy.StoryGroup> groups,
    String ownerId,
  ) {
    for (final group in groups) {
      if (ownerIdFor(group) == ownerId) return group;
    }
    return null;
  }

  static NexusStoryAudience _audience(String value) => switch (value) {
    'public' || 'global' => NexusStoryAudience.everyone,
    'selected' => NexusStoryAudience.selectedContacts,
    _ => NexusStoryAudience.contacts,
  };

  static Uri? _uri(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return null;
    final parsed = Uri.tryParse(value);
    if (parsed == null || !parsed.hasScheme) return null;
    return parsed;
  }

  static Uri _placeholderUri(String storyId) => Uri.https(
    'media.invalid.nexus',
    '/story-placeholder/${Uri.encodeComponent(storyId)}',
  );

  static String _firstNonEmpty(Iterable<String> values) {
    for (final value in values) {
      if (value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }
}
