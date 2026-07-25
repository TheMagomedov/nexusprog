import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_library.dart';

import 'story_test_fixtures.dart';

void main() {
  testWidgets('profile stories use three columns and open exact item', (
    tester,
  ) async {
    final stories = List<NexusStoryItem>.generate(
      6,
      (index) => storyItem(id: 'grid-$index'),
    );
    NexusStoryItem? opened;
    int? openedIndex;
    await tester.pumpWidget(
      _host(
        NexusStoryProfileGrid(
          stories: stories,
          onOpen: (story, index) {
            opened = story;
            openedIndex = index;
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 30));

    final first = tester.getRect(
      find.byKey(const ValueKey<String>('profile-story-grid-0')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey<String>('profile-story-grid-1')),
    );
    final third = tester.getRect(
      find.byKey(const ValueKey<String>('profile-story-grid-2')),
    );
    expect(first.top, second.top);
    expect(second.top, third.top);
    expect(first.left, lessThan(second.left));
    expect(second.left, lessThan(third.left));

    await tester.tap(
      find.byKey(const ValueKey<String>('profile-story-grid-1')),
    );
    await tester.pump();
    expect(opened?.id, 'grid-1');
    expect(openedIndex, 1);
  });

  testWidgets('owner can reorder profile cells by long drag', (tester) async {
    final stories = List<NexusStoryItem>.generate(
      4,
      (index) => storyItem(id: 'reorder-$index'),
    );
    final moves = <(int, int)>[];
    await tester.pumpWidget(
      _host(
        NexusStoryProfileGrid(
          stories: stories,
          isOwner: true,
          onOpen: (_, _) {},
          onReorder: (oldIndex, newIndex) => moves.add((oldIndex, newIndex)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 30));

    final start = tester.getCenter(
      find.byKey(const ValueKey<String>('profile-story-reorder-0')),
    );
    final end = tester.getCenter(
      find.byKey(const ValueKey<String>('profile-story-reorder-1')),
    );
    final gesture = await tester.startGesture(start);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 30));
    await gesture.moveTo(end);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));

    expect(moves, <(int, int)>[(0, 1)]);
  });

  testWidgets('archive switches sections, searches and opens result', (
    tester,
  ) async {
    final current = storyItem(id: 'summer-current');
    final expired = storyItem(id: 'winter-expired');
    NexusStoryItem? opened;
    await tester.pumpWidget(
      _host(
        NexusStoryArchive(
          current: <NexusStoryItem>[current],
          expired: <NexusStoryItem>[expired],
          pinned: const <NexusStoryItem>[],
          drafts: const [],
          failedUploads: const [],
          onOpen: (story) => opened = story,
          onRepost: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 30));

    expect(
      find.byKey(const ValueKey<String>('archive-story-summer-current')),
      findsOneWidget,
    );
    await tester.tap(find.text('Истёкшие'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('archive-story-winter-expired')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('archive-story-winter-expired')),
    );
    await tester.pump();
    expect(opened?.id, 'winter-expired');

    await tester.enterText(
      find.byKey(const ValueKey<String>('story-archive-search')),
      'not present',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('archive-story-winter-expired')),
      findsNothing,
    );
  });
}

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: NexusGlassEnvironment(
      reduceTransparency: true,
      child: Scaffold(body: child),
    ),
  );
}
