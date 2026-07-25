import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/nexus_system/geometry_registry.dart';

void main() {
  test('stale owner cannot remove a replacement geometry', () {
    final registry = NexusGeometryRegistry();
    final oldOwner = Object();
    final newOwner = Object();
    const frame = Rect.fromLTWH(10, 20, 40, 40);
    const replacement = Rect.fromLTWH(20, 30, 50, 50);

    registry.update(
      kind: NexusGeometryKind.storyAvatar,
      id: 'user-1',
      frame: frame,
      owner: oldOwner,
    );
    registry.update(
      kind: NexusGeometryKind.storyAvatar,
      id: 'user-1',
      frame: replacement,
      owner: newOwner,
    );
    registry.remove(NexusGeometryKind.storyAvatar, 'user-1', owner: oldOwner);

    expect(
      registry.frame(NexusGeometryKind.storyAvatar, 'user-1'),
      replacement,
    );
  });

  testWidgets('reporter registers and removes visible geometry', (
    tester,
  ) async {
    final registry = NexusGeometryRegistry();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: NexusGeometryReporter(
            registry: registry,
            kind: NexusGeometryKind.composer,
            id: 'main',
            child: const SizedBox(width: 120, height: 44),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      registry.frame(NexusGeometryKind.composer, 'main')?.size,
      const Size(120, 44),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    expect(registry.count, 0);
  });

  testWidgets('reporter re-registers a new key when frame is unchanged', (
    tester,
  ) async {
    final registry = NexusGeometryRegistry();
    var id = 'first';
    late StateSetter update;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return Align(
              alignment: Alignment.topLeft,
              child: NexusGeometryReporter(
                registry: registry,
                kind: NexusGeometryKind.messageBubble,
                id: id,
                child: const SizedBox(width: 100, height: 40),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();

    update(() => id = 'second');
    await tester.pump();
    await tester.pump();

    expect(registry.frame(NexusGeometryKind.messageBubble, 'first'), isNull);
    expect(
      registry.frame(NexusGeometryKind.messageBubble, 'second')?.size,
      const Size(100, 40),
    );
  });

  testWidgets('reporter follows paint-only ancestor movement', (tester) async {
    final registry = NexusGeometryRegistry();
    final offset = ValueNotifier<Offset>(Offset.zero);
    addTearDown(offset.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<Offset>(
          valueListenable: offset,
          child: NexusGeometryReporter(
            registry: registry,
            kind: NexusGeometryKind.replyPanel,
            id: 'reply',
            child: const SizedBox(width: 120, height: 52),
          ),
          builder: (context, value, child) => Align(
            alignment: Alignment.topLeft,
            child: Transform.translate(offset: value, child: child),
          ),
        ),
      ),
    );
    await tester.pump();
    final before = registry.frame(NexusGeometryKind.replyPanel, 'reply');

    offset.value = const Offset(36, 80);
    await tester.pump();
    await tester.pump();
    final after = registry.frame(NexusGeometryKind.replyPanel, 'reply');

    expect(before, isNotNull);
    expect(after?.topLeft, before!.topLeft + const Offset(36, 80));
  });
}
