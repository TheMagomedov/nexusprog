import Foundation
import SQLite3
import Testing
import NexusDomain
@testable import NexusPersistence

@Suite("Backend handoff 0035 durable special-media cache")
struct BackendHandoff0035SpecialMediaPersistenceTests {
    @Test("Snapshot and eligible context survive reopen and remain account scoped")
    func durableRoundTripAndIsolation() async throws {
        let path = temporarySpecialMediaDatabasePath("round-trip")
        defer { removeSpecialMediaDatabase(path) }
        let account = AccountID("account-a")
        let context = eligibleContext(account: account, chat: "chat-a")
        let payload = Data(#"{"hash":"state-a","revision":7}"#.utf8)
        do {
            let database = try NexusDatabase(path: path)
            try await database.replaceSpecialMediaSnapshot(
                DurableSpecialMediaSnapshot(
                    accountID: account,
                    library: .gifs,
                    context: context,
                    hash: "state-a",
                    revision: 7,
                    etag: #""gif-7""#,
                    payload: payload
                )
            )
        }

        let reopened = try NexusDatabase(path: path)
        #expect(
            try await reopened.eligibleSpecialMediaContext(accountID: account)
                == context
        )
        let restored = try #require(
            try await reopened.specialMediaSnapshot(
                accountID: account,
                library: .gifs
            )
        )
        #expect(restored.payload == payload)
        #expect(restored.hash == "state-a")
        #expect(restored.revision == 7)
        #expect(restored.etag == #""gif-7""#)
        #expect(
            try await reopened.specialMediaSnapshot(
                accountID: AccountID("account-b"),
                library: .gifs
            ) == nil
        )
        #expect(
            try await reopened.specialMediaSnapshot(
                accountID: account,
                library: .stickers
            ) == nil
        )
    }

    @Test("Changing the eligible chat atomically invalidates chat-bound bases")
    func contextRotationInvalidatesSnapshots() async throws {
        let path = temporarySpecialMediaDatabasePath("context-rotation")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let first = eligibleContext(account: account, chat: "chat-1")
        try await database.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .gifs,
                context: first,
                hash: "state-1",
                revision: 1,
                etag: #""v1""#,
                payload: Data("{}".utf8)
            )
        )

        let second = eligibleContext(account: account, chat: "chat-2")
        try await database.rememberEligibleSpecialMediaContext(second)

        #expect(
            try await database.eligibleSpecialMediaContext(accountID: account)
                == second
        )
        #expect(
            try await database.specialMediaSnapshot(
                accountID: account,
                library: .gifs
            ) == nil
        )
    }

    @Test("Secret, E2EE, and read-only channel contexts fail closed")
    func ineligibleContextsAreRejected() async throws {
        let path = temporarySpecialMediaDatabasePath("eligibility")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let secret = DurableSpecialMediaContext(
            accountID: account,
            chatID: ChatID("secret"),
            currentUserID: UserID("me"),
            chatKind: .secret,
            role: .member,
            isEndToEndEncrypted: false
        )
        let encrypted = DurableSpecialMediaContext(
            accountID: account,
            chatID: ChatID("personal"),
            currentUserID: UserID("me"),
            chatKind: .personal,
            role: .member,
            isEndToEndEncrypted: true
        )
        let subscriber = DurableSpecialMediaContext(
            accountID: account,
            chatID: ChatID("channel"),
            currentUserID: UserID("me"),
            chatKind: .channel,
            role: .subscriber,
            isEndToEndEncrypted: false
        )

        await #expect(throws: DatabaseError.self) {
            try await database.rememberEligibleSpecialMediaContext(secret)
        }
        await #expect(throws: DatabaseError.self) {
            try await database.rememberEligibleSpecialMediaContext(encrypted)
        }
        await #expect(throws: DatabaseError.self) {
            try await database.rememberEligibleSpecialMediaContext(subscriber)
        }
        #expect(
            try await database.eligibleSpecialMediaContext(accountID: account)
                == nil
        )
    }

    @Test("Rollback/equal-revision substitution and oversized payload are rejected")
    func monotonicAndBoundedWrites() async throws {
        let path = temporarySpecialMediaDatabasePath("bounds")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let context = eligibleContext(account: account, chat: "chat")
        func record(
            hash: String,
            revision: Int,
            payload: Data = Data("{}".utf8)
        ) -> DurableSpecialMediaSnapshot {
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .stickers,
                context: context,
                hash: hash,
                revision: revision,
                etag: nil,
                payload: payload
            )
        }
        try await database.replaceSpecialMediaSnapshot(
            record(hash: "state-4", revision: 4)
        )
        await #expect(throws: DatabaseError.self) {
            try await database.replaceSpecialMediaSnapshot(
                record(hash: "state-3", revision: 3)
            )
        }
        await #expect(throws: DatabaseError.self) {
            try await database.replaceSpecialMediaSnapshot(
                record(hash: "substituted", revision: 4)
            )
        }
        try await database.replaceSpecialMediaSnapshot(record(
            hash: "state-5",
            revision: 5,
            payload: Data(repeating: 0x41, count: 5 * 1_024 * 1_024)
        ))
        await #expect(throws: DatabaseError.self) {
            try await database.replaceSpecialMediaSnapshot(record(
                hash: "state-6",
                revision: 6,
                payload: Data(repeating: 0x41, count: 8 * 1_024 * 1_024 + 1)
            ))
        }
        let current = try #require(
            try await database.specialMediaSnapshot(
                accountID: account,
                library: .stickers
            )
        )
        #expect(current.hash == "state-5")
        #expect(current.revision == 5)
    }

    @Test("Signed URL payload rotation uses an exact atomic compare-and-swap")
    func exactPayloadCompareAndSwap() async throws {
        let path = temporarySpecialMediaDatabasePath("payload-cas")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let context = eligibleContext(account: account, chat: "chat")
        let original = Data(#"{"url":"https://cdn.test/old"}"#.utf8)
        let rotated = Data(#"{"url":"https://cdn.test/new"}"#.utf8)
        let stale = Data(#"{"url":"https://cdn.test/stale"}"#.utf8)
        func record(_ payload: Data, hash: String = "state") ->
            DurableSpecialMediaSnapshot
        {
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .gifs,
                context: context,
                hash: hash,
                revision: 9,
                etag: #""gif-9""#,
                payload: payload
            )
        }
        try await database.replaceSpecialMediaSnapshot(record(original))
        let before = try #require(
            try await database.specialMediaSnapshot(
                accountID: account,
                library: .gifs
            )
        )
        #expect(before.context == context)
        #expect(before.hash == "state")
        #expect(before.revision == 9)
        #expect(before.etag == #""gif-9""#)
        #expect(before.payload == original)

        #expect(try await database.compareAndSwapSpecialMediaSnapshot(
            record(rotated),
            expectedPayload: original
        ))
        #expect(!(try await database.compareAndSwapSpecialMediaSnapshot(
            record(stale),
            expectedPayload: original
        )))
        #expect(!(try await database.compareAndSwapSpecialMediaSnapshot(
            record(stale, hash: "substituted"),
            expectedPayload: rotated
        )))

        let current = try #require(
            try await database.specialMediaSnapshot(
                accountID: account,
                library: .gifs
            )
        )
        #expect(current.payload == rotated)
        #expect(current.hash == "state")
        #expect(current.revision == 9)
        #expect(current.etag == #""gif-9""#)
    }

    @Test("Equal library state preserves rotated payload and updates only ETag")
    func equalStateReplacementPreservesRotatedPayload() async throws {
        let path = temporarySpecialMediaDatabasePath("equal-state-etag")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let context = eligibleContext(account: account, chat: "chat")
        let original = Data(#"{"url":"https://cdn.test/old"}"#.utf8)
        let rotated = Data(#"{"url":"https://cdn.test/new"}"#.utf8)
        let staleSync = Data(#"{"url":"https://cdn.test/old"}"#.utf8)
        func record(
            _ payload: Data,
            etag: String
        ) -> DurableSpecialMediaSnapshot {
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .gifs,
                context: context,
                hash: "state",
                revision: 9,
                etag: etag,
                payload: payload
            )
        }

        try await database.replaceSpecialMediaSnapshot(
            record(original, etag: #""gif-9""#)
        )
        #expect(try await database.compareAndSwapSpecialMediaSnapshot(
            record(rotated, etag: #""gif-9""#),
            expectedPayload: original
        ))

        try await database.replaceSpecialMediaSnapshot(
            record(staleSync, etag: #""gif-9-refresh""#)
        )

        let current = try #require(
            try await database.specialMediaSnapshot(
                accountID: account,
                library: .gifs
            )
        )
        #expect(current.payload == rotated)
        #expect(current.etag == #""gif-9-refresh""#)
        #expect(current.hash == "state")
        #expect(current.revision == 9)
    }

    @Test("Cancelled stale context work cannot reclaim a newer context")
    func cancelledStaleContextCannotMutate() async throws {
        let path = temporarySpecialMediaDatabasePath("cancelled-context")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let stale = eligibleContext(account: account, chat: "chat-stale")
        let current = eligibleContext(account: account, chat: "chat-current")
        try await database.rememberEligibleSpecialMediaContext(current)

        let staleTask = Task {
            withUnsafeCurrentTask { task in task?.cancel() }
            try await database.rememberEligibleSpecialMediaContext(stale)
        }
        await #expect(throws: CancellationError.self) {
            try await staleTask.value
        }

        #expect(
            try await database.eligibleSpecialMediaContext(accountID: account)
                == current
        )
        await #expect(throws: DatabaseError.self) {
            try await database.replaceSpecialMediaSnapshot(
                DurableSpecialMediaSnapshot(
                    accountID: account,
                    library: .gifs,
                    context: stale,
                    hash: "stale",
                    revision: 1,
                    etag: nil,
                    payload: Data("{}".utf8)
                )
            )
        }
        #expect(
            try await database.eligibleSpecialMediaContext(accountID: account)
                == current
        )
    }

    @Test("A cached chat becoming secret invalidates its context and snapshots")
    func cachedChatPolicyChangeInvalidatesContext() async throws {
        let path = temporarySpecialMediaDatabasePath("policy-change")
        defer { removeSpecialMediaDatabase(path) }
        let database = try NexusDatabase(path: path)
        let account = AccountID("account")
        let chatID = ChatID("chat")
        try await database.upsert([ChatSummary(
            accountID: account,
            chatID: chatID,
            kind: .personal,
            title: "Eligible",
            role: .member,
            version: 1
        )])
        let context = eligibleContext(account: account, chat: chatID.rawValue)
        try await database.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .gifs,
                context: context,
                hash: "eligible",
                revision: 1,
                etag: nil,
                payload: Data("{}".utf8)
            )
        )

        try await database.upsert([ChatSummary(
            accountID: account,
            chatID: chatID,
            kind: .secret,
            title: "Secret",
            role: .member,
            version: 2
        )])

        #expect(try await database.eligibleSpecialMediaContext(
            accountID: account
        ) == nil)
        #expect(try await database.specialMediaSnapshot(
            accountID: account,
            library: .gifs
        ) == nil)
    }

    @Test("v4 database migrates to the durable snapshot schema")
    func v4Migration() async throws {
        let path = temporarySpecialMediaDatabasePath("migration")
        defer { removeSpecialMediaDatabase(path) }
        try createVersionFourDatabase(path)
        let database = try NexusDatabase(path: path)
        let account = AccountID("migrated")
        let context = eligibleContext(account: account, chat: "chat")
        try await database.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .gifs,
                context: context,
                hash: "after-migration",
                revision: 1,
                etag: nil,
                payload: Data("{}".utf8)
            )
        )
        #expect(
            try await database.specialMediaSnapshot(
                accountID: account,
                library: .gifs
            )?.hash == "after-migration"
        )
    }

    @Test("v5 snapshot table migrates from four to eight MiB")
    func v5PayloadCeilingMigration() async throws {
        let path = temporarySpecialMediaDatabasePath("migration-v5")
        defer { removeSpecialMediaDatabase(path) }
        try createVersionFiveSpecialMediaDatabase(path)
        let database = try NexusDatabase(path: path)
        let account = AccountID("migrated-v5")
        let context = eligibleContext(account: account, chat: "chat")
        try await database.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: account,
                library: .stickers,
                context: context,
                hash: "five-mib",
                revision: 1,
                etag: nil,
                payload: Data(repeating: 0x42, count: 5 * 1_024 * 1_024)
            )
        )
        #expect(try await database.specialMediaSnapshot(
            accountID: account,
            library: .stickers
        )?.payload.count == 5 * 1_024 * 1_024)
    }
}

private func eligibleContext(
    account: AccountID,
    chat: String
) -> DurableSpecialMediaContext {
    DurableSpecialMediaContext(
        accountID: account,
        chatID: ChatID(chat),
        currentUserID: UserID("me"),
        chatKind: .personal,
        role: .member,
        isEndToEndEncrypted: false
    )
}

private func temporarySpecialMediaDatabasePath(_ prefix: String) -> String {
    FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString).sqlite").path
}

private func removeSpecialMediaDatabase(_ path: String) {
    for candidate in [path, "\(path)-wal", "\(path)-shm"] {
        try? FileManager.default.removeItem(atPath: candidate)
    }
}

private func createVersionFourDatabase(_ path: String) throws {
    var connection: OpaquePointer?
    let status = sqlite3_open_v2(
        path,
        &connection,
        SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE,
        nil
    )
    guard status == SQLITE_OK, let connection else {
        throw DatabaseError.open(code: status, message: "test open failed")
    }
    defer { sqlite3_close(connection) }
    var errorMessage: UnsafeMutablePointer<CChar>?
    let result = sqlite3_exec(
        connection,
        legacySpecialMediaMessagesSchema + "PRAGMA user_version = 4;",
        nil,
        nil,
        &errorMessage
    )
    guard result == SQLITE_OK else {
        let message = errorMessage.map { String(cString: $0) }
            ?? "test SQL failed"
        sqlite3_free(errorMessage)
        throw DatabaseError.execute(
            code: result,
            message: message,
            sql: "PRAGMA user_version = 4"
        )
    }
}

private func createVersionFiveSpecialMediaDatabase(_ path: String) throws {
    var connection: OpaquePointer?
    let status = sqlite3_open_v2(
        path,
        &connection,
        SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE,
        nil
    )
    guard status == SQLITE_OK, let connection else {
        throw DatabaseError.open(code: status, message: "test open failed")
    }
    defer { sqlite3_close(connection) }
    let sql = """
        PRAGMA foreign_keys = ON;
        \(legacySpecialMediaMessagesSchema)
        CREATE TABLE special_media_contexts(
            account_id TEXT NOT NULL PRIMARY KEY,
            chat_id TEXT NOT NULL,
            current_user_id TEXT NOT NULL,
            chat_kind TEXT NOT NULL,
            role TEXT NOT NULL,
            is_e2ee INTEGER NOT NULL DEFAULT 0 CHECK(is_e2ee = 0),
            updated_at REAL NOT NULL,
            CHECK(length(account_id) BETWEEN 1 AND 512),
            CHECK(length(chat_id) BETWEEN 1 AND 512),
            CHECK(length(current_user_id) BETWEEN 1 AND 512)
        ) WITHOUT ROWID;
        CREATE TABLE special_media_snapshots(
            account_id TEXT NOT NULL,
            library TEXT NOT NULL CHECK(library IN ('gifs', 'stickers')),
            context_chat_id TEXT NOT NULL,
            context_current_user_id TEXT NOT NULL,
            context_chat_kind TEXT NOT NULL,
            context_role TEXT NOT NULL,
            context_is_e2ee INTEGER NOT NULL DEFAULT 0
                CHECK(context_is_e2ee = 0),
            state_hash TEXT NOT NULL,
            revision INTEGER NOT NULL CHECK(revision >= 0),
            etag TEXT,
            payload BLOB NOT NULL,
            updated_at REAL NOT NULL,
            PRIMARY KEY(account_id, library),
            FOREIGN KEY(account_id) REFERENCES special_media_contexts(account_id)
                ON DELETE CASCADE,
            CHECK(length(state_hash) BETWEEN 1 AND 128),
            CHECK(length(etag) <= 1024),
            CHECK(length(payload) BETWEEN 1 AND 4194304)
        ) WITHOUT ROWID;
        PRAGMA user_version = 5;
        """
    var errorMessage: UnsafeMutablePointer<CChar>?
    let result = sqlite3_exec(connection, sql, nil, nil, &errorMessage)
    guard result == SQLITE_OK else {
        let message = errorMessage.map { String(cString: $0) }
            ?? "test SQL failed"
        sqlite3_free(errorMessage)
        throw DatabaseError.execute(code: result, message: message, sql: sql)
    }
}

// Versioned fixtures must contain the baseline message table that existed
// since schema v1; later history/outbox migrations legitimately index it.
private let legacySpecialMediaMessagesSchema = """
    CREATE TABLE messages(
        account_id TEXT NOT NULL,
        chat_id TEXT NOT NULL,
        stable_id TEXT NOT NULL,
        server_id TEXT,
        client_id TEXT NOT NULL,
        sequence INTEGER,
        created_at REAL NOT NULL,
        version INTEGER NOT NULL DEFAULT 0,
        tombstone INTEGER NOT NULL DEFAULT 0,
        payload BLOB NOT NULL,
        PRIMARY KEY(account_id, chat_id, stable_id),
        UNIQUE(account_id, chat_id, client_id),
        UNIQUE(account_id, chat_id, server_id)
    ) WITHOUT ROWID;
    """
