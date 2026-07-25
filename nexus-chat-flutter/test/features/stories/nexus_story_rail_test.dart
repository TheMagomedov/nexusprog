import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_states.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_rail.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_ring.dart';

void main() {
  final now = DateTime.utc(2026, 7, 14, 8);
  final current = NexusStoryOwnerSummary(id: 'me', displayName: 'Моя');
  final peer = NexusStoryOwnerSummary(id: 'peer', displayName: 'Peer');

  NexusStoryItem story({
    required String id,
    required String ownerId,
    bool viewed = false,
    NexusStoryUploadState uploadState = const NexusStoryUploadState.published(),
  }) {
    final uri = Uri.parse('https://cdn.nexus.test/$id.jpg');
    return NexusStoryItem(
      id: id,
      ownerId: ownerId,
      media: NexusStoryPhoto(
        remoteUri: uri,
        previewUri: uri,
        thumbnailUri: uri,
        width: 100,
        height: 160,
      ),
      createdAt: now,
      expiresAt: now.add(const Duration(hours: 24)),
      caption: null,
      privacy: NexusStoryPrivacyRule(audience: NexusStoryAudience.contacts),
      lifetime: NexusStoryHoursLifetime(24),
      isPinnedToProfile: false,
      isArchived: false,
      uploadState: uploadState,
      viewCount: 0,
      reactionCount: 0,
      viewerState: NexusStoryItemViewerState(hasViewed: viewed),
      version: 1,
    );
  }

  NexusStoryOwnerGroup group(
    NexusStoryOwnerSummary owner,
    List<NexusStoryItem> stories,
  ) {
    return NexusStoryOwnerGroup(
      owner: owner,
      stories: stories,
      unseenCount: stories.where((item) => !item.viewerState.hasViewed).length,
      latestStoryDate: now,
      isMuted: false,
    );
  }

  Widget rail({
    required NexusStoryRailController controller,
    required List<NexusStoryOwnerGroup> groups,
    ValueChanged<NexusStoryOwnerGroup>? onOpen,
  }) {
    return MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: NexusStoryRail(
            currentUser: current,
            groups: groups,
            controller: controller,
            onOpenStory: onOpen ?? (_) {},
            onCreateStory: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('compact avatars expand into a labelled horizontal rail', (
    tester,
  ) async {
    final controller = NexusStoryRailController();
    addTearDown(controller.dispose);
    NexusStoryOwnerGroup? opened;
    final peerGroup = group(peer, <NexusStoryItem>[
      story(id: 'peer-1', ownerId: peer.id),
    ]);
    await tester.pumpWidget(
      rail(
        controller: controller,
        groups: <NexusStoryOwnerGroup>[peerGroup],
        onOpen: (value) => opened = value,
      ),
    );

    expect(tester.getSize(find.byType(NexusStoryRail)).height, 52);
    expect(find.text('Истории'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('nexus-story-rail-gesture')),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(NexusStoryRail)).height, 108);
    expect(find.text('Peer'), findsOneWidget);
    await tester.tap(find.text('Peer'));
    expect(opened, same(peerGroup));
  });

  testWidgets('publishing an own story automatically expands the rail', (
    tester,
  ) async {
    final controller = NexusStoryRailController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      rail(controller: controller, groups: const <NexusStoryOwnerGroup>[]),
    );

    await tester.pumpWidget(
      rail(
        controller: controller,
        groups: <NexusStoryOwnerGroup>[
          group(current, <NexusStoryItem>[
            story(id: 'mine', ownerId: current.id),
          ]),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.state.phase, NexusStoryRailPhase.expanded);
  });

  testWidgets('navigation cluster hands its geometry to the expanded rail', (
    tester,
  ) async {
    final controller = NexusStoryRailController();
    addTearDown(controller.dispose);
    final peerGroup = group(peer, <NexusStoryItem>[
      story(id: 'peer-header', ownerId: peer.id),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          appBar: AppBar(
            title: NexusStoryHeaderCluster(
              currentUser: current,
              groups: <NexusStoryOwnerGroup>[peerGroup],
              controller: controller,
              onExpand: controller.expand,
            ),
          ),
          body: NexusStoryRail(
            currentUser: current,
            groups: <NexusStoryOwnerGroup>[peerGroup],
            controller: controller,
            compactExtent: 0,
            onOpenStory: (_) {},
            onCreateStory: () {},
          ),
        ),
      ),
    );

    final cluster = find.byKey(
      const ValueKey<String>('nexus-story-header-cluster'),
    );
    expect(tester.getSize(cluster).height, 44);
    expect(tester.getSize(cluster).width, greaterThan(36));
    expect(tester.getSize(find.byType(NexusStoryRail)).height, 0);

    await tester.tap(cluster);
    await tester.pumpAndSettle();

    expect(controller.state.phase, NexusStoryRailPhase.expanded);
    expect(tester.getSize(cluster).width, 0);
    expect(tester.getSize(find.byType(NexusStoryRail)).height, 108);
  });

  testWidgets('scroll intent collapses an expanded rail', (tester) async {
    final controller = NexusStoryRailController(initiallyExpanded: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      rail(controller: controller, groups: const <NexusStoryOwnerGroup>[]),
    );

    controller.handleChatScroll(delta: 12, atTop: false);
    await tester.pumpAndSettle();

    expect(controller.state.phase, NexusStoryRailPhase.compact);
  });

  testWidgets('ring supports fifty segments and failure accessibility', (
    tester,
  ) async {
    final stories = List<NexusStoryItem>.generate(
      50,
      (index) =>
          story(id: 'segment-$index', ownerId: peer.id, viewed: index.isEven),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NexusStoryRing(
          stories: stories,
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomPaint), findsWidgets);

    await tester.pumpWidget(
      MaterialApp(
        home: NexusStoryRing(
          stories: <NexusStoryItem>[
            story(
              id: 'failed',
              ownerId: peer.id,
              uploadState: const NexusStoryUploadState.failed(
                errorCode: 'network',
                retryable: true,
              ),
            ),
          ],
          onRetry: () {},
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    final semantics = tester.getSemantics(find.byType(NexusStoryRing));
    expect(semantics.label, contains('не удалась'));
  });

  testWidgets('compact failed ring keeps retry badge proportional', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: NexusStoryRing(
            size: 28,
            stories: <NexusStoryItem>[
              story(
                id: 'compact-failed',
                ownerId: current.id,
                uploadState: const NexusStoryUploadState.failed(
                  errorCode: 'network',
                  retryable: true,
                ),
              ),
            ],
            showOwnPlus: true,
            onRetry: () {},
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byIcon(Icons.refresh_rounded)).width, 12);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
