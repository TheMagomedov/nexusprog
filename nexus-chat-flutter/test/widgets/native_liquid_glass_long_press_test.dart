import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/native_liquid_glass_controls.dart';

void main() {
  testWidgets('glass send button distinguishes tap from long press', (
    tester,
  ) async {
    var taps = 0;
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: NativeLiquidGlassIconButton(
              symbol: 'arrow.up',
              fallbackIcon: Icons.arrow_upward_rounded,
              tooltip: 'Отправить',
              onPressed: () => taps++,
              onLongPress: () => longPresses++,
              useNativeIosGlass: false,
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(NativeLiquidGlassIconButton));
    await tester.pumpAndSettle();
    expect(longPresses, 1);
    expect(taps, 0);

    await tester.tap(find.byType(NativeLiquidGlassIconButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
