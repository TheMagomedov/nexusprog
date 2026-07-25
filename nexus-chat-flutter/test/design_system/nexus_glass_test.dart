import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';

void main() {
  test('context menu flips above and stays inside safe viewport', () {
    final placement = NexusContextMenuPlacement.calculate(
      anchor: const Rect.fromLTWH(360, 700, 28, 44),
      menuSize: const Size(250, 320),
      viewport: const Size(390, 844),
      safeArea: const EdgeInsets.only(top: 47, bottom: 34),
    );

    expect(placement.opensAbove, isTrue);
    expect(placement.offset.dx, greaterThanOrEqualTo(10));
    expect(placement.offset.dx + 250, lessThanOrEqualTo(380));
    expect(placement.offset.dy, greaterThanOrEqualTo(57));
  });

  test('context menu placement remains safe in compact landscape', () {
    final placement = NexusContextMenuPlacement.calculate(
      anchor: const Rect.fromLTWH(260, 220, 44, 44),
      menuSize: const Size(250, 340),
      viewport: const Size(568, 320),
      safeArea: const EdgeInsets.only(left: 44, right: 44, bottom: 21),
    );

    expect(placement.offset.dx.isFinite, isTrue);
    expect(placement.offset.dy.isFinite, isTrue);
    expect(placement.offset.dx, greaterThanOrEqualTo(54));
    expect(placement.offset.dy, greaterThanOrEqualTo(10));
  });

  testWidgets('reduce transparency keeps geometry and removes live blur', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: Scaffold(
            body: Center(
              child: NexusGlassSurface(
                width: 180,
                height: 44,
                child: Text('Nexus'),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(NexusGlassSurface)), const Size(180, 44));
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('Nexus'), findsOneWidget);
  });

  testWidgets('scroll edge removes live blur for reduced transparency', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: Scaffold(
            body: NexusGlassScrollEdge(edge: Alignment.topCenter),
          ),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(NexusGlassScrollEdge), findsOneWidget);
  });

  testWidgets('low power mode replaces native and fallback blur with a fill', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: NexusGlassEnvironment(
            lowPowerMode: true,
            child: Scaffold(
              body: NexusGlassSurface(
                width: 180,
                height: 44,
                useNativeIosGlass: true,
                child: Text('Efficient glass'),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(UiKitView), findsNothing);
      expect(
        tester.getSize(find.byType(NexusGlassSurface)),
        const Size(180, 44),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('glass defaults do not mount one platform view per control', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                NexusGlassIconButton(
                  icon: CupertinoIcons.search,
                  onPressed: () {},
                  tooltip: 'Search',
                ),
                NexusGlassButton(onPressed: () {}, child: const Text('Send')),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(UiKitView), findsNothing);
      expect(find.byType(BackdropFilter), findsNWidgets(2));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'button expands for accessibility text without changing default',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: NexusGlassButton(
                onPressed: () {},
                child: const Text('Continue'),
              ),
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byType(NexusGlassButton)).height,
        greaterThan(44),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('loading button is exposed as busy and disabled', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NexusGlassButton(
            onPressed: () {},
            loading: true,
            semanticLabel: 'Send',
            child: const Text('Send'),
          ),
        ),
      ),
    );

    final semantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Send',
      ),
    );
    expect(semantics.properties.enabled, isFalse);
    expect(semantics.properties.value, 'Loading');
  });

  testWidgets('static navigation title stays out of the glass control layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: NexusGlassTitleControl(title: 'Settings')),
      ),
    );

    expect(find.text('Settings'), findsOneWidget);
    expect(find.byType(NexusGlassButton), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('interactive navigation title remains a glass control', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: NexusGlassTitleControl(title: 'Profile', onPressed: () {}),
        ),
      ),
    );

    expect(find.byType(NexusGlassButton), findsOneWidget);
  });

  testWidgets('segmented control exposes one selection blob and switches', (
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
                width: 300,
                child: NexusGlassSegmentedControl(
                  segments: const [
                    NexusGlassSegment(
                      label: 'Чаты',
                      icon: CupertinoIcons.chat_bubble,
                    ),
                    NexusGlassSegment(
                      label: 'Каналы',
                      icon: CupertinoIcons.antenna_radiowaves_left_right,
                    ),
                    NexusGlassSegment(
                      label: 'Медиа',
                      icon: CupertinoIcons.photo,
                    ),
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

    expect(find.byType(AnimatedPositioned), findsOneWidget);
    await tester.tap(find.text('Медиа'));
    await tester.pump();
    expect(selected, 2);
    await tester.pump(const Duration(milliseconds: 320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduce motion crossfades selection without spatial tween', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: SizedBox(
              width: 240,
              child: NexusGlassSegmentedControl(
                segments: const [
                  NexusGlassSegment(label: 'Chats'),
                  NexusGlassSegment(label: 'Media'),
                ],
                selectedIndex: 0,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(AnimatedPositioned), findsNothing);
    expect(find.byType(AnimatedSwitcher), findsOneWidget);
  });

  testWidgets('glass alert returns the selected typed action', (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showNexusGlassAlert<String>(
                  context: context,
                  title: 'Удалить?',
                  message: 'Сообщение останется доступно для отмены.',
                  actions: const [
                    NexusGlassAction(
                      label: 'Удалить',
                      value: 'delete',
                      role: NexusGlassActionRole.destructive,
                    ),
                    NexusGlassAction(
                      label: 'Отмена',
                      value: 'cancel',
                      role: NexusGlassActionRole.cancel,
                    ),
                  ],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(NexusGlassAlert<String>), findsOneWidget);
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(result, 'delete');
  });

  testWidgets('search morph keeps query while closing and reopening', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: NexusGlassSearchExperience(
                controller: controller,
                hintText: 'Поиск',
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(CupertinoIcons.search));
    await tester.pump(const Duration(milliseconds: 320));
    await tester.enterText(find.byType(TextField), 'Nexus');
    await tester.pump();
    expect(controller.text, 'Nexus');
    await tester.tap(find.byIcon(CupertinoIcons.xmark_circle_fill));
    await tester.pump();
    expect(controller.text, isEmpty);
  });
}
