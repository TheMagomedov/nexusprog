import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/pending_message_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('enqueue + getPending возвращает то же сообщение', () async {
    await PendingMessagesQueue.enqueue(
      PendingMessage(
        chatId: 'chat-1',
        tempId: 'tmp-1',
        text: 'hello',
        queuedAt: 1,
      ),
    );
    final list = await PendingMessagesQueue.getPending('chat-1');
    expect(list, hasLength(1));
    expect(list.first.text, 'hello');
    expect(list.first.status, PendingStatus.queued);
  });

  test('exponential backoff растёт по 2,4,8,...', () {
    expect(PendingMessagesQueue.backoffFor(0), Duration.zero);
    expect(PendingMessagesQueue.backoffFor(1).inSeconds, 2);
    expect(PendingMessagesQueue.backoffFor(2).inSeconds, 4);
    expect(PendingMessagesQueue.backoffFor(5).inSeconds, 32);
    // После 5 попыток уходим на минутный интервал.
    expect(PendingMessagesQueue.backoffFor(6).inSeconds, 60);
    expect(PendingMessagesQueue.backoffFor(20).inSeconds, 60);
  });

  test('shouldRetry возвращает false если backoff ещё не истёк', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final justFailed = PendingMessage(
      chatId: 'c',
      tempId: 't',
      text: 'x',
      queuedAt: now,
      attempt: 3,
      lastAttemptAt: now,
      status: PendingStatus.failed,
    );
    expect(PendingMessagesQueue.shouldRetry(justFailed), isFalse);

    final longAgo = justFailed.copyWith(lastAttemptAt: now - 60000);
    expect(PendingMessagesQueue.shouldRetry(longAgo), isTrue);
  });

  test('remove чистит конкретный tempId', () async {
    await PendingMessagesQueue.enqueue(
      PendingMessage(chatId: 'c', tempId: 'a', text: '1', queuedAt: 1),
    );
    await PendingMessagesQueue.enqueue(
      PendingMessage(chatId: 'c', tempId: 'b', text: '2', queuedAt: 2),
    );
    await PendingMessagesQueue.remove('c', 'a');
    final left = await PendingMessagesQueue.getPending('c');
    expect(left.map((m) => m.tempId), ['b']);
  });
}
