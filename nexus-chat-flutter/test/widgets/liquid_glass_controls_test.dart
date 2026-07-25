import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/liquid_glass_controls.dart';

void main() {
  testWidgets('search field keeps compact geometry and clears its query', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: LiquidGlassSearchField(
                controller: controller,
                hintText: 'Поиск чатов...',
                height: 50,
                useNativeIosGlass: false,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Поиск чатов...'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.search), findsOneWidget);
    expect(tester.getSize(find.byType(LiquidGlassSearchField)).height, 50);

    await tester.enterText(find.byType(TextField), 'Nexus');
    await tester.pump();
    expect(controller.text, 'Nexus');
    expect(find.byIcon(CupertinoIcons.xmark_circle_fill), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.xmark_circle_fill));
    await tester.pump();
    expect(controller.text, isEmpty);
  });

  testWidgets('back button is a 44 point circular glass control', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: LiquidGlassBackButton())),
      ),
    );

    expect(find.byIcon(CupertinoIcons.chevron_back), findsOneWidget);
    expect(
      tester.getSize(find.byType(LiquidGlassBackButton)),
      const Size(44, 44),
    );
  });
}
