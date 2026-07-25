import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';

void main() {
  testWidgets('rapid liquid selection reuses one blob and settles cleanly', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(
              child: SizedBox(
                width: 380,
                child: NexusGlassSegmentedControl(
                  segments: const [
                    NexusGlassSegment(label: 'Галерея'),
                    NexusGlassSegment(label: 'Файл'),
                    NexusGlassSegment(label: 'Место'),
                    NexusGlassSegment(label: 'Опрос'),
                    NexusGlassSegment(label: 'Список'),
                    NexusGlassSegment(label: 'Контакт'),
                  ],
                  selectedIndex: selected,
                  onChanged: (value) => setState(() => selected = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    for (var round = 0; round < 8; round++) {
      for (final label in const [
        'Файл',
        'Место',
        'Опрос',
        'Список',
        'Контакт',
        'Галерея',
      ]) {
        await tester.tap(find.text(label));
        await tester.pump(const Duration(milliseconds: 8));
      }
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 16));

    expect(find.byType(AnimatedPositioned), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('progress updates do not multiply glass or repaint topology', (
    tester,
  ) async {
    final progress = ValueNotifier<double>(0);
    addTearDown(progress.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: ValueListenableBuilder<double>(
              valueListenable: progress,
              builder: (context, value, _) => NexusGlassProgressControl(
                progress: value,
                icon: Icons.upload_rounded,
              ),
            ),
          ),
        ),
      ),
    );

    for (var frame = 0; frame <= 100; frame++) {
      progress.value = frame / 100;
      await tester.pump(const Duration(milliseconds: 8));
    }

    expect(find.byType(NexusGlassProgressControl), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
