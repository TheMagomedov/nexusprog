import '../features/replies/data/reply_draft_store.dart';
import '../features/replies/domain/reply_draft.dart';

typedef ThreadDraft = ReplyDraft;

/// Thread drafts reuse the Replies 2.0 draft model and persistence interface.
/// A private storage scope keeps each root independent while callers continue
/// to see the real chat id.
class ThreadDraftStore {
  const ThreadDraftStore(this._replyDrafts);

  final ReplyDraftStore _replyDrafts;

  Future<ThreadDraft?> load({
    required String accountId,
    required String chatId,
    required String rootMessageId,
  }) async {
    final stored = await _replyDrafts.load(
      accountId: accountId,
      chatId: _scope(chatId, rootMessageId),
    );
    return stored == null ? null : _clone(stored, chatId: chatId);
  }

  Future<void> save({
    required String accountId,
    required String rootMessageId,
    required ThreadDraft draft,
  }) => _replyDrafts.save(
    accountId: accountId,
    draft: _clone(draft, chatId: _scope(draft.chatId, rootMessageId)),
  );

  Future<void> clear({
    required String accountId,
    required String chatId,
    required String rootMessageId,
  }) => _replyDrafts.delete(
    accountId: accountId,
    chatId: _scope(chatId, rootMessageId),
  );

  String _scope(String chatId, String rootId) => '$chatId/thread/$rootId';

  ReplyDraft _clone(ReplyDraft source, {required String chatId}) => ReplyDraft(
    chatId: chatId,
    document: source.document,
    replyReference: source.replyReference,
    transferredReference: source.transferredReference,
    cursor: source.cursor,
    attachments: source.attachments,
    modifiedAt: source.modifiedAt,
  );
}
