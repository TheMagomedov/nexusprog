import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/chat_scroll_coordinator.dart';

class _Viewport implements NexusScrollViewport {
  @override
  bool hasClients = true;
  @override
  double pixels = 300;
  @override
  double minScrollExtent = 0;
  @override
  double maxScrollExtent = 1200;

  @override
  Future<void> animateTo(
    double offset, {
    required Duration duration,
    required Curve curve,
  }) async {
    pixels = offset;
  }

  @override
  void jumpTo(double offset) => pixels = offset;
}

void main() {
  test('rail extent reflow preserves logical chat position', () {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);

    coordinator.updateInset('story-rail', 108);
    expect(viewport.pixels, 408);

    coordinator.updateInset('story-rail', 48);
    expect(viewport.pixels, 348);
  });

  test('message height delta keeps the leading visible anchor fixed', () {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    final snapshot = coordinator.captureLayout(const [
      ChatViewportAnchor(id: 'm42', viewportOffset: 18),
    ]);

    final restored = coordinator.restoreLayoutNow(
      snapshot,
      resolveViewportOffset: (id) => id == 'm42' ? 74 : null,
    );

    expect(restored, isTrue);
    expect(viewport.pixels, 356);
  });

  test('removed ephemeral anchor falls through to the next message', () {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    final snapshot = coordinator.captureLayout(const [
      ChatViewportAnchor(id: 'ephemeral', viewportOffset: -12),
      ChatViewportAnchor(id: 'survivor', viewportOffset: 96),
    ]);

    coordinator.restoreLayoutNow(
      snapshot,
      resolveViewportOffset: (id) => id == 'survivor' ? 34 : null,
    );

    expect(viewport.pixels, 238);
  });

  test('reader pinned to end stays pinned after a summary insertion', () {
    final viewport = _Viewport()
      ..pixels = 1188
      ..maxScrollExtent = 1200;
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    final snapshot = coordinator.captureLayout(const [
      ChatViewportAnchor(id: 'last', viewportOffset: 520),
    ]);
    viewport.maxScrollExtent = 1264;

    coordinator.restoreLayoutNow(snapshot, resolveViewportOffset: (_) => 520);

    expect(viewport.pixels, 1264);
  });

  test('independent scroll is never overridden by layout compensation', () {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    final snapshot = coordinator.captureLayout(const [
      ChatViewportAnchor(id: 'm1', viewportOffset: 20),
    ]);
    viewport.pixels = 325;

    final restored = coordinator.restoreLayoutNow(
      snapshot,
      resolveViewportOffset: (_) => 48,
    );

    expect(restored, isFalse);
    expect(viewport.pixels, 325);
  });

  test('extent delta is a bounded fallback when all anchors disappear', () {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    final snapshot = coordinator.captureLayout(const [
      ChatViewportAnchor(id: 'only-visible-message', viewportOffset: 20),
    ]);
    viewport.maxScrollExtent = 1120;

    coordinator.restoreLayoutNow(snapshot, resolveViewportOffset: (_) => null);

    expect(viewport.pixels, 220);
  });

  testWidgets('same-frame layout mutations compensate only once', (
    tester,
  ) async {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    var offset = 20.0;
    var mutations = 0;

    final first = coordinator.preserveLayout(
      captureAnchors: () => [
        ChatViewportAnchor(id: 'm1', viewportOffset: offset),
      ],
      resolveViewportOffset: (_) => offset,
      mutate: () {
        mutations++;
        offset += 10;
      },
    );
    final second = coordinator.preserveLayout(
      captureAnchors: () => [
        ChatViewportAnchor(id: 'm1', viewportOffset: offset - 10),
      ],
      resolveViewportOffset: (_) => offset,
      mutate: () {
        mutations++;
        offset += 20;
      },
    );
    await tester.pump();
    final results = await Future.wait([first, second]);

    expect(mutations, 2);
    expect(results, [isFalse, isTrue]);
    expect(viewport.pixels, 330);
  });

  testWidgets('reply jump prevents rail collapse until completion', (
    tester,
  ) async {
    final viewport = _Viewport();
    final coordinator = ChatScrollCoordinator(viewport: viewport);
    final stages = <String>[];
    var collapseWasBlocked = false;

    final future = coordinator.runReplyJump<String>(
      messageId: 'm1',
      loadContext: () async {
        stages.add('load');
        collapseWasBlocked = !coordinator.storyRailCollapseAllowed;
        return 'context';
      },
      scrollToContext: (_) async => stages.add('scroll'),
      highlight: (_) async => stages.add('highlight'),
    );
    await tester.pump();
    await tester.pump();
    await future;

    expect(stages, ['load', 'scroll', 'highlight']);
    expect(collapseWasBlocked, isTrue);
    expect(coordinator.storyRailCollapseAllowed, isTrue);
    expect(coordinator.snapshot.targetMessageId, isNull);
  });
}
