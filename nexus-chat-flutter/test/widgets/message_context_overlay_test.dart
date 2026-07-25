import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/widgets/message_context_overlay.dart';

void main() {
  group('calculateMessageContextLayout', () {
    test('clamps a message near the top as one complete stack', () {
      final layout = calculateMessageContextLayout(
        viewport: const Size(390, 844),
        safePadding: const EdgeInsets.only(top: 47, bottom: 34),
        keyboardInset: 0,
        sourceMessage: const Rect.fromLTWH(238, 52, 138, 72),
        alignRight: true,
        showReactions: true,
        requestedMenuHeight: 326,
      );

      expect(layout.reactions.top, greaterThanOrEqualTo(59));
      expect(layout.message.top, layout.reactions.bottom + 10);
      expect(layout.menu.top, layout.message.bottom + 12);
      expect(layout.menu.bottom, lessThanOrEqualTo(798));
      expect(layout.message.right, lessThanOrEqualTo(378));
    });

    test('clamps a message near the bottom and scrolls an oversized menu', () {
      final layout = calculateMessageContextLayout(
        viewport: const Size(320, 568),
        safePadding: const EdgeInsets.only(top: 20, bottom: 20),
        keyboardInset: 0,
        sourceMessage: const Rect.fromLTWH(18, 475, 240, 74),
        alignRight: false,
        showReactions: true,
        requestedMenuHeight: 510,
      );

      expect(layout.reactions.top, greaterThanOrEqualTo(32));
      expect(layout.menu.bottom, lessThanOrEqualTo(536));
      expect(layout.menuViewportHeight, lessThan(510));
      expect(layout.menu.left, 12);
    });

    test('delete state keeps the selected bubble clear of its panel', () {
      final actions = calculateMessageContextLayout(
        viewport: const Size(390, 844),
        safePadding: const EdgeInsets.only(top: 47, bottom: 34),
        keyboardInset: 0,
        sourceMessage: const Rect.fromLTWH(210, 390, 166, 80),
        alignRight: true,
        showReactions: true,
        requestedMenuHeight: 326,
      );
      final delete = calculateMessageContextLayout(
        viewport: const Size(390, 844),
        safePadding: const EdgeInsets.only(top: 47, bottom: 34),
        keyboardInset: 0,
        sourceMessage: const Rect.fromLTWH(210, 390, 166, 80),
        alignRight: true,
        showReactions: false,
        requestedMenuHeight: 132,
      );

      expect(delete.message.top, closeTo(390, 0.01));
      expect(delete.menu.top, delete.message.bottom + 12);
      expect(actions.menu.overlaps(actions.message), isFalse);
      expect(delete.menu.overlaps(delete.message), isFalse);
    });
  });

  testWidgets(
    'delete replaces actions in the same overlay and keeps one selected bubble',
    (tester) async {
      final semantics = tester.ensureSemantics();
      MessageContextResult? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 47, bottom: 34),
            ),
            child: MessageContextOverlay(
              sourceMessageRect: const Rect.fromLTWH(180, 250, 196, 74),
              alignRight: true,
              isDark: true,
              bubbleBuilder: (context, size) => Align(
                alignment: Alignment.centerRight,
                child: Container(
                  key: const ValueKey('blue-source-bubble'),
                  width: 196,
                  height: 74,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2997E8),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Text('Синее сообщение'),
                ),
              ),
              actions: const [
                MessageContextAction(
                  id: MessageContextActionId.readDetails,
                  icon: Icons.done_all_rounded,
                  label: 'Прочитали',
                  trailingLabel: '7',
                  showsDisclosure: true,
                  semanticLabel: 'Прочитали 7 участников',
                ),
                MessageContextAction(
                  id: MessageContextActionId.reply,
                  icon: CupertinoIcons.reply,
                  label: 'Ответить',
                ),
                MessageContextAction(
                  id: MessageContextActionId.delete,
                  icon: CupertinoIcons.trash,
                  label: 'Удалить',
                  destructive: true,
                  separated: true,
                ),
              ],
              metadata: '✓✓ сегодня в 09:16',
              reactions: const ['😁', '❤️', '👍'],
              selectedReaction: null,
              deleteForMeLabel: 'Удалить только у меня',
              canDeleteForEveryone: true,
              deleteForEveryoneLabel:
                  'Удалить у меня и у Очень длинное имя собеседника',
              onFinished: (value) => result = value,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('message-context-selected')), findsOne);
      expect(find.byKey(const ValueKey('blue-source-bubble')), findsOne);
      expect(find.byKey(const ValueKey('message-context-actions')), findsOne);
      expect(
        find.byKey(const ValueKey('message-context-actions-glass')),
        findsOne,
      );
      expect(
        find.byKey(const ValueKey('message-context-reaction-glass')),
        findsOne,
      );
      expect(find.text('Прочитали'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.chevron_right), findsOneWidget);
      expect(find.bySemanticsLabel('Прочитали 7 участников'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('message-context-delete')),
        findsNothing,
      );

      final replyRow = find.byKey(
        const ValueKey<String>('message-context-action-reply'),
      );
      final press = await tester.startGesture(tester.getCenter(replyRow));
      await tester.pump(const Duration(milliseconds: 60));
      final pressedScale = tester.widget<AnimatedScale>(
        find.descendant(of: replyRow, matching: find.byType(AnimatedScale)),
      );
      expect(pressedScale.scale, lessThan(1));
      await press.cancel();
      await tester.pump(const Duration(milliseconds: 160));

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('message-context-selected')), findsOne);
      expect(find.byKey(const ValueKey('blue-source-bubble')), findsOne);
      expect(
        find.byKey(const ValueKey('message-context-reaction-glass')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('message-context-actions')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('message-context-delete')), findsOne);
      expect(
        find.byKey(const ValueKey('message-context-delete-glass')),
        findsOne,
      );
      expect(find.text('Синее сообщение'), findsOne);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Удалить только у меня'));
      await tester.pumpAndSettle();
      expect(result?.kind, MessageContextResultKind.deleteForMe);
      semantics.dispose();
    },
  );

  testWidgets('menu is one solid glass surface in Reduce Transparency mode', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: 47, bottom: 34),
            highContrast: true,
          ),
          child: NexusGlassEnvironment(
            reduceTransparency: true,
            child: MessageContextOverlay(
              sourceMessageRect: const Rect.fromLTWH(180, 250, 196, 74),
              alignRight: true,
              isDark: true,
              bubbleBuilder: (_, size) => SizedBox.fromSize(size: size),
              actions: const [
                MessageContextAction(
                  id: MessageContextActionId.reply,
                  icon: CupertinoIcons.reply,
                  label: 'Ответить',
                ),
                MessageContextAction(
                  id: MessageContextActionId.copy,
                  icon: CupertinoIcons.doc_on_doc,
                  label: 'Скопировать',
                ),
              ],
              metadata: '✓✓ 12.07.2026 в 10:58',
              reactions: const ['👍'],
              selectedReaction: null,
              deleteForMeLabel: 'Удалить только у меня',
              canDeleteForEveryone: false,
              deleteForEveryoneLabel: 'Удалить у всех',
              onFinished: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final actionSurface = find.byKey(
      const ValueKey('message-context-actions-glass'),
    );
    expect(actionSurface, findsOneWidget);
    expect(tester.widget(actionSurface), isA<NexusGlassSurface>());
    expect(
      find.descendant(of: actionSurface, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.text('Ответить'),
        matching: find.byType(NexusGlassSurface),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Ответить'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('Reduce Motion removes scale movement from the overlay', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: 47, bottom: 34),
            disableAnimations: true,
          ),
          child: MessageContextOverlay(
            sourceMessageRect: const Rect.fromLTWH(180, 250, 196, 74),
            alignRight: true,
            isDark: true,
            bubbleBuilder: (_, size) => SizedBox.fromSize(size: size),
            actions: const [
              MessageContextAction(
                id: MessageContextActionId.reply,
                icon: CupertinoIcons.reply,
                label: 'Ответить',
              ),
            ],
            metadata: '✓✓ 12.07.2026 в 10:58',
            reactions: const ['👍'],
            selectedReaction: null,
            deleteForMeLabel: 'Удалить только у меня',
            canDeleteForEveryone: false,
            deleteForEveryoneLabel: 'Удалить у всех',
            onFinished: (_) {},
          ),
        ),
      ),
    );

    final scaleTransitions = tester.widgetList<ScaleTransition>(
      find.byType(ScaleTransition),
    );
    expect(scaleTransitions, isNotEmpty);
    for (final transition in scaleTransitions) {
      expect(transition.scale.value, 1);
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('message-context-backdrop')),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
  });
}
