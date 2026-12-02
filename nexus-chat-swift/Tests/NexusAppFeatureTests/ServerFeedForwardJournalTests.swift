import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence
import Testing
@testable import NexusServerFeed

@Suite("The account-owned Rust Feed forward journal")
struct ServerFeedForwardJournalTests {
    private struct NoNetwork: NexusHTTPClient {
        func send(_ request: APIRequest) async throws -> HTTPResponse {
            Issue.record("A journal operation attempted an HTTP request")
            throw NexusError.transport
        }
    }

    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let account = AccountID(UUID().uuidString.lowercased())
        let post = UUID().uuidString.lowercased()
        var path: String { directory.appendingPathComponent("main.sqlite").path }
        init() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false) }
        func repository(account: AccountID? = nil, owner: ServerPostDraftOwner? = nil) throws -> ServerFeedRepository {
            let id = account ?? self.account
            return try ServerFeedRepository(context: FeedContext(accountID: id.rawValue, userID: id.rawValue, displayName: "QA"),
                                            client: NoNetwork(), database: NexusDatabase(path: path),
                                            localDraftOwner: owner ?? .init(activeAccountID: { id }, isCurrent: { true }))
        }
        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    private func claim(_ repository: ServerFeedRepository, _ batch: UUID,
                       _ row: ServerFeedForwardRow, _ attempt: String) async throws -> ServerFeedForwardDecision? {
        do {
            return try await repository.advanceForward(batch: batch, row: row, activity: [
                "kind": "claim", "attempt": attempt, "now_ms": 100
            ])
        } catch NexusError.conflict(code: "stale_feed_forward") {
            return nil
        }
    }

    @Test("Only one database handle can release each recipient's original POST after an explicit share")
    func claimAndRestart() async throws {
        let f = try Fixture(); defer { f.remove() }
        let first = try f.repository(), second = try f.repository()
        let batch = UUID(), comment = UUID().uuidString.lowercased(), note = "  Ответ 👩🏽‍🚀 e\u{301}  "
        let targets = (0..<2).map { _ in ServerFeedForwardTarget(chat: UUID().uuidString.lowercased()) }
        let staged = try await first.stageForward(batch: batch, post: f.post.uppercased(), comment: comment, revision: "11",
                                                  targets: targets, commentary: note)
        #expect(staged.rows.map(\.operation) == targets.map(\.operation))
        #expect(Set(staged.rows.map(\.client)).count == 2)
        #expect(try await second.currentForward(post: f.post, comment: comment)?.batch == batch)
        #expect(try await second.currentForward(post: f.post, comment: nil) == nil)
        let row = staged.rows[0]
        async let left = claim(first, batch, row, UUID().uuidString.lowercased())
        async let right = claim(second, batch, row, UUID().uuidString.lowercased())
        let winners = try await [left, right].compactMap { $0 }
        #expect(winners.count == 1)
        let permit = try #require(winners.first)
        #expect(permit.kind == "post_forward")
        let bytes = try #require(permit.body)
        let body = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(Set(body.keys) == ["commentary", "client_message_id", "operation_id", "include_author", "source", "target_chat_id"])
        #expect(body["target_chat_id"] as? String == row.chat && body["operation_id"] as? String == row.operation)
        #expect(body["client_message_id"] as? String == row.client && body["include_author"] as? Bool == true)
        #expect((body["commentary"] as? String)?.utf8.elementsEqual(note.utf8) == true)
        #expect(body["source"] as? [String: String] == ["kind": "feed_comment", "post_id": f.post, "comment_id": comment,
                                                        "expected_revision": "11"])
        let fresh = try f.repository()
        let pending = try await fresh.pendingForwards(after: nil, limit: 1)
        let cursor = try #require(pending.first?.row.operation)
        let tail = try await fresh.pendingForwards(after: cursor, limit: 1)
        #expect(Set((pending + tail).map(\.row.operation)) == Set(targets.map(\.operation)))
        let current = try #require(try await fresh.forwardBatch(batch)?.rows.first)
        let resume = try await fresh.advanceForward(batch: batch, row: current, activity: ["kind": "inspect"])
        #expect(resume.kind == "lookup" && resume.body == nil)
        await #expect(throws: NexusError.conflict(code: "stale_feed_forward")) {
            try await fresh.stageForward(batch: UUID(), post: f.post, comment: comment, revision: "12",
                                         targets: [ServerFeedForwardTarget(chat: row.chat)], commentary: nil)
        }
    }

    @Test("A terminal result remains visible across restart without its source text in the inbox")
    func acknowledgeOnlyExactBatch() async throws {
        let f = try Fixture(); defer { f.remove() }
        let repository = try f.repository(), batch = UUID(), target = ServerFeedForwardTarget(chat: UUID().uuidString.lowercased())
        let initial = try await repository.stageForward(batch: batch, post: f.post, comment: nil, revision: "1",
                                                        targets: [target], commentary: "private commentary")
        let attempt = UUID().uuidString.lowercased()
        let claimed = try #require(try await claim(repository, batch, initial.rows[0], attempt))
        let bytes = try #require(claimed.body)
        let wire = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(wire["source"] as? [String: String] == ["kind": "feed_post", "expected_revision": "1", "post_id": f.post])
        let rejected = try await repository.advanceForward(batch: batch, row: claimed.row, activity: [
            "kind": "reply", "attempt": attempt, "status": 200,
            "body": #"{"operation_id":"\#(target.operation)","status":"rejected","error":{"code":"access_denied"}}"#
        ])
        #expect(rejected.kind == "rejected" && rejected.row.outcome?.kind == "rejected")
        let restarted = try f.repository()
        #expect(try await restarted.pendingForwards(after: nil, limit: 10).isEmpty)
        let active = try #require(try await restarted.currentForward(post: f.post, comment: nil))
        #expect(active.batch == batch && active.record.rows[0].outcome?.kind == "rejected")
        let inbox = try await restarted.forwardInbox(after: nil, limit: 10)
        #expect(inbox.map(\.id) == [batch] && inbox[0].rows[0].intent == nil && inbox[0].rows[0].state == nil)
        let db = try NexusDatabase(path: f.path)
        let raw = try await db.performServerForwardJournal(accountID: f.account, command: Data(#"{"op":"inbox","limit":10}"#.utf8))
        #expect(!String(decoding: raw, as: UTF8.self).contains("private commentary"))
        let old = try await restarted.acknowledgeForward(batch)
        #expect(old.acknowledged && old.rows[0].intent == nil && old.rows[0].state == nil)
        #expect(try await restarted.currentForward(post: f.post, comment: nil) == nil)
        let newer = UUID()
        _ = try await restarted.stageForward(batch: newer, post: f.post, comment: nil, revision: "2",
                                             targets: [ServerFeedForwardTarget(chat: target.chat)], commentary: nil)
        _ = try await repository.acknowledgeForward(batch)
        #expect(try await restarted.currentForward(post: f.post, comment: nil)?.batch == newer)
    }

    @Test("A direct acceptance requires the exact forwarded message in the recipient chat")
    func canonicalMessage() async throws {
        let f = try Fixture(); defer { f.remove() }
        let repo = try f.repository()
        let batch = UUID(), attempt = UUID().uuidString.lowercased(), message = UUID().uuidString.lowercased()
        let target = ServerFeedForwardTarget(chat: UUID().uuidString.lowercased())
        let staged = try await repo.stageForward(batch: batch, post: f.post, comment: nil,
                                                 revision: "5", targets: [target], commentary: nil)
        let permit = try #require(try await claim(repo, batch, staged.rows[0], attempt))
        let accepted: [String: Any] = ["operation_id": target.operation, "status": "accepted", "result": [
            "record_type": "message", "id": message, "chat_id": target.chat, "post_id": f.post,
            "revision": "1", "refetch_required": true
        ] as [String: Any]]
        func json(_ value: [String: Any]) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        }
        let read = try await repo.advanceForward(batch: batch, row: permit.row,
                                                 activity: ["kind": "reply", "attempt": attempt, "status": 200,
                                                            "body": try json(accepted)])
        #expect(read.kind == "refetch_forward" && read.message == message && read.chat == target.chat)
        #expect(try await repo.forwardInbox(after: nil, limit: 1).first?.rows.first?.outcome == nil)
        let denied = try await repo.advanceForward(batch: batch, row: read.row,
                                                   activity: ["kind": "confirm_forward", "chat": target.chat,
                                                              "message": message, "status": 403, "body": ""])
        #expect(denied.kind == "forward_access_denied" && denied.row.outcome == nil)
        func window(sender: String) throws -> String {
            try json(["chat_id": target.chat, "target_message_id": message,
                      "has_older": false, "older_cursor": NSNull(), "has_newer": false, "newer_cursor": NSNull(),
                      "messages": [["id": message, "chat_id": target.chat, "sender_id": sender,
                                    "client_temp_id": target.client, "status": "sent", "is_forwarded": true,
                                    "is_e2ee": false, "is_deleted": false] as [String: Any]]])
        }
        let wrong = try await repo.advanceForward(batch: batch, row: denied.row, activity: [
            "kind": "confirm_forward", "chat": target.chat, "message": message, "status": 200,
            "body": try window(sender: UUID().uuidString.lowercased())
        ])
        #expect(wrong.kind == "refetch_forward" && wrong.row.outcome == nil && wrong.body == nil)
        let fresh = try f.repository()
        let row = try #require(try await fresh.currentForward(post: f.post, comment: nil)?.record.rows.first)
        let result = try await fresh.advanceForward(batch: batch, row: row, activity: [
            "kind": "confirm_forward", "chat": target.chat, "message": message, "status": 200,
            "body": try window(sender: f.account.rawValue)
        ])
        #expect(result.kind == "settled_forward" && result.row.outcome?.message == message)
        #expect(result.row.outcome?.kind == "created" && result.body == nil)
        #expect(try await fresh.pendingForwards(after: nil, limit: 10).isEmpty)
    }

    @Test("Cancelling a share locally preserves a recipient whose network request may have arrived")
    func cancelReadyOnly() async throws {
        let f = try Fixture(); defer { f.remove() }
        let repo = try f.repository()
        let batch = UUID()
        let targets = (0..<2).map { _ in ServerFeedForwardTarget(chat: UUID().uuidString.lowercased()) }
        let initial = try await repo.stageForward(batch: batch, post: f.post, comment: nil,
                                                 revision: "5", targets: targets, commentary: nil)
        let attempt = UUID().uuidString.lowercased()
        _ = try #require(try await claim(repo, batch, initial.rows[0], attempt))
        let fresh = try f.repository()
        let cancelled = try await fresh.cancelReadyForwards(batch)
        #expect(cancelled.rows[0].outcome == nil)
        #expect(cancelled.rows[1].outcome?.kind == "cancelled")
        let remaining = try await fresh.pendingForwards(after: nil, limit: 10)
        #expect(remaining.map(\.row.operation) == [targets[0].operation])
        let retry = try await fresh.advanceForward(batch: batch, row: cancelled.rows[0],
                                                  activity: ["kind": "claim", "attempt": UUID().uuidString.lowercased()])
        #expect(retry.kind == "lookup" && retry.body == nil)
    }

    @Test("An account switch during storage completion suppresses the result, and logout removes only the old journal")
    func accountChanges() async throws {
        actor Credentials {
            let first, next: AccountID
            var read = false
            init(_ first: AccountID, _ next: AccountID) { self.first = first; self.next = next }
            func active() -> AccountID { defer { read = true }; return read ? next : first }
        }
        let f = try Fixture(); defer { f.remove() }
        let bob = AccountID(UUID().uuidString.lowercased()), creds = Credentials(f.account, bob), batch = UUID()
        let old = try f.repository(owner: .init(activeAccountID: { await creds.active() }, isCurrent: { true }))
        let target = ServerFeedForwardTarget(chat: UUID().uuidString.lowercased())
        await #expect(throws: FeedError.sessionChanged) {
            try await old.stageForward(batch: batch, post: f.post, comment: nil, revision: "1", targets: [target], commentary: nil)
        }
        let alice = try f.repository(), other = try f.repository(account: bob)
        #expect(try await alice.currentForward(post: f.post, comment: nil)?.batch == batch)
        #expect(try await other.forwardBatch(batch) == nil)
        let separate = UUID()
        _ = try await other.stageForward(batch: separate, post: f.post, comment: nil, revision: "1", targets: [target], commentary: nil)
        let db = try NexusDatabase(path: f.path)
        try await db.purgeAccount(AccountID(f.account.rawValue.uppercased()))
        await #expect(throws: FeedError.sessionChanged) { try await alice.forwardInbox(after: nil, limit: 8) }
        #expect(try await other.forwardInbox(after: nil, limit: 8).map(\.id) == [separate])
        let files = try FileManager.default.subpathsOfDirectory(atPath: f.directory.path)
        #expect(!files.contains { $0.hasSuffix("/" + f.account.rawValue + "/forwards.sqlite") })
        #expect(files.contains { $0.hasSuffix("/" + bob.rawValue + "/forwards.sqlite") })
        try await db.purgeAllAccounts()
        #expect(!(try FileManager.default.subpathsOfDirectory(atPath: f.directory.path)).contains {
            $0.hasSuffix("/forwards.sqlite")
        })
    }
}
