import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/widgets/settings_material.dart';

void main() {
  testWidgets('glass settings material preserves its tap callback', (
    tester,
  ) async {
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: DeepSettingsMaterial(
              onTap: () => taps += 1,
              padding: const EdgeInsets.all(16),
              child: const Text('Privacy'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Privacy'));
    await tester.pump();

    expect(taps, 1);
  });

  testWidgets('settings icon badge keeps the shared 44 point geometry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: Center(
            child: SettingsIconBadge(
              key: ValueKey<String>('badge'),
              icon: Icons.lock_outline_rounded,
              color: Colors.blue,
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const ValueKey<String>('badge'))),
      const Size.square(44),
    );

    final badge = tester.widget<Container>(
      find.byKey(const ValueKey<String>('badge')),
    );
    final decoration = badge.decoration! as BoxDecoration;
    expect(decoration.gradient, isNull);
    expect(decoration.boxShadow, isNull);
  });

  testWidgets('settings material becomes solid when transparency is reduced', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: Scaffold(body: DeepSettingsMaterial(child: Text('Account'))),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('Account'), findsOneWidget);
  });

  testWidgets('settings row grows for Dynamic Type without losing tap target', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SettingsMenuRow(
              icon: Icons.lock_outline_rounded,
              iconColor: Colors.blue,
              title: 'Privacy and security preferences',
              subtitle: 'Visibility, calls, blocked users, and permissions',
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byType(SettingsMenuRow)).height,
      greaterThan(72),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings navigation keeps plain title and 44 point glass back', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          appBar: SettingsPageAppBar(title: 'Settings'),
          body: SizedBox.shrink(),
        ),
      ),
    );

    expect(find.text('Settings'), findsOneWidget);
    expect(find.byType(NexusGlassCapsule), findsNothing);
    expect(find.byType(NexusGlassBackButton), findsOneWidget);
    expect(
      tester.getSize(find.byType(NexusGlassBackButton)),
      const Size.square(44),
    );
  });
}
