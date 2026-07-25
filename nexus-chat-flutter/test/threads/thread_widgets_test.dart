import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/threads/nexus_thread_screen.dart';
import 'package:nexus_chat/threads/reply_thread_service.dart';
import 'package:nexus_chat/threads/thread_controller.dart';
import 'package:nexus_chat/threads/widgets/thread_summary_widgets.dart';

import 'thread_test_support.dart';

void main() {
  test('Reduce Motion thread route keeps a short non-spatial transition', () {
    final route =
        nexusThreadRoute<void>(
              reduceMotion: true,
              builder: (_) => const SizedBox.shrink(),
            )
            as PageRoute<void>;

    expect(route.transitionDuration, const Duration(milliseconds: 190));
    expect(route.reverseTransitionDuration, const Duration(milliseconds: 190));
  });

  testWidgets('zero-reply summary renders no control', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MessageThreadSummaryView(
          summary: testSummary(count: 0),
          avatarBuilder: (_, id) => Text(id),
          onTap: () {},
        ),
      ),
    );
    expect(find.text('0 ответов'), findsNothing);
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('summary exposes replies and unread accessibility label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageThreadSummaryView(
            summary: testSummary(count: 5, unread: 2),
            avatarBuilder: (_, id) =>
                ColoredBox(color: id == 'a' ? Colors.red : Colors.blue),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('5 ответов'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.bySemanticsLabel('5 ответов, 2 непрочитанных'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets(
    'thread screen uses injected normal bubble and composer builders',
    (tester) async {
      final controller =
          ThreadController<TestThreadMessage>(
            chatId: 'chat',
            rootMessageId: 'root',
            service: FakeReplyThreadService(),
            identity: testThreadIdentity(),
          )..appendOptimistic(
            TestThreadMessage(id: 'reply', date: DateTime.utc(2026, 7, 14)),
          );
      await tester.pumpWidget(
        MaterialApp(
          home: NexusThreadScreen<TestThreadMessage>(
            controller: controller,
            rootMessage: TestThreadMessage(
              id: 'root',
              date: DateTime.utc(2026, 7, 14),
            ),
            rootRenderer: (_, root) => Text('common-root-${root.id}'),
            bubbleBuilder: (_, message, _) => SizedBox(
              height: 48,
              child: Text('common-bubble-${message.id}'),
            ),
            composerBuilder: (_, rootId) => Text('common-composer-$rootId'),
            onGoToChat: () {},
            autoLoad: false,
          ),
        ),
      );
      expect(find.text('common-root-root'), findsOneWidget);
      expect(find.text('common-bubble-reply'), findsOneWidget);
      expect(find.text('common-composer-root'), findsOneWidget);
    },
  );

  testWidgets('1000-reply list remains lazy', (tester) async {
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: FakeReplyThreadService(),
      identity: testThreadIdentity(),
    );
    for (var index = 0; index < 1000; index++) {
      controller.appendOptimistic(
        TestThreadMessage(id: '$index', date: DateTime.utc(2026, 7, 14)),
      );
    }
    var builds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: NexusThreadScreen<TestThreadMessage>(
          controller: controller,
          rootMessage: TestThreadMessage(
            id: 'root',
            date: DateTime.utc(2026, 7, 14),
          ),
          rootRenderer: (_, root) => const SizedBox(height: 40),
          bubbleBuilder: (_, message, _) {
            builds++;
            return const SizedBox(height: 56);
          },
          composerBuilder: (_, _) => const SizedBox(height: 50),
          onGoToChat: () {},
          autoLoad: false,
        ),
      ),
    );
    expect(builds, lessThan(40));
  });

  testWidgets('deep-linked thread reply is revealed after initial load', (
    tester,
  ) async {
    final service = FakeReplyThreadService()
      ..nextPage = ThreadPage<TestThreadMessage>(
        messages: <TestThreadMessage>[
          TestThreadMessage(
            id: 'target',
            date: DateTime.utc(2026, 7, 14),
            serverSequence: 9,
          ),
        ],
        nextCursor: null,
      );
    final controller = ThreadController<TestThreadMessage>(
      chatId: 'chat',
      rootMessageId: 'root',
      service: service,
      identity: testThreadIdentity(),
    );
    final navigated = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: NexusThreadScreen<TestThreadMessage>(
          controller: controller,
          rootMessage: TestThreadMessage(
            id: 'root',
            date: DateTime.utc(2026, 7, 14),
          ),
          rootRenderer: (_, root) => Text('root-${root.id}'),
          bubbleBuilder: (_, message, _) => Text('reply-${message.id}'),
          composerBuilder: (_, _) => const SizedBox.shrink(),
          onGoToChat: () {},
          initialMessageId: 'target',
          onNavigateToMessage: (_, messageId) async {
            navigated.add(messageId);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('reply-target'), findsOneWidget);
    expect(navigated, <String>['target']);
  });
}
