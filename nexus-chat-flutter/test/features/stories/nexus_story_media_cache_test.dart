import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/application/nexus_story_media_cache.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';

import 'story_test_fixtures.dart';

void main() {
  test('evicts the least recently used entry under count pressure', () {
    final evicted = <String>[];
    final cache = NexusStoryMediaCache<String>(
      maximumEntryCount: 2,
      maximumCostBytes: 100,
      onEvict: (key, value, reason) => evicted.add('${key.resourceId}:$reason'),
    );
    final first = storyItem(id: 'first');
    final second = storyItem(id: 'second');
    final third = storyItem(id: 'third');
    final firstKey = NexusStoryCacheKey(storyId: 'first', resourceId: 'thumb');
    final secondKey = NexusStoryCacheKey(
      storyId: 'second',
      resourceId: 'thumb',
    );

    cache.put(key: firstKey, story: first, value: 'first', costBytes: 10);
    cache.put(key: secondKey, story: second, value: 'second', costBytes: 10);
    expect(cache.get(firstKey), 'first'); // first is now most recently used.
    cache.put(
      key: NexusStoryCacheKey(storyId: 'third', resourceId: 'thumb'),
      story: third,
      value: 'third',
      costBytes: 10,
    );

    expect(cache.contains(firstKey), isTrue);
    expect(cache.contains(secondKey), isFalse);
    expect(evicted.single, 'thumb:${NexusStoryCacheEvictionReason.capacity}');
  });

  test(
    'restricted stories are memory-only while public stories may persist',
    () {
      final cache = NexusStoryMediaCache<String>(
        maximumEntryCount: 4,
        maximumCostBytes: 100,
      );
      final restricted = storyItem(id: 'private');
      final public = storyItem(
        id: 'public',
        privacy: storyPrivacy(audience: NexusStoryAudience.everyone),
      );
      final restrictedKey = NexusStoryCacheKey(
        storyId: restricted.id,
        resourceId: 'media',
      );
      final publicKey = NexusStoryCacheKey(
        storyId: public.id,
        resourceId: 'media',
      );

      cache.put(
        key: restrictedKey,
        story: restricted,
        value: 'private',
        costBytes: 10,
      );
      cache.put(key: publicKey, story: public, value: 'public', costBytes: 10);

      expect(cache.persistentStorageAllowedForKey(restrictedKey), isFalse);
      expect(cache.persistentStorageAllowedForKey(publicKey), isTrue);
    },
  );

  test(
    'access revocation cancels downloads and removes all story resources',
    () {
      var cancellations = 0;
      final cache = NexusStoryMediaCache<String>(
        maximumEntryCount: 4,
        maximumCostBytes: 100,
      );
      final story = storyItem(id: 'revoked');
      cache.put(
        key: NexusStoryCacheKey(storyId: story.id, resourceId: 'thumb'),
        story: story,
        value: 'thumb',
        costBytes: 10,
      );
      cache.put(
        key: NexusStoryCacheKey(storyId: story.id, resourceId: 'media'),
        story: story,
        value: 'media',
        costBytes: 20,
      );
      cache.registerDownload(
        storyId: story.id,
        cancel: () => cancellations += 1,
      );

      cache.invalidateAccess(story.id);

      expect(cancellations, 1);
      expect(cache.length, 0);
      expect(cache.totalCostBytes, 0);
    },
  );

  test(
    'expired entries are never returned and memory pressure clears cache',
    () {
      final cache = NexusStoryMediaCache<String>(
        maximumEntryCount: 4,
        maximumCostBytes: 100,
      );
      final story = storyItem(
        id: 'expired',
        createdAt: storyTestNow.subtract(const Duration(hours: 24)),
        expiresAt: storyTestNow,
      );
      final key = NexusStoryCacheKey(storyId: story.id, resourceId: 'media');
      cache.put(key: key, story: story, value: 'expired', costBytes: 10);

      expect(cache.get(key, serverNow: storyTestNow), isNull);

      final active = storyItem(id: 'active');
      cache.put(
        key: NexusStoryCacheKey(storyId: active.id, resourceId: 'media'),
        story: active,
        value: 'active',
        costBytes: 10,
      );
      cache.handleMemoryPressure();
      expect(cache.length, 0);
    },
  );
}
