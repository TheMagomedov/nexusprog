import Foundation
import NexusCore
import NexusDomain
import NexusFeed

/// The signed-in coordinator supplies the current Keychain account pointer and
/// its session-store epoch. Neither reading the pointer nor comparing the epoch uses a token.
struct ServerPostDraftOwner: Sendable {
    let activeAccountID: @Sendable () async throws -> AccountID?
    let isCurrent: @MainActor @Sendable () -> Bool

    @MainActor func authorizes(_ accountID: AccountID) async throws -> Bool {
        guard isCurrent() else { return false }
        let active = try await activeAccountID()
        return active == accountID && isCurrent()
    }
}

struct ServerPostEditor {
    let presentedID: String
    var draft: JournalPostDraft
}

struct JournalPostDraft: Decodable, Equatable {
    let id, revision: UUID
    let payload: String?

    func content() throws -> FeedDraft {
        let result = try payload.map { try JSONDecoder().decode(FeedDraft.self, from: Data($0.utf8)) }
            ?? FeedDraft(id: id.uuidString.lowercased())
        guard UUID(uuidString: result.id) == id else { throw FeedError.corruptStorage }
        return result
    }
}

private struct PostOperation: Decodable {
    struct Intent: Decodable {
        struct Change: Decodable { let kind, draft_id, draft_revision: String }
        let account, operation: String
        let change: Change
    }
    let operation, state: String
    let intent: Intent
    var canonicalIntent: Data?
}

private struct PostJournalReply: Decodable {
    struct Effect: Decodable {
        let kind: String
        let post, outcome: String?
    }
    let draft: JournalPostDraft?
    var row: PostOperation?
    let rows: [PostOperation]?
    let effect: Effect?
    var httpBody: Data?
}

extension ServerFeedRepository {
    private var postOwner: String { accountID.rawValue.lowercased() }
    private func newID() -> String { UUID().uuidString.lowercased() }

    func requireLocalJournalOwner() async throws {
        try requireActive()
        if let localDraftOwner {
            guard try await localDraftOwner.authorizes(accountID) else { throw FeedError.sessionChanged }
            try requireActive()
        } else if !commandsEnabled {
            throw FeedError.featureDisabled
        }
    }

    private func postJournal(_ command: [String: Any]) async throws -> PostJournalReply {
        try await requireLocalJournalOwner()
        guard let database = interactionDatabase else { throw FeedError.featureDisabled }
        let blob = try JSONSerialization.data(withJSONObject: command, options: [.sortedKeys])
        let data: Data
        do { data = try await database.performServerPostJournal(accountID: AccountID(postOwner), command: blob) }
        catch NexusError.cancelled { try Task.checkCancellation(); throw FeedError.sessionChanged }
        try await requireLocalJournalOwner()
        var reply = try JSONDecoder().decode(PostJournalReply.self, from: data)
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FeedError.corruptStorage }
        if reply.row != nil {
            guard let row = envelope["row"] as? [String: Any], let intent = row["intent"] as? [String: Any]
            else { throw FeedError.corruptStorage }
            reply.row?.canonicalIntent = try JSONSerialization.data(withJSONObject: intent, options: [.sortedKeys])
        }
        if reply.effect?.kind == "post" {
            guard let effect = envelope["effect"] as? [String: Any], let body = effect["body"] as? [String: Any]
            else { throw FeedError.corruptStorage }
            reply.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return reply
    }

    private func openPostSlot() async throws -> PostJournalReply {
        try await postJournal(["op": "open", "new_id": newID(), "new_revision": newID()])
    }

    private func advancePost(_ row: PostOperation, _ activity: [String: Any]) async throws -> PostJournalReply {
        guard row.intent.account == postOwner, row.operation == row.intent.operation, row.intent.change.kind == "publish_post"
        else { throw FeedError.corruptStorage }
        return try await postJournal(["op": "advance", "operation": row.operation, "expected_state": row.state,
                                      "activity": activity, "new_id": newID(), "new_revision": newID()])
    }

    private func postStatus(_ row: PostOperation) async throws -> FeedPublicationStatus? {
        let effect = try await advancePost(row, ["kind": "inspect"]).effect
        switch effect?.kind {
        case "ready": return nil
        case "accepted_unlocated": return .acceptedUnlocated
        case "settled_post": return effect?.outcome == "edited" ? .edited : .unavailable
        case "refetch_post", "lookup", "post_access_denied", "post_not_found": return .awaitingReceipt
        default: throw FeedError.corruptStorage
        }
    }

    func openPostDraft() async throws -> FeedDraft {
        if localDraftOwner == nil {
            try await requireCommandCapability()
            _ = try await preferenceSnapshot()
        }
        let slot = try await openPostSlot()
        guard let record = slot.draft else { throw FeedError.corruptStorage }
        var result = try record.content()
        if let row = slot.row { result.publicationStatus = try await postStatus(row) }
        let token = UUID()
        result.serverEditor = token
        if postEditors.count >= 32, let first = postEditors.keys.first { postEditors[first] = nil }
        postEditors[token] = ServerPostEditor(presentedID: result.id, draft: record)
        return result
    }

    private func editor(for value: FeedDraft) throws -> (UUID, ServerPostEditor) {
        try requireActive()
        guard let token = value.serverEditor, let editor = postEditors[token], editor.presentedID == value.id
        else { throw FeedError.staleCursor }
        return (token, editor)
    }

    private func persistPostDraft(_ value: FeedDraft) async throws -> PostJournalReply {
        guard [.text, .question].contains(value.kind), value.media.isEmpty, value.community == nil, value.poll == nil else {
            throw FeedError.invalidInput("Выберите личную текстовую публикацию или вопрос без вложений.")
        }
        let (token, editor) = try editor(for: value)
        let slot = try await openPostSlot()
        guard let current = slot.draft, current == editor.draft, postEditors[token]?.draft == current else { throw FeedError.staleCursor }
        var draft = value
        draft.id = current.id.uuidString.lowercased()
        var previous = try current.content()
        previous.id = draft.id
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if try encoder.encode(previous) == encoder.encode(draft) { return slot }

        var command: [String: Any] = ["op": "save", "id": draft.id, "revision": current.revision.uuidString.lowercased(),
                                      "new_revision": newID()]
        if slot.row != nil {
            draft.id = newID()
            command["new_id"] = draft.id
        }
        command["payload"] = String(decoding: try encoder.encode(draft), as: UTF8.self)
        let saved = try await postJournal(command)
        guard let record = saved.draft, postEditors[token]?.draft == current else { throw FeedError.staleCursor }
        postEditors[token]?.draft = record
        return saved
    }

    func saveDraft(_ draft: FeedDraft) async throws { _ = try await persistPostDraft(draft) }

    func discardPostDraft(_ draft: FeedDraft) async throws {
        let (token, editor) = try editor(for: draft)
        _ = try await postJournal(["op": "discard", "id": editor.draft.id.uuidString.lowercased(),
            "revision": editor.draft.revision.uuidString.lowercased(), "new_id": newID(), "new_revision": newID()])
        postEditors[token] = nil
    }

    func publish(_ draft: FeedDraft) async throws -> FeedPost {
        let slot = try await persistPostDraft(draft)
        guard draft.title.count <= 140, draft.body.count <= 8_000, draft.tags.count <= 5,
              draft.tags.allSatisfy({ !$0.isEmpty && $0.count <= 32 }) else {
            throw FeedError.invalidInput("Проверьте длину заголовка, текста и тегов.")
        }
        guard !draft.isEmpty, draft.kind != .question || !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw FeedError.invalidInput("Добавьте текст публикации или заголовок вопроса.") }
        try await requireCommandCapability()
        if localDraftOwner != nil { _ = try await preferenceSnapshot() }
        guard let record = slot.draft else { throw FeedError.corruptStorage }
        let row: PostOperation
        if let existing = slot.row { row = existing }
        else {
            let change: [String: Any] = ["kind": "publish_post", "draft_id": record.id.uuidString.lowercased(),
                "draft_revision": record.revision.uuidString.lowercased(), "post_kind": draft.kind.rawValue,
                "category": draft.category.rawValue, "title": draft.title, "tags": draft.tags,
                "body": ["encoding_version": 1, "text": draft.body, "entities": []] as [String: Any]]
            let intent: [String: Any] = ["account": postOwner, "operation": "feed:" + newID(), "change": change]
            guard let staged = try await postJournal(["op": "stage", "intent": intent]).row else { throw FeedError.corruptStorage }
            row = staged
        }
        guard UUID(uuidString: row.intent.change.draft_id) == record.id,
              UUID(uuidString: row.intent.change.draft_revision) == record.revision else { throw FeedError.staleCursor }
        guard let post = try await dispatchPost(row, allowPost: true) else { throw FeedError.unavailable }
        return post
    }

    func recoverPostPublications() async throws {
        let rows = try await postJournal(["op": "pending", "after": nextPostPublicationOperation as Any? ?? NSNull(), "limit": 4]).rows
        guard let rows else { throw FeedError.corruptStorage }
        nextPostPublicationOperation = rows.count == 4 ? rows.last?.operation : nil
        for row in rows {
            do { _ = try await dispatchPost(row, allowPost: false) }
            catch is CancellationError { throw CancellationError() }
            catch FeedError.sessionChanged { throw FeedError.sessionChanged }
            catch { try requireActive() }
        }
    }

    private func dispatchPost(_ original: PostOperation, allowPost: Bool) async throws -> FeedPost? {
        var current = try await advancePost(original, ["kind": "inspect"])
        if current.effect?.kind == "ready" {
            guard allowPost, let row = current.row else { return nil }
            let attempt = newID()
            let claim = try await advancePost(row, ["kind": "claim", "attempt": attempt,
                                                    "now_ms": Int64(floor(Date().timeIntervalSince1970 * 1000))])
            guard claim.effect?.kind == "post", let claimed = claim.row, let body = claim.httpBody else { throw FeedError.unavailable }
            let response = try await interactionHTTP(.post, "/feed/commands", body: body)
            var reply: [String: Any] = ["kind": "reply", "attempt": attempt, "status": response.statusCode, "body": receiptBody(response)]
            if response.statusCode == 429 { reply["retry_not_before_ms"] = retryDeadline(response) }
            do { current = try await advancePost(claimed, reply) }
            catch NexusError.conflict(code: "stale_post_draft") {
                guard let newer = try await postJournal(["op": "find", "operation": claimed.operation]).row,
                      let canonical = claimed.canonicalIntent, newer.canonicalIntent == canonical,
                      try await advancePost(newer, ["kind": "inspect"]).effect?.kind == "accepted_unlocated"
                else { throw FeedError.staleCursor }
                current = try await advancePost(newer, reply)
            }
            if response.statusCode == 403 { throw FeedError.permissionDenied }
            if response.statusCode == 429 { throw FeedError.invalidInput("Сервер просит подождать перед повтором. Черновик сохранён.") }
        } else if current.effect?.kind == "lookup", let row = current.row {
            let response = try await interactionHTTP(.get, "/operations/status", query: [.init(name: "operation_id", value: row.operation)])
            current = try await advancePost(row, ["kind": "lookup", "status": response.statusCode, "body": receiptBody(response)])
        }
        var projected: FeedPost?
        if current.effect?.kind == "refetch_post", let row = current.row {
            guard let id = current.effect?.post, UUID(uuidString: id)?.uuidString.lowercased() == id else { throw FeedError.corruptStorage }
            let response = try await interactionHTTP(.get, "/feed/posts/" + id)
            guard response.body.count <= 2 * 1024 * 1024 else { throw FeedError.unavailable }
            // Decode the exact response used by Rust before committing a successful clear.
            if response.statusCode == 200 {
                do { projected = try publishedProjection(response.body, id: id) }
                catch FeedError.permissionDenied { /* Rust can record a removed or inaccessible post. */ }
            }
            current = try await advancePost(row, ["kind": "confirm_post", "post": id, "status": response.statusCode,
                "body": String(data: response.body, encoding: .utf8) ?? ""])
        }
        try requireActive()
        switch (current.effect?.kind, current.effect?.outcome) {
        case ("settled_post", "published"):
            guard let projected, current.row == nil, projected.id == current.effect?.post else { throw FeedError.corruptStorage }
            return projected
        case ("accepted_unlocated", _): throw FeedError.invalidInput("Сервер принял публикацию. Её идентификатор пока недоступен.")
        case ("settled_post", "edited"): throw FeedError.invalidInput("Публикация изменена. Исходный черновик сохранён.")
        case ("settled_post", "unavailable"): throw FeedError.invalidInput("Публикация недоступна. Исходный черновик сохранён.")
        case ("post_access_denied", _): throw FeedError.permissionDenied
        case ("post_not_found", _): throw FeedError.notFound
        case ("rejected", _): throw FeedError.invalidInput("Сервер отклонил публикацию. Черновик сохранён.")
        default: return nil
        }
    }
}
