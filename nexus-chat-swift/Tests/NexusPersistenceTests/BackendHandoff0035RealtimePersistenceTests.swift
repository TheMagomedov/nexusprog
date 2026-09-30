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
                causalRevision: 1,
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
                causalRevision: 1,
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
                causalRevision: 2,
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

        var checkpoint = try await database.realtimeCheckpoint(
            accountID: accountID
        )
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"],
            ifAppliedCursorEquals: checkpoint.appliedCursor,
            ifCausalRevisionEquals: checkpoint.causalRevision
        ) == 3)
        #expect(
            try await database.realtimeCheckpoint(accountID: accountID)
                .pendingReconciliationScopes
                == ["chats", "gif_library"]
        )

        // Completing a scope that was never pending is a harmless no-op and
        // must not discard future/unknown work.
        checkpoint = try await database.realtimeCheckpoint(
            accountID: accountID
        )
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["chats", "sticker_library"],
            ifAppliedCursorEquals: checkpoint.appliedCursor,
            ifCausalRevisionEquals: checkpoint.causalRevision
        ) == 4)
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 2,
                causalRevision: 4,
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

        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"],
            ifAppliedCursorEquals: 1,
            ifCausalRevisionEquals: 2
        ) == nil)
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 2,
                causalRevision: 2,
                pendingReconciliationScopes: ["messages"]
            ))
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"],
            ifAppliedCursorEquals: 2,
            ifCausalRevisionEquals: 2
        ) == 3)
    }

    @Test("Re-required same scope at one cursor defeats stale completion")
    func sameScopeControlInvalidationAdvancesCausalRevision() async throws {
        let path = temporaryDatabasePath("realtime-same-scope-cas")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event"),
            cursor: 10,
            pendingReconciliationScopes: ["messages"]
        )
        let stale = try await database.realtimeCheckpoint(
            accountID: accountID
        )

        // The union is identical, but this is a newer authoritative refresh
        // requirement and must invalidate the in-flight completion token.
        try await database.requireRealtimeReconciliation(
            accountID: accountID,
            scopes: ["messages"]
        )
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["messages"],
            ifAppliedCursorEquals: stale.appliedCursor,
            ifCausalRevisionEquals: stale.causalRevision
        ) == nil)
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 10,
                causalRevision: 2,
                pendingReconciliationScopes: ["messages"]
            ))
    }

    @Test("Disjoint exact scopes finish after deterministic CAS retry")
    func disjointScopeCASRetryDoesNotStrandWork() async throws {
        let path = temporaryDatabasePath("realtime-disjoint-cas")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let first = DurableRealtimeReconciliationScope.messages(
            chatID: ChatID("chat-a")
        )
        let second = DurableRealtimeReconciliationScope.messages(
            chatID: ChatID("chat-b")
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event"),
            cursor: 1,
            pendingReconciliationScopes: [first, second]
        )
        let sharedSnapshot = try await database.realtimeCheckpoint(
            accountID: accountID
        )

        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: [first],
            ifAppliedCursorEquals: sharedSnapshot.appliedCursor,
            ifCausalRevisionEquals: sharedSnapshot.causalRevision
        ) == 2)
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: [second],
            ifAppliedCursorEquals: sharedSnapshot.appliedCursor,
            ifCausalRevisionEquals: sharedSnapshot.causalRevision
        ) == nil)

        let retrySnapshot = try await database.realtimeCheckpoint(
            accountID: accountID
        )
        #expect(retrySnapshot.pendingReconciliationScopes == [second])
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: [second],
            ifAppliedCursorEquals: retrySnapshot.appliedCursor,
            ifCausalRevisionEquals: retrySnapshot.causalRevision
        ) == 3)
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(appliedCursor: 1, causalRevision: 3))
    }

    @Test("Broad transform chains its token into other projection clearing")
    func broadAndOtherProjectionReconcileInOnePass() async throws {
        let path = temporaryDatabasePath("realtime-broad-chain")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let chatID = ChatID("chat")
        let message = Message(
            accountID: accountID,
            chatID: chatID,
            messageID: MessageID("server"),
            clientMessageID: ClientMessageID("client"),
            senderID: UserID("peer"),
            content: .text("cached"),
            createdAt: Date(timeIntervalSince1970: 1),
            sequence: 1,
            deliveryState: .accepted,
            isOutgoing: false
        )
        try await database.upsert([message])
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event"),
            cursor: 7,
            pendingReconciliationScopes: ["messages", "profile"]
        )

        let broadResult = try await database
            .markBroadRealtimeMessagesReconciled(
                accountID: accountID,
                refreshedChatIDs: [chatID],
                ifAppliedCursorEquals: 7,
                ifCausalRevisionEquals: 1
            )
        guard case let .applied(causalRevision) = broadResult else {
            Issue.record("Broad message transform did not commit")
            return
        }
        #expect(causalRevision == 2)
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["profile"],
            ifAppliedCursorEquals: 7,
            ifCausalRevisionEquals: causalRevision
        ) == 3)
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(appliedCursor: 7, causalRevision: 3))
        #expect(try await database.messages(
            accountID: accountID,
            chatID: chatID,
            beforeSequence: nil,
            limit: 20
        ) == [message])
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
            ifAppliedCursorEquals: 5_000,
            ifCausalRevisionEquals: 2
        )))
        #expect(try await database.markRealtimeReconciled(
            accountID: accountID,
            scopes: ["chats"],
            ifAppliedCursorEquals: 5_000,
            ifCausalRevisionEquals: 2
        ) == 3)
        #expect(try await database.completeRealtimeReplayReset(
            accountID: accountID,
            reconciledCursor: 1_200,
            ifAppliedCursorEquals: 5_000,
            ifCausalRevisionEquals: 3
        ))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 1_200,
                causalRevision: 4
            ))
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
                causalRevision: 1,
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
                causalRevision: 0,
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
            causalRevision: 1,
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
                causalRevision: 1,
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
                causalRevision: 1,
                pendingReconciliationScopes: ["chats"]
            ))
        #expect(try await database.commitRealtimeEvent(
            accountID: first,
            eventID: EventID("first-event"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        ))
    }

    @Test("Exact chat scope survives another chat reconciliation and reopen")
    func exactChatScopeSelectiveCASAndRestart() async throws {
        let path = temporaryDatabasePath("realtime-entity-scope")
        defer { removeDatabase(at: path) }
        let accountID = AccountID("account")
        let firstScope = DurableRealtimeReconciliationScope.messages(
            chatID: ChatID("chat-a")
        )
        let secondScope = DurableRealtimeReconciliationScope.messages(
            chatID: ChatID("chat-b")
        )

        do {
            let database = try NexusDatabase(path: path)
            _ = try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-a"),
                cursor: 1,
                pendingReconciliationScopes: ["chats", firstScope]
            )
            _ = try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-b"),
                cursor: 2,
                pendingReconciliationScopes: ["chats", secondScope]
            )

            #expect(try await database.markRealtimeReconciled(
                accountID: accountID,
                scopes: [secondScope],
                ifAppliedCursorEquals: 1,
                ifCausalRevisionEquals: 2
            ) == nil)
            try await database.requireRealtimeReconciliation(
                accountID: accountID,
                scopes: ["stories"]
            )
            #expect(try await database.markRealtimeReconciled(
                accountID: accountID,
                scopes: [secondScope],
                ifAppliedCursorEquals: 2,
                ifCausalRevisionEquals: 3
            ) == 4)
            #expect(try await database.realtimeCheckpoint(accountID: accountID)
                == RealtimeCheckpoint(
                    appliedCursor: 2,
                    causalRevision: 4,
                    pendingReconciliationScopes: [
                        "chats", "stories", firstScope,
                    ]
                ))
        }

        let reopened = try NexusDatabase(path: path)
        #expect(try await reopened.realtimeCheckpoint(accountID: accountID)
            == RealtimeCheckpoint(
                appliedCursor: 2,
                causalRevision: 4,
                pendingReconciliationScopes: [
                    "chats", "stories", firstScope,
                ]
            ))
    }

    @Test("Entity scopes compact deterministically at the explicit bound")
    func entityScopeBoundAndCompaction() async throws {
        let path = temporaryDatabasePath("realtime-scope-bound")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        for offset in 0..<NexusDatabase.maximumPendingRealtimeScopeCount {
            _ = try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("event-\(offset)"),
                cursor: Int64(offset + 1),
                pendingReconciliationScopes: [
                    .messages(chatID: ChatID("chat-\(offset)")),
                ]
            )
        }
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            .pendingReconciliationScopes.count
            == NexusDatabase.maximumPendingRealtimeScopeCount)

        let overflow = NexusDatabase.maximumPendingRealtimeScopeCount
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("event-\(overflow)"),
            cursor: Int64(overflow + 1),
            pendingReconciliationScopes: [
                .messages(chatID: ChatID("chat-\(overflow)")),
            ]
        )
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            .pendingReconciliationScopes == ["messages"])
    }

    @Test("Broad message recovery preserves timeline, draft and file outbox")
    func broadMessageRecoveryIsNonDestructive() async throws {
        let path = temporaryDatabasePath("realtime-broad-messages")
        defer { removeDatabase(at: path) }
        let source = FileManager.default.temporaryDirectory.appending(
            path: "realtime-outbox-\(UUID().uuidString).bin"
        )
        defer { try? FileManager.default.removeItem(at: source) }
        try Data([1, 2, 3, 4]).write(to: source, options: .atomic)

        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let firstChat = ChatID("chat-a")
        let secondChat = ChatID("chat-b")
        let accepted = Message(
            accountID: accountID,
            chatID: firstChat,
            messageID: MessageID("server-a"),
            clientMessageID: ClientMessageID("client-a"),
            senderID: UserID("peer"),
            content: .text("offline history"),
            createdAt: Date(timeIntervalSince1970: 1),
            sequence: 1,
            deliveryState: .accepted,
            isOutgoing: false
        )
        try await database.upsert([accepted])
        let queued = Message(
            accountID: accountID,
            chatID: secondChat,
            clientMessageID: ClientMessageID("client-b"),
            senderID: UserID("me"),
            content: .media(caption: nil, attachments: [
                MediaAttachment(
                    assetID: AssetID("asset-b"),
                    kind: .document,
                    fileName: "queued.bin",
                    mimeType: "application/octet-stream",
                    byteCount: 4
                ),
            ]),
            createdAt: Date(timeIntervalSince1970: 2),
            deliveryState: .queued,
            isOutgoing: true
        )
        let staged = try await database.stageOrdinaryAttachment(
            sourceFileURL: source,
            expectedByteCount: 4,
            message: queued,
            payload: Data([0x7B, 0x7D])
        )
        try await database.saveDraft(
            "durable draft",
            accountID: accountID,
            chatID: secondChat
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("broad-event"),
            cursor: 10,
            pendingReconciliationScopes: ["messages"]
        )

        #expect(try await database.markBroadRealtimeMessagesReconciled(
            accountID: accountID,
            refreshedChatIDs: [firstChat],
            ifAppliedCursorEquals: 10,
            ifCausalRevisionEquals: 1
        ) == .applied(causalRevision: 2))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            .pendingReconciliationScopes == [
                .messages(chatID: secondChat),
            ])
        #expect(try await database.messages(
            accountID: accountID,
            chatID: firstChat,
            beforeSequence: nil,
            limit: 20
        ) == [accepted])
        #expect(try await database.messages(
            accountID: accountID,
            chatID: secondChat,
            beforeSequence: nil,
            limit: 20
        ) == [queued])
        #expect(try await database.draft(
            accountID: accountID,
            chatID: secondChat
        ) == "durable draft")
        #expect(try await database.ordinaryAttachments(
            accountID: accountID,
            chatID: secondChat
        ).map(\.clientMessageID) == [queued.clientMessageID])
        #expect(FileManager.default.fileExists(atPath: staged.fileURL.path))

        try await database.purgeAccount(accountID)
        #expect(!FileManager.default.fileExists(atPath: staged.fileURL.path))
    }

    @Test("Truncated broad expansion stays broad without deleting local data")
    func broadMessageExpansionFailsSafeAboveBound() async throws {
        let path = temporaryDatabasePath("realtime-broad-overflow")
        defer { removeDatabase(at: path) }
        let source = FileManager.default.temporaryDirectory.appending(
            path: "realtime-overflow-\(UUID().uuidString).bin"
        )
        defer { try? FileManager.default.removeItem(at: source) }
        try Data([9, 8, 7, 6]).write(to: source, options: .atomic)

        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let history = (0..<NexusDatabase.maximumPendingRealtimeScopeCount)
            .map { offset in
                Message(
                    accountID: accountID,
                    chatID: ChatID("chat-\(offset)"),
                    messageID: MessageID("server-\(offset)"),
                    clientMessageID: ClientMessageID("client-\(offset)"),
                    senderID: UserID("peer"),
                    content: .text("cached \(offset)"),
                    createdAt: Date(timeIntervalSince1970: Double(offset)),
                    sequence: Int64(offset + 1),
                    deliveryState: .accepted,
                    isOutgoing: false
                )
            }
        try await database.upsert(history)
        let outboxChat = ChatID("chat-overflow")
        let queued = Message(
            accountID: accountID,
            chatID: outboxChat,
            clientMessageID: ClientMessageID("client-overflow"),
            senderID: UserID("me"),
            content: .media(caption: nil, attachments: [
                MediaAttachment(
                    assetID: AssetID("asset-overflow"),
                    kind: .document,
                    fileName: "overflow.bin",
                    mimeType: "application/octet-stream",
                    byteCount: 4
                ),
            ]),
            createdAt: Date(timeIntervalSince1970: 100),
            deliveryState: .queued,
            isOutgoing: true
        )
        let staged = try await database.stageOrdinaryAttachment(
            sourceFileURL: source,
            expectedByteCount: 4,
            message: queued,
            payload: Data([0x7B, 0x7D])
        )
        try await database.saveDraft(
            "overflow draft",
            accountID: accountID,
            chatID: outboxChat
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("broad-overflow"),
            cursor: 50,
            pendingReconciliationScopes: ["messages"]
        )

        let refreshed = Set((0..<10).map { ChatID("chat-\($0)") })
        #expect(try await database.markBroadRealtimeMessagesReconciled(
            accountID: accountID,
            refreshedChatIDs: refreshed,
            ifAppliedCursorEquals: 50,
            ifCausalRevisionEquals: 1
        ) == .retainedDueToScopeLimit(causalRevision: 1))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            .pendingReconciliationScopes == ["messages"])
        #expect(try await database.messages(
            accountID: accountID,
            chatID: ChatID("chat-0"),
            beforeSequence: nil,
            limit: 20
        ) == [history[0]])
        #expect(try await database.messages(
            accountID: accountID,
            chatID: outboxChat,
            beforeSequence: nil,
            limit: 20
        ) == [queued])
        #expect(try await database.draft(
            accountID: accountID,
            chatID: outboxChat
        ) == "overflow draft")
        #expect(try await database.ordinaryAttachments(
            accountID: accountID,
            chatID: outboxChat
        ).count == 1)
        #expect(FileManager.default.fileExists(atPath: staged.fileURL.path))

        try await database.purgeAccount(accountID)
        #expect(!FileManager.default.fileExists(atPath: staged.fileURL.path))
    }

    @Test("Unknown receipt is quarantined once and later cursor still applies")
    func unknownQuarantineDuplicateAndLaterEvent() async throws {
        let path = temporaryDatabasePath("realtime-quarantine")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let evidence = RealtimeQuarantineEvidence(
            eventName: "future_event"
        )

        #expect(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("unknown-1"),
            cursor: 10,
            pendingReconciliationScopes: ["chats", "messages"],
            quarantineEvidence: evidence
        ))
        #expect(!(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("unknown-1"),
            cursor: 10,
            pendingReconciliationScopes: ["profile"],
            quarantineEvidence: evidence
        )))
        #expect(try await database.realtimeQuarantinedEvents(
            accountID: accountID
        ) == [RealtimeQuarantinedEvent(
            eventID: EventID("unknown-1"),
            cursor: 10,
            eventName: "future_event"
        )])

        #expect(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("known-2"),
            cursor: 11,
            pendingReconciliationScopes: ["stories"]
        ))
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            .appliedCursor == 11)

        await #expect(throws: DatabaseError.decode) {
            try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("unsafe-evidence"),
                cursor: 12,
                pendingReconciliationScopes: [],
                quarantineEvidence: RealtimeQuarantineEvidence(
                    eventName: "customer alice@example.com"
                )
            )
        }
        #expect(try await database.realtimeCheckpoint(accountID: accountID)
            .appliedCursor == 11)
    }

    @Test("Quarantine evidence retention is deterministic and bounded")
    func realtimeQuarantineRetention() async throws {
        let path = temporaryDatabasePath("realtime-quarantine-bound")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")

        for offset in 0...NexusDatabase.maximumRealtimeQuarantineCount {
            #expect(try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("unknown-\(offset)"),
                cursor: Int64(offset + 1),
                pendingReconciliationScopes: ["messages"],
                quarantineEvidence: RealtimeQuarantineEvidence(
                    eventName: "future_event"
                )
            ))
        }

        let evidence = try await database.realtimeQuarantinedEvents(
            accountID: accountID
        )
        #expect(evidence.count == NexusDatabase.maximumRealtimeQuarantineCount)
        #expect(evidence.first?.cursor == 2)
        #expect(evidence.last?.cursor
            == Int64(NexusDatabase.maximumRealtimeQuarantineCount + 1))
        #expect(evidence.allSatisfy { $0.eventName == "future_event" })
    }

    @Test("Realtime receipt retention is bounded and leaves generic receipts")
    func realtimeReceiptRetention() async throws {
        let path = temporaryDatabasePath("realtime-receipt-bound")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let genericID = EventID("generic-receipt")
        try await database.markApplied(
            accountID: accountID,
            eventID: genericID,
            entityKey: nil,
            version: 0
        )

        for offset in 0...NexusDatabase.maximumRealtimeReceiptCount {
            _ = try await database.commitRealtimeEvent(
                accountID: accountID,
                eventID: EventID("realtime-\(offset)"),
                cursor: Int64(offset + 1),
                pendingReconciliationScopes: []
            )
        }
        #expect(try await database.realtimeReceiptCount(accountID: accountID)
            == NexusDatabase.maximumRealtimeReceiptCount)

        let last = NexusDatabase.maximumRealtimeReceiptCount
        #expect(!(try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("realtime-\(last)"),
            cursor: Int64(last + 1),
            pendingReconciliationScopes: []
        )))
        #expect(try await database.admit(
            accountID: accountID,
            eventID: genericID,
            entityKey: nil,
            version: 0
        ) == .duplicate)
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

        CREATE TABLE realtime_state_v3(
            account_id TEXT NOT NULL PRIMARY KEY,
            applied_cursor INTEGER,
            pending_scopes BLOB NOT NULL,
            updated_at REAL NOT NULL,
            CHECK(applied_cursor IS NULL OR applied_cursor >= 0)
        ) WITHOUT ROWID;
        INSERT INTO realtime_state_v3(
            account_id, applied_cursor, pending_scopes, updated_at
        )
        SELECT account_id, applied_cursor, pending_scopes, updated_at
        FROM realtime_state;
        DROP TABLE realtime_state;
        ALTER TABLE realtime_state_v3 RENAME TO realtime_state;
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
