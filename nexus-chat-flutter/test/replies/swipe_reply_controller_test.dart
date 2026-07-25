import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/replies/swipe_reply_controller.dart';
import 'package:nexus_chat/replies/swipe_reply_state.dart';

import 'test_reference_factory.dart';

void main() {
  test('remains direction-undecided for the initial 8–12 points', () {
    final controller = MessageReplyGestureCoordinator(haptic: () {});
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );

    controller.update(const Offset(-6, 2));

    expect(controller.state.phase, SwipeReplyPhase.determiningDirection);
    expect(controller.state.translation, const Offset(-6, 2));
    expect(controller.state.offset, 0);
  });

  test('LTR locks left movement, arms at threshold, and haptics once', () {
    var haptics = 0;
    final controller = SwipeReplyController(haptic: () => haptics++);
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );

    controller.update(const Offset(-11, 1));
    expect(controller.directionLock, ReplyDirectionLock.horizontalReply);
    controller.update(const Offset(-50, 0));
    controller.update(const Offset(-20, 0));

    expect(controller.state.phase, SwipeReplyPhase.armed);
    expect(haptics, 1);
    final result = controller.end(velocityX: 0);
    expect(result.committed, isTrue);
    expect(haptics, 1);
  });

  test('RTL mirrors reply direction to the right', () {
    final controller = SwipeReplyController(haptic: () {});
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.rtl,
    );
    controller.update(const Offset(58, 2));
    expect(controller.state.phase, SwipeReplyPhase.armed);
    expect(controller.end(velocityX: 0).committed, isTrue);
  });

  test('vertical movement over 1.15 ratio remains owned by scroll', () {
    var haptics = 0;
    final controller = SwipeReplyController(haptic: () => haptics++);
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );
    controller.update(const Offset(-9, 13));

    expect(controller.directionLock, ReplyDirectionLock.verticalScroll);
    expect(controller.state.phase, SwipeReplyPhase.cancelled);
    expect(controller.end(velocityX: -2000).committed, isFalse);
    expect(haptics, 0);
  });

  test('short distance cancels, but a deliberate fling can commit', () {
    final controller = SwipeReplyController(haptic: () {});
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );
    controller.update(const Offset(-20, 0));
    expect(controller.end(velocityX: 0).committed, isFalse);
    controller.reset();

    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );
    controller.update(const Offset(-28, 0));
    expect(controller.end(velocityX: -1000).committed, isTrue);
  });

  test('650 pt/s logical fling commits after a deliberate short drag', () {
    final controller = SwipeReplyController(haptic: () {});
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );
    controller.update(const Offset(-28, 0));

    expect(controller.end(velocityX: -700).committed, isTrue);
  });

  test('rubber band is monotonic and never exceeds 68 points', () {
    final controller = SwipeReplyController(haptic: () {});
    final values = <double>[
      0,
      14,
      32,
      55,
      120,
      10000,
    ].map(controller.visualOffsetFor).toList(growable: false);

    for (var index = 1; index < values.length; index++) {
      expect(values[index], greaterThanOrEqualTo(values[index - 1]));
    }
    expect(values[3], closeTo(55, 1));
    expect(values.last, 68);
  });

  test('opposite logical direction is rejected without haptic', () {
    var haptics = 0;
    final controller = SwipeReplyController(haptic: () => haptics++);
    controller.start(
      reference: testReference(),
      textDirection: TextDirection.ltr,
    );
    controller.update(const Offset(20, 1));

    expect(controller.directionLock, ReplyDirectionLock.rejected);
    expect(controller.end(velocityX: -1000).committed, isFalse);
    expect(haptics, 0);
  });

  test('only one bubble may track at a time', () {
    final controller = SwipeReplyController(haptic: () {});
    expect(
      controller.start(
        reference: testReference(messageId: 'one'),
        textDirection: TextDirection.ltr,
      ),
      isTrue,
    );
    expect(
      controller.start(
        reference: testReference(messageId: 'two'),
        textDirection: TextDirection.ltr,
      ),
      isFalse,
    );
  });

  test('2000 complete gestures stay within the interaction budget', () {
    final controller = MessageReplyGestureCoordinator(haptic: () {});
    final reference = testReference();
    final stopwatch = Stopwatch()..start();

    for (var index = 0; index < 2000; index++) {
      controller.start(reference: reference, textDirection: TextDirection.ltr);
      controller.update(const Offset(-60, 1));
      controller.end(velocityX: 0);
      controller.reset();
    }
    stopwatch.stop();

    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
  });
}
