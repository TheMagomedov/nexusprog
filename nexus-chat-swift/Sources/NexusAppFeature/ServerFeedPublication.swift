import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusPersistence

struct ServerCommentEditor {
    let presentedID: String
    var record: ServerCommentDraft
}

extension ServerFeedRepository {
    private var publicationOwner: AccountID { AccountID(accountID.rawValue.lowercased()) }

    func loadCommentDraft(postID: String) async throws -> FeedCommentDraft {
        try await requireCommandCapability()
        guard let database = interactionDatabase else { throw FeedError.unavailable }
        try await validatePublicationTarget(post: postID, reply: nil)
        let record = try await database.openServerCommentDraft(accountID: publicationOwner, postID: postID)
        var draft = try record.payload.map { try JSONDecoder().decode(FeedCommentDraft.self, from: $0) }
            ?? FeedCommentDraft(id: record.id.uuidString.lowercased(), postID: record.postID)
        guard draft.postID == record.postID, UUID(uuidString: draft.id) == record.id else { throw FeedError.corruptStorage }
        let pending = try await database.pendingCommentPublication(accountID: record.accountID, postID: record.postID, draftID: record.id)
        try requireActive()
        if let pending {
            let decision = try InteractionDecision.transition(pending.intent, previous: pending.state, ["kind": "inspect"])
            draft.publicationStatus = publicationStatus(decision)
        }
        let token = UUID()
        draft.serverEditor = token
        if commentEditors.count >= 32, let first = commentEditors.keys.first { commentEditors[first] = nil }
        commentEditors[token] = ServerCommentEditor(presentedID: draft.id, record: record)
        return draft
    }

    func saveCommentDraft(_ draft: FeedCommentDraft) async throws {
        guard let database = interactionDatabase else { throw FeedError.unavailable }
        _ = try await persistCommentDraft(draft, database: database)
    }

    private func persistCommentDraft(_ draft: FeedCommentDraft, database: NexusDatabase) async throws -> ServerCommentDraft {
        try requireActive()
        guard commandsEnabled, let token = draft.serverEditor, var editor = commentEditors[token], editor.record.postID == draft.postID,
              draft.id == editor.presentedID, editor.record.accountID == publicationOwner else { throw FeedError.staleCursor }
        guard draft.media.isEmpty, draft.sticker == nil, draft.voice == nil else {
            throw FeedError.invalidInput("Сервер принимает здесь только текст и эмодзи.")
        }
        guard draft.replyToCommentID.map({ UUID(uuidString: $0)?.uuidString.lowercased() == $0 }) ?? true,
              draft.body.count <= FeedCommentLimits.maximumTextLength, draft.body.utf8.count <= 80_000 else { throw FeedError.invalidInput("Проверьте текст и адресата ответа.") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var value = draft
        value.id = editor.record.id.uuidString.lowercased()
        var bytes = try value.isEmpty ? nil : encoder.encode(value)
        let record = editor.record
        let previous = try record.payload.map { data in
            var saved = try JSONDecoder().decode(FeedCommentDraft.self, from: data)
            guard UUID(uuidString: saved.id) == record.id, saved.postID == record.postID else { throw FeedError.corruptStorage }
            saved.id = record.id.uuidString.lowercased()
            return try encoder.encode(saved)
        }
        if previous == bytes {
            guard try await database.serverCommentDraft(accountID: record.accountID, postID: draft.postID) == record
            else { throw FeedError.staleCursor }
            try requireActive()
            return record
        }
        var id = record.id
        if try await database.pendingCommentPublication(accountID: record.accountID, postID: draft.postID, draftID: id) != nil {
            // Editing an already submitted document starts a distinct draft. Replaying the old tap retains its original UUID.
            id = UUID()
            value.id = id.uuidString.lowercased()
            bytes = try value.isEmpty ? nil : encoder.encode(value)
        }
        try requireActive()
        guard commentEditors[token]?.record == record,
              let next = try await database.saveServerCommentDraft(accountID: record.accountID, postID: draft.postID,
                id: id, payload: bytes, replacing: record.revision) else { throw FeedError.staleCursor }
        try requireActive()
        guard commentEditors[token]?.record == record else { throw FeedError.staleCursor }
        editor.record = next
        commentEditors[token] = editor
        return next
    }

    private func publicationStatus(_ decision: InteractionDecision) -> FeedCommentPublicationStatus? {
        switch decision.kind {
        case .acceptedUnlocated: .acceptedUnlocated
        case .settledComment: decision.outcome == "edited" ? .edited : (decision.outcome == "unavailable" ? .unavailable : .awaitingReceipt)
        case .lookup, .refetchComment, .commentAccessDenied, .commentNotFound: .awaitingReceipt
        default: nil
        }
    }

    func publicationReply(_ row: FeedCommandRecord) throws -> String? {
        struct Intent: Decodable { struct Change: Decodable { let reply_to_comment_id: String? }; let change: Change }
        return try JSONDecoder().decode(Intent.self, from: row.intent).change.reply_to_comment_id
    }

    func validatePublicationTarget(post: String, reply: String?) async throws {
        try await validateInteractionTarget(post: post, comment: nil, requiredAction: "comment.publish")
        if let reply { try await validateInteractionTarget(post: post, comment: reply) }
    }

    func publishComment(_ draft: FeedCommentDraft, database: NexusDatabase) async throws {
        try await requireCommandCapability()
        guard !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FeedError.invalidInput("Введите текст комментария.")
        }
        let witness = try await persistCommentDraft(draft, database: database)
        let pending = try await database.pendingCommentPublication(accountID: publicationOwner, postID: draft.postID,
                                                                   draftID: witness.id)
        try requireActive()
        let row: FeedCommandRecord
        if let pending {
            row = pending
        } else {
            try await validatePublicationTarget(post: draft.postID, reply: draft.replyToCommentID)
            let change: [String: Any] = [
                "kind": "publish_comment", "draft_id": witness.id.uuidString.lowercased(),
                "draft_revision": witness.revision.uuidString.lowercased(),
                "body": ["encoding_version": 1, "text": draft.body, "entities": []] as [String: Any],
                "reply_to_comment_id": draft.replyToCommentID as Any? ?? NSNull(), "quote_comment_id": NSNull()
            ]
            let intent = try JSONSerialization.data(withJSONObject: [
                "account": publicationOwner.rawValue, "post": draft.postID,
                "operation": "feed:" + UUID().uuidString.lowercased(), "change": change
            ], options: [.sortedKeys])
            let initial = try InteractionDecision.transition(intent, previous: nil, ["kind": "stage"])
            guard initial.kind == .ready else { throw FeedError.corruptStorage }
            switch try await database.stageFeedCommand(accountID: publicationOwner, intent: intent,
                                                        initialState: initial.state, expectedDraft: witness) {
            case let .inserted(new): row = new
            case let .existing(existing): row = existing
            }
        }
        try requireActive()
        guard row.draftID == witness.id, row.draftRevision == witness.revision else { throw FeedError.staleCursor }
        try await advancePublication(row, database: database, allowPost: true, preflighted: pending == nil)
    }

    func recoverCommentPublications(database: NexusDatabase, owner: AccountID) async throws {
        let limit = 4
        let rows = try await database.pendingCommentPublications(accountID: owner, afterOperationID: nextPublicationOperation, limit: limit)
        try requireActive()
        nextPublicationOperation = rows.count == limit ? rows.last?.operationID : nil
        for row in rows {
            do { try await advancePublication(row, database: database, allowPost: false, preflighted: false) }
            catch is CancellationError { throw CancellationError() }
            catch FeedError.sessionChanged { throw FeedError.sessionChanged }
            catch { try requireActive() }
        }
    }

    private func advancePublication(_ initial: FeedCommandRecord, database: NexusDatabase, allowPost: Bool,
                                    preflighted: Bool) async throws {
        var (row, decision) = try await dispatchCommand(initial, database: database, allowPost: allowPost, preflighted: preflighted)
        if decision.kind == .refetchComment {
            guard let comment = decision.comment, UUID(uuidString: comment)?.uuidString.lowercased() == comment else {
                throw FeedError.corruptStorage
            }
            let response = try await interactionHTTP(.get, "/feed/posts/" + row.postID + "/comments/" + comment)
            guard response.body.count <= 2 * 1024 * 1024 else { throw FeedError.unavailable }
            decision = try InteractionDecision.transition(row.intent, previous: row.state, [
                "kind": "confirm_comment", "post": row.postID, "comment": comment, "status": response.statusCode,
                "body": String(data: response.body, encoding: .utf8) ?? ""
            ])
            // Leave published at its refetch state until the exact draft clear and outbox removal commit together.
            if decision.kind != .settledComment || decision.outcome != "published" {
                row = try await persist(decision, from: row, in: database)
            }
        }
        try requireActive()
        switch decision.kind {
        case .settledComment where decision.outcome == "published":
            guard let clear = decision.clear, clear.account == row.accountID.rawValue, clear.post == row.postID,
                  try await database.finishPublishedComment(row, draftID: clear.draft_id, revision: clear.draft_revision)
            else { throw FeedError.staleCursor }
            try requireActive()
        case .rejected:
            guard try await database.removeFeedCommand(row) else { throw FeedError.staleCursor }
            throw FeedError.invalidInput("Сервер отклонил публикацию комментария. Черновик сохранён.")
        case .acceptedUnlocated:
            throw FeedError.invalidInput("Сервер принял комментарий. Его идентификатор пока недоступен.")
        case .settledComment where decision.outcome == "edited":
            throw FeedError.invalidInput("Опубликованный комментарий изменён. Исходный текст сохранён.")
        case .settledComment where decision.outcome == "unavailable":
            throw FeedError.invalidInput("Опубликованный комментарий недоступен. Исходный текст сохранён.")
        case .commentAccessDenied: throw FeedError.permissionDenied
        case .commentNotFound: throw FeedError.notFound
        default: throw FeedError.unavailable
        }
    }
}
