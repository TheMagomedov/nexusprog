import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/replies/message_swipe_reply_gesture.dart';
import 'package:nexus_chat/replies/swipe_reply_controller.dart';

import 'test_reference_factory.dart';

void main() {
  test('gesture priority graph protects inner media controls', () {
    expect(messageGesturePriorityGraph, <MessageGesturePriority>[
      MessageGesturePriority.activeTextSelection,
      MessageGesturePriority.mediaZoom,
      MessageGesturePriority.albumPaging,
      MessageGesturePriority.waveformScrubbing,
      MessageGesturePriority.videoProgressScrubbing,
      MessageGesturePriority.listSwipeAction,
      MessageGesturePriority.swipeReply,
      MessageGesturePriority.verticalChatScroll,
    ]);
  });

  testWidgets('left swipe commits reply in LTR', (tester) async {
    final controller = SwipeReplyController(haptic: () {});
    var committed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 260,
            child: MessageSwipeReplyGesture(
              reference: testReference(),
              controller: controller,
              onReply: (_, rect) {
                committed = true;
                expect(rect, isNot(Rect.zero));
              },
              child: const SizedBox(
                height: 64,
                child: ColoredBox(color: Colors.blue),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byType(MessageSwipeReplyGesture),
      const Offset(-90, 0),
    );
    await tester.pumpAndSettle();
    expect(committed, isTrue);
  });

  testWidgets('vertical scroll-shaped gesture does not reply', (tester) async {
    final controller = SwipeReplyController(haptic: () {});
    var committed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MessageSwipeReplyGesture(
          reference: testReference(),
          controller: controller,
          onReply: (_, _) => committed = true,
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.drag(
      find.byType(MessageSwipeReplyGesture),
      const Offset(-12, 100),
    );
    await tester.pumpAndSettle();
    expect(committed, isFalse);
  });

  testWidgets('waveform interactive zone owns the touch', (tester) async {
    final controller = SwipeReplyController(haptic: () {});
    var committed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MessageSwipeReplyGesture(
          reference: testReference(),
          controller: controller,
          priorityResolver: (_) => ReplyGesturePriorityOwner.waveform,
          onReply: (_, _) => committed = true,
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.drag(
      find.byType(MessageSwipeReplyGesture),
      const Offset(-100, 0),
    );
    await tester.pumpAndSettle();
    expect(committed, isFalse);
    expect(controller.hasActiveGesture, isFalse);
  });

  testWidgets('RTL commits on right swipe', (tester) async {
    final controller = SwipeReplyController(haptic: () {});
    var committed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MessageSwipeReplyGesture(
            reference: testReference(),
            controller: controller,
            onReply: (_, _) => committed = true,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.drag(
      find.byType(MessageSwipeReplyGesture),
      const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    expect(committed, isTrue);
  });
}
