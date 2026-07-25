import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/presentation/message_navigation_coordinator.dart';

import 'reply_presentation_fixtures.dart';

void main() {
  test(
    'deleted and inaccessible sources return typed outcomes without scroll',
    () async {
      final viewport = _RecordingViewport();
      final statuses = <MessageNavigationSourceStatus>[
        MessageNavigationSourceStatus.deleted,
        MessageNavigationSourceStatus.inaccessible,
      ];
      final coordinator = MessageNavigationCoordinator(
        loader: _CallbackLoader((_, _) async {
          return MessageNavigationContext(status: statuses.removeAt(0));
        }),
        viewport: viewport,
      );

      final deleted = await coordinator.navigate(
        reference: replyTestReference(),
        currentChatId: 'source-chat',
      );
      final inaccessible = await coordinator.navigate(
        reference: replyTestReference(),
        currentChatId: 'source-chat',
      );

      expect(deleted.type, MessageNavigationOutcomeType.sourceDeleted);
      expect(
        inaccessible.type,
        MessageNavigationOutcomeType.sourceInaccessible,
      );
      expect(viewport.events, isEmpty);
    },
  );

  test(
    'cross-chat navigation validates, opens, scrolls and highlights quote',
    () async {
      final viewport = _RecordingViewport();
      final coordinator = MessageNavigationCoordinator(
        loader: _CallbackLoader((_, _) async {
          return const MessageNavigationContext.available(
            currentText: 'alpha beta gamma',
            currentRevision: 1,
          );
        }),
        viewport: viewport,
      );

      final result = await coordinator.navigate(
        reference: replyTestReference(quote: replyTestQuote()),
        currentChatId: 'target-chat',
      );

      expect(result.type, MessageNavigationOutcomeType.completed);
      expect(result.highlightType, MessageNavigationHighlightType.exactQuote);
      expect(result.reconciledRange?.start, 6);
      expect(viewport.events, <String>[
        'open:source-chat',
        'scroll:source-message',
        'quote:source-message:6:4',
      ]);
    },
  );

  test(
    'edited source with missing exact fragment falls back to bubble',
    () async {
      final viewport = _RecordingViewport();
      final coordinator = MessageNavigationCoordinator(
        loader: _CallbackLoader((_, _) async {
          return const MessageNavigationContext.available(
            currentText: 'the fragment no longer exists',
            currentRevision: 2,
          );
        }),
        viewport: viewport,
      );

      final result = await coordinator.navigate(
        reference: replyTestReference(quote: replyTestQuote()),
        currentChatId: 'source-chat',
      );

      expect(result.highlightType, MessageNavigationHighlightType.bubble);
      expect(viewport.events, <String>[
        'scroll:source-message',
        'bubble:source-message',
      ]);
    },
  );

  test('a newer navigation cancels a stale context request', () async {
    final firstLoad = Completer<MessageNavigationContext>();
    final viewport = _RecordingViewport();
    final coordinator = MessageNavigationCoordinator(
      loader: _CallbackLoader((request, _) {
        if (request.messageId == 'first') return firstLoad.future;
        return Future<MessageNavigationContext>.value(
          const MessageNavigationContext.available(
            currentText: 'second',
            currentRevision: 1,
          ),
        );
      }),
      viewport: viewport,
    );

    final stale = coordinator.navigate(
      reference: replyTestReference(sourceMessageId: 'first'),
      currentChatId: 'source-chat',
    );
    final current = coordinator.navigate(
      reference: replyTestReference(sourceMessageId: 'second'),
      currentChatId: 'source-chat',
    );
    final currentResult = await current;
    firstLoad.complete(
      const MessageNavigationContext.available(
        currentText: 'first',
        currentRevision: 1,
      ),
    );
    final staleResult = await stale;

    expect(currentResult.type, MessageNavigationOutcomeType.completed);
    expect(staleResult.type, MessageNavigationOutcomeType.cancelled);
    expect(viewport.events, <String>['scroll:second', 'bubble:second']);
  });
}

class _CallbackLoader implements MessageNavigationContextLoader {
  const _CallbackLoader(this.callback);

  final Future<MessageNavigationContext> Function(
    MessageNavigationRequest request,
    MessageNavigationCancellationToken token,
  )
  callback;

  @override
  Future<MessageNavigationContext> loadContext(
    MessageNavigationRequest request,
    MessageNavigationCancellationToken cancellationToken,
  ) {
    return callback(request, cancellationToken);
  }
}

class _RecordingViewport implements MessageNavigationViewport {
  final List<String> events = <String>[];

  @override
  Future<void> highlightBubble(String messageId) async {
    events.add('bubble:$messageId');
  }

  @override
  Future<void> highlightQuote({
    required String messageId,
    required dynamic range,
  }) async {
    events.add('quote:$messageId:${range.start}:${range.length}');
  }

  @override
  Future<void> openSourceChat({
    required String chatId,
    String? threadId,
  }) async {
    events.add('open:$chatId');
  }

  @override
  Future<void> scrollToMessage({
    required String chatId,
    required String messageId,
    String? threadId,
  }) async {
    events.add('scroll:$messageId');
  }
}
