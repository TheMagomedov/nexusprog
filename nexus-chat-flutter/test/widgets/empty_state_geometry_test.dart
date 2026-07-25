import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/empty_state.dart';

void main() {
  testWidgets('all four main tabs use identical empty-state geometry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    Future<List<Rect>> layout({
      required IconData icon,
      required String title,
      required String subtitle,
      required List<Color> gradient,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: EmptyStatePlaceholder(
              icon: icon,
              title: title,
              subtitle: subtitle,
              gradient: gradient,
            ),
          ),
        ),
      );
      await tester.pump();
      return [
        tester.getRect(find.byKey(emptyStateIconTileKey)),
        tester.getRect(find.byKey(emptyStateTitleKey)),
        tester.getRect(find.byKey(emptyStateSubtitleKey)),
      ];
    }

    final groups = await layout(
      icon: Icons.group_rounded,
      title: 'Нет групп',
      subtitle: 'Нажмите + чтобы создать группу',
      gradient: const [Color(0xFF66BB6A), Color(0xFF2E7D32)],
    );
    final channels = await layout(
      icon: Icons.campaign_rounded,
      title: 'Нет каналов',
      subtitle: 'Нажмите + чтобы создать канал',
      gradient: const [Color(0xFFAB47BC), Color(0xFF7B1FA2)],
    );
    final calls = await layout(
      icon: Icons.call_rounded,
      title: 'Нет звонков',
      subtitle: 'История звонков появится здесь',
      gradient: const [Color(0xFF1E88E5), Color(0xFF7B1FA2)],
    );
    final contacts = await layout(
      icon: Icons.contacts_rounded,
      title: 'Нет контактов',
      subtitle: 'Откройте профиль и добавьте контакт',
      gradient: const [Color(0xFF26C6DA), Color(0xFF00838F)],
    );

    expect(
      groups.first.size,
      const Size.square(EmptyStateGeometry.iconTileSize),
    );
    expect(channels.first, groups.first);
    expect(calls.first, groups.first);
    expect(contacts.first, groups.first);
    expect(channels[1].top, groups[1].top);
    expect(calls[1].top, groups[1].top);
    expect(contacts[1].top, groups[1].top);
    expect(channels[2].top, groups[2].top);
    expect(calls[2].top, groups[2].top);
    expect(contacts[2].top, groups[2].top);

    final scrollView = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(scrollView.physics, isA<AlwaysScrollableScrollPhysics>());
  });

  testWidgets('empty state remains scrollable on a compact large-text screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 220);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.7)),
          child: const Scaffold(
            body: EmptyStatePlaceholder(
              icon: Icons.group_rounded,
              title: 'Нет групп',
              subtitle: 'Нажмите + чтобы создать группу',
            ),
          ),
        ),
      ),
    );

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
