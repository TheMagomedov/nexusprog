import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/data/reply_draft_store.dart';
import 'package:nexus_chat/features/replies/domain/composer_document.dart';
import 'package:nexus_chat/features/replies/domain/reply_draft.dart';
import 'package:nexus_chat/threads/thread_draft_store.dart';

import '../replies/test_reference_factory.dart';

void main() {
  test(
    'thread draft reuses Replies 2.0 draft and isolates each root',
    () async {
      final backing = CodecBackedReplyDraftStore(
        storage: InMemoryReplyDraftKeyValueStorage(),
      );
      final store = ThreadDraftStore(backing);
      final draft = ReplyDraft(
        chatId: 'chat',
        document: ComposerDocument.plain('unsent text'),
        replyReference: testReference(messageId: 'B', threadRootId: 'A'),
        modifiedAt: DateTime.utc(2026, 7, 14),
      );

      await store.save(accountId: 'account', rootMessageId: 'A', draft: draft);
      final loaded = await store.load(
        accountId: 'account',
        chatId: 'chat',
        rootMessageId: 'A',
      );
      final anotherRoot = await store.load(
        accountId: 'account',
        chatId: 'chat',
        rootMessageId: 'other',
      );

      expect(loaded!.chatId, 'chat');
      expect(loaded.document.plainText, 'unsent text');
      expect(loaded.replyReference!.sourceMessageId, 'B');
      expect(anotherRoot, isNull);
    },
  );
}
