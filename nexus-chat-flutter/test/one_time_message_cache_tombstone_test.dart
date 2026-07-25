import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/services/account_scope.dart';
import 'package:nexus_chat/services/message_cache_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Message _oneTimeMessage(String id, String chatId, {int revision = 0}) =>
    Message(
      id: id,
      chatId: chatId,
      text: 'must remain protected',
      senderId: 'sender',
      timestamp: DateTime.utc(2026, 7, 14, 12),
      hasOneTimeRecordedNoteEnvelope: true,
      revision: revision,
    );

Message _ordinaryMessage(String id, String chatId) => Message(
  id: id,
  chatId: chatId,
  text: 'ordinary',
  senderId: 'sender',
  timestamp: DateTime.utc(2026, 7, 14, 12, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const accountId = 'one-time-tombstone-account';

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AccountScope.I.setCurrentUser(accountId);
    MessageCacheService.setCurrentUser(accountId);
    await MessageCacheService.flushNow();
  });

  tearDown(() async {
    await MessageCacheService.flushNow();
    await MessageCacheService.clearAllMessages();
    MessageCacheService.clearCurrentUser();
    AccountScope.I.clear();
  });

  test(
    'terminal tombstone wins against an already pending async add',
    () async {
      const chatId = 'pending-add-chat';
      const messageId = 'one-time-pending';
      final stale = _oneTimeMessage(messageId, chatId, revision: 3);

      await MessageCacheService.addMessage(chatId, stale, accountId: accountId);
      final pendingFlush = MessageCacheService.flushNow();
      final terminalWrite = MessageCacheService.tombstoneOneTimeMessage(
        chatId,
        messageId,
        version: 4,
        accountId: accountId,
      );
      await Future.wait(<Future<void>>[pendingFlush, terminalWrite]);

      expect(
        await MessageCacheService.loadMessages(
          chatId,
          refreshMediaUrls: false,
          accountId: accountId,
        ),
        isEmpty,
      );
      expect(
        MessageCacheService.isOneTimeMessageTombstoned(
          chatId,
          messageId,
          accountId: accountId,
        ),
        isTrue,
      );
    },
  );

  test(
    'late history save, update and add cannot resurrect terminal id',
    () async {
      const chatId = 'late-history-chat';
      const messageId = 'one-time-history';
      final stale = _oneTimeMessage(messageId, chatId, revision: 99);
      final ordinary = _ordinaryMessage('ordinary-message', chatId);

      await MessageCacheService.tombstoneOneTimeMessage(
        chatId,
        messageId,
        version: 8,
        accountId: accountId,
      );
      await MessageCacheService.saveMessages(chatId, <Message>[
        stale,
        ordinary,
      ], accountId: accountId);
      await MessageCacheService.addMessage(chatId, stale, accountId: accountId);
      await MessageCacheService.updateMessage(
        chatId,
        stale,
        accountId: accountId,
      );
      await MessageCacheService.flushNow();

      final restored = await MessageCacheService.loadMessages(
        chatId,
        refreshMediaUrls: false,
        accountId: accountId,
      );
      expect(restored.map((message) => message.id), <String>[ordinary.id]);

      final reducerSnapshot =
          await MessageCacheService.filterOneTimeTombstonedMessages(
            chatId,
            <Message>[stale, ordinary],
            accountId: accountId,
          );
      expect(reducerSnapshot.map((message) => message.id), <String>[
        ordinary.id,
      ]);
    },
  );

  test(
    'duplicate and stale terminal versions preserve monotonic tombstone',
    () async {
      const chatId = 'version-chat';
      const messageId = 'one-time-versioned';

      await MessageCacheService.tombstoneOneTimeMessage(
        chatId,
        messageId,
        version: 12,
        accountId: accountId,
      );
      await MessageCacheService.tombstoneOneTimeMessage(
        chatId,
        messageId,
        version: 12,
        accountId: accountId,
      );
      await MessageCacheService.tombstoneOneTimeMessage(
        chatId,
        messageId,
        version: 7,
        accountId: accountId,
      );

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(
        'msg_one_time_tombstones_${accountId}_$chatId',
      );
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      final entry = decoded[messageId] as Map<String, dynamic>;
      expect(entry['version'], 12);

      await MessageCacheService.saveMessages(chatId, <Message>[
        _oneTimeMessage(messageId, chatId, revision: 1000),
      ], accountId: accountId);
      expect(
        await MessageCacheService.loadMessages(
          chatId,
          refreshMediaUrls: false,
          accountId: accountId,
        ),
        isEmpty,
      );
    },
  );

  test(
    'persistent backup hydrates a fresh reducer scope after restart',
    () async {
      const sourceChat = 'persist-source-chat';
      const restoredChat = 'persist-restored-chat';
      const messageId = 'one-time-persisted';
      const restoredAccount = 'one-time-restored-account';
      final stale = _oneTimeMessage(messageId, restoredChat);

      await MessageCacheService.tombstoneOneTimeMessage(
        sourceChat,
        messageId,
        version: 21,
        accountId: accountId,
      );
      final prefs = await SharedPreferences.getInstance();
      final persisted = prefs.getString(
        'msg_one_time_tombstones_${accountId}_$sourceChat',
      )!;
      // This account/chat has no volatile entry, which models a new process
      // hydrating only the persisted terminal generation.
      await prefs.setString(
        'msg_one_time_tombstones_${restoredAccount}_$restoredChat',
        '{corrupt-primary',
      );
      await prefs.setString(
        'msg_one_time_tombstones_${restoredAccount}_${restoredChat}_backup',
        persisted,
      );

      final filtered =
          await MessageCacheService.filterOneTimeTombstonedMessages(
            restoredChat,
            <Message>[stale],
            accountId: restoredAccount,
          );
      expect(filtered, isEmpty);
      expect(
        MessageCacheService.isOneTimeMessageTombstoned(
          restoredChat,
          messageId,
          accountId: restoredAccount,
        ),
        isTrue,
      );
    },
  );
}
