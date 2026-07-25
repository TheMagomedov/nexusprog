import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/legacy/legacy_story_adapter.dart';
import 'package:nexus_chat/models/story.dart' as legacy;
import 'package:nexus_chat/models/user.dart';

void main() {
  final now = DateTime.utc(2026, 7, 14, 8);

  legacy.StoryItem story({
    String id = 's1',
    String? mediaUrl = 'https://cdn.nexus.test/s1.jpg',
    bool viewed = false,
  }) {
    return legacy.StoryItem(
      id: id,
      userId: 'u1',
      channelId: null,
      sourceType: 'user',
      channelTitle: null,
      channelAvatarUrl: null,
      mediaUrl: mediaUrl,
      mediaType: 'image',
      caption: 'Подпись',
      backgroundColor: null,
      durationSeconds: 7,
      audience: 'contacts',
      includeUsersCount: 0,
      excludeUsersCount: 0,
      createdAt: now,
      expiresAt: now.add(const Duration(hours: 24)),
      viewedByMe: viewed,
      viewsCount: 8,
      reactionsCount: 2,
      reactionCounts: const <String, int>{'❤️': 2},
      myReaction: viewed ? '❤️' : null,
    );
  }

  test('preserves segment state and typed lifetime', () {
    final source = legacy.StoryGroup(
      user: const User(
        id: 'u1',
        email: '',
        username: 'amir',
        displayName: 'Амир',
      ),
      stories: <legacy.StoryItem>[
        story(),
        story(id: 's2', viewed: true),
      ],
      latestAt: now,
      hasUnviewed: true,
    );

    final result = NexusLegacyStoryAdapter.group(source);

    expect(result.owner.id, 'u1');
    expect(result.owner.displayName, 'Амир');
    expect(result.unseenCount, 1);
    expect(result.stories.first.caption?.plainText, 'Подпись');
    expect(result.stories.last.viewerState.reaction, '❤️');
  });

  test('uses a stable channel namespace and can map taps back', () {
    final source = legacy.StoryGroup(
      user: const User(
        id: 'publisher',
        email: '',
        username: 'news',
        displayName: 'News',
      ),
      sourceType: 'channel',
      channel: const legacy.StoryChannelInfo(
        id: 'nexus-news',
        title: 'Nexus News',
        avatarUrl: null,
        isPublic: true,
        canPublish: true,
      ),
      stories: <legacy.StoryItem>[story()],
      latestAt: now,
      hasUnviewed: true,
    );

    final result = NexusLegacyStoryAdapter.group(source);

    expect(result.owner.id, 'channel:nexus-news');
    expect(
      NexusLegacyStoryAdapter.findLegacyGroup(<legacy.StoryGroup>[
        source,
      ], result.owner.id),
      same(source),
    );
  });

  test('missing legacy media remains safe for rail-only rendering', () {
    final adapted = NexusLegacyStoryAdapter.item(
      story(mediaUrl: null),
      ownerId: 'u1',
    );

    expect(adapted.media.remoteUri.host, 'media.invalid.nexus');
  });
}
