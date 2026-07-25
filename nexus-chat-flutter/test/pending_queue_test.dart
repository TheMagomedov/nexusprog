import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/account_scope.dart';
import 'package:nexus_chat/services/pending_message_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AccountScope.I.setCurrentUser('pending-queue-tests');
  });

  tearDown(() => AccountScope.I.clear());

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

  test('quiet-send intent survives the offline outbox', () async {
    await PendingMessagesQueue.enqueue(
      const PendingMessage(
        chatId: 'quiet-chat',
        tempId: 'quiet-temp',
        text: 'Не будить',
        queuedAt: 2,
        sendSilently: true,
      ),
    );

    final restored = await PendingMessagesQueue.getPending('quiet-chat');
    expect(restored.single.sendSilently, isTrue);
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

  test('explicit account scope survives an active-account switch', () async {
    const queued = PendingMessage(
      chatId: 'same-chat',
      tempId: 'from-a',
      text: 'account A',
      queuedAt: 10,
    );
    await PendingMessagesQueue.enqueue(queued, accountId: 'account-a');

    AccountScope.I.setCurrentUser('account-b');
    await PendingMessagesQueue.update(
      queued.copyWith(status: PendingStatus.sending, lastAttemptAt: 20),
      accountId: 'account-a',
    );

    final accountA = await PendingMessagesQueue.getPending(
      'same-chat',
      accountId: 'account-a',
    );
    final accountB = await PendingMessagesQueue.getPending(
      'same-chat',
      accountId: 'account-b',
    );
    expect(accountA, hasLength(1));
    expect(accountA.single.tempId, 'from-a');
    expect(accountA.single.status, PendingStatus.sending);
    expect(accountB, isEmpty);

    await PendingMessagesQueue.remove(
      'same-chat',
      'from-a',
      accountId: 'account-a',
    );
    expect(
      await PendingMessagesQueue.getPending(
        'same-chat',
        accountId: 'account-a',
      ),
      isEmpty,
    );
  });

  test(
    'legacy migration and enqueue share one serialized transaction',
    () async {
      const legacy = PendingMessage(
        chatId: 'legacy-chat',
        tempId: 'legacy-temp',
        text: 'legacy',
        queuedAt: 1,
      );
      const fresh = PendingMessage(
        chatId: 'legacy-chat',
        tempId: 'fresh-temp',
        text: 'fresh',
        queuedAt: 2,
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pending_queue_legacy-chat': <String>[jsonEncode(legacy.toJson())],
      });

      await Future.wait<void>(<Future<void>>[
        PendingMessagesQueue.getPending(
          'legacy-chat',
          accountId: 'migration-account',
        ).then((_) {}),
        PendingMessagesQueue.enqueue(fresh, accountId: 'migration-account'),
      ]);

      final migrated = await PendingMessagesQueue.getPending(
        'legacy-chat',
        accountId: 'migration-account',
      );
      expect(migrated.map((message) => message.tempId).toSet(), <String>{
        'legacy-temp',
        'fresh-temp',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('pending_queue_legacy-chat'), isFalse);
    },
  );
}
