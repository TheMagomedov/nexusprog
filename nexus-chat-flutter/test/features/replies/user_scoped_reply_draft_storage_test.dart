import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/data/reply_draft_store.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/message_reference.dart';
import 'package:nexus_chat/features/replies/domain/reply_draft.dart';
import 'package:nexus_chat/features/replies/integration/user_scoped_reply_draft_storage.dart';
import 'package:nexus_chat/services/account_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(AccountScope.I.clear);

  group('UserScopedReplyDraftKeyValueStorage', () {
    test(
      'persists a complete canonical draft across store recreation',
      () async {
        const accountId = 'reply-persistence-alice';
        const chatId = 'chat-alpha';
        AccountScope.I.setCurrentUser(accountId);
        final draft = _completeDraft(chatId);

        final firstStore = _newStore();
        await firstStore.save(accountId: accountId, draft: draft);

        // Recreate both the key/value adapter and the codec-backed store, as an
        // application restart would. The second instance must recover every
        // structured composer field, not only the plain-text projection.
        final recreatedStore = _newStore();
        expect(
          await recreatedStore.load(accountId: accountId, chatId: chatId),
          draft,
        );

        final rawPreferences = await SharedPreferences.getInstance();
        expect(
          rawPreferences.getString('reply_draft_v1:$accountId:$chatId'),
          isNotNull,
          reason:
              'CodecBackedReplyDraftStore owns account/chat namespacing and '
              'the adapter must not add a race-prone second account suffix.',
        );
      },
    );

    test('isolates identical chat IDs between active accounts', () async {
      const alice = 'reply-scope-alice';
      const bob = 'reply-scope-bob';
      const chatId = 'shared-chat';
      final store = _newStore();

      AccountScope.I.setCurrentUser(alice);
      await store.save(
        accountId: alice,
        draft: ReplyDraft.plainText(
          chatId,
          'alice draft',
          modifiedAt: DateTime.utc(2026, 7, 14, 10),
        ),
      );

      AccountScope.I.setCurrentUser(bob);
      await store.save(
        accountId: bob,
        draft: ReplyDraft.plainText(
          chatId,
          'bob draft',
          modifiedAt: DateTime.utc(2026, 7, 14, 11),
        ),
      );

      expect(
        (await store.load(accountId: bob, chatId: chatId))?.document.plainText,
        'bob draft',
      );
      expect(
        await store.load(accountId: alice, chatId: chatId),
        isNull,
        reason: 'An inactive account must not see the active account store.',
      );

      AccountScope.I.setCurrentUser(alice);
      expect(
        (await _newStore().load(
          accountId: alice,
          chatId: chatId,
        ))?.document.plainText,
        'alice draft',
      );
    });

    test('isolates chats inside one account and persists deletion', () async {
      const accountId = 'reply-delete-alice';
      AccountScope.I.setCurrentUser(accountId);
      final store = _newStore();
      final first = ReplyDraft.plainText(
        'chat-one',
        'first',
        modifiedAt: DateTime.utc(2026, 7, 14, 12),
      );
      final second = ReplyDraft.plainText(
        'chat-two',
        'second',
        modifiedAt: DateTime.utc(2026, 7, 14, 13),
      );

      await store.save(accountId: accountId, draft: first);
      await store.save(accountId: accountId, draft: second);
      await _newStore().delete(accountId: accountId, chatId: first.chatId);

      final recreatedStore = _newStore();
      expect(
        await recreatedStore.load(accountId: accountId, chatId: first.chatId),
        isNull,
      );
      expect(
        await recreatedStore.load(accountId: accountId, chatId: second.chatId),
        second,
      );
    });

    test('concurrent whole-value writes never expose a partial draft', () async {
      const accountId = 'reply-atomic-alice';
      const chatId = 'chat-race';
      AccountScope.I.setCurrentUser(accountId);
      final drafts = List<ReplyDraft>.generate(
        24,
        (index) => ReplyDraft(
          chatId: chatId,
          document: ComposerDocument(
            blocks: <ComposerBlock>[
              ComposerTextBlock.plain('draft-$index'),
              ComposerQuoteBlock(reference: _reference('quote-$index')),
            ],
          ),
          cursor: ReplyDraftCursor.collapsed(index),
          modifiedAt: DateTime.utc(2026, 7, 14, 14, 0, index),
        ),
      );
      final store = _newStore();

      await Future.wait<void>(
        drafts.map((draft) => store.save(accountId: accountId, draft: draft)),
      );

      final loaded = await _newStore().load(
        accountId: accountId,
        chatId: chatId,
      );
      expect(loaded, isNotNull);
      expect(
        drafts,
        contains(loaded),
        reason:
            'SharedPreferences stores each encoded draft as one value; racing '
            'writers may choose a winner but cannot produce a torn payload.',
      );
    });
  });
}

CodecBackedReplyDraftStore _newStore() => CodecBackedReplyDraftStore(
  storage: const UserScopedReplyDraftKeyValueStorage(),
);

ReplyDraft _completeDraft(String chatId) {
  final reference = _reference('reply-reference');
  final transferred = _reference(
    'cross-chat-reference',
    type: MessageReferenceType.crossChatReply,
  );
  return ReplyDraft(
    chatId: chatId,
    document: ComposerDocument(
      blocks: <ComposerBlock>[
        ComposerTextBlock.plain('До цитаты '),
        ComposerQuoteBlock(reference: reference),
        ComposerTextBlock.plain(' после цитаты'),
      ],
    ),
    replyReference: reference,
    transferredReference: transferred,
    cursor: const ReplyDraftCursor(baseOffset: 4, extentOffset: 9),
    attachments: <ReplyDraftAttachment>[
      ReplyDraftAttachment(
        id: 'local-photo',
        type: 'photo',
        localUri: Uri.file('/tmp/reply-photo.jpg'),
        metadata: const <String, String>{'width': '1200', 'height': '900'},
      ),
    ],
    modifiedAt: DateTime.utc(2026, 7, 14, 9, 30),
  );
}

MessageReference _reference(
  String id, {
  MessageReferenceType type = MessageReferenceType.quote,
}) => MessageReference(
  id: id,
  sourceChatId: 'origin-chat',
  sourceMessageId: 'origin-message',
  sourceAuthorId: 'origin-author',
  sourceRevision: 7,
  sourceTimestamp: DateTime.utc(2026, 7, 14, 8),
  sourceChatTitleSnapshot: 'Origin',
  sourceAuthorNameSnapshot: 'Ada',
  referenceType: type,
);
