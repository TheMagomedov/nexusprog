import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/notifications/chat_notification_policy.dart';
import 'package:nexus_chat/notifications/chat_notification_policy_ui.dart';

void main() {
  final now = DateTime.utc(2026, 7, 14, 9);

  setUp(ChatSwipeSession.instance.reset);

  testWidgets('status icon exposes finite mute time to accessibility', (
    tester,
  ) async {
    final policy =
        ChatNotificationPolicy.defaults(
          accountId: 'a',
          chatId: 'c',
          now: now,
        ).copyWith(
          mode: ChatNotificationMode.none,
          mutedUntil: now.add(const Duration(hours: 2)),
        );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMuteStatusIcon(policy: policy, serverNow: now),
        ),
      ),
    );

    expect(find.byIcon(Icons.notifications_off), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Без звука до')), findsOneWidget);
  });

  testWidgets(
    'logical trailing swipe reveals mute without changing row height',
    (tester) async {
      var muteTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 72,
              child: ChatRowSwipeActions(
                muted: false,
                onMuteAction: () => muteTapped = true,
                child: const ColoredBox(
                  color: Colors.black,
                  child: SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );

      final semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp('Без звука')), findsNothing);
      await tester.drag(
        find.byType(ChatRowSwipeActions),
        const Offset(-100, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Без звука'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Без звука')), findsOneWidget);
      expect(tester.getSize(find.byType(ChatRowSwipeActions)).height, 72);
      await tester.tap(find.text('Без звука'));
      expect(muteTapped, isTrue);
      semantics.dispose();
    },
  );

  testWidgets('opening a second row closes the previously revealed row', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              for (final id in <String>['first', 'second'])
                SizedBox(
                  height: 72,
                  child: ChatRowSwipeActions(
                    key: ValueKey<String>(id),
                    chatId: id,
                    muted: false,
                    onMuteAction: () {},
                    child: ColoredBox(
                      color: Colors.black,
                      child: Center(child: Text('row-$id')),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final firstOrigin = tester.getTopLeft(find.text('row-first'));
    final secondOrigin = tester.getTopLeft(find.text('row-second'));
    await tester.drag(
      find.byKey(const ValueKey<String>('first')),
      const Offset(-90, 0),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('row-first')).dx,
      lessThan(firstOrigin.dx),
    );

    await tester.drag(
      find.byKey(const ValueKey<String>('second')),
      const Offset(-90, 0),
    );
    await tester.pumpAndSettle();
    expect(ChatSwipeSession.instance.openChatId, 'second');
    expect(tester.getTopLeft(find.text('row-first')).dx, firstOrigin.dx);
    expect(
      tester.getTopLeft(find.text('row-second')).dx,
      lessThan(secondOrigin.dx),
    );
  });

  testWidgets('RTL reveals actions on the logical trailing edge', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              height: 72,
              child: ChatRowSwipeActions(
                chatId: 'rtl',
                muted: false,
                onMuteAction: () {},
                child: const ColoredBox(
                  color: Colors.black,
                  child: SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.byType(ChatRowSwipeActions), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(ChatSwipeSession.instance.openChatId, 'rtl');
    expect(find.text('Без звука'), findsOneWidget);
  });

  testWidgets('mute menu contains temporary, forever and custom choices', (
    tester,
  ) async {
    final policy = ChatNotificationPolicy.defaults(
      accountId: 'a',
      chatId: 'c',
      now: now,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                ChatMuteMenu.show(context, policy: policy, serverNow: now),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('На 1 час'), findsOneWidget);
    expect(find.text('На неделю'), findsOneWidget);
    expect(find.text('Навсегда'), findsOneWidget);
    expect(find.text('Настроить'), findsOneWidget);
  });
}
