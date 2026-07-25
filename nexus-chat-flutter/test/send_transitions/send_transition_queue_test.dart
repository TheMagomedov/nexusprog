import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/send_transitions/send_transitions.dart';

void main() {
  test('runs at most three flights and drains remaining sends', () async {
    final queue = SendTransitionQueue(startInterval: Duration.zero);
    addTearDown(queue.dispose);
    final gates = List<Completer<int>>.generate(5, (_) => Completer<int>());
    final started = <int>[];

    final futures = [
      for (var index = 0; index < gates.length; index++)
        queue.schedule<int>('message-$index', () {
          started.add(index);
          return gates[index].future;
        }),
    ];
    for (var turn = 0; turn < 4; turn++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(queue.activeCount, 3);
    expect(queue.pendingCount, 2);
    expect(started, [0, 1, 2]);

    gates[0].complete(0);
    for (var turn = 0; turn < 3; turn++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(queue.activeCount, 3);
    expect(started, [0, 1, 2, 3]);

    for (var index = 1; index < gates.length; index++) {
      gates[index].complete(index);
    }
    expect(await Future.wait(futures), [0, 1, 2, 3, 4]);
    expect(queue.activeCount, 0);
    expect(queue.pendingCount, 0);
  });

  test('cancels a pending flight without starting it', () async {
    final queue = SendTransitionQueue(
      maximumConcurrent: 1,
      startInterval: Duration.zero,
    );
    addTearDown(queue.dispose);
    final gate = Completer<void>();
    final first = queue.schedule<void>('first', () => gate.future);
    var secondStarted = false;
    final second = queue.schedule<void>('second', () async {
      secondStarted = true;
    });
    final secondExpectation = expectLater(
      second,
      throwsA(isA<SendTransitionQueueCancelled>()),
    );
    await Future<void>.delayed(Duration.zero);

    expect(queue.cancelPending('second'), isTrue);
    gate.complete();
    await first;
    await secondExpectation;
    expect(secondStarted, isFalse);
  });

  test('rejects duplicate stable client message ids', () async {
    final queue = SendTransitionQueue(startInterval: Duration.zero);
    addTearDown(queue.dispose);
    final gate = Completer<void>();
    final first = queue.schedule<void>('same-id', () => gate.future);

    await expectLater(
      queue.schedule<void>('same-id', () async {}),
      throwsStateError,
    );
    gate.complete();
    await first;
  });
}
