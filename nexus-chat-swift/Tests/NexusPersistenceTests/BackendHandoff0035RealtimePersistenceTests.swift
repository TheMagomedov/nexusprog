import Foundation
import SQLite3
import Testing
@testable import NexusPersistence
import NexusDomain

@Suite("Backend handoff 0035 realtime persistence")
struct BackendHandoff0035RealtimePersistenceTests {
    @Test("A fresh account has no durable realtime boundary")
    func freshCheckpoint() async throws {
        let path = temporaryDatabasePath("realtime-fresh")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)

        let checkpoint = try await database.realtimeCheckpoint(
            accountID: AccountID("fresh")
        )

        #expect(checkpoint.appliedCursor == nil)
        #expect(checkpoint.pendingReconciliationScopes.isEmpty)
    }

    @Test("Only an exact event and cursor replay is idempotent")
    func commitAndDuplicateIdempotency() async throws {
        let path = temporaryDatabasePath("realtime-duplicate")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        #expect(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-1"),
            cursor: 41,
            pendingReconciliationScopes: ["chats", "messages"]
        ))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 41,
                pendingReconciliationScopes: ["chats", "messages"]
            ))

        // An exact replay must not mutate the cursor or attach scopes from a
        // conflicting duplicate envelope.
        #expect(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-1"),
            cursor: 41,
            pendingReconciliationScopes: ["gif_library"]
        ) == false)

        // Reusing a known event ID cannot be used to make the client ACK an
        // uncommitted cursor jump.
        await #expect(throws: DatabaseError.decode) {
            try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-1"),
                cursor: 999,
                pendingReconciliationScopes: ["gif_library"]
            )
        }
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 41,
                pendingReconciliationScopes: ["chats", "messages"]
            ))
    }

    @Test("New events reject stale or reused cursors and accept cursor gaps")
    func cursorMonotonicityAndGaps() async throws {
        let path = temporaryDatabasePath("realtime-cursors")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        #expect(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-10"),
            cursor: 10,
            pendingReconciliationScopes: []
        ))

        await #expect(throws: DatabaseError.decode) {
            try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-equal"),
                cursor: 10,
                pendingReconciliationScopes: ["messages"]
            )
        }
        await #expect(throws: DatabaseError.decode) {
            try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-stale"),
                cursor: 9,
                pendingReconciliationScopes: ["messages"]
            )
        }

        // Cursors are cumulative transport positions, not contiguous entity
        // versions, so a forward gap is valid and must be durable.
        #expect(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-100"),
            cursor: 100,
            pendingReconciliationScopes: ["messages"]
        ))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 100,
                pendingReconciliationScopes: ["messages"]
            ))
    }

    @Test("Scopes are unioned durably and reconciled selectively")
    func scopeUnionAndSelectiveReconciliation() async throws {
        let path = temporaryDatabasePath("realtime-scopes")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-1"),
            cursor: 1,
            pendingReconciliationScopes: ["chats", "messages"]
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-2"),
            cursor: 2,
            pendingReconciliationScopes: ["gif_library", "messages"]
        )
        #expect(
            try await database.realtimeCheckpoint(accountID: accountID)
                .pendingReconciliationScopes
                == ["chats", "gif_library", "messages"]
        )

        try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"]
        )
        #expect(
            try await database.realtimeCheckpoint(accountID: accountID)
                .pendingReconciliationScopes
                == ["chats", "gif_library"]
        )

        // Completing a scope that was never pending is a harmless no-op and
        // must not discard future/unknown work.
        try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["chats", "sticker_library"]
        )
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 2,
                pendingReconciliationScopes: ["gif_library"]
            ))
    }

    @Test("Live scope clearing refuses a cursor race")
    func conditionalScopeReconciliation() async throws {
        let path = temporaryDatabasePath("realtime-scope-cas")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-1"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-2"),
            cursor: 2,
            pendingReconciliationScopes: ["messages"]
        )

        #expect(!(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"],
            ifAppliedCursorEquals: 1
        )))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 2,
                pendingReconciliationScopes: ["messages"]
            ))
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"],
            ifAppliedCursorEquals: 2
        ))
    }

    @Test("Replay reset installs its cursor only after every other scope closes")
    func replayResetCompletionBoundary() async throws {
        let path = temporaryDatabasePath("realtime-reset-boundary")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event"),
            cursor: 5_000,
            pendingReconciliationScopes: ["chats"]
        )
        try await database.requireRealtimeReconciliation(
            accountID: accountID,
            scopes: ["replay_reset"]
        )

        #expect(!(try await database.completeRealtimeReplayReset(
            accountID: accountID,
            reconciledCursor: 1_200,
            ifAppliedCursorEquals: 5_000
        )))
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["chats"],
            ifAppliedCursorEquals: 5_000
        ))
        #expect(try await database.completeRealtimeReplayReset(
            accountID: accountID,
            reconciledCursor: 1_200,
            ifAppliedCursorEquals: 5_000
        ))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(appliedCursor: 1_200))
    }

    @Test("Replay message invalidation preserves outbox, draft and checkpoint")
    func replayMessageProjectionInvalidation() async throws {
        let path = temporaryDatabasePath("realtime-message-invalidation")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let chatID = ChatID("chat")
        let acceptedClientID = ClientMessageID("accepted-client")
        let queuedClientID = ClientMessageID("queued-client")
        let accepted = Message(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: acceptedClientID,
            senderID: UserID("me"),
            content: .text("accepted"),
            createdAt: Date(timeIntervalSince1970: 1),
            deliveryState: .submitting,
            isOutgoing: true
        )
        let queued = Message(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: queuedClientID,
            senderID: UserID("me"),
            content: .text("queued"),
            createdAt: Date(timeIntervalSince1970: 2),
            deliveryState: .queued,
            isOutgoing: true
        )
        try await database.upsert([accepted, queued])
        try await database.acknowledge(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: acceptedClientID,
            serverMessageID: MessageID("server-accepted"),
            sequence: 10,
            version: 1
        )
        try await database.saveDraft(
            "draft",
            accountID: accountID,
            chatID: chatID
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("reset-event"),
            cursor: 50,
            pendingReconciliationScopes: ["messages", "replay_reset"]
        )

        try await database.invalidateAuthoritativeMessageProjection(
            accountID: accountID
        )

        let remaining = try await database.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        )
        #expect(remaining.map(\.clientMessageID) == [queuedClientID])
        #expect(try await database.draft(
            accountID: accountID,
            chatID: chatID
        ) == "draft")
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 50,
                pendingReconciliationScopes: ["messages", "replay_reset"]
            ))
    }

    @Test("Version three migrates conservatively and survives a reopen")
    func migrationAndReopen() async throws {
        let path = temporaryDatabasePath("realtime-migration")
        defer { removeDatabase(at: path) }
        let accountID = AccountID("account")

        // Recreate the exact v3 receipt shape while retaining a durable v3
        // checkpoint. Its event ID is known, but its exact cursor association
        // was not stored by that schema.
        do {
            let current = try NexusDatabase(path: path)
            #expect(try await current.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("legacy-event"),
                cursor: 72,
                pendingReconciliationScopes: ["chats"]
            ))
        }
        try downgradeFixtureToVersionThree(at: path)

        do {
            let migrated = try NexusDatabase(path: path)
            #expect(try await migrated.realtimeCheckpoint(
                accountID: accountID
            ) == RealtimeCheckpoint(
                appliedCursor: 72,
                pendingReconciliationScopes: ["chats"]
            ))
            // Migration cannot infer an exact cursor for a legacy receipt, so
            // even the apparent same-cursor replay must fail closed.
            await #expect(throws: DatabaseError.decode) {
                try await migrated.commitRealtimeEvent(
                    accountID: accountID,
                    eventID: EventID("legacy-event"),
                    cursor: 72,
                    pendingReconciliationScopes: ["chats"]
                )
            }
            #expect(try await migrated.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-after-migration"),
                cursor: 73,
                pendingReconciliationScopes: ["chats"]
            ))
        }

        let reopened = try NexusDatabase(path: path)
        #expect(try await reopened.realtimeCheckpoint(
            accountID: accountID
        ) == RealtimeCheckpoint(
            appliedCursor: 73,
            pendingReconciliationScopes: ["chats"]
        ))
        #expect(try await reopened.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-after-migration"),
            cursor: 73,
            pendingReconciliationScopes: []
        ) == false)
        await #expect(throws: DatabaseError.decode) {
            try await reopened.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-after-migration"),
                cursor: 700,
                pendingReconciliationScopes: []
            )
        }
    }

    @Test("Generic durable receipts cannot impersonate realtime receipts")
    func genericReceiptIsolation() async throws {
        let path = temporaryDatabasePath("realtime-generic-receipt")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let eventID = EventID("generic-event")

        try await database.markApplied(
            accountID: accountID,
            eventID: eventID,
            entityKey: "message:1",
            version: 1
        )
        #expect(try await database.admit(
            accountID: accountID,
            eventID: eventID,
            entityKey: "message:1",
            version: 1
        ) == .duplicate)

        // Generic receipts intentionally carry NULL realtime_cursor. They
        // remain valid for DurableEventStore, but cannot authorize a WS ACK.
        await #expect(throws: DatabaseError.decode) {
            try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: eventID,
                cursor: 1,
                pendingReconciliationScopes: ["messages"]
            )
        }
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(appliedCursor: nil))
    }

    @Test("Account purge resets only that account's realtime state")
    func accountPurgeAndIsolation() async throws {
        let path = temporaryDatabasePath("realtime-account-purge")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let first = AccountID("first")
        let second = AccountID("second")

        _ = try await database.commitRealtimeEvent(
            accountID: first,
            eventID: EventID("first-event"),
            cursor: 50,
            pendingReconciliationScopes: ["messages"]
        )
        _ = try await database.commitRealtimeEvent(
            accountID: second,
            eventID: EventID("second-event"),
            cursor: 80,
            pendingReconciliationScopes: ["chats"]
        )

        try await database.purgeAccount(first)

        #expect(try await database.realtimeCheckpoint(accountID: first)
            == RealtimeCheckpoint(appliedCursor: nil))
        #expect(try await database.realtimeCheckpoint(accountID: second)
            == RealtimeCheckpoint(
                appliedCursor: 80,
                pendingReconciliationScopes: ["chats"]
            ))
        // Confirmed deletion is a process-lifetime privacy boundary. A late
        // websocket callback cannot rebuild the deleted account.
        #expect(!(try await database.commitRealtimeEvent(
            accountID: first,
            eventID: EventID("first-event"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        )))
        #expect(try await database.realtimeCheckpoint(accountID: first)
            == RealtimeCheckpoint(appliedCursor: nil))
    }

    @Test("Purging message cache also resets its realtime replay boundary")
    func messageCachePurgeResetsRealtimeBoundary() async throws {
        let path = temporaryDatabasePath("realtime-message-purge")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let first = AccountID("first")
        let second = AccountID("second")

        _ = try await database.commitRealtimeEvent(
            accountID: first,
            eventID: EventID("first-event"),
            cursor: 50,
            pendingReconciliationScopes: ["messages"]
        )
        _ = try await database.commitRealtimeEvent(
            accountID: second,
            eventID: EventID("second-event"),
            cursor: 80,
            pendingReconciliationScopes: ["chats"]
        )

        try await database.purgeMessageCache(first)

        #expect(try await database.realtimeCheckpoint(accountID: first)
            == RealtimeCheckpoint(appliedCursor: nil))
        #expect(try await database.realtimeCheckpoint(accountID: second)
            == RealtimeCheckpoint(
                appliedCursor: 80,
                pendingReconciliationScopes: ["chats"]
            ))
        #expect(try await database.commitRealtimeEvent(
            accountID: first,
            eventID: EventID("first-event"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        ))
    }
}

private enum RealtimePersistenceFixtureError: Error {
    case sqlite(String)
}

private func temporaryDatabasePath(_ prefix: String) -> String {
    FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString).sqlite").path
}

private func removeDatabase(at path: String) {
    let fileManager = FileManager.default
    for candidate in [path, "\(path)-wal", "\(path)-shm"] {
        try? fileManager.removeItem(atPath: candidate)
    }
}

private func downgradeFixtureToVersionThree(at path: String) throws {
    var connection: OpaquePointer?
    let openStatus = sqlite3_open_v2(
        path,
        &connection,
        SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
        nil
    )
    guard openStatus == SQLITE_OK, let connection else {
        if let connection { sqlite3_close(connection) }
        throw RealtimePersistenceFixtureError.sqlite(
            "Unable to open v3 fixture (SQLite \(openStatus))"
        )
    }
    defer { sqlite3_close(connection) }

    var errorMessage: UnsafeMutablePointer<CChar>?
    let status = sqlite3_exec(
        connection,
        """
        BEGIN IMMEDIATE;
        CREATE TABLE processed_events_v3(
            account_id TEXT NOT NULL,
            event_id TEXT NOT NULL,
            processed_at REAL NOT NULL,
            PRIMARY KEY(account_id, event_id)
        ) WITHOUT ROWID;
        INSERT INTO processed_events_v3(account_id, event_id, processed_at)
        SELECT account_id, event_id, processed_at FROM processed_events;
        DROP TABLE processed_events;
        ALTER TABLE processed_events_v3 RENAME TO processed_events;
        PRAGMA user_version = 3;
        COMMIT;
        """,
        nil,
        nil,
        &errorMessage
    )
    guard status == SQLITE_OK else {
        let message = errorMessage.map { String(cString: $0) }
            ?? String(cString: sqlite3_errmsg(connection))
        sqlite3_free(errorMessage)
        throw RealtimePersistenceFixtureError.sqlite(message)
    }
}
