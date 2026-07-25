import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/providers/theme_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const <String, Object>{});
  });

  test('new accounts start dark without a light-frame flash', () async {
    final provider = ThemeProvider();
    addTearDown(provider.dispose);
    expect(provider.isDark, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(provider.isDark, isTrue);
  });

  test('dark theme aligns legacy controls with Nexus glass tokens', () async {
    final provider = ThemeProvider();
    addTearDown(provider.dispose);

    // Let the account-scoped preference read settle before selecting dark.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (!provider.isDark) await provider.toggleTheme();

    final theme = provider.themeData;
    expect(theme.scaffoldBackgroundColor, NexusGlassTokens.contentBackground);
    expect(theme.colorScheme.primary, NexusGlassTokens.accent);
    expect(theme.colorScheme.surface, NexusGlassTokens.sheetBackground);
    expect(
      theme.dialogTheme.shape,
      isA<RoundedRectangleBorder>().having(
        (shape) => shape.borderRadius,
        'panel radius',
        BorderRadius.circular(NexusGlassTokens.panelRadius),
      ),
    );
    expect(
      theme.bottomSheetTheme.modalBackgroundColor,
      NexusGlassTokens.sheetBackground,
    );
    expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
  });

  test(
    'global polish does not override existing bottom navigation geometry',
    () async {
      final provider = ThemeProvider();
      addTearDown(provider.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if (!provider.isDark) await provider.toggleTheme();

      final theme = provider.themeData;
      expect(theme.bottomNavigationBarTheme.selectedItemColor, isNull);
      expect(theme.bottomNavigationBarTheme.backgroundColor, isNull);
      expect(theme.navigationBarTheme.height, isNull);
      expect(theme.navigationBarTheme.indicatorShape, isNull);
    },
  );
}
