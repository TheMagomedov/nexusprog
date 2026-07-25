import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/video_circle.dart';

void main() {
  testWidgets('keeps the legacy API and clamps an oversized circle', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: VideoCircle(size: 900, durationSeconds: 8)),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byType(VideoCircle)), const Size(240, 240));
    expect(find.bySemanticsLabel('Loading video message'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('supports one-view metadata and visibility callbacks', (
    tester,
  ) async {
    final visibility = <bool>[];
    var consumedCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VideoCircle(
            messageId: 'video-42',
            viewOnce: true,
            time: '12:40',
            status: '✓✓',
            onViewOnceConsumed: () => consumedCalls++,
            onVisibilityChanged: visibility.add,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(visibility, contains(true));
    expect(consumedCalls, 0);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(visibility.last, isFalse);
  });

  testWidgets('shrinks safely on a very narrow viewport', (tester) async {
    await tester.binding.setSurfaceSize(const Size(180, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(size: Size(180, 420)),
            child: Center(child: VideoCircle(size: 220)),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byType(VideoCircle)), const Size(156, 156));
    expect(tester.takeException(), isNull);
  });
}
