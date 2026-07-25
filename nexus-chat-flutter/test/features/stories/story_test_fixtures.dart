import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_upload.dart';

final DateTime storyTestNow = DateTime.utc(2026, 7, 14, 12);

NexusStoryPrivacyRule storyPrivacy({
  NexusStoryAudience audience = NexusStoryAudience.contacts,
  Set<String> included = const <String>{},
  Set<String> excluded = const <String>{},
  bool allowReplies = true,
  bool allowSharing = true,
}) => NexusStoryPrivacyRule(
  audience: audience,
  includedUserIds: included,
  excludedUserIds: excluded,
  allowReplies: allowReplies,
  allowSharing: allowSharing,
);

NexusStoryItem storyItem({
  String id = 'story-1',
  String ownerId = 'owner-1',
  bool video = false,
  bool viewed = false,
  NexusStoryPrivacyRule? privacy,
  NexusStoryLifetime? lifetime,
  DateTime? createdAt,
  DateTime? expiresAt,
}) {
  final resolvedLifetime = lifetime ?? NexusStoryHoursLifetime(24);
  final created = createdAt ?? storyTestNow;
  final expiry = resolvedLifetime.isProfilePermanent
      ? null
      : (expiresAt ?? created.add(const Duration(hours: 24)));
  final media = video
      ? NexusStoryVideo(
          remoteUri: Uri.parse('https://cdn.nexus.test/$id.mp4'),
          previewUri: Uri.parse('https://cdn.nexus.test/$id-preview.mp4'),
          thumbnailUri: Uri.parse('https://cdn.nexus.test/$id.jpg'),
          duration: const Duration(seconds: 12),
          width: 1080,
          height: 1920,
          mutedByDefault: true,
          coverTime: const Duration(milliseconds: 750),
        )
      : NexusStoryPhoto(
          remoteUri: Uri.parse('https://cdn.nexus.test/$id.jpg'),
          previewUri: Uri.parse('https://cdn.nexus.test/$id-preview.jpg'),
          thumbnailUri: Uri.parse('https://cdn.nexus.test/$id-thumb.jpg'),
          width: 1080,
          height: 1920,
        );
  return NexusStoryItem(
    id: id,
    ownerId: ownerId,
    media: media,
    createdAt: created,
    expiresAt: expiry,
    caption: NexusAttributedTextSnapshot(
      plainText: 'Nexus story $id',
      entities: <NexusStoryTextEntity>[
        NexusStoryTextEntity(kind: 'bold', startUtf16: 0, lengthUtf16: 5),
      ],
    ),
    privacy: privacy ?? storyPrivacy(),
    lifetime: resolvedLifetime,
    isPinnedToProfile: resolvedLifetime.isProfilePermanent,
    isArchived: false,
    uploadState: const NexusStoryUploadState.published(),
    viewCount: 10,
    reactionCount: 2,
    viewerState: NexusStoryItemViewerState(
      hasViewed: viewed,
      watchTime: viewed ? const Duration(seconds: 4) : Duration.zero,
      reaction: viewed ? '❤️' : null,
      viewedAt: viewed ? created.add(const Duration(minutes: 1)) : null,
    ),
    version: 3,
  );
}

NexusStoryOwnerGroup storyGroup({
  required String ownerId,
  int unseenCount = 0,
  bool closeFriend = false,
  bool muted = false,
  DateTime? latest,
}) {
  final count = unseenCount == 0 ? 1 : unseenCount;
  final stories = List<NexusStoryItem>.generate(
    count,
    (index) => storyItem(
      id: '$ownerId-story-$index',
      ownerId: ownerId,
      viewed: index >= unseenCount,
      createdAt: (latest ?? storyTestNow).subtract(Duration(minutes: index)),
    ),
  );
  return NexusStoryOwnerGroup(
    owner: NexusStoryOwnerSummary(
      id: ownerId,
      displayName: 'Owner $ownerId',
      avatarUri: Uri.parse('https://cdn.nexus.test/$ownerId-avatar.jpg'),
      isCloseFriend: closeFriend,
    ),
    stories: stories,
    unseenCount: unseenCount.clamp(0, stories.length),
    latestStoryDate: latest ?? storyTestNow,
    isMuted: muted,
  );
}

NexusStoryUploadDraft storyUploadDraft({String id = 'draft-1'}) {
  return NexusStoryUploadDraft(
    id: id,
    ownerId: 'owner-1',
    asset: NexusStoryUploadAsset(
      localUri: Uri.parse('file:///tmp/$id.jpg'),
      type: NexusStoryUploadAssetType.photo,
      width: 1080,
      height: 1920,
    ),
    caption: NexusAttributedTextSnapshot(plainText: 'Upload $id'),
    privacy: storyPrivacy(),
    lifetime: NexusStoryHoursLifetime(24),
    pinToProfile: false,
    createdAt: storyTestNow,
    modifiedAt: storyTestNow,
  );
}
