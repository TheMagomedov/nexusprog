import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/group_read_receipts.dart';

void main() {
  const active = VisibleReadEnvironment(
    isAppResumed: true,
    isRouteVisible: true,
    isOverlayClear: true,
  );

  ReadViewportFrame frame(
    List<ReadViewportItem> items, {
    double delta = 0,
    bool scrolling = false,
  }) {
    return ReadViewportFrame(
      items: items,
      viewportTop: 0,
      viewportBottom: 600,
      safeBoundaryInset: 24,
      userScrollDelta: delta,
      isUserScrolling: scrolling,
    );
  }

  test('model prefetch cannot create a read advancement', () async {
    final calls = <int>[];
    final tracker = VisibleReadUpToTracker(
      dwellDuration: const Duration(milliseconds: 15),
      onAdvance: (sequence, _) async => calls.add(sequence),
    );
    tracker.updateEnvironment(active);

    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, isEmpty);
    tracker.dispose();
  });

  test('safe-boundary item advances only after dwell', () async {
    final calls = <int>[];
    final tracker = VisibleReadUpToTracker(
      dwellDuration: const Duration(milliseconds: 20),
      onAdvance: (sequence, _) async => calls.add(sequence),
    );
    tracker.updateEnvironment(active);
    tracker.updateViewport(
      frame(const <ReadViewportItem>[
        ReadViewportItem(sequence: 12, top: 480, bottom: 550),
      ]),
    );

    await Future<void>.delayed(const Duration(milliseconds: 8));
    expect(calls, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, <int>[12]);
    tracker.dispose();
  });

  test('background and blocking overlay cancel dwell', () async {
    final calls = <int>[];
    final tracker = VisibleReadUpToTracker(
      dwellDuration: const Duration(milliseconds: 20),
      onAdvance: (sequence, _) async => calls.add(sequence),
    );
    tracker.updateEnvironment(active);
    final visible = frame(const <ReadViewportItem>[
      ReadViewportItem(sequence: 7, top: 100, bottom: 180),
    ]);
    tracker.updateViewport(visible);
    await Future<void>.delayed(const Duration(milliseconds: 6));
    tracker.updateEnvironment(
      const VisibleReadEnvironment(
        isAppResumed: false,
        isRouteVisible: true,
        isOverlayClear: true,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, isEmpty);

    tracker.updateEnvironment(active);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, <int>[7]);

    tracker.updateViewport(
      frame(const <ReadViewportItem>[
        ReadViewportItem(sequence: 8, top: 100, bottom: 180),
      ]),
    );
    tracker.updateEnvironment(
      const VisibleReadEnvironment(
        isAppResumed: true,
        isRouteVisible: true,
        isOverlayClear: false,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, <int>[7]);
    tracker.dispose();
  });

  test('fast scroll-through advances the passed message immediately', () async {
    final calls = <int>[];
    final tracker = VisibleReadUpToTracker(
      dwellDuration: const Duration(seconds: 2),
      fastScrollThreshold: 80,
      onAdvance: (sequence, _) async => calls.add(sequence),
    );
    tracker.updateEnvironment(active);
    tracker.updateViewport(
      frame(const <ReadViewportItem>[
        ReadViewportItem(sequence: 20, top: 200, bottom: 280),
      ]),
    );
    tracker.updateViewport(
      frame(
        const <ReadViewportItem>[
          ReadViewportItem(sequence: 21, top: 120, bottom: 200),
        ],
        delta: 120,
        scrolling: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(calls, <int>[20]);
    tracker.dispose();
  });

  test('fast reverse scroll into history never advances read cursor', () async {
    final calls = <int>[];
    final tracker = VisibleReadUpToTracker(
      dwellDuration: const Duration(seconds: 2),
      fastScrollThreshold: 80,
      onAdvance: (sequence, _) async => calls.add(sequence),
    );
    tracker.updateEnvironment(active);
    tracker.updateViewport(
      frame(const <ReadViewportItem>[
        ReadViewportItem(sequence: 40, top: 180, bottom: 260),
      ]),
    );
    tracker.updateViewport(
      frame(
        const <ReadViewportItem>[
          ReadViewportItem(sequence: 39, top: 120, bottom: 200),
        ],
        delta: -140,
        scrolling: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(calls, isEmpty);
    tracker.dispose();
  });

  test('item below safe boundary does not read', () async {
    final calls = <int>[];
    final tracker = VisibleReadUpToTracker(
      dwellDuration: const Duration(milliseconds: 10),
      onAdvance: (sequence, _) async => calls.add(sequence),
    );
    tracker.updateEnvironment(active);
    tracker.updateViewport(
      frame(const <ReadViewportItem>[
        ReadViewportItem(sequence: 30, top: 540, bottom: 590),
      ]),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(calls, isEmpty);
    tracker.dispose();
  });
}
