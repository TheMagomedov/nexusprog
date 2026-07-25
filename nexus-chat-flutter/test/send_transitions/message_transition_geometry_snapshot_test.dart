import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/send_transitions/send_transitions.dart';

void main() {
  testWidgets('source hiding preserves its exact layout allocation', (
    tester,
  ) async {
    final registry = MessageSourceGeometryRegistry();
    addTearDown(registry.dispose);
    final owner = Object();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTransitionSource(
            sourceId: 'composer-text',
            registry: registry,
            child: const SizedBox(
              key: ValueKey('source-content'),
              width: 180,
              height: 48,
            ),
          ),
        ),
      ),
    );
    final before = tester.getRect(find.byKey(const ValueKey('source-content')));

    registry.setHidden('composer-text', owner: owner, hidden: true);
    await tester.pump();
    final after = tester.getRect(find.byKey(const ValueKey('source-content')));

    expect(after, before);
    expect(registry.isHidden('composer-text'), isTrue);
    registry.setHidden('composer-text', owner: owner, hidden: false);
    await tester.pump();
    expect(registry.isHidden('composer-text'), isFalse);
  });

  testWidgets('destination reserves final geometry then becomes interactive', (
    tester,
  ) async {
    final registry = MessageDestinationGeometryRegistry();
    addTearDown(registry.dispose);
    registry.reserve('client-1');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: MessageTransitionDestination(
              clientMessageId: 'client-1',
              registry: registry,
              child: const SizedBox(
                key: ValueKey('destination-bubble'),
                width: 160,
                height: 72,
              ),
            ),
          ),
        ),
      ),
    );
    final size = tester.getSize(
      find.byKey(const ValueKey('destination-bubble')),
    );

    expect(size, const Size(160, 72));
    expect(registry.presentationFor('client-1').opacity, 0);
    expect(registry.presentationFor('client-1').interactive, isFalse);

    registry.setRevealProgress('client-1', 0.5);
    await tester.pump();
    expect(registry.presentationFor('client-1').opacity, 0.5);
    expect(registry.presentationFor('client-1').interactive, isFalse);

    registry.reveal('client-1');
    await tester.pump();
    expect(
      registry.presentationFor('client-1'),
      const MessageDestinationPresentation.visible(),
    );
  });

  testWidgets('repaint-boundary provider captures once and releases pixels', (
    tester,
  ) async {
    final registry = MessageSourceGeometryRegistry();
    final provider = RepaintBoundaryMessageTransitionSnapshotProvider();
    addTearDown(registry.dispose);
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTransitionSource(
            sourceId: 'snapshot-source',
            registry: registry,
            child: const ColoredBox(
              color: Colors.blue,
              child: SizedBox(width: 40, height: 30),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final first = await provider.capture(
      captureId: 'client-snapshot',
      sourceId: 'snapshot-source',
      sourceRegistry: registry,
      devicePixelRatio: 2,
    );
    final second = await provider.capture(
      captureId: 'client-snapshot',
      sourceId: 'snapshot-source',
      sourceRegistry: registry,
      devicePixelRatio: 2,
    );

    expect(first, isNotNull);
    expect(identical(first, second), isTrue);
    expect(first!.logicalSize, const Size(40, 30));
    provider.release('client-snapshot');
    expect(first.isDisposed, isTrue);
    expect(
      await provider.capture(
        captureId: 'client-snapshot',
        sourceId: 'snapshot-source',
        sourceRegistry: registry,
        devicePixelRatio: 2,
      ),
      isNull,
    );
  });

  testWidgets('release during in-flight capture cannot resurrect pixels', (
    tester,
  ) async {
    final registry = MessageSourceGeometryRegistry();
    final provider = RepaintBoundaryMessageTransitionSnapshotProvider();
    addTearDown(registry.dispose);
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTransitionSource(
            sourceId: 'in-flight-source',
            registry: registry,
            child: const ColoredBox(
              color: Colors.red,
              child: SizedBox(width: 40, height: 30),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final capture = provider.capture(
      captureId: 'in-flight-id',
      sourceId: 'in-flight-source',
      sourceRegistry: registry,
      devicePixelRatio: 2,
    );
    provider.release('in-flight-id');

    expect(await capture, isNull);
    expect(
      await provider.capture(
        captureId: 'in-flight-id',
        sourceId: 'in-flight-source',
        sourceRegistry: registry,
        devicePixelRatio: 2,
      ),
      isNull,
    );
  });

  testWidgets('released-id tombstones are bounded', (tester) async {
    final registry = MessageSourceGeometryRegistry();
    final provider = RepaintBoundaryMessageTransitionSnapshotProvider(
      maximumReleasedCaptureIds: 2,
    );
    addTearDown(registry.dispose);
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageTransitionSource(
            sourceId: 'bounded-source',
            registry: registry,
            child: const ColoredBox(
              color: Colors.green,
              child: SizedBox(width: 40, height: 30),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    for (final id in <String>['released-1', 'released-2', 'released-3']) {
      expect(
        await provider.capture(
          captureId: id,
          sourceId: 'bounded-source',
          sourceRegistry: registry,
          devicePixelRatio: 1,
        ),
        isNotNull,
      );
      provider.release(id);
    }

    // The most recent ids remain replay-protected while the oldest bounded
    // tombstone can be reused without unbounded bookkeeping growth.
    expect(
      await provider.capture(
        captureId: 'released-2',
        sourceId: 'bounded-source',
        sourceRegistry: registry,
        devicePixelRatio: 1,
      ),
      isNull,
    );
    final evicted = await provider.capture(
      captureId: 'released-1',
      sourceId: 'bounded-source',
      sourceRegistry: registry,
      devicePixelRatio: 1,
    );
    expect(evicted, isNotNull);
    provider.release('released-1');
  });
}
