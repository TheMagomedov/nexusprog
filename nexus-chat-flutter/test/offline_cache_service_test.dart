import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/chat.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/services/account_scope.dart';
import 'package:nexus_chat/services/chat_cache_service.dart';
import 'package:nexus_chat/services/message_cache_service.dart';
import 'package:nexus_chat/services/pending_message_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Chat _chat(
  String id, {
  String? lastMessage,
  int unread = 0,
  bool online = false,
  bool hidden = false,
  bool locked = false,
}) {
  return Chat(
    id: id,
    type: 'personal',
    name: 'Chat $id',
    participantIds: <String>['owner', 'peer-$id'],
    lastMessage: lastMessage,
    lastMessageTime: DateTime.utc(2026, 7, 12, 10, 30),
    unreadCount: unread,
    isOnline: online,
    isHidden: hidden,
    isLocked: locked,
    subscriptionPlan: 'business_creator',
    plusActive: true,
    businessCreatorActive: true,
  );
}

Message _message(String id, String chatId, String text) => Message(
  id: id,
  chatId: chatId,
  text: text,
  senderId: 'sender',
  timestamp: DateTime.utc(2026, 7, 12, 10, 30),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AccountScope.I.setCurrentUser('cache-account-a');
    ChatCacheService.setCurrentUser('cache-account-a');
    MessageCacheService.setCurrentUser('cache-account-a');
    await MessageCacheService.flushNow();
  });

  tearDown(() async {
    await MessageCacheService.flushNow();
    AccountScope.I.clear();
    ChatCacheService.clearCurrentUser();
    MessageCacheService.clearCurrentUser();
  });

  test(
    'chat snapshots are isolated by account and preserve required fields',
    () async {
      await ChatCacheService.saveChats(<Chat>[
        _chat(
          'a-chat',
          lastMessage: 'offline preview',
          unread: 7,
          online: true,
          hidden: true,
          locked: true,
        ),
      ], accountId: 'account-a');
      await ChatCacheService.saveChats(<Chat>[
        _chat('b-chat'),
      ], accountId: 'account-b');

      final accountA = await ChatCacheService.loadCachedChats(
        accountId: 'account-a',
      );
      final accountB = await ChatCacheService.loadCachedChats(
        accountId: 'account-b',
      );

      expect(accountA.single.id, 'a-chat');
      expect(accountB.single.id, 'b-chat');
      expect(accountA.single.lastMessage, 'offline preview');
      expect(accountA.single.unreadCount, 7);
      expect(accountA.single.isHidden, isTrue);
      expect(accountA.single.isLocked, isTrue);
      expect(accountA.single.subscriptionPlan, 'business_creator');
      expect(accountA.single.plusActive, isTrue);
      expect(accountA.single.businessCreatorActive, isTrue);
      expect(
        accountA.single.isOnline,
        isFalse,
        reason: 'cached presence is stale',
      );
    },
  );

  test('empty and corrupt chat generations keep last valid backup', () async {
    await ChatCacheService.saveChats(<Chat>[
      _chat('stable', lastMessage: 'keep me'),
    ], accountId: 'safe');
    await ChatCacheService.saveChats(
      const <Chat>[],
      replaceTypes: <String>{'personal'},
      accountId: 'safe',
    );
    var loaded = await ChatCacheService.loadCachedChats(accountId: 'safe');
    expect(loaded.single.id, 'stable');

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('cached_chats_safe', <String>['{broken-json']);
    loaded = await ChatCacheService.loadCachedChats(accountId: 'safe');
    expect(loaded.single.lastMessage, 'keep me');
  });

  test(
    'concurrent chat preview writes are serialized without lost updates',
    () async {
      await ChatCacheService.saveChats(<Chat>[
        _chat('one'),
        _chat('two'),
      ], accountId: 'serial');

      await Future.wait(<Future<void>>[
        ChatCacheService.updateChatPreview(
          'one',
          lastMessage: 'first update',
          accountId: 'serial',
        ),
        ChatCacheService.updateChatPreview(
          'two',
          lastMessage: 'second update',
          accountId: 'serial',
        ),
      ]);

      final chats = await ChatCacheService.loadCachedChats(accountId: 'serial');
      expect(
        chats.firstWhere((c) => c.id == 'one').lastMessage,
        'first update',
      );
      expect(
        chats.firstWhere((c) => c.id == 'two').lastMessage,
        'second update',
      );
    },
  );

  test(
    'message history remains isolated and falls back from corrupt primary',
    () async {
      await MessageCacheService.saveMessages('same-chat', <Message>[
        _message('a-1', 'same-chat', 'account A'),
      ], accountId: 'messages-a');
      await MessageCacheService.saveMessages('same-chat', <Message>[
        _message('b-1', 'same-chat', 'account B'),
      ], accountId: 'messages-b');

      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('msg_cache_messages-a_same-chat', <String>[
        'not-json',
      ]);

      final accountA = await MessageCacheService.loadMessages(
        'same-chat',
        refreshMediaUrls: false,
        accountId: 'messages-a',
      );
      final accountB = await MessageCacheService.loadMessages(
        'same-chat',
        refreshMediaUrls: false,
        accountId: 'messages-b',
      );
      expect(accountA.single.text, 'account A');
      expect(accountB.single.text, 'account B');
    },
  );

  test('pending messages are isolated by account and chat', () async {
    AccountScope.I.setCurrentUser('pending-a');
    await PendingMessagesQueue.enqueue(
      const PendingMessage(
        chatId: 'same-chat',
        tempId: 'temp-a',
        text: 'from A',
        queuedAt: 1,
      ),
    );
    AccountScope.I.setCurrentUser('pending-b');
    await PendingMessagesQueue.enqueue(
      const PendingMessage(
        chatId: 'same-chat',
        tempId: 'temp-b',
        text: 'from B',
        queuedAt: 2,
      ),
    );

    AccountScope.I.setCurrentUser('pending-a');
    expect(
      (await PendingMessagesQueue.getPending('same-chat')).single.tempId,
      'temp-a',
    );
    AccountScope.I.setCurrentUser('pending-b');
    expect(
      (await PendingMessagesQueue.getPending('same-chat')).single.tempId,
      'temp-b',
    );
  });

  test(
    'clearing one account keeps buffered writes for another account',
    () async {
      AccountScope.I.setCurrentUser('buffer-a');
      await MessageCacheService.addMessage(
        'shared-chat',
        _message('buffer-a-1', 'shared-chat', 'keep A'),
        accountId: 'buffer-a',
      );

      AccountScope.I.setCurrentUser('buffer-b');
      await MessageCacheService.addMessage(
        'shared-chat',
        _message('buffer-b-1', 'shared-chat', 'clear B'),
        accountId: 'buffer-b',
      );
      await MessageCacheService.clearAllMessages();
      await MessageCacheService.flushNow();

      final accountA = await MessageCacheService.loadMessages(
        'shared-chat',
        refreshMediaUrls: false,
        accountId: 'buffer-a',
      );
      final accountB = await MessageCacheService.loadMessages(
        'shared-chat',
        refreshMediaUrls: false,
        accountId: 'buffer-b',
      );
      expect(accountA.single.text, 'keep A');
      expect(accountB, isEmpty);
    },
  );

  test(
    'corrupt primary metadata never removes a valid message backup',
    () async {
      AccountScope.I.setCurrentUser('cleanup-safe');
      await MessageCacheService.saveMessages('safe-chat', <Message>[
        _message('safe-1', 'safe-chat', 'durable'),
      ], accountId: 'cleanup-safe');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('msg_meta_cleanup-safe_safe-chat', '{broken');

      await MessageCacheService.autoCleanup();

      final loaded = await MessageCacheService.loadMessages(
        'safe-chat',
        refreshMediaUrls: false,
        accountId: 'cleanup-safe',
      );
      expect(loaded.single.text, 'durable');
    },
  );
}
