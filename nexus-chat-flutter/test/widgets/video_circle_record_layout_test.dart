import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/screens/chat_screen.dart';
import 'package:nexus_chat/screens/video_circle_record_screen.dart';

void main() {
  testWidgets('video circle recorder fits a compact iPhone viewport', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: VideoCircleRecordScreen()));
    await tester.pump();

    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.byIcon(Icons.videocam_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fiber_manual_record_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('video circle recorder fits a compact landscape viewport', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(568, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: VideoCircleRecordScreen()));
    await tester.pump();

    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.byIcon(Icons.videocam_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fiber_manual_record_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('inline recording preview and controls never overlap', () {
    for (final viewport in const [Size(390, 763), Size(568, 320)]) {
      final layout = calculateInlineVideoCircleRecordingLayout(viewport);

      expect(layout.previewRect.left, greaterThanOrEqualTo(0));
      expect(layout.previewRect.right, lessThanOrEqualTo(viewport.width));
      expect(layout.previewRect.top, greaterThanOrEqualTo(0));
      expect(layout.controlsRect.bottom, lessThanOrEqualTo(viewport.height));
      expect(layout.previewRect.bottom, lessThan(layout.controlsRect.top));
    }
  });

  test('unified recorder keeps its footer outside the camera preview', () {
    for (final viewport in const <Size>[
      Size(320, 548),
      Size(375, 647),
      Size(393, 759),
      Size(568, 299),
    ]) {
      final layout = calculateUnifiedVideoNoteRecorderLayout(viewport);

      expect(layout.previewRect.left, greaterThanOrEqualTo(0));
      expect(layout.previewRect.top, greaterThanOrEqualTo(0));
      expect(layout.previewRect.right, lessThanOrEqualTo(viewport.width));
      expect(layout.previewRect.bottom, lessThanOrEqualTo(viewport.height));
      expect(layout.footerRect.left, greaterThanOrEqualTo(0));
      expect(layout.footerRect.right, lessThanOrEqualTo(viewport.width));
      expect(layout.footerRect.bottom, lessThanOrEqualTo(viewport.height));
      expect(layout.previewRect.overlaps(layout.footerRect), isFalse);
      expect(layout.rightRailRect.overlaps(layout.footerRect), isFalse);
    }
  });

  test('unified recorder reserves a taller footer for Dynamic Type', () {
    const viewport = Size(320, 548);
    final regular = calculateUnifiedVideoNoteRecorderLayout(viewport);
    final accessible = calculateUnifiedVideoNoteRecorderLayout(
      viewport,
      textScale: 1.8,
    );

    expect(
      accessible.footerRect.height,
      greaterThan(regular.footerRect.height),
    );
    expect(accessible.previewRect.overlaps(accessible.footerRect), isFalse);
  });
}
