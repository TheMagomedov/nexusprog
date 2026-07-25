import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/active_chat_service.dart';

void main() {
  tearDown(ActiveChatService.clear);

  test('restore succeeds only after active chat reveals the message', () async {
    final reveal = Completer<bool>();
    ActiveChatService.enter(
      'chat-1',
      revealMessage: (messageId) {
        expect(messageId, 'message-1');
        return reveal.future;
      },
    );

    final result = ActiveChatService.revealMessage(
      chatId: 'chat-1',
      messageId: 'message-1',
    );
    var completed = false;
    unawaited(result.then((_) => completed = true));
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);

    reveal.complete(true);
    expect(await result, isTrue);
  });

  test('route change during reveal cannot acknowledge stale chat', () async {
    final reveal = Completer<bool>();
    ActiveChatService.enter('chat-1', revealMessage: (_) => reveal.future);
    final result = ActiveChatService.revealMessage(
      chatId: 'chat-1',
      messageId: 'message-1',
    );

    ActiveChatService.enter('chat-2', revealMessage: (_) async => true);
    reveal.complete(true);

    expect(await result, isFalse);
  });

  test('missing revealer and timeout both fail closed', () async {
    ActiveChatService.enter('chat-1');
    expect(
      await ActiveChatService.revealMessage(
        chatId: 'chat-1',
        messageId: 'message-1',
      ),
      isFalse,
    );

    ActiveChatService.enter(
      'chat-1',
      revealMessage: (_) => Completer<bool>().future,
    );
    expect(
      await ActiveChatService.revealMessage(
        chatId: 'chat-1',
        messageId: 'message-1',
        timeout: const Duration(milliseconds: 1),
      ),
      isFalse,
    );
  });
}
