import Foundation
import NexusCore
import NexusDomain
import SQLite3
import Testing
@testable import NexusPersistence

@Suite("Durable account feed commands")
struct FeedCommandOutboxTests {
    @Test("Contending handles preserve the winning intent and admit only one dispatch before restart")
    func concurrentStageAndClaim() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let a = try NexusDatabase(path: f.path)
        let b = try NexusDatabase(path: f.path)
        let first = try f.intent(change: ["kind": "post_reaction", "reaction": "heart"])
        let second = try f.intent(change: ["kind": "post_reaction", "reaction": "fire"])
        async let left = a.stageFeedCommand(accountID: f.account, intent: first, initialState: "ready")
        async let right = b.stageFeedCommand(accountID: f.account, intent: second, initialState: "ready")
        let stages = try await [left, right]
        let inserted = stages.compactMap { if case let .inserted(row) = $0 { row } else { nil as FeedCommandRecord? } }
        let existing = stages.compactMap { if case let .existing(row) = $0 { row } else { nil as FeedCommandRecord? } }
        let original = try #require(inserted.first)
        let observed = try #require(existing.first)
        #expect(inserted.count == 1 && existing.count == 1)
        #expect(original.intent == observed.intent && original.operationID == observed.operationID)
        #expect(original.kind == .postReaction && original.commentID == nil)
        async let dispatchA = a.compareAndSwapFeedCommand(original, nextState: "uncertain")
        async let dispatchB = b.compareAndSwapFeedCommand(observed, nextState: "uncertain")
        let claims = try await [dispatchA, dispatchB].compactMap { $0 }
        #expect(claims.count == 1)
        let reopened = try NexusDatabase(path: f.path)
        let restored = try #require(try await reopened.pendingFeedCommands(accountID: f.account).first)
        #expect(restored.intent == original.intent && restored.state == "uncertain")
        let conflicting = original.intent == first ? second : first
        guard case let .existing(conflict) = try await reopened.stageFeedCommand(
            accountID: f.account, intent: conflicting, initialState: "ready"
        ) else { Issue.record("Conflicting desired state replaced a pending operation"); return }
        #expect(conflict.intent == original.intent && conflict.state == "uncertain")

        // Even when receipt bytes return to their old value, only the new generation owns them.
        let cycle = try #require(try await reopened.compareAndSwapFeedCommand(restored, nextState: "ready"))
        #expect(try await a.compareAndSwapFeedCommand(original, nextState: "uncertain") == nil)
        #expect(!(try await a.removeFeedCommand(original)))
        #expect(try await reopened.removeFeedCommand(cycle))
        guard case .inserted = try await b.stageFeedCommand(accountID: f.account, intent: original.intent, initialState: "ready")
        else { Issue.record("Expected a fresh owner"); return }
        #expect(!(try await a.removeFeedCommand(original)))
        #expect(try await b.compareAndSwapFeedCommand(original, nextState: "uncertain") == nil)
        #expect(try await b.pendingFeedCommands(accountID: f.account).count == 1)
    }

    @Test("Account, target and action isolate slots; keyset paging and purge survive reopening")
    func namespacesAndCleanup() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let db = try NexusDatabase(path: f.path)
        let other = AccountID(UUID().uuidString.lowercased())
        let reused = "feed:" + UUID().uuidString.lowercased()
        let comments = (0..<2).map { _ in UUID().uuidString.lowercased() }
        let bookmark = try f.intent(operation: reused, change: ["kind": "bookmark", "enabled": true])
        _ = try await db.stageFeedCommand(accountID: f.account, intent: bookmark, initialState: "ready")
        let otherBookmark = try f.intent(account: other, operation: reused, change: ["kind": "bookmark", "enabled": false])
        _ = try await db.stageFeedCommand(accountID: other, intent: otherBookmark, initialState: "other")
        let occupiedID = try f.intent(operation: reused, change: ["kind": "post_reaction", "reaction": "wow"])
        await #expect(throws: DatabaseError.self) {
            _ = try await db.stageFeedCommand(accountID: f.account, intent: occupiedID, initialState: "ready")
        }
        for comment in comments {
            let data = try f.intent(change: ["kind": "comment_reaction", "comment": comment, "reaction": NSNull()])
            _ = try await db.stageFeedCommand(accountID: f.account, intent: data, initialState: "ready")
        }
        let post = try f.intent(change: ["kind": "post_reaction", "reaction": NSNull()])
        _ = try await db.stageFeedCommand(accountID: f.account, intent: post, initialState: "ready")
        let reopened = try NexusDatabase(path: f.path)
        let page1 = try await reopened.pendingFeedCommands(accountID: f.account, limit: 2)
        let page2 = try await reopened.pendingFeedCommands(accountID: f.account, afterOperationID: page1.last?.operationID, limit: 2)
        let combined = page1 + page2
        #expect(page1.count == 2 && page2.count == 2 && Set(combined.map(\.operationID)).count == 4)
        #expect(Set(combined.compactMap(\.commentID)) == Set(comments))
        #expect(combined.map(\.operationID).sorted() == combined.map(\.operationID))
        try await db.purgeAccount(f.account)
        #expect(try await reopened.pendingFeedCommands(accountID: f.account).isEmpty)
        #expect(!(try await reopened.removeFeedCommand(page1[0])))
        await #expect(throws: NexusError.cancelled) {
            _ = try await reopened.stageFeedCommand(accountID: f.account, intent: bookmark, initialState: "ready")
        }
        #expect(try await reopened.pendingFeedCommands(accountID: other).first?.intent == otherBookmark)
        try await reopened.purgeAllAccounts()
        #expect(try f.integer("SELECT COUNT(*) FROM feed_command_outbox") == 0)
    }

    @Test("Logout hides work immediately and a later login cannot consume a stale completion")
    func logoutAndLaterLogin() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let current = try NexusDatabase(path: f.path)
        let stale = try NexusDatabase(path: f.path)
        let intent = try f.intent(change: ["kind": "bookmark", "enabled": true])
        guard case let .inserted(original) = try await current.stageFeedCommand(
            accountID: f.account, intent: intent, initialState: "ready"
        ) else { Issue.record("Expected an inserted operation"); return }
        let credentialID = AccountID(f.account.rawValue.uppercased())
        #expect(current.quarantineAccountWritesForLogout(credentialID))
        #expect(try await stale.pendingFeedCommands(accountID: f.account).isEmpty)
        #expect(try await stale.compareAndSwapFeedCommand(original, nextState: "uncertain") == nil)
        #expect(try await current.purgeLoggedOutAccount(credentialID))
        current.releaseAccountWriteQuarantineAfterLogout(credentialID)
        #expect(try await current.pendingFeedCommands(accountID: f.account).isEmpty)
        _ = try await current.stageFeedCommand(accountID: f.account, intent: intent, initialState: "ready")
        #expect(!(try await stale.removeFeedCommand(original)))
        #expect(try await current.pendingFeedCommands(accountID: f.account).first?.state == "ready")
    }

    @Test("Populated v15 upgrades atomically and an independent SQLite reader sees the original draft and new queue")
    func migratesVersion15() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let chat = ChatID("persisted-chat")
        do {
            let db = try NexusDatabase(path: f.path)
            try await db.saveDraft("Draft from v15", accountID: f.account, chatID: chat)
        }
        try f.execute("DROP TABLE feed_command_outbox; PRAGMA user_version=15")
        #expect(try f.integer("PRAGMA user_version") == 15)
        let db = try NexusDatabase(path: f.path)
        #expect(try f.integer("PRAGMA user_version") == NexusDatabase.currentSchemaVersion)
        #expect(try await db.draft(accountID: f.account, chatID: chat) == "Draft from v15")
        #expect(try await db.pendingFeedCommands(accountID: f.account).isEmpty)
        let wire = try f.intent(change: ["kind": "bookmark", "enabled": true])
        _ = try await db.stageFeedCommand(accountID: f.account, intent: wire, initialState: "opaque\u{0}receipt")
        let restored = try #require(try await NexusDatabase(path: f.path).pendingFeedCommands(accountID: f.account).first)
        #expect(restored.state == "opaque\u{0}receipt" && restored.intent == wire)
        #expect(try f.integer("SELECT COUNT(*) FROM drafts") == 1)
    }

    @Test("The v16 queue retains its intent, owner and uncertain claim when migrated to publication slots")
    func migratePendingCommentReaction() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let comment = UUID().uuidString.lowercased()
        let wire = try f.intent(change: ["kind": "comment_reaction", "comment": comment, "reaction": "heart"])
        let claim: FeedCommandRecord
        do {
            let db = try NexusDatabase(path: f.path)
            guard case let .inserted(row) = try await db.stageFeedCommand(accountID: f.account, intent: wire,
                                                                         initialState: "ready") else {
                Issue.record("Missing v16 reaction"); return
            }
            claim = try #require(try await db.compareAndSwapFeedCommand(row, nextState: "uncertain"))
        }
        try f.execute("""
            ALTER TABLE feed_command_outbox RENAME COLUMN target_id TO comment_id;
            DROP TABLE server_comment_drafts;
            PRAGMA user_version=16;
            """)
        let reopened = try NexusDatabase(path: f.path)
        let restored = try #require(try await reopened.pendingFeedCommands(accountID: f.account).first)
        #expect(restored.intent == wire && restored.state == "uncertain" && restored.commentID == comment)
        #expect(try await reopened.pendingCommentPublications(accountID: f.account).isEmpty)
        #expect(try await reopened.compareAndSwapFeedCommand(claim, nextState: "confirmed") != nil)
        #expect(try f.integer("PRAGMA user_version") == NexusDatabase.currentSchemaVersion)
    }

    @Test("Wrong owner, malformed routes, oversized state and a damaged persisted projection fail closed")
    func invalidAndDamagedRows() async throws {
        let f = try Fixture()
        defer { f.remove() }
        let db = try NexusDatabase(path: f.path)
        let good: [String: Any] = ["kind": "bookmark", "enabled": true]
        let invalid = try [
            f.intent(account: AccountID(UUID().uuidString.lowercased()), change: good),
            f.intent(operation: "feed:AAAAAAAA-0000-0000-0000-000000000000", change: good),
            f.intent(operation: "message:" + UUID().uuidString.lowercased(), change: good),
            f.intent(change: ["kind": "bookmark", "enabled": 1]),
            f.intent(change: ["kind": "post_reaction"]),
            f.intent(change: ["kind": "comment_reaction", "comment": "bad", "reaction": NSNull()]),
            f.intent(change: ["kind": "post_reaction", "reaction": "unknown"])
        ]
        for data in invalid {
            await #expect(throws: DatabaseError.decode) {
                _ = try await db.stageFeedCommand(accountID: f.account, intent: data, initialState: "ready")
            }
        }
        let valid = try f.intent(change: good)
        await #expect(throws: DatabaseError.decode) {
            _ = try await db.stageFeedCommand(accountID: f.account, intent: valid, initialState: String(repeating: "a", count: 2049))
        }
        _ = try await db.stageFeedCommand(accountID: f.account, intent: valid, initialState: "ready")
        try f.execute("UPDATE feed_command_outbox SET post_id='00000000-0000-0000-0000-000000000000'")
        await #expect(throws: DatabaseError.decode) { _ = try await db.pendingFeedCommands(accountID: f.account) }
    }

    private struct Fixture {
        let directory: URL
        let path: String
        let account = AccountID(UUID().uuidString.lowercased())
        let post = UUID().uuidString.lowercased()

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            path = directory.appendingPathComponent("account.sqlite").path
        }

        func intent(account: AccountID? = nil, operation: String = "feed:" + UUID().uuidString.lowercased(),
                    change: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "account": (account ?? self.account).rawValue, "post": post, "operation": operation, "change": change
            ], options: [.sortedKeys, .prettyPrinted])
        }

        func execute(_ sql: String) throws {
            try withSQLite { db in
                guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw DatabaseError.decode }
            }
        }

        func integer(_ sql: String) throws -> Int64 {
            try withSQLite { db in
                var query: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else { throw DatabaseError.decode }
                defer { sqlite3_finalize(query) }
                guard sqlite3_step(query) == SQLITE_ROW else { throw DatabaseError.decode }
                return sqlite3_column_int64(query, 0)
            }
        }

        private func withSQLite<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let handle else {
                throw DatabaseError.closed
            }
            defer { sqlite3_close(handle) }
            return try body(handle)
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }
}
