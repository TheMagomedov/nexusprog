import Foundation
import SQLite3
import Testing
import NexusDomain
@testable import NexusPersistence

@Suite("Account purge write tombstones", .serialized)
struct AccountPurgeTombstoneTests {
    @Test(
        "A suspended producer cannot recreate a confirmed-deleted account"
    )
    func suspendedWriteCannotResurrectPurgedAccount() async throws {
        let path = temporaryPath("confirmed")
        defer { removeDatabase(at: path) }
        let deleted = AccountID("deleted-account")
        let retained = AccountID("retained-account")
        let deletedChat = ChatID("deleted-chat")
        let retainedChat = ChatID("retained-chat")
        let deletedMessage = message(
            accountID: deleted,
            chatID: deletedChat,
            clientID: "deleted-client"
        )
        let retainedMessage = message(
            accountID: retained,
            chatID: retainedChat,
            clientID: "retained-client"
        )
        let lateAttachmentSource = FileManager.default.temporaryDirectory
            .appending(
                path: "late-tombstoned-attachment-\(UUID().uuidString).bin"
            )
        try Data([1, 2, 3]).write(
            to: lateAttachmentSource,
            options: .atomic
        )
        defer { try? FileManager.default.removeItem(at: lateAttachmentSource) }
        let deletedSnapshot = snapshot(
            accountID: deleted,
            chatID: deletedChat
        )
        let database = try NexusDatabase(path: path)
        try await database.upsert([
            chat(accountID: deleted, chatID: deletedChat),
            chat(accountID: retained, chatID: retainedChat),
        ])
        try await database.upsert([deletedMessage, retainedMessage])
        try await database.saveDraft(
            "deleted draft",
            accountID: deleted,
            chatID: deletedChat
        )
        try await database.replaceSpecialMediaSnapshot(deletedSnapshot)
        _ = try await database.commitRealtimeEvent(
            accountID: deleted,
            eventID: EventID("before-purge"),
            cursor: 10,
            pendingReconciliationScopes: ["messages"]
        )

        let gate = SuspendedAccountWriteGate()
        let lateChat = ChatID("late-chat")
        let lateMessage = message(
            accountID: deleted,
            chatID: deletedChat,
            clientID: "late-client"
        )
        let deletedLateChat = chat(
            accountID: deleted,
            chatID: lateChat
        )
        let retainedLateChat = chat(
            accountID: retained,
            chatID: ChatID("retained-late-chat")
        )
        let producer = Task { () throws -> (Bool, Bool) in
            await gate.suspend()
            // Reopening the same path proves the tombstone is process-wide,
            // not merely state on the actor that executed purge.
            let reopened = try NexusDatabase(path: path)
            try await reopened.upsert([
                deletedLateChat,
                retainedLateChat,
            ])
            try await reopened.replaceChats(
                [deletedLateChat],
                accountID: deleted
            )
            try await reopened.upsert([lateMessage])
            try await reopened.acknowledge(
                accountID: deleted,
                chatID: deletedChat,
                clientMessageID: lateMessage.clientMessageID,
                serverMessageID: MessageID("late-server"),
                sequence: 99,
                version: 1
            )
            try await reopened.saveDraft(
                "late draft",
                accountID: deleted,
                chatID: deletedChat
            )
            try await reopened.replaceSpecialMediaSnapshot(deletedSnapshot)
            try await reopened.markApplied(
                accountID: deleted,
                eventID: EventID("late-durable-event"),
                entityKey: "message:late-server",
                version: 1
            )
            try await reopened.requireRealtimeReconciliation(
                accountID: deleted,
                scopes: ["messages"]
            )
            let attachmentRejected: Bool
            do {
                _ = try await reopened.stageOrdinaryAttachment(
                    sourceFileURL: lateAttachmentSource,
                    expectedByteCount: 3,
                    message: attachmentMessage(
                        accountID: deleted,
                        chatID: deletedChat,
                        clientID: "late-attachment"
                    ),
                    payload: Data([0x7B, 0x7D])
                )
                attachmentRejected = false
            } catch {
                attachmentRejected = true
            }
            let realtimeCommitted = try await reopened.commitRealtimeEvent(
                accountID: deleted,
                eventID: EventID("late-realtime-event"),
                cursor: 11,
                pendingReconciliationScopes: ["messages"]
            )
            return (realtimeCommitted, attachmentRejected)
        }
        await gate.waitUntilSuspended()

        try await database.purgeAccount(deleted)
        await gate.resume()
        let producerResult = try await producer.value
        #expect(!producerResult.0)
        #expect(producerResult.1)

        let verifier = try NexusDatabase(path: path)
        #expect(try accountRowCount(path: path, accountID: deleted) == 0)
        #expect(try await verifier.messages(
            accountID: deleted,
            chatID: deletedChat,
            beforeSequence: nil,
            limit: 20
        ).isEmpty)
        #expect(try await verifier.chats(
            accountID: deleted,
            archived: false,
            limit: 20
        ).isEmpty)
        #expect(try await verifier.draft(
            accountID: deleted,
            chatID: deletedChat
        ) == nil)
        #expect(try await verifier.specialMediaSnapshot(
            accountID: deleted,
            library: .gifs
        ) == nil)
        #expect(try await verifier.realtimeCheckpoint(accountID: deleted)
            == RealtimeCheckpoint(appliedCursor: nil))

        // A mixed batch filters the tombstoned account atomically while the
        // unrelated account remains writable.
        #expect(try await verifier.chat(
            accountID: retained,
            chatID: retainedLateChat.chatID
        ) == retainedLateChat)
        #expect(try await verifier.messages(
            accountID: retained,
            chatID: retainedChat,
            beforeSequence: nil,
            limit: 20
        ) == [retainedMessage])
        #expect(try accountRowCount(path: path, accountID: retained) > 0)
    }

    @Test(
        "Logout quarantine blocks every projection until reusable purge finishes"
    )
    func logoutQuarantineIsReversibleOnlyAfterPurge() async throws {
        let path = temporaryPath("logout")
        defer { removeDatabase(at: path) }
        let source = FileManager.default.temporaryDirectory.appending(
            path: "logout-attachment-\(UUID().uuidString).bin"
        )
        try Data([4, 5, 6]).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }

        let accountID = AccountID("logout-account")
        let chatID = ChatID("logout-chat")
        let database = try NexusDatabase(path: path)
        try await database.upsert([chat(accountID: accountID, chatID: chatID)])
        try await database.saveDraft(
            "before logout",
            accountID: accountID,
            chatID: chatID
        )
        _ = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("before-logout"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        )
        let staged = try await database.stageOrdinaryAttachment(
            sourceFileURL: source,
            expectedByteCount: 3,
            message: attachmentMessage(
                accountID: accountID,
                chatID: chatID,
                clientID: "before-logout-attachment"
            ),
            payload: Data([0x7B, 0x7D])
        )
        #expect(FileManager.default.fileExists(atPath: staged.fileURL.path))

        #expect(database.quarantineAccountWritesForLogout(accountID))
        let reopened = try NexusDatabase(path: path)
        try await reopened.saveDraft(
            "blocked draft",
            accountID: accountID,
            chatID: chatID
        )
        #expect(!(try await reopened.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("blocked-realtime"),
            cursor: 2,
            pendingReconciliationScopes: ["messages"]
        )))
        await #expect(throws: (any Error).self) {
            _ = try await reopened.stageOrdinaryAttachment(
                sourceFileURL: source,
                expectedByteCount: 3,
                message: attachmentMessage(
                    accountID: accountID,
                    chatID: chatID,
                    clientID: "blocked-attachment"
                ),
                payload: Data([0x7B, 0x7D])
            )
        }
        #expect(try await reopened.draft(
            accountID: accountID,
            chatID: chatID
        ) == "before logout")

        #expect(try await database.purgeLoggedOutAccount(accountID))
        #expect(!FileManager.default.fileExists(atPath: staged.fileURL.path))
        #expect(try accountRowCount(path: path, accountID: accountID) == 0)

        try await reopened.saveDraft(
            "late blocked draft",
            accountID: accountID,
            chatID: chatID
        )
        #expect(!(try await reopened.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("late-blocked-realtime"),
            cursor: 3,
            pendingReconciliationScopes: ["messages"]
        )))
        #expect(try accountRowCount(path: path, accountID: accountID) == 0)

        database.releaseAccountWriteQuarantineAfterLogout(accountID)
        try await reopened.upsert([chat(accountID: accountID, chatID: chatID)])
        try await reopened.saveDraft(
            "new authenticated generation",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await reopened.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("new-generation"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        ))
        #expect(try accountRowCount(path: path, accountID: accountID) > 0)
    }

    @Test("Emergency purge blocks every later account write on that DB path")
    func emergencyPurgeBlocksAllLaterAccounts() async throws {
        let path = temporaryPath("emergency")
        defer { removeDatabase(at: path) }
        let database = try NexusDatabase(path: path)
        let original = AccountID("original")
        let originalChat = ChatID("original-chat")
        try await database.upsert([
            chat(accountID: original, chatID: originalChat),
        ])
        try await database.purgeAllAccounts()

        let late = AccountID("brand-new-late-account")
        let lateChat = ChatID("late-chat")
        let reopened = try NexusDatabase(path: path)
        try await reopened.upsert([
            chat(accountID: late, chatID: lateChat),
        ])
        try await reopened.upsert([
            message(
                accountID: late,
                chatID: lateChat,
                clientID: "late-client"
            ),
        ])
        try await reopened.saveDraft(
            "late",
            accountID: late,
            chatID: lateChat
        )
        try await reopened.replaceSpecialMediaSnapshot(snapshot(
            accountID: late,
            chatID: lateChat
        ))
        #expect(!(try await reopened.commitRealtimeEvent(
            accountID: late,
            eventID: EventID("late-event"),
            cursor: 1,
            pendingReconciliationScopes: ["messages"]
        )))

        #expect(try accountRowCount(path: path, accountID: original) == 0)
        #expect(try accountRowCount(path: path, accountID: late) == 0)
    }

    private func chat(
        accountID: AccountID,
        chatID: ChatID
    ) -> ChatSummary {
        ChatSummary(
            accountID: accountID,
            chatID: chatID,
            kind: .personal,
            title: chatID.rawValue,
            version: 1
        )
    }

    private func message(
        accountID: AccountID,
        chatID: ChatID,
        clientID: String
    ) -> Message {
        Message(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("sender"),
            content: .text(clientID),
            createdAt: Date(timeIntervalSince1970: 100),
            deliveryState: .submitting,
            isOutgoing: true
        )
    }

    private func attachmentMessage(
        accountID: AccountID,
        chatID: ChatID,
        clientID: String
    ) -> Message {
        Message(
            accountID: accountID,
            chatID: chatID,
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("sender"),
            content: .media(caption: nil, attachments: [
                MediaAttachment(
                    assetID: AssetID("asset-\(clientID)"),
                    kind: .document,
                    fileName: "attachment.bin",
                    mimeType: "application/octet-stream",
                    byteCount: 3
                ),
            ]),
            createdAt: Date(timeIntervalSince1970: 101),
            deliveryState: .queued,
            isOutgoing: true
        )
    }

    private func snapshot(
        accountID: AccountID,
        chatID: ChatID
    ) -> DurableSpecialMediaSnapshot {
        let context = DurableSpecialMediaContext(
            accountID: accountID,
            chatID: chatID,
            currentUserID: UserID("current-user"),
            chatKind: .personal,
            role: .member,
            isEndToEndEncrypted: false
        )
        return DurableSpecialMediaSnapshot(
            accountID: accountID,
            library: .gifs,
            context: context,
            hash: "state",
            revision: 1,
            etag: #""state-1""#,
            payload: Data(#"{"items":[]}"#.utf8)
        )
    }

    private func temporaryPath(_ suffix: String) -> String {
        FileManager.default.temporaryDirectory
            .appending(
                path: "account-tombstone-\(suffix)-\(UUID().uuidString).sqlite"
            )
            .path
    }

    private func removeDatabase(at path: String) {
        try? FileManager.default.removeItem(atPath: path)
        try? FileManager.default.removeItem(atPath: path + "-wal")
        try? FileManager.default.removeItem(atPath: path + "-shm")
    }

    private func accountRowCount(
        path: String,
        accountID: AccountID
    ) throws -> Int64 {
        var database: OpaquePointer?
        guard sqlite3_open_v2(
            path,
            &database,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK,
        let database
        else { throw AccountPurgeTestError.sqlite }
        defer { sqlite3_close(database) }

        let tables = [
            "chats",
            "messages",
            "drafts",
            "processed_events",
            "entity_versions",
            "realtime_state",
            "special_media_contexts",
            "special_media_snapshots",
            "ordinary_attachment_accounts",
            "ordinary_attachment_outbox",
        ]
        func rowCount(in table: String) throws -> Int64 {
            var statement: OpaquePointer?
            let sql = "SELECT COUNT(*) FROM \(table) WHERE account_id = ?"
            guard sqlite3_prepare_v2(
                database,
                sql,
                -1,
                &statement,
                nil
            ) == SQLITE_OK,
            let statement
            else { throw AccountPurgeTestError.sqlite }
            defer { sqlite3_finalize(statement) }
            let bindStatus = accountID.rawValue.withCString {
                sqlite3_bind_text(
                    statement,
                    1,
                    $0,
                    -1,
                    unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                )
            }
            guard bindStatus == SQLITE_OK,
            sqlite3_step(statement) == SQLITE_ROW
            else { throw AccountPurgeTestError.sqlite }
            return sqlite3_column_int64(statement, 0)
        }

        var total: Int64 = 0
        for table in tables {
            total += try rowCount(in: table)
        }
        return total
    }
}

private actor SuspendedAccountWriteGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var suspensionObservers: [CheckedContinuation<Void, Never>] = []
    private(set) var isSuspended = false

    func suspend() async {
        await withCheckedContinuation { continuation in
            isSuspended = true
            self.continuation = continuation
            for observer in suspensionObservers {
                observer.resume()
            }
            suspensionObservers.removeAll()
        }
    }

    func waitUntilSuspended() async {
        guard !isSuspended else { return }
        await withCheckedContinuation { continuation in
            suspensionObservers.append(continuation)
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
        isSuspended = false
    }
}

private enum AccountPurgeTestError: Error {
    case sqlite
}
