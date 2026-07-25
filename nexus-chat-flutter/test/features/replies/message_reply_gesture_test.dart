import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/presentation/message_reply_gesture.dart';

void main() {
  testWidgets('vertical movement locks to scroll and never commits reply', (
    tester,
  ) async {
    var replies = 0;
    var haptics = 0;
    final offsets = <double>[];
    await tester.pumpWidget(
      _host(
        MessageReplyGesture(
          onReply: () => replies++,
          onThresholdHaptic: () => haptics++,
          onOffsetChanged: offsets.add,
          child: const ColoredBox(color: Colors.blue),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MessageReplyGesture)),
    );
    await gesture.moveBy(const Offset(4, 28));
    await gesture.moveBy(const Offset(9, 45));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(replies, 0);
    expect(haptics, 0);
    expect(offsets.where((offset) => offset > 0.01), isEmpty);
  });

  testWidgets('horizontal movement clamps, haptics once, and commits', (
    tester,
  ) async {
    var replies = 0;
    var haptics = 0;
    final offsets = <double>[];
    await tester.pumpWidget(
      _host(
        MessageReplyGesture(
          maxOffset: 60,
          threshold: 50,
          onReply: () => replies++,
          onThresholdHaptic: () => haptics++,
          onOffsetChanged: offsets.add,
          child: const ColoredBox(color: Colors.blue),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MessageReplyGesture)),
    );
    await gesture.moveBy(const Offset(30, 1));
    await tester.pump();
    await gesture.moveBy(const Offset(70, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-8, 0));
    await gesture.moveBy(const Offset(8, 0));
    await gesture.up();

    expect(offsets, contains(closeTo(60, 0.01)));
    expect(offsets.every((offset) => offset <= 60.01), isTrue);
    expect(haptics, 1);
    expect(replies, 1);
    await tester.pumpAndSettle();
    expect(offsets.last, closeTo(0, 0.01));
  });

  testWidgets('wrong direction does not reveal or commit', (tester) async {
    var replies = 0;
    final offsets = <double>[];
    await tester.pumpWidget(
      _host(
        MessageReplyGesture(
          onReply: () => replies++,
          onOffsetChanged: offsets.add,
          child: const ColoredBox(color: Colors.blue),
        ),
      ),
    );

    await tester.drag(find.byType(MessageReplyGesture), const Offset(-90, 2));
    await tester.pumpAndSettle();

    expect(replies, 0);
    expect(offsets.where((offset) => offset > 0.01), isEmpty);
  });
}

Widget _host(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 240, height: 72, child: child)),
    ),
  );
}
