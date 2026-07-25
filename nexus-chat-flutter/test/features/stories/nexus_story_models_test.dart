import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';

import 'story_test_fixtures.dart';

void main() {
  group('NexusStoryItem JSON', () {
    test('round-trips typed photo story with privacy and viewer state', () {
      final original = storyItem(
        privacy: storyPrivacy(
          audience: NexusStoryAudience.selectedContacts,
          included: const <String>{'user-b', 'user-a'},
          excluded: const <String>{'user-c'},
          allowSharing: false,
        ),
      );

      final decoded = NexusStoryItem.fromJson(original.toJson());

      expect(decoded, original);
      expect(
        (original.toJson()['privacy'] as Map)['included_user_ids'],
        <String>['user-a', 'user-b'],
      );
    });

    test('round-trips typed video without truncating its duration', () {
      final original = storyItem(id: 'video', video: true);

      final decoded = NexusStoryItem.fromJson(original.toJson());

      expect(decoded, original);
      expect(
        (decoded.media as NexusStoryVideo).duration,
        const Duration(seconds: 12),
      );
    });

    test('accepts legacy flat media payload', () {
      final story = NexusStoryItem.fromJson(<String, dynamic>{
        'id': 'legacy',
        'user_id': 'owner',
        'media_type': 'image',
        'media_url': 'https://cdn.nexus.test/legacy.jpg',
        'caption': 'Legacy caption',
        'audience': 'public',
        'created_at': '2026-07-14T10:00:00Z',
        'expires_at': '2026-07-15T10:00:00Z',
        'viewed_by_me': true,
        'views_count': 4,
        'reactions_count': 1,
        'version': 2,
      });

      expect(story.media, isA<NexusStoryPhoto>());
      expect(story.caption?.plainText, 'Legacy caption');
      expect(story.privacy.audience, NexusStoryAudience.everyone);
      expect(story.lifetime, NexusStoryHoursLifetime(24));
      expect(story.viewerState.hasViewed, isTrue);
    });
  });

  group('privacy and lifetime invariants', () {
    test('rejects users present in include and exclude sets', () {
      expect(
        () => storyPrivacy(
          included: const <String>{'same-user'},
          excluded: const <String>{'same-user'},
        ),
        throwsArgumentError,
      );
    });

    test('evaluates everyone, contacts, explicit includes and exclusions', () {
      final privacy = storyPrivacy(
        audience: NexusStoryAudience.contacts,
        included: const <String>{'guest'},
        excluded: const <String>{'blocked'},
      );

      expect(privacy.canUserAccess(userId: 'contact', isContact: true), isTrue);
      expect(privacy.canUserAccess(userId: 'guest', isContact: false), isTrue);
      expect(
        privacy.canUserAccess(userId: 'stranger', isContact: false),
        isFalse,
      );
      expect(
        privacy.canUserAccess(userId: 'blocked', isContact: true),
        isFalse,
      );
    });

    test('enforces custom lifetime range at runtime', () {
      expect(NexusStoryHoursLifetime(6).hours, 6);
      expect(NexusStoryHoursLifetime(48).hours, 48);
      expect(() => NexusStoryHoursLifetime(5), throwsRangeError);
      expect(() => NexusStoryHoursLifetime(49), throwsRangeError);
    });

    test('profile-permanent stories cannot carry expiresAt', () {
      expect(
        () => NexusStoryItem(
          id: 'invalid',
          ownerId: 'owner',
          media: storyItem().media,
          createdAt: storyTestNow,
          expiresAt: storyTestNow.add(const Duration(hours: 24)),
          caption: null,
          privacy: storyPrivacy(),
          lifetime: const NexusStoryProfilePermanentLifetime(),
          isPinnedToProfile: true,
          isArchived: false,
          uploadState: const NexusStoryUploadState.published(),
          viewCount: 0,
          reactionCount: 0,
          viewerState: const NexusStoryItemViewerState(),
          version: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('NexusStoryGroupSorter', () {
    test('orders own, unseen, close friends, seen, then muted', () {
      final groups = <NexusStoryOwnerGroup>[
        storyGroup(ownerId: 'seen'),
        storyGroup(ownerId: 'muted', unseenCount: 1, muted: true),
        storyGroup(ownerId: 'close', closeFriend: true),
        storyGroup(ownerId: 'unseen', unseenCount: 1),
        storyGroup(ownerId: 'me', muted: true),
      ];

      final sorted = NexusStoryGroupSorter.sort(groups, currentUserId: 'me');

      expect(sorted.map((group) => group.owner.id), <String>[
        'me',
        'unseen',
        'close',
        'seen',
        'muted',
      ]);
    });

    test('uses latest date and owner id as deterministic tie breakers', () {
      final older = storyTestNow.subtract(const Duration(hours: 1));
      final sorted = NexusStoryGroupSorter.sort(<NexusStoryOwnerGroup>[
        storyGroup(ownerId: 'b', latest: older),
        storyGroup(ownerId: 'c', latest: storyTestNow),
        storyGroup(ownerId: 'a', latest: older),
      ], currentUserId: 'me');

      expect(sorted.map((group) => group.owner.id), <String>['c', 'a', 'b']);
    });
  });
}
