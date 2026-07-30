import Foundation
import NexusCore
import NexusDomain
import SQLite3

public enum DatabaseError: Error, Equatable, Sendable {
    case open(code: Int32, message: String)
    case execute(code: Int32, message: String, sql: String)
    case prepare(code: Int32, message: String)
    case bind(code: Int32)
    case decode
    case closed
    case unsupportedSchema(Int32)
}

public struct NexusAccountCacheUsage: Equatable, Sendable {
    public let messageBytes: Int64
    public let chatBytes: Int64

    public init(messageBytes: Int64, chatBytes: Int64) {
        self.messageBytes = max(0, messageBytes)
        self.chatBytes = max(0, chatBytes)
    }
}

/// Coordinates every live `NexusDatabase` connected to the same file. The
/// lock is deliberately held across permitted SQLite writes: either a write
/// commits before purge (and is then deleted), or it observes the tombstone
/// and cannot recreate the account afterwards.
private final class NexusAccountWriteTombstoneRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var accountIDsByScope: [String: Set<AccountID>] = [:]
    private var fullyPurgedScopes: Set<String> = []

    func tombstone(_ accountID: AccountID, scope: String) {
        lock.lock()
        defer { lock.unlock() }
        accountIDsByScope[scope, default: []].insert(accountID)
    }

    func tombstoneAll(scope: String) {
        lock.lock()
        defer { lock.unlock() }
        fullyPurgedScopes.insert(scope)
        accountIDsByScope.removeValue(forKey: scope)
    }

    func withPermittedAccounts<Result>(
        _ accountIDs: Set<AccountID>,
        scope: String,
        _ operation: (Set<AccountID>) throws -> Result
    ) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        let permitted: Set<AccountID>
        if fullyPurgedScopes.contains(scope) {
            permitted = []
        } else {
            permitted = accountIDs.subtracting(
                accountIDsByScope[scope] ?? []
            )
        }
        return try operation(permitted)
    }
}

public actor NexusDatabase: ChatCache, MessageCache, ComposerDraftStore,
    DurableEventStore, RealtimeCheckpointStore, SpecialMediaSnapshotCache
{
    private static let maximumSpecialMediaPayloadBytes = 8 * 1_024 * 1_024
    private static let maximumSpecialMediaHashBytes = 128
    private static let maximumSpecialMediaETagBytes = 1_024
    private static let maximumSpecialMediaIdentifierBytes = 512
    private static let accountWriteTombstones =
        NexusAccountWriteTombstoneRegistry()

    private let handle: SQLiteHandle
    private let path: String
    private let tombstoneScope: String

    public init(path: String) throws {
        self.path = path
        if path == ":memory:" {
            tombstoneScope = "memory:\(UUID().uuidString)"
        } else {
            tombstoneScope = URL(fileURLWithPath: path)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path
        }
        try Self.prepareFileProtectionIfNeeded(path: path)
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE
            | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &database, flags, nil)
        guard status == SQLITE_OK, let database else {
            let message = database.flatMap { String(cString: sqlite3_errmsg($0)) }
                ?? "Unknown SQLite error"
            if let database { sqlite3_close(database) }
            throw DatabaseError.open(code: status, message: message)
        }
        let handle = SQLiteHandle(database)
        self.handle = handle
        do {
            try Self.configure(database)
            try Self.migrate(database)
            try Self.applyFileProtectionIfNeeded(path: path)
        } catch {
            handle.close()
            throw error
        }
    }

    public static func applicationDatabaseURL(
        fileManager: FileManager = .default
    ) throws -> URL {
        let root = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = root.appending(path: "NexusNative", directoryHint: .isDirectory)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        #if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        #endif
        return directory.appending(path: "nexus.sqlite")
    }

    /// Irreversibly removes every account-scoped native projection after the
    /// backend has confirmed account deletion. The transaction is deliberately
    /// independent from credential/E2EE erasure, whose key-first ordering is
    /// owned by the application coordinator.
    public func purgeAccount(_ accountID: AccountID) throws {
        // This marker intentionally survives a failed SQL cleanup. Confirmed
        // backend deletion is irreversible, so no late producer may write
        // through this or another database actor while cleanup is retried.
        Self.accountWriteTombstones.tombstone(
            accountID,
            scope: tombstoneScope
        )
        try transaction {
            let binding: [DatabaseValue] = [.text(accountID.rawValue)]
            try execute(
                "DELETE FROM special_media_snapshots WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM special_media_contexts WHERE account_id = ?",
                bindings: binding
            )
            try execute("DELETE FROM drafts WHERE account_id = ?", bindings: binding)
            try execute("DELETE FROM messages WHERE account_id = ?", bindings: binding)
            try execute("DELETE FROM chats WHERE account_id = ?", bindings: binding)
            try execute(
                "DELETE FROM processed_events WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM entity_versions WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM realtime_state WHERE account_id = ?",
                bindings: binding
            )
        }
    }

    /// Emergency local privacy boundary for an unreadable deletion journal,
    /// where no account identifier can be trusted. Normal deletion always uses
    /// `purgeAccount` and preserves other signed-in accounts.
    public func purgeAllAccounts() throws {
        Self.accountWriteTombstones.tombstoneAll(scope: tombstoneScope)
        try transaction {
            try execute("DELETE FROM special_media_snapshots")
            try execute("DELETE FROM special_media_contexts")
            try execute("DELETE FROM drafts")
            try execute("DELETE FROM messages")
            try execute("DELETE FROM chats")
            try execute("DELETE FROM processed_events")
            try execute("DELETE FROM entity_versions")
            try execute("DELETE FROM realtime_state")
        }
    }

    private func withAccountWritePermit<Result>(
        _ accountID: AccountID,
        denied deniedResult: @autoclosure () -> Result,
        _ operation: () throws -> Result
    ) rethrows -> Result {
        try Self.accountWriteTombstones.withPermittedAccounts(
            [accountID],
            scope: tombstoneScope
        ) { permitted in
            guard permitted.contains(accountID) else {
                return deniedResult()
            }
            return try operation()
        }
    }

    private func withPermittedAccountWrites<Result>(
        _ accountIDs: Set<AccountID>,
        _ operation: (Set<AccountID>) throws -> Result
    ) rethrows -> Result {
        try Self.accountWriteTombstones.withPermittedAccounts(
            accountIDs,
            scope: tombstoneScope,
            operation
        )
    }

    public func accountCacheUsage(
        _ accountID: AccountID
    ) throws -> NexusAccountCacheUsage {
        let binding: [DatabaseValue] = [.text(accountID.rawValue)]
        let messageBytes = try integer(
            "SELECT COALESCE(SUM(length(payload)), 0) FROM messages WHERE account_id = ?",
            bindings: binding
        )
        let chatBytes = try integer(
            "SELECT COALESCE(SUM(length(payload)), 0) FROM chats WHERE account_id = ?",
            bindings: binding
        )
        return NexusAccountCacheUsage(
            messageBytes: messageBytes,
            chatBytes: chatBytes
        )
    }

    public func purgeMessageCache(_ accountID: AccountID) throws {
        try transaction {
            let binding: [DatabaseValue] = [.text(accountID.rawValue)]
            try execute(
                "DELETE FROM messages WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM processed_events WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM entity_versions WHERE account_id = ? AND entity_key LIKE 'message:%'",
                bindings: binding
            )
            // Processed realtime receipts and their cumulative cursor form one
            // consistency boundary. Keeping the cursor after deleting every
            // receipt could make a replayed older event look corrupt instead
            // of duplicate and permanently stall ACK progression.
            try execute(
                "DELETE FROM realtime_state WHERE account_id = ?",
                bindings: binding
            )
        }
    }

    /// Drops only server-backed message projections for a replay reset.
    /// Optimistic/outbox rows (`server_id IS NULL`), drafts, event receipts and
    /// the realtime checkpoint remain intact.
    public func invalidateAuthoritativeMessageProjection(
        accountID: AccountID
    ) throws {
        guard !accountID.isEmpty else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Некорректный идентификатор аккаунта"
            )
        }
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                let bindings: [DatabaseValue] = [
                    .text(accountID.rawValue),
                ]
                try execute(
                    """
                    DELETE FROM messages
                    WHERE account_id = ? AND server_id IS NOT NULL
                    """,
                    bindings: bindings
                )
                try execute(
                    """
                    DELETE FROM entity_versions
                    WHERE account_id = ? AND entity_key LIKE 'message:%'
                    """,
                    bindings: bindings
                )
            }
        }
    }

    public func purgeChatCache(_ accountID: AccountID) throws {
        let binding: [DatabaseValue] = [.text(accountID.rawValue)]
        try transaction {
            // The retained chat is an authorization/safety input to GIF sync,
            // not merely presentation cache. Clearing chats invalidates it and
            // every chat-bound conditional base.
            try execute(
                "DELETE FROM special_media_snapshots WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM special_media_contexts WHERE account_id = ?",
                bindings: binding
            )
            try execute("DELETE FROM chats WHERE account_id = ?", bindings: binding)
        }
    }

    public func upsert(_ chats: [ChatSummary]) throws {
        guard !chats.isEmpty else { return }
        let accountIDs = Set(chats.map(\.accountID))
        try withPermittedAccountWrites(accountIDs) { permitted in
            let permittedChats = chats.filter {
                permitted.contains($0.accountID)
            }
            guard !permittedChats.isEmpty else { return }
            try transaction {
                try upsertChatRows(permittedChats)
                for accountID in Set(permittedChats.map(\.accountID)) {
                    try invalidateSpecialMediaContextIfCachedChatChanged(
                        accountID: accountID
                    )
                }
            }
        }
    }

    public func replaceChats(
        _ chats: [ChatSummary],
        accountID: AccountID
    ) throws {
        guard chats.allSatisfy({
            $0.accountID == accountID && !$0.chatID.isEmpty
        }) else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Снимок чатов содержит данные другого аккаунта"
            )
        }
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                try execute(
                    "DELETE FROM chats WHERE account_id = ?",
                    bindings: [.text(accountID.rawValue)]
                )
                try upsertChatRows(chats)
                try invalidateSpecialMediaContextIfCachedChatChanged(
                    accountID: accountID
                )
                try execute(
                    """
                    DELETE FROM special_media_contexts
                    WHERE account_id = ?
                      AND NOT EXISTS(
                        SELECT 1 FROM chats
                        WHERE chats.account_id = special_media_contexts.account_id
                          AND chats.chat_id = special_media_contexts.chat_id
                      )
                    """,
                    bindings: [.text(accountID.rawValue)]
                )
            }
        }
    }

    public func removeChat(
        accountID: AccountID,
        chatID: ChatID
    ) throws {
        guard !accountID.isEmpty, !chatID.isEmpty else {
            throw NexusError.invalidInput(
                field: "chat_id",
                message: "Некорректный идентификатор чата"
            )
        }
        try transaction {
            try execute(
                "DELETE FROM chats WHERE account_id = ? AND chat_id = ?",
                bindings: [
                    .text(accountID.rawValue),
                    .text(chatID.rawValue),
                ]
            )
            // ON DELETE CASCADE removes both account-level library snapshots
            // if this was the retained authorization context.
            try execute(
                """
                DELETE FROM special_media_contexts
                WHERE account_id = ? AND chat_id = ?
                """,
                bindings: [
                    .text(accountID.rawValue),
                    .text(chatID.rawValue),
                ]
            )
        }
    }

    private func upsertChatRows(_ chats: [ChatSummary]) throws {
        for chat in chats {
            let payload = try encode(chat)
            try execute(
                """
                INSERT INTO chats(
                    account_id, chat_id, sort_timestamp, version,
                    is_archived, is_pinned, payload
                ) VALUES(?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(account_id, chat_id) DO UPDATE SET
                    sort_timestamp = excluded.sort_timestamp,
                    version = excluded.version,
                    is_archived = excluded.is_archived,
                    is_pinned = excluded.is_pinned,
                    payload = excluded.payload
                WHERE excluded.version >= chats.version
                """,
                bindings: [
                    .text(chat.accountID.rawValue),
                    .text(chat.chatID.rawValue),
                    .double(chat.lastMessageAt?.timeIntervalSince1970 ?? 0),
                    .integer(chat.version),
                    .integer(chat.isArchived ? 1 : 0),
                    .integer(chat.isPinned ? 1 : 0),
                    .blob(payload),
                ]
            )
        }
    }

    public func chats(
        accountID: AccountID,
        archived: Bool,
        limit: Int
    ) throws -> [ChatSummary] {
        let rows = try blobs(
            """
            SELECT payload FROM chats
            WHERE account_id = ? AND is_archived = ?
            ORDER BY is_pinned DESC, sort_timestamp DESC, chat_id ASC
            LIMIT ?
            """,
            bindings: [
                .text(accountID.rawValue),
                .integer(archived ? 1 : 0),
                .integer(Int64(max(1, min(limit, 1_000)))),
            ]
        )
        return try rows.map { try decode(ChatSummary.self, from: $0) }
    }

    public func chat(
        accountID: AccountID,
        chatID: ChatID
    ) throws -> ChatSummary? {
        let rows = try blobs(
            "SELECT payload FROM chats WHERE account_id = ? AND chat_id = ? LIMIT 1",
            bindings: [.text(accountID.rawValue), .text(chatID.rawValue)]
        )
        return try rows.first.map { try decode(ChatSummary.self, from: $0) }
    }

    public func upsert(_ messages: [Message]) throws {
        guard !messages.isEmpty else { return }
        let accountIDs = Set(messages.map(\.accountID))
        try withPermittedAccountWrites(accountIDs) { permitted in
            let permittedMessages = messages.filter {
                permitted.contains($0.accountID)
            }
            guard !permittedMessages.isEmpty else { return }
            try transaction {
                for incoming in permittedMessages {
                    var message = incoming
                    let stableID = message.clientMessageID.rawValue
                    let currentPayload = try blobs(
                        """
                        SELECT payload FROM messages
                        WHERE account_id = ? AND chat_id = ? AND stable_id = ?
                        LIMIT 1
                        """,
                        bindings: [
                            .text(message.accountID.rawValue),
                            .text(message.chatID.rawValue),
                            .text(stableID),
                        ]
                    ).first
                    if let currentPayload,
                       let current = try? decode(
                           Message.self,
                           from: currentPayload
                       ),
                       message.version >= current.version
                    {
                        message = message.preservingNewerMediaDocuments(
                            from: current
                        )
                    }
                    let payload = try encode(message)
                    try execute(
                        """
                        INSERT INTO messages(
                            account_id, chat_id, stable_id, server_id, client_id,
                            sequence, created_at, version, tombstone, payload
                        ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(account_id, chat_id, stable_id) DO UPDATE SET
                            server_id = COALESCE(excluded.server_id, messages.server_id),
                            sequence = COALESCE(excluded.sequence, messages.sequence),
                            created_at = excluded.created_at,
                            version = excluded.version,
                            tombstone = excluded.tombstone,
                            payload = excluded.payload
                        WHERE excluded.version >= messages.version
                        """,
                        bindings: [
                            .text(message.accountID.rawValue),
                            .text(message.chatID.rawValue),
                            .text(stableID),
                            message.messageID.map {
                                .text($0.rawValue)
                            } ?? .null,
                            .text(message.clientMessageID.rawValue),
                            message.sequence.map(
                                DatabaseValue.integer
                            ) ?? .null,
                            .double(message.createdAt.timeIntervalSince1970),
                            .integer(message.version),
                            .integer(
                                message.deliveryState == .deleted ? 1 : 0
                            ),
                            .blob(payload),
                        ]
                    )
                }
            }
        }
    }

    public func messages(
        accountID: AccountID,
        chatID: ChatID,
        beforeSequence: Int64?,
        limit: Int
    ) throws -> [Message] {
        var bindings: [DatabaseValue] = [
            .text(accountID.rawValue), .text(chatID.rawValue),
        ]
        let cursorClause: String
        if let beforeSequence {
            cursorClause = "AND COALESCE(sequence, 9223372036854775807) < ?"
            bindings.append(.integer(beforeSequence))
        } else {
            cursorClause = ""
        }
        bindings.append(.integer(Int64(max(1, min(limit, 500)))))
        let rows = try blobs(
            """
            SELECT payload FROM messages
            WHERE account_id = ? AND chat_id = ? \(cursorClause)
            ORDER BY COALESCE(sequence, 9223372036854775807) DESC,
                     created_at DESC, stable_id DESC
            LIMIT ?
            """,
            bindings: bindings
        )
        return try rows.reversed().map { try decode(Message.self, from: $0) }
    }

    public func replaceMediaDocument(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        assetID: AssetID,
        expectedDocumentID: String,
        expectedDocumentRevision: Int64?,
        expectedDocument: MediaDocument?,
        document: MediaDocument
    ) async throws -> MediaDocumentCacheUpdate {
        guard document.id == expectedDocumentID,
              !expectedDocumentID.isEmpty,
              expectedDocumentID.utf8.count <= 256,
              document.revision > 0,
              expectedDocumentRevision.map({ $0 > 0 }) ?? true,
              expectedDocument.map({ $0.id == expectedDocumentID }) ?? true,
              expectedDocument.map({
                  expectedDocumentRevision == nil
                      || $0.revision == expectedDocumentRevision
              }) ?? true
        else {
            throw NexusError.invalidInput(
                field: "media_document",
                message: "Некорректная версия медиа"
            )
        }

        return try withAccountWritePermit(
            accountID,
            denied: MediaDocumentCacheUpdate.unavailable
        ) {
            try transaction {
                let bindings: [DatabaseValue] = [
                    .text(accountID.rawValue),
                    .text(chatID.rawValue),
                    .text(clientMessageID.rawValue),
                ]
                let rows = try blobs(
                    """
                    SELECT payload FROM messages
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                    LIMIT 1
                    """,
                    bindings: bindings
                )
                guard let payload = rows.first else { return .unavailable }
                var message = try decode(Message.self, from: payload)
                guard message.accountID == accountID,
                      message.chatID == chatID,
                      message.clientMessageID == clientMessageID,
                      case let .media(
                          caption,
                          currentAttachments
                      ) = message.content
                else { return .unavailable }

                let matchingIndices = currentAttachments.indices.filter {
                    currentAttachments[$0].assetID == assetID
                }
                guard matchingIndices.count == 1,
                      let attachmentIndex = matchingIndices.first
                else {
                    if matchingIndices.isEmpty { return .unavailable }
                    throw NexusError.invariantViolation(
                        "Повторяющийся asset_id в одном сообщении"
                    )
                }
                let currentAttachment = currentAttachments[attachmentIndex]
                guard !currentAttachment.isProtected,
                      !currentAttachment.isViewOnce,
                      !currentAttachment.isKlipyReference
                else { throw NexusError.forbidden }

                let currentDocumentID = currentAttachment.documentID
                    ?? currentAttachment.document?.id
                guard currentDocumentID == expectedDocumentID else {
                    // The logical attachment changed while the request was in
                    // flight. Returning the current row lets the caller
                    // publish the winner while discarding the stale
                    // capability.
                    return .superseded(message)
                }
                let currentRevision = max(
                    currentAttachment.documentRevision ?? 0,
                    currentAttachment.document?.revision ?? 0
                )
                if document.revision < currentRevision {
                    return .superseded(message)
                }
                if document.revision == currentRevision {
                    if currentAttachment.document == document {
                        return .alreadyCurrent(message)
                    }
                    if let currentDocument = currentAttachment.document {
                        guard currentDocument.hasSameRevisionMetadata(
                            as: document
                        ) else {
                            // Signed URLs may rotate at the same revision, but
                            // stable metadata may not.
                            throw NexusError.conflict(
                                code: "media_document_revision_conflict"
                            )
                        }
                    }
                    guard currentAttachment.documentRevision
                            == expectedDocumentRevision,
                          currentAttachment.document == expectedDocument
                    else {
                        // Two requests may start from the same projection and
                        // receive different same-revision URL rotations. Only
                        // the first exact compare-and-swap may commit.
                        return .superseded(message)
                    }
                }

                var attachments = currentAttachments
                attachments[attachmentIndex] =
                    currentAttachment.replacingMediaDocument(with: document)
                message.content = .media(
                    caption: caption,
                    attachments: attachments
                )
                try execute(
                    """
                    UPDATE messages SET payload = ?
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                    """,
                    bindings: [
                        .blob(try encode(message)),
                        .text(accountID.rawValue),
                        .text(chatID.rawValue),
                        .text(clientMessageID.rawValue),
                    ]
                )
                return .applied(message)
            }
        }
    }

    public func acknowledge(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        serverMessageID: MessageID,
        sequence: Int64,
        version: Int64
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                let optimisticRows = try blobs(
                    """
                    SELECT payload FROM messages
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                    LIMIT 1
                    """,
                    bindings: [
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(clientMessageID.rawValue),
                    ]
                )
                guard let payload = optimisticRows.first else { return }
                var message = try decode(Message.self, from: payload)
                message.messageID = serverMessageID
                message.sequence = sequence
                message.version = max(message.version, version)
                if message.deliveryState == .preparing
                    || message.deliveryState == .queued
                    || message.deliveryState == .submitting
                    || message.deliveryState == .failed
                {
                    message.deliveryState = .accepted
                }

                // REST and realtime may race. Preserve the optimistic
                // row/client identity and remove a duplicate server projection
                // atomically.
                try execute(
                    """
                    DELETE FROM messages
                    WHERE account_id = ? AND chat_id = ? AND server_id = ?
                      AND client_id <> ?
                    """,
                    bindings: [
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(serverMessageID.rawValue),
                        .text(clientMessageID.rawValue),
                    ]
                )
                try execute(
                    """
                    UPDATE messages
                    SET server_id = ?, sequence = ?, version = ?, tombstone = 0,
                        payload = ?
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                      AND version <= ?
                    """,
                    bindings: [
                        .text(serverMessageID.rawValue),
                        .integer(sequence), .integer(version),
                        .blob(try encode(message)),
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(clientMessageID.rawValue), .integer(version),
                    ]
                )
            }
        }
    }

    public func tombstone(
        accountID: AccountID,
        chatID: ChatID,
        messageID: MessageID,
        version: Int64
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                let rows = try blobs(
                    """
                    SELECT payload FROM messages
                    WHERE account_id = ? AND chat_id = ? AND server_id = ?
                      AND version <= ? LIMIT 1
                    """,
                    bindings: [
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(messageID.rawValue), .integer(version),
                    ]
                )
                guard let payload = rows.first else { return }
                var message = try decode(Message.self, from: payload)
                message.content = .deleted
                message.deliveryState = .deleted
                message.version = max(message.version, version)
                try execute(
                    """
                    UPDATE messages
                    SET tombstone = 1, version = ?, payload = ?
                    WHERE account_id = ? AND chat_id = ? AND server_id = ?
                      AND version <= ?
                    """,
                    bindings: [
                        .integer(version), .blob(try encode(message)),
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(messageID.rawValue), .integer(version),
                    ]
                )
            }
        }
    }

    public func draft(accountID: AccountID, chatID: ChatID) throws -> String? {
        try text(
            "SELECT body FROM drafts WHERE account_id = ? AND chat_id = ?",
            bindings: [.text(accountID.rawValue), .text(chatID.rawValue)]
        )
    }

    public func saveDraft(
        _ value: String?,
        accountID: AccountID,
        chatID: ChatID
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            guard let value, !value.isEmpty else {
                try execute(
                    "DELETE FROM drafts WHERE account_id = ? AND chat_id = ?",
                    bindings: [
                        .text(accountID.rawValue),
                        .text(chatID.rawValue),
                    ]
                )
                return
            }
            try execute(
                """
                INSERT INTO drafts(account_id, chat_id, revision, body, updated_at)
                VALUES(?, ?, 1, ?, ?)
                ON CONFLICT(account_id, chat_id) DO UPDATE SET
                    revision = drafts.revision + 1,
                    body = excluded.body,
                    updated_at = excluded.updated_at
                """,
                bindings: [
                    .text(accountID.rawValue), .text(chatID.rawValue),
                    .text(value), .double(Date().timeIntervalSince1970),
                ]
            )
        }
    }

    public func eligibleSpecialMediaContext(
        accountID: AccountID
    ) throws -> DurableSpecialMediaContext? {
        try Task.checkCancellation()
        try invalidateSpecialMediaContextIfCachedChatChanged(
            accountID: accountID
        )
        return try readSpecialMediaContext(accountID: accountID)
    }

    /// Invalidates only the retained chat-bound authorization context. The
    /// foreign-key cascade removes both library snapshots atomically.
    public func invalidateSpecialMediaContext(
        accountID: AccountID,
        chatID: ChatID
    ) throws {
        try Task.checkCancellation()
        guard !accountID.isEmpty, !chatID.isEmpty else {
            throw NexusError.invalidInput(
                field: "chat_id",
                message: "Некорректный идентификатор чата"
            )
        }
        try execute(
            "DELETE FROM special_media_contexts WHERE account_id = ? AND chat_id = ?",
            bindings: [
                .text(accountID.rawValue),
                .text(chatID.rawValue),
            ]
        )
    }

    public func rememberEligibleSpecialMediaContext(
        _ context: DurableSpecialMediaContext
    ) throws {
        try Task.checkCancellation()
        try validateSpecialMediaContext(context)
        try withAccountWritePermit(context.accountID, denied: ()) {
            try transaction {
                try Task.checkCancellation()
                try upsertSpecialMediaContext(context)
                try Task.checkCancellation()
                try removeSpecialMediaSnapshotsMismatching(context)
            }
        }
    }

    public func specialMediaSnapshot(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary
    ) throws -> DurableSpecialMediaSnapshot? {
        try Task.checkCancellation()
        let db = try database()
        var statement: OpaquePointer?
        let sql = """
            SELECT context_chat_id, context_current_user_id,
                   context_chat_kind, context_role, context_is_e2ee,
                   state_hash, revision, etag, payload
            FROM special_media_snapshots
            WHERE account_id = ? AND library = ?
            LIMIT 1
            """
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        try bind(
            [.text(accountID.rawValue), .text(library.rawValue)],
            to: statement
        )
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        guard let chat = sqliteText(statement, column: 0),
              let user = sqliteText(statement, column: 1),
              let kindRaw = sqliteText(statement, column: 2),
              let roleRaw = sqliteText(statement, column: 3),
              let kind = ChatKind(rawValue: kindRaw),
              let role = ChatRole(rawValue: roleRaw),
              let hash = sqliteText(statement, column: 5),
              let revision = Int(exactly: sqlite3_column_int64(statement, 6)),
              let payload = sqliteBlob(statement, column: 8)
        else { throw DatabaseError.decode }
        let context = DurableSpecialMediaContext(
            accountID: accountID,
            chatID: ChatID(chat),
            currentUserID: UserID(user),
            chatKind: kind,
            role: role,
            isEndToEndEncrypted: sqlite3_column_int64(statement, 4) != 0
        )
        try validateSpecialMediaContext(context)
        guard isSafeSpecialMediaToken(
                hash,
                maximumBytes: Self.maximumSpecialMediaHashBytes
              ),
              revision >= 0,
              !payload.isEmpty,
              payload.count <= Self.maximumSpecialMediaPayloadBytes
        else { throw DatabaseError.decode }
        let etag = sqliteText(statement, column: 7)
        if let etag {
            guard isSafeSpecialMediaToken(
                etag,
                maximumBytes: Self.maximumSpecialMediaETagBytes
            ) else { throw DatabaseError.decode }
        }
        return DurableSpecialMediaSnapshot(
            accountID: accountID,
            library: library,
            context: context,
            hash: hash,
            revision: revision,
            etag: etag,
            payload: payload
        )
    }

    public func replaceSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot
    ) throws {
        try Task.checkCancellation()
        try validateSpecialMediaSnapshot(snapshot)
        try withAccountWritePermit(snapshot.accountID, denied: ()) {
            try transaction {
                try Task.checkCancellation()
                let retainedContext = try readSpecialMediaContext(
                    accountID: snapshot.accountID
                )
                guard retainedContext == nil
                        || retainedContext == snapshot.context
                else {
                    // A newer conversation became the account's retained
                    // chat-bound base while this request was in flight.
                    throw DatabaseError.decode
                }
                let previous = try specialMediaSnapshot(
                    accountID: snapshot.accountID,
                    library: snapshot.library
                )
                if let previous {
                    guard snapshot.revision >= previous.revision,
                          snapshot.revision != previous.revision
                            || previous.hash == snapshot.hash
                    else { throw DatabaseError.decode }
                }

                // A document refresh can rotate signed URLs without changing
                // the server-owned library hash/revision. A late full sync of
                // that same logical state may update only its validator; it
                // must never restore the stale URL-bearing payload.
                let payload: Data
                if let previous,
                   previous.context == snapshot.context,
                   previous.hash == snapshot.hash,
                   previous.revision == snapshot.revision
                {
                    payload = previous.payload
                } else {
                    payload = snapshot.payload
                }

                try Task.checkCancellation()
                try upsertSpecialMediaContext(snapshot.context)
                try removeSpecialMediaSnapshotsMismatching(snapshot.context)
                try Task.checkCancellation()
                try execute(
                    """
                    INSERT INTO special_media_snapshots(
                        account_id, library, context_chat_id,
                        context_current_user_id, context_chat_kind, context_role,
                        context_is_e2ee, state_hash, revision, etag, payload,
                        updated_at
                    ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(account_id, library) DO UPDATE SET
                        context_chat_id = excluded.context_chat_id,
                        context_current_user_id = excluded.context_current_user_id,
                        context_chat_kind = excluded.context_chat_kind,
                        context_role = excluded.context_role,
                        context_is_e2ee = excluded.context_is_e2ee,
                        state_hash = excluded.state_hash,
                        revision = excluded.revision,
                        etag = excluded.etag,
                        payload = excluded.payload,
                        updated_at = excluded.updated_at
                    """,
                    bindings: [
                        .text(snapshot.accountID.rawValue),
                        .text(snapshot.library.rawValue),
                        .text(snapshot.context.chatID.rawValue),
                        .text(snapshot.context.currentUserID.rawValue),
                        .text(snapshot.context.chatKind.rawValue),
                        .text(snapshot.context.role.rawValue),
                        .integer(
                            snapshot.context.isEndToEndEncrypted ? 1 : 0
                        ),
                        .text(snapshot.hash),
                        .integer(Int64(snapshot.revision)),
                        snapshot.etag.map(DatabaseValue.text) ?? .null,
                        .blob(payload),
                        .double(Date().timeIntervalSince1970),
                    ]
                )
                try Task.checkCancellation()
            }
        }
    }

    public func compareAndSwapSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot,
        expectedPayload: Data
    ) async throws -> Bool {
        try Task.checkCancellation()
        try validateSpecialMediaSnapshot(snapshot)
        guard !expectedPayload.isEmpty,
              expectedPayload.count <= Self.maximumSpecialMediaPayloadBytes
        else { throw DatabaseError.decode }

        return try withAccountWritePermit(
            snapshot.accountID,
            denied: false
        ) {
            try transaction {
                try Task.checkCancellation()
                guard let current = try specialMediaSnapshot(
                    accountID: snapshot.accountID,
                    library: snapshot.library
                ),
                current.context == snapshot.context,
                current.hash == snapshot.hash,
                current.revision == snapshot.revision,
                current.etag == snapshot.etag,
                current.payload == expectedPayload
                else { return false }

                try execute(
                    """
                    UPDATE special_media_snapshots SET
                        payload = ?,
                        updated_at = ?
                    WHERE account_id = ?
                      AND library = ?
                    """,
                    bindings: [
                        .blob(snapshot.payload),
                        .double(Date().timeIntervalSince1970),
                        .text(snapshot.accountID.rawValue),
                        .text(snapshot.library.rawValue),
                    ]
                )
                try Task.checkCancellation()
                return sqlite3_changes(try database()) == 1
            }
        }
    }

    public func compareAndRemoveSpecialMediaSnapshot(
        _ expected: DurableSpecialMediaSnapshot
    ) async throws -> Bool {
        try Task.checkCancellation()
        try validateSpecialMediaSnapshot(expected)
        return try withAccountWritePermit(
            expected.accountID,
            denied: false
        ) {
            try transaction {
                try Task.checkCancellation()
                guard try specialMediaSnapshot(
                    accountID: expected.accountID,
                    library: expected.library
                ) == expected else { return false }
                try execute(
                    """
                    DELETE FROM special_media_snapshots
                    WHERE account_id = ? AND library = ?
                    """,
                    bindings: [
                        .text(expected.accountID.rawValue),
                        .text(expected.library.rawValue),
                    ]
                )
                try Task.checkCancellation()
                return sqlite3_changes(try database()) == 1
            }
        }
    }

    public func removeSpecialMediaSnapshot(
        accountID: AccountID,
        library: SpecialMediaPersistenceLibrary
    ) throws {
        try Task.checkCancellation()
        try execute(
            """
            DELETE FROM special_media_snapshots
            WHERE account_id = ? AND library = ?
            """,
            bindings: [
                .text(accountID.rawValue),
                .text(library.rawValue),
            ]
        )
    }

    public func admit(
        accountID: AccountID,
        eventID: EventID,
        entityKey: String?,
        version: Int64
    ) throws -> DurableEventAdmission {
        let processed = try integer(
            """
            SELECT COUNT(*) FROM processed_events
            WHERE account_id = ? AND event_id = ?
            """,
            bindings: [.text(accountID.rawValue), .text(eventID.rawValue)]
        ) > 0
        if processed { return .duplicate }
        guard let entityKey else { return .apply }
        let current = try optionalInteger(
            """
            SELECT version FROM entity_versions
            WHERE account_id = ? AND entity_key = ?
            """,
            bindings: [.text(accountID.rawValue), .text(entityKey)]
        )
        if let current, version < current { return .stale }
        if let current, version > current + 1 {
            return .gap(currentVersion: current, receivedVersion: version)
        }
        return .apply
    }

    public func markApplied(
        accountID: AccountID,
        eventID: EventID,
        entityKey: String?,
        version: Int64
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                try execute(
                    """
                    INSERT OR IGNORE INTO processed_events(
                        account_id, event_id, processed_at
                    ) VALUES(?, ?, ?)
                    """,
                    bindings: [
                        .text(accountID.rawValue), .text(eventID.rawValue),
                        .double(Date().timeIntervalSince1970),
                    ]
                )
                if let entityKey {
                    try execute(
                        """
                        INSERT INTO entity_versions(
                            account_id, entity_key, version
                        ) VALUES(?, ?, ?)
                        ON CONFLICT(account_id, entity_key) DO UPDATE SET
                            version = MAX(
                                entity_versions.version,
                                excluded.version
                            )
                        """,
                        bindings: [
                            .text(accountID.rawValue), .text(entityKey),
                            .integer(version),
                        ]
                    )
                }
            }
        }
    }

    public func realtimeCheckpoint(
        accountID: AccountID
    ) throws -> RealtimeCheckpoint {
        guard !accountID.isEmpty else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Некорректный идентификатор аккаунта"
            )
        }
        let bindings: [DatabaseValue] = [.text(accountID.rawValue)]
        let cursor = try optionalInteger(
            "SELECT applied_cursor FROM realtime_state WHERE account_id = ?",
            bindings: bindings
        )
        let scopeBlobs = try blobs(
            "SELECT pending_scopes FROM realtime_state WHERE account_id = ?",
            bindings: bindings
        )
        let scopes: Set<String>
        if let data = scopeBlobs.first {
            let values = try decode([String].self, from: data)
            scopes = try Self.validatedRealtimeScopes(Set(values))
        } else {
            scopes = []
        }
        return RealtimeCheckpoint(
            appliedCursor: cursor,
            pendingReconciliationScopes: scopes
        )
    }

    public func commitRealtimeEvent(
        accountID: AccountID,
        eventID: EventID,
        cursor: Int64,
        pendingReconciliationScopes: Set<String>
    ) throws -> Bool {
        guard !accountID.isEmpty,
              !eventID.isEmpty,
              eventID.rawValue.utf8.count <= 256,
              cursor >= 0,
              !eventID.rawValue.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "event_id",
                message: "Некорректное realtime-событие"
            )
        }
        let incoming = try Self.validatedRealtimeScopes(
            pendingReconciliationScopes
        )
        return try withAccountWritePermit(accountID, denied: false) {
            try transaction {
                let processed = try integer(
                    """
                    SELECT COUNT(*) FROM processed_events
                    WHERE account_id = ? AND event_id = ?
                    """,
                    bindings: [
                        .text(accountID.rawValue), .text(eventID.rawValue),
                    ]
                ) > 0
                if processed {
                    // Generic receipts have no realtime cursor. Only a receipt
                    // bound to this exact cursor proves an idempotent replay.
                    let recordedCursor = try optionalInteger(
                        """
                        SELECT realtime_cursor FROM processed_events
                        WHERE account_id = ? AND event_id = ?
                        """,
                        bindings: [
                            .text(accountID.rawValue), .text(eventID.rawValue),
                        ]
                    )
                    guard let recordedCursor, recordedCursor == cursor else {
                        throw DatabaseError.decode
                    }
                    return false
                }

                let current = try optionalInteger(
                    """
                    SELECT applied_cursor FROM realtime_state
                    WHERE account_id = ?
                    """,
                    bindings: [.text(accountID.rawValue)]
                )
                // Cursor values may have gaps, but a new event cannot move the
                // durable boundary backwards or reuse it.
                guard current.map({ cursor > $0 }) ?? true else {
                    throw DatabaseError.decode
                }

                let existingData = try blobs(
                    """
                    SELECT pending_scopes FROM realtime_state
                    WHERE account_id = ?
                    """,
                    bindings: [.text(accountID.rawValue)]
                ).first
                let existing: Set<String>
                if let existingData {
                    existing = try Self.validatedRealtimeScopes(
                        Set(try decode([String].self, from: existingData))
                    )
                } else {
                    existing = []
                }
                let pending = existing.union(incoming).sorted()
                let pendingData = try encode(pending)

                try execute(
                    """
                    INSERT INTO processed_events(
                        account_id, event_id, processed_at, realtime_cursor
                    ) VALUES(?, ?, ?, ?)
                    """,
                    bindings: [
                        .text(accountID.rawValue), .text(eventID.rawValue),
                        .double(Date().timeIntervalSince1970), .integer(cursor),
                    ]
                )
                try execute(
                    """
                    INSERT INTO realtime_state(
                        account_id, applied_cursor, pending_scopes, updated_at
                    ) VALUES(?, ?, ?, ?)
                    ON CONFLICT(account_id) DO UPDATE SET
                        applied_cursor = excluded.applied_cursor,
                        pending_scopes = excluded.pending_scopes,
                        updated_at = excluded.updated_at
                    """,
                    bindings: [
                        .text(accountID.rawValue), .integer(cursor),
                        .blob(pendingData),
                        .double(Date().timeIntervalSince1970),
                    ]
                )
                return true
            }
        }
    }

    public func markRealtimeReconciled(
        accountID: AccountID,
        scopes: Set<String>
    ) throws {
        let completed = try Self.validatedRealtimeScopes(scopes)
        guard !completed.isEmpty else { return }
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                let bindings: [DatabaseValue] = [.text(accountID.rawValue)]
                guard let data = try blobs(
                    """
                    SELECT pending_scopes FROM realtime_state
                    WHERE account_id = ?
                    """,
                    bindings: bindings
                ).first else { return }
                let existing = try Self.validatedRealtimeScopes(
                    Set(try decode([String].self, from: data))
                )
                let remaining = existing.subtracting(completed).sorted()
                try execute(
                    """
                    UPDATE realtime_state
                    SET pending_scopes = ?, updated_at = ?
                    WHERE account_id = ?
                    """,
                    bindings: [
                        .blob(try encode(remaining)),
                        .double(Date().timeIntervalSince1970),
                        .text(accountID.rawValue),
                    ]
                )
            }
        }
    }

    public func markRealtimeReconciled(
        accountID: AccountID,
        scopes: Set<String>,
        ifAppliedCursorEquals expectedCursor: Int64?
    ) throws -> Bool {
        guard !accountID.isEmpty, expectedCursor.map({ $0 >= 0 }) ?? true
        else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Некорректная realtime-граница"
            )
        }
        let completed = try Self.validatedRealtimeScopes(scopes)
        guard !completed.isEmpty else { return true }
        return try withAccountWritePermit(accountID, denied: false) {
            try transaction {
                let bindings: [DatabaseValue] = [.text(accountID.rawValue)]
                let currentCursor = try optionalInteger(
                    """
                    SELECT applied_cursor FROM realtime_state
                    WHERE account_id = ?
                    """,
                    bindings: bindings
                )
                guard currentCursor == expectedCursor,
                      let data = try blobs(
                          """
                          SELECT pending_scopes FROM realtime_state
                          WHERE account_id = ?
                          """,
                          bindings: bindings
                      ).first
                else { return false }
                let existing = try Self.validatedRealtimeScopes(
                    Set(try decode([String].self, from: data))
                )
                let remaining = existing.subtracting(completed).sorted()
                try execute(
                    """
                    UPDATE realtime_state
                    SET pending_scopes = ?, updated_at = ?
                    WHERE account_id = ?
                    """,
                    bindings: [
                        .blob(try encode(remaining)),
                        .double(Date().timeIntervalSince1970),
                        .text(accountID.rawValue),
                    ]
                )
                return true
            }
        }
    }

    public func completeRealtimeReplayReset(
        accountID: AccountID,
        reconciledCursor: Int64,
        ifAppliedCursorEquals expectedCursor: Int64?
    ) throws -> Bool {
        guard !accountID.isEmpty, reconciledCursor >= 0,
              expectedCursor.map({ $0 >= 0 }) ?? true
        else {
            throw NexusError.invalidInput(
                field: "cursor",
                message: "Некорректная realtime-граница"
            )
        }
        return try withAccountWritePermit(accountID, denied: false) {
            try transaction {
                let bindings: [DatabaseValue] = [.text(accountID.rawValue)]
                let currentCursor = try optionalInteger(
                    """
                    SELECT applied_cursor FROM realtime_state
                    WHERE account_id = ?
                    """,
                    bindings: bindings
                )
                guard currentCursor == expectedCursor,
                      let data = try blobs(
                          """
                          SELECT pending_scopes FROM realtime_state
                          WHERE account_id = ?
                          """,
                          bindings: bindings
                      ).first
                else { return false }
                let pending = try Self.validatedRealtimeScopes(
                    Set(try decode([String].self, from: data))
                )
                guard pending == ["replay_reset"] else { return false }
                try execute(
                    """
                    UPDATE realtime_state
                    SET applied_cursor = ?, pending_scopes = ?, updated_at = ?
                    WHERE account_id = ?
                    """,
                    bindings: [
                        .integer(reconciledCursor),
                        .blob(try encode([String]())),
                        .double(Date().timeIntervalSince1970),
                        .text(accountID.rawValue),
                    ]
                )
                return true
            }
        }
    }

    public func requireRealtimeReconciliation(
        accountID: AccountID,
        scopes: Set<String>
    ) throws {
        guard !accountID.isEmpty else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Некорректный идентификатор аккаунта"
            )
        }
        let incoming = try Self.validatedRealtimeScopes(scopes)
        guard !incoming.isEmpty else { return }
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                let existingData = try blobs(
                    """
                    SELECT pending_scopes FROM realtime_state
                    WHERE account_id = ?
                    """,
                    bindings: [.text(accountID.rawValue)]
                ).first
                let existing: Set<String>
                if let existingData {
                    existing = try Self.validatedRealtimeScopes(
                        Set(try decode([String].self, from: existingData))
                    )
                } else {
                    existing = []
                }
                let pending = existing.union(incoming).sorted()
                try execute(
                    """
                    INSERT INTO realtime_state(
                        account_id, applied_cursor, pending_scopes, updated_at
                    ) VALUES(?, NULL, ?, ?)
                    ON CONFLICT(account_id) DO UPDATE SET
                        pending_scopes = excluded.pending_scopes,
                        updated_at = excluded.updated_at
                    """,
                    bindings: [
                        .text(accountID.rawValue), .blob(try encode(pending)),
                        .double(Date().timeIntervalSince1970),
                    ]
                )
            }
        }
    }

    private static func validatedRealtimeScopes(
        _ values: Set<String>
    ) throws -> Set<String> {
        guard values.count <= 32 else { throw DatabaseError.decode }
        var result = Set<String>()
        for value in values {
            let normalized = value.lowercased()
            guard value == value.trimmingCharacters(
                in: .whitespacesAndNewlines
            ), !value.isEmpty,
            value == normalized,
            value.utf8.count <= 64,
            value.unicodeScalars.allSatisfy({ scalar in
                CharacterSet(
                    charactersIn:
                        "abcdefghijklmnopqrstuvwxyz0123456789_.:-"
                ).contains(scalar)
            }) else { throw DatabaseError.decode }
            result.insert(normalized)
        }
        return result
    }

    private func readSpecialMediaContext(
        accountID: AccountID
    ) throws -> DurableSpecialMediaContext? {
        let db = try database()
        var statement: OpaquePointer?
        let sql = """
            SELECT chat_id, current_user_id, chat_kind, role, is_e2ee
            FROM special_media_contexts
            WHERE account_id = ?
            LIMIT 1
            """
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        try bind([.text(accountID.rawValue)], to: statement)
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        guard let chat = sqliteText(statement, column: 0),
              let user = sqliteText(statement, column: 1),
              let kindRaw = sqliteText(statement, column: 2),
              let roleRaw = sqliteText(statement, column: 3),
              let kind = ChatKind(rawValue: kindRaw),
              let role = ChatRole(rawValue: roleRaw)
        else { throw DatabaseError.decode }
        let context = DurableSpecialMediaContext(
            accountID: accountID,
            chatID: ChatID(chat),
            currentUserID: UserID(user),
            chatKind: kind,
            role: role,
            isEndToEndEncrypted: sqlite3_column_int64(statement, 4) != 0
        )
        try validateSpecialMediaContext(context)
        return context
    }

    /// Chat-list state is an authorization input, not decoration. If the
    /// retained chat becomes secret/read-only or its kind/role changes, its
    /// old plaintext capability base must disappear before a background sync
    /// can reuse it after relaunch. A missing cached row is handled by the
    /// authoritative `replaceChats` deletion path and is not guessed here.
    private func invalidateSpecialMediaContextIfCachedChatChanged(
        accountID: AccountID
    ) throws {
        guard let context = try readSpecialMediaContext(accountID: accountID)
        else { return }
        let payload = try blobs(
            "SELECT payload FROM chats WHERE account_id = ? AND chat_id = ? LIMIT 1",
            bindings: [
                .text(accountID.rawValue),
                .text(context.chatID.rawValue),
            ]
        ).first
        guard let payload else { return }
        let chat = try decode(ChatSummary.self, from: payload)
        let current = DurableSpecialMediaContext(
            accountID: accountID,
            chatID: chat.chatID,
            currentUserID: context.currentUserID,
            chatKind: chat.kind,
            role: chat.role,
            isEndToEndEncrypted: context.isEndToEndEncrypted
        )
        guard chat.accountID == accountID,
              chat.chatID == context.chatID,
              current.chatKind == context.chatKind,
              current.role == context.role,
              current.isPlaintextEligible
        else {
            try execute(
                "DELETE FROM special_media_contexts WHERE account_id = ?",
                bindings: [.text(accountID.rawValue)]
            )
            return
        }
    }

    private func upsertSpecialMediaContext(
        _ context: DurableSpecialMediaContext
    ) throws {
        try validateSpecialMediaContext(context)
        try execute(
            """
            INSERT INTO special_media_contexts(
                account_id, chat_id, current_user_id, chat_kind, role,
                is_e2ee, updated_at
            ) VALUES(?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(account_id) DO UPDATE SET
                chat_id = excluded.chat_id,
                current_user_id = excluded.current_user_id,
                chat_kind = excluded.chat_kind,
                role = excluded.role,
                is_e2ee = excluded.is_e2ee,
                updated_at = excluded.updated_at
            """,
            bindings: [
                .text(context.accountID.rawValue),
                .text(context.chatID.rawValue),
                .text(context.currentUserID.rawValue),
                .text(context.chatKind.rawValue),
                .text(context.role.rawValue),
                .integer(context.isEndToEndEncrypted ? 1 : 0),
                .double(Date().timeIntervalSince1970),
            ]
        )
    }

    private func removeSpecialMediaSnapshotsMismatching(
        _ context: DurableSpecialMediaContext
    ) throws {
        // Conditional validators and chat-bound capabilities are unsafe after
        // switching to another eligible chat, identity, kind, or role.
        try execute(
            """
            DELETE FROM special_media_snapshots
            WHERE account_id = ?
              AND (
                context_chat_id <> ?
                OR context_current_user_id <> ?
                OR context_chat_kind <> ?
                OR context_role <> ?
                OR context_is_e2ee <> ?
              )
            """,
            bindings: [
                .text(context.accountID.rawValue),
                .text(context.chatID.rawValue),
                .text(context.currentUserID.rawValue),
                .text(context.chatKind.rawValue),
                .text(context.role.rawValue),
                .integer(context.isEndToEndEncrypted ? 1 : 0),
            ]
        )
    }

    private func validateSpecialMediaContext(
        _ context: DurableSpecialMediaContext
    ) throws {
        guard context.isPlaintextEligible,
              isSafeSpecialMediaIdentifier(context.accountID.rawValue),
              isSafeSpecialMediaIdentifier(context.chatID.rawValue),
              isSafeSpecialMediaIdentifier(context.currentUserID.rawValue)
        else { throw DatabaseError.decode }
    }

    private func validateSpecialMediaSnapshot(
        _ snapshot: DurableSpecialMediaSnapshot
    ) throws {
        try validateSpecialMediaContext(snapshot.context)
        guard snapshot.accountID == snapshot.context.accountID,
              snapshot.revision >= 0,
              isSafeSpecialMediaToken(
                snapshot.hash,
                maximumBytes: Self.maximumSpecialMediaHashBytes
              ),
              !snapshot.payload.isEmpty,
              snapshot.payload.count <= Self.maximumSpecialMediaPayloadBytes
        else { throw DatabaseError.decode }
        if let etag = snapshot.etag {
            guard isSafeSpecialMediaToken(
                etag,
                maximumBytes: Self.maximumSpecialMediaETagBytes
            ) else { throw DatabaseError.decode }
        }
    }

    private func isSafeSpecialMediaIdentifier(_ value: String) -> Bool {
        isSafeSpecialMediaToken(
            value,
            maximumBytes: Self.maximumSpecialMediaIdentifierBytes
        )
    }

    private func isSafeSpecialMediaToken(
        _ value: String,
        maximumBytes: Int
    ) -> Bool {
        !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.utf8.count <= maximumBytes
            && !value.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }

    private func sqliteText(
        _ statement: OpaquePointer,
        column: Int32
    ) -> String? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL,
              let value = sqlite3_column_text(statement, column)
        else { return nil }
        return String(cString: value)
    }

    private func sqliteBlob(
        _ statement: OpaquePointer,
        column: Int32
    ) -> Data? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else {
            return nil
        }
        let count = Int(sqlite3_column_bytes(statement, column))
        guard count > 0, let bytes = sqlite3_column_blob(statement, column)
        else { return nil }
        return Data(bytes: bytes, count: count)
    }

    private static func configure(_ db: OpaquePointer) throws {
        sqlite3_busy_timeout(db, 5_000)
        try execute(db, "PRAGMA foreign_keys = ON")
        try execute(db, "PRAGMA journal_mode = WAL")
        try execute(db, "PRAGMA synchronous = NORMAL")
        try execute(db, "PRAGMA temp_store = MEMORY")
    }

    private static func migrate(_ db: OpaquePointer) throws {
        var version = pragmaVersion(db)
        guard version <= 6 else {
            throw DatabaseError.unsupportedSchema(version)
        }
        if version < 1 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS chats(
                        account_id TEXT NOT NULL,
                        chat_id TEXT NOT NULL,
                        sort_timestamp REAL NOT NULL DEFAULT 0,
                        version INTEGER NOT NULL DEFAULT 0,
                        is_archived INTEGER NOT NULL DEFAULT 0,
                        is_pinned INTEGER NOT NULL DEFAULT 0,
                        payload BLOB NOT NULL,
                        PRIMARY KEY(account_id, chat_id)
                    ) WITHOUT ROWID;
                    CREATE INDEX IF NOT EXISTS chats_order
                    ON chats(account_id, is_archived, is_pinned DESC,
                             sort_timestamp DESC);

                    CREATE TABLE IF NOT EXISTS messages(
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
                    CREATE INDEX IF NOT EXISTS messages_page
                    ON messages(account_id, chat_id, sequence DESC, created_at DESC);

                    CREATE TABLE IF NOT EXISTS drafts(
                        account_id TEXT NOT NULL,
                        chat_id TEXT NOT NULL,
                        revision INTEGER NOT NULL,
                        body TEXT NOT NULL,
                        updated_at REAL NOT NULL,
                        PRIMARY KEY(account_id, chat_id)
                    ) WITHOUT ROWID;

                    CREATE TABLE IF NOT EXISTS processed_events(
                        account_id TEXT NOT NULL,
                        event_id TEXT NOT NULL,
                        processed_at REAL NOT NULL,
                        PRIMARY KEY(account_id, event_id)
                    ) WITHOUT ROWID;

                    CREATE TABLE IF NOT EXISTS entity_versions(
                        account_id TEXT NOT NULL,
                        entity_key TEXT NOT NULL,
                        version INTEGER NOT NULL,
                        PRIMARY KEY(account_id, entity_key)
                    ) WITHOUT ROWID;
                    PRAGMA user_version = 1;
                    """
                )
                try execute(db, "COMMIT")
                version = 1
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 2 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                // v1 changed stable_id from client to server on ack. Restore
                // immutable client identity for every existing row.
                try execute(db, "UPDATE messages SET stable_id = client_id")
                try execute(db, "PRAGMA user_version = 2")
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 3 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS realtime_state(
                        account_id TEXT NOT NULL PRIMARY KEY,
                        applied_cursor INTEGER,
                        pending_scopes BLOB NOT NULL,
                        updated_at REAL NOT NULL,
                        CHECK(applied_cursor IS NULL OR applied_cursor >= 0)
                    ) WITHOUT ROWID;
                    PRAGMA user_version = 3;
                    """
                )
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 4 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                // NULL deliberately distinguishes generic DurableEventStore
                // receipts and pre-v4 realtime receipts whose exact cursor is
                // unknowable. Only new realtime commits populate this column.
                try execute(
                    db,
                    """
                    ALTER TABLE processed_events
                    ADD COLUMN realtime_cursor INTEGER
                    CHECK(realtime_cursor IS NULL OR realtime_cursor >= 0);
                    PRAGMA user_version = 4;
                    """
                )
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 5 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS special_media_contexts(
                        account_id TEXT NOT NULL PRIMARY KEY,
                        chat_id TEXT NOT NULL,
                        current_user_id TEXT NOT NULL,
                        chat_kind TEXT NOT NULL,
                        role TEXT NOT NULL,
                        is_e2ee INTEGER NOT NULL DEFAULT 0
                            CHECK(is_e2ee = 0),
                        updated_at REAL NOT NULL,
                        CHECK(length(account_id) BETWEEN 1 AND 512),
                        CHECK(length(chat_id) BETWEEN 1 AND 512),
                        CHECK(length(current_user_id) BETWEEN 1 AND 512)
                    ) WITHOUT ROWID;

                    CREATE TABLE IF NOT EXISTS special_media_snapshots(
                        account_id TEXT NOT NULL,
                        library TEXT NOT NULL
                            CHECK(library IN ('gifs', 'stickers')),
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
                        FOREIGN KEY(account_id)
                            REFERENCES special_media_contexts(account_id)
                            ON DELETE CASCADE,
                        CHECK(length(state_hash) BETWEEN 1 AND 128),
                        CHECK(length(etag) <= 1024),
                        CHECK(length(payload) BETWEEN 1 AND 8388608)
                    ) WITHOUT ROWID;

                    PRAGMA user_version = 5;
                    """
                )
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 6 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                // v5's 4 MiB CHECK was lower than the bounded 8 MiB sticker
                // response contract. Rebuild so persist-before-publish accepts
                // the complete range admitted by the wire decoder.
                try execute(
                    db,
                    """
                    ALTER TABLE special_media_snapshots
                    RENAME TO special_media_snapshots_v5;

                    CREATE TABLE special_media_snapshots(
                        account_id TEXT NOT NULL,
                        library TEXT NOT NULL
                            CHECK(library IN ('gifs', 'stickers')),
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
                        FOREIGN KEY(account_id)
                            REFERENCES special_media_contexts(account_id)
                            ON DELETE CASCADE,
                        CHECK(length(state_hash) BETWEEN 1 AND 128),
                        CHECK(length(etag) <= 1024),
                        CHECK(length(payload) BETWEEN 1 AND 8388608)
                    ) WITHOUT ROWID;

                    INSERT INTO special_media_snapshots(
                        account_id, library, context_chat_id,
                        context_current_user_id, context_chat_kind,
                        context_role, context_is_e2ee, state_hash, revision,
                        etag, payload, updated_at
                    )
                    SELECT account_id, library, context_chat_id,
                           context_current_user_id, context_chat_kind,
                           context_role, context_is_e2ee, state_hash, revision,
                           etag, payload, updated_at
                    FROM special_media_snapshots_v5;

                    DROP TABLE special_media_snapshots_v5;
                    PRAGMA user_version = 6;
                    """
                )
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
    }

    private static func pragmaVersion(_ db: OpaquePointer) -> Int32 {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &statement, nil)
            == SQLITE_OK,
            let statement
        else { return 0 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int(statement, 0)
    }

    private static func prepareFileProtectionIfNeeded(path: String) throws {
        #if os(iOS)
        guard path != ":memory:" else { return }
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: path) {
            guard fileManager.createFile(atPath: path, contents: Data()) else {
                throw NexusError.storage
            }
        }
        try protect(path, fileManager: fileManager)
        #else
        _ = path
        #endif
    }

    private static func applyFileProtectionIfNeeded(path: String) throws {
        #if os(iOS)
        guard path != ":memory:" else { return }
        let fileManager = FileManager.default
        for candidate in [path, "\(path)-wal", "\(path)-shm"]
            where fileManager.fileExists(atPath: candidate)
        {
            try protect(candidate, fileManager: fileManager)
        }
        #else
        _ = path
        #endif
    }

    #if os(iOS)
    private static func protect(_ path: String, fileManager: FileManager) throws {
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: path
        )
    }
    #endif

    private func database() throws -> OpaquePointer {
        guard let connection = handle.pointer else {
            throw DatabaseError.closed
        }
        return connection
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(
        _ sql: String,
        bindings: [DatabaseValue] = []
    ) throws {
        let db = try database()
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        let step = sqlite3_step(statement)
        guard step == SQLITE_DONE || step == SQLITE_ROW else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
    }

    private static func execute(_ db: OpaquePointer, _ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let status = sqlite3_exec(db, sql, nil, nil, &errorMessage)
        guard status == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) }
                ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errorMessage)
            throw DatabaseError.execute(code: status, message: message, sql: sql)
        }
    }

    private func blobs(
        _ sql: String,
        bindings: [DatabaseValue]
    ) throws -> [Data] {
        let db = try database()
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        var values: [Data] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return values }
            guard step == SQLITE_ROW else {
                throw DatabaseError.execute(
                    code: step,
                    message: String(cString: sqlite3_errmsg(db)),
                    sql: sql
                )
            }
            if let bytes = sqlite3_column_blob(statement, 0) {
                let count = Int(sqlite3_column_bytes(statement, 0))
                values.append(Data(bytes: bytes, count: count))
            } else {
                values.append(Data())
            }
        }
    }

    private func text(
        _ sql: String,
        bindings: [DatabaseValue]
    ) throws -> String? {
        try scalar(sql, bindings: bindings) { statement in
            guard let text = sqlite3_column_text(statement, 0) else { return nil }
            return String(cString: text)
        }
    }

    private func integer(
        _ sql: String,
        bindings: [DatabaseValue]
    ) throws -> Int64 {
        try optionalInteger(sql, bindings: bindings) ?? 0
    }

    private func optionalInteger(
        _ sql: String,
        bindings: [DatabaseValue]
    ) throws -> Int64? {
        try scalar(sql, bindings: bindings) { statement in
            sqlite3_column_type(statement, 0) == SQLITE_NULL
                ? nil : sqlite3_column_int64(statement, 0)
        }
    }

    private func scalar<T>(
        _ sql: String,
        bindings: [DatabaseValue],
        transform: (OpaquePointer) throws -> T?
    ) throws -> T? {
        let db = try database()
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        return try transform(statement)
    }

    private func bind(
        _ values: [DatabaseValue],
        to statement: OpaquePointer
    ) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .null:
                status = sqlite3_bind_null(statement, index)
            case let .integer(value):
                status = sqlite3_bind_int64(statement, index, value)
            case let .double(value):
                status = sqlite3_bind_double(statement, index, value)
            case let .text(value):
                status = value.withCString {
                    sqlite3_bind_text(
                        statement, index, $0, -1, nexusSQLiteTransient
                    )
                }
            case let .blob(value):
                status = value.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(
                        statement,
                        index,
                        bytes.baseAddress,
                        Int32(bytes.count),
                        nexusSQLiteTransient
                    )
                }
            }
            guard status == SQLITE_OK else {
                throw DatabaseError.bind(code: status)
            }
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(type, from: data) }
        catch { throw DatabaseError.decode }
    }
}

/// Actor teardown is nonisolated in Swift 6, while `OpaquePointer` is not
/// Sendable. A tiny owned handle gives SQLite one deterministic close point;
/// all operational access still remains serialized by `NexusDatabase`.
private final class SQLiteHandle: @unchecked Sendable {
    private(set) var pointer: OpaquePointer?

    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
    }

    func close() {
        guard let pointer else { return }
        sqlite3_close(pointer)
        self.pointer = nil
    }

    deinit { close() }
}

private enum DatabaseValue {
    case null
    case integer(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

private let nexusSQLiteTransient = unsafeBitCast(
    -1,
    to: sqlite3_destructor_type.self
)
