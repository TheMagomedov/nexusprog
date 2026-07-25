import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/navigation/message_navigation_coordinator.dart';
import 'package:nexus_chat/nexus_system/chat_scroll_coordinator.dart';
import 'package:nexus_chat/nexus_system/geometry_registry.dart';
import 'package:nexus_chat/nexus_system/interaction_coordinator.dart';
import 'package:nexus_chat/replies/domain/message_reference.dart';
import 'package:nexus_chat/threads/reply_thread_service.dart';

import '../replies/test_reference_factory.dart';
import '../threads/thread_test_support.dart';

class _Viewport implements NexusScrollViewport {
  @override
  bool hasClients = true;
  @override
  double maxScrollExtent = 1000;
  @override
  double minScrollExtent = 0;
  @override
  double pixels = 0;

  @override
  Future<void> animateTo(
    double offset, {
    required Duration duration,
    required Curve curve,
  }) async {
    pixels = offset;
  }

  @override
  void jumpTo(double offset) => pixels = offset;
}

void main() {
  testWidgets('loads context and highlights immediate reply source and quote', (
    tester,
  ) async {
    final service = FakeReplyThreadService()
      ..nextContext = ThreadMessageContextPage<TestThreadMessage>(
        messages: <TestThreadMessage>[
          TestThreadMessage(id: 'B', date: DateTime.utc(2026, 7, 14)),
        ],
        targetMessageId: 'B',
        hasPrevious: true,
        hasNext: true,
      );
    final inserted = <String>[];
    final revealed = <String>[];
    final announced = <String>[];
    final routes = <String>[];
    final geometry = NexusGeometryRegistry();
    final coordinator = MessageNavigationCoordinator<TestThreadMessage>(
      currentChatId: 'chat-1',
      service: service,
      scrollCoordinator: ChatScrollCoordinator(viewport: _Viewport()),
      geometryRegistry: geometry,
      insertContext: (page) => inserted.add(page.targetMessageId),
      revealMessage: (id) async => revealed.add(id),
      routeToChat: routes.add,
      announce: announced.add,
      interactionCoordinator: NexusInteractionCoordinator(),
      highlightDuration: const Duration(seconds: 10),
    );
    final reference = testReference(
      messageId: 'B',
      threadRootId: 'A',
      quote: const QuoteFragment(
        startUTF16: 4,
        lengthUTF16: 5,
        plainTextSnapshot: 'quote',
        sourceContentHash: 'hash',
      ),
    );

    final resultFuture = coordinator.navigateToReference(reference);
    await tester.pump();
    await tester.pump();
    final result = await resultFuture;

    expect(result.messageId, 'B');
    expect(result.loadedContext, isTrue);
    expect(inserted, <String>['B']);
    expect(revealed, <String>['B']);
    expect(routes, isEmpty);
    expect(coordinator.highlight.value!.exactQuoteRange!.start, 4);
    expect(announced, <String>['Исходное сообщение']);
    coordinator.dispose();
  });

  testWidgets(
    'visible source skips context fetch and cross-chat routes first',
    (tester) async {
      final service = FakeReplyThreadService();
      final geometry = NexusGeometryRegistry()
        ..update(
          kind: NexusGeometryKind.messageBubble,
          id: 'source',
          frame: const Rect.fromLTWH(0, 10, 100, 50),
          owner: Object(),
        );
      final events = <String>[];
      final coordinator = MessageNavigationCoordinator<TestThreadMessage>(
        currentChatId: 'other-chat',
        service: service,
        scrollCoordinator: ChatScrollCoordinator(viewport: _Viewport()),
        geometryRegistry: geometry,
        insertContext: (_) => events.add('insert'),
        revealMessage: (id) async => events.add('reveal:$id'),
        routeToChat: (id) => events.add('chat:$id'),
        interactionCoordinator: NexusInteractionCoordinator(),
      );
      final future = coordinator.navigateToReference(
        testReference(messageId: 'source'),
      );
      await tester.pump();
      await tester.pump();
      final result = await future;
      expect(result.loadedContext, isFalse);
      expect(service.contextFetchCount, 0);
      expect(events, <String>['chat:chat-1', 'reveal:source']);
      coordinator.dispose();
    },
  );
}
