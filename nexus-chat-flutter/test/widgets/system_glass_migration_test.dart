import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/screens/archived_chats_screen.dart';
import 'package:nexus_chat/widgets/auth_theme_toggle.dart';
import 'package:nexus_chat/widgets/privacy_consent_dialog.dart';

void main() {
  testWidgets('auth theme control keeps its geometry and callback', (
    tester,
  ) async {
    var isDark = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(
              child: AuthThemeToggle(
                isDark: isDark,
                tooltip: 'Switch theme',
                onPressed: () => setState(() => isDark = !isDark),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(NexusGlassButton)), const Size(74, 38));
    await tester.tap(find.byType(NexusGlassButton));
    await tester.pump(const Duration(milliseconds: 260));
    expect(isDark, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('archive uses glass control layer and flat content layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: ThemeData.dark(), home: const ArchivedChatsScreen()),
    );

    expect(find.byType(NexusGlassBackButton), findsOneWidget);
    expect(find.byType(NexusGlassCapsule), findsOneWidget);
    expect(find.byType(NexusGlassScrollEdge), findsOneWidget);
    expect(find.text('No archived chats'), findsOneWidget);
  });

  testWidgets('privacy consent is modal glass and returns acceptance', (
    tester,
  ) async {
    bool? accepted;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                accepted = await showPrivacyConsentDialog(context);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(NexusGlassSurface), findsOneWidget);
    expect(find.text('Согласие с политикой'), findsOneWidget);

    await tester.tap(find.text('Принимаю'));
    await tester.pumpAndSettle();
    expect(accepted, isTrue);
  });

  testWidgets('privacy consent remains scrollable with accessibility text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(3)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPrivacyConsentDialog(context),
              child: const Text('Open accessible dialog'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open accessible dialog'));
    await tester.pumpAndSettle();

    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
