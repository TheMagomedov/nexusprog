import Foundation
import CryptoKit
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

struct SQLitePrivacyConfigurationSnapshot: Equatable, Sendable {
    let foreignKeysEnabled: Bool
    let secureDeleteEnabled: Bool
    let trustedSchemaEnabled: Bool
    let memoryMapSize: Int64?
    let cellSizeCheckEnabled: Bool
    let journalMode: String
    let synchronousMode: Int64
    let temporaryStoreMode: Int64
}

/// Coordinates every live `NexusDatabase` connected to the same file. The
/// lock is deliberately held across permitted SQLite writes: either a write
/// commits before purge (and is then deleted), or it observes the tombstone
/// and cannot recreate the account afterwards.
private final class NexusAccountWriteTombstoneRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var accountIDsByScope: [String: Set<AccountID>] = [:]
    private var quarantinedAccountIDsByScope: [String: Set<AccountID>] = [:]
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
        quarantinedAccountIDsByScope.removeValue(forKey: scope)
    }

    /// Reversible process-wide gate used only by an explicit logout cleanup.
    /// The same lock also surrounds every permitted write, so after this call
    /// returns a write either committed before the gate or cannot begin until
    /// the coordinator deliberately releases the quarantine.
    @discardableResult
    func quarantine(_ accountID: AccountID, scope: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !fullyPurgedScopes.contains(scope),
              !(accountIDsByScope[scope]?.contains(accountID) ?? false)
        else { return false }
        quarantinedAccountIDsByScope[scope, default: []].insert(accountID)
        return true
    }

    func releaseQuarantine(_ accountID: AccountID, scope: String) {
        lock.lock()
        defer { lock.unlock() }
        quarantinedAccountIDsByScope[scope]?.remove(accountID)
        if quarantinedAccountIDsByScope[scope]?.isEmpty == true {
            quarantinedAccountIDsByScope.removeValue(forKey: scope)
        }
    }

    /// Executes the reusable logout purge while holding the same lock as all
    /// account writes. Returning `nil` means the caller failed to establish
    /// the required reversible boundary and must remain fail-closed.
    func withLogoutQuarantine<Result>(
        _ accountID: AccountID,
        scope: String,
        _ operation: () throws -> Result
    ) rethrows -> Result? {
        lock.lock()
        defer { lock.unlock() }
        guard !fullyPurgedScopes.contains(scope),
              !(accountIDsByScope[scope]?.contains(accountID) ?? false),
              quarantinedAccountIDsByScope[scope]?.contains(accountID) == true
        else { return nil }
        return try operation()
    }

    func withPermittedFeedAccount<Result>(_ accountID: AccountID, scope: String,
                                          denied: () -> Result, _ operation: () throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        // Feed routes use canonical UUIDs, whereas authenticated credentials preserve their wire casing.
        let key = accountID.rawValue.lowercased()
        guard !fullyPurgedScopes.contains(scope),
              accountIDsByScope[scope]?.contains(where: { $0.rawValue.lowercased() == key }) != true,
              quarantinedAccountIDsByScope[scope]?.contains(where: { $0.rawValue.lowercased() == key }) != true
        else { return denied() }
        return try operation()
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
                (accountIDsByScope[scope] ?? []).union(
                    quarantinedAccountIDsByScope[scope] ?? []
                )
            )
        }
        return try operation(permitted)
    }
}

public actor NexusDatabase: ChatCache, MessageOutboxCache, ComposerDraftStore,
    DurableEventStore, RealtimeCheckpointStore, SpecialMediaSnapshotCache,
    OrdinaryAttachmentOutboxCache, AppNavigationRestorationCache, ComposerMediaDraftCache, MessageWindowCache, MessageHistoryPageCache
{
    static let currentSchemaVersion: Int32 = 17

    private struct StoredRealtimeCheckpoint {
        let appliedCursor: Int64?
        let pendingScopesData: Data
        let causalRevision: Int64
    }

    private static let maximumSpecialMediaPayloadBytes = 8 * 1_024 * 1_024
    private static let maximumOrdinaryAttachmentPayloadBytes = 512 * 1_024
    private static let maximumOrdinaryAttachmentBytes: Int64 =
        100 * 1_024 * 1_024
    /// Offline safety budget: enough for a useful queue without allowing an
    /// account to retain an unbounded number of 100 MiB files across restarts.
    private static let maximumPendingOrdinaryAttachmentCount: Int64 = 16
    private static let maximumPendingOrdinaryAttachmentBytes: Int64 =
        512 * 1_024 * 1_024
    private static let ordinaryAttachmentOrphanGrace: TimeInterval = 60 * 60
    private static let maximumSpecialMediaHashBytes = 128
    private static let maximumSpecialMediaETagBytes = 1_024
    private static let maximumSpecialMediaIdentifierBytes = 512
    public static let maximumPendingRealtimeScopeCount = 64
    public static let maximumRealtimeQuarantineCount = 64
    public static let maximumRealtimeReceiptCount = 4_096
    private static let maximumIncomingRealtimeScopeCount = 64
    private static let maximumDecodedRealtimeScopeCount = 256
    private static let maximumRealtimeScopeBlobBytes = 64 * 1_024
    private static let maximumRealtimeEntityIdentifierBytes = 256
    private static let appNavigationRestorationSchemaVersion: Int64 = 1
    private static let maximumAppNavigationRestorationPayloadBytes = 2 * 1_024
    private static let maximumAppNavigationRestorationTimestampMilliseconds:
        Int64 = 253_402_300_799_999
    private static let accountWriteTombstones =
        NexusAccountWriteTombstoneRegistry()

    private let handle: SQLiteHandle
    private let path: String
    private nonisolated let tombstoneScope: String
    private let ordinaryAttachmentRoot: URL
    private let removesOrdinaryAttachmentRootOnDeinit: Bool

    public init(path: String) throws {
        self.path = path
        ordinaryAttachmentRoot = try Self.prepareOrdinaryAttachmentRoot(
            databasePath: path
        )
        removesOrdinaryAttachmentRootOnDeinit = path == ":memory:"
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
            try Self.configure(database, usesPersistentFile: path != ":memory:")
            try Self.migrate(database)
            try Self.rejectVirtualTables(database)
            try Self.cleanupOrdinaryAttachmentOrphans(
                database,
                root: ordinaryAttachmentRoot
            )
            try Self.applyFileProtectionIfNeeded(path: path)
        } catch {
            handle.close()
            throw error
        }
    }

    deinit {
        guard removesOrdinaryAttachmentRootOnDeinit else { return }
        try? ServerFeedJournalStorage.purge(in: ordinaryAttachmentRoot, accountID: nil)
        Self.discardOwnedInMemoryAttachmentRoot(ordinaryAttachmentRoot)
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
        let directory = try prepareApplicationDatabaseDirectory(
            applicationSupportRoot: root,
            fileManager: fileManager
        )
        return directory.appending(path: "nexus.sqlite")
    }

    static func prepareApplicationDatabaseDirectory(
        applicationSupportRoot root: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let directory = root.appending(
            path: "NexusNative",
            directoryHint: .isDirectory
        ).standardizedFileURL
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let ownership = try directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard ownership.isDirectory == true,
              ownership.isSymbolicLink != true
        else {
            throw DatabaseError.open(
                code: SQLITE_CANTOPEN,
                message: "Unsafe application database directory"
            )
        }
        var backupValues = URLResourceValues()
        backupValues.isExcludedFromBackup = true
        var mutableDirectory = directory
        try mutableDirectory.setResourceValues(backupValues)
        #if os(iOS)
        let expectedProtection =
            FileProtectionType.completeUntilFirstUserAuthentication
        #if targetEnvironment(simulator)
        // CoreSimulator accepts NSFileProtection attributes but does not
        // expose them through attributesOfItem. Keep the write best-effort so
        // visual tests exercise the real database without weakening the
        // fail-closed physical-device path below.
        try? fileManager.setAttributes(
            [.protectionKey: expectedProtection],
            ofItemAtPath: directory.path
        )
        #else
        try fileManager.setAttributes(
            [.protectionKey: expectedProtection],
            ofItemAtPath: directory.path
        )
        let attributes = try fileManager.attributesOfItem(
            atPath: directory.path
        )
        guard matchesFileProtection(
            attributes[.protectionKey],
            expected: expectedProtection
        )
        else {
            throw DatabaseError.open(
                code: SQLITE_CANTOPEN,
                message: "Application database protection is unavailable"
            )
        }
        #endif
        #endif
        let protectedValues = try directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .isExcludedFromBackupKey,
        ])
        guard protectedValues.isDirectory == true,
              protectedValues.isSymbolicLink != true,
              protectedValues.isExcludedFromBackup == true
        else {
            throw DatabaseError.open(
                code: SQLITE_CANTOPEN,
                message: "Application database backup exclusion is unavailable"
            )
        }
        return directory
    }

    /// Installs the reversible write boundary for a user-initiated logout.
    /// Unlike `purgeAccount`, this does not make the account unusable for the
    /// rest of the process. The coordinator owns the subsequent awaited
    /// producer barrier and is the only layer allowed to release the gate.
    @discardableResult
    public nonisolated func quarantineAccountWritesForLogout(
        _ accountID: AccountID
    ) -> Bool {
        guard !accountID.isEmpty else { return false }
        return Self.accountWriteTombstones.quarantine(
            accountID,
            scope: tombstoneScope
        )
    }

    /// Removes the same durable projections as confirmed deletion without
    /// installing an irreversible tombstone. It succeeds only while the
    /// reversible logout quarantine is already held process-wide.
    @discardableResult
    public func purgeLoggedOutAccount(_ accountID: AccountID) throws -> Bool {
        guard !accountID.isEmpty else { return false }
        return try Self.accountWriteTombstones.withLogoutQuarantine(
            accountID,
            scope: tombstoneScope
        ) {
            try purgeAccountProjections(accountID)
            return true
        } ?? false
    }

    public nonisolated func releaseAccountWriteQuarantineAfterLogout(
        _ accountID: AccountID
    ) {
        Self.accountWriteTombstones.releaseQuarantine(
            accountID,
            scope: tombstoneScope
        )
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
        try purgeAccountProjections(accountID)
    }

    private func purgeAccountProjections(_ accountID: AccountID) throws {
        if UUID(uuidString: accountID.rawValue) != nil {
            try ServerFeedJournalStorage.purge(in: ordinaryAttachmentRoot, accountID: accountID)
        }
        let attachmentDirectory = (try?
            ordinaryAttachmentAccountDirectoryCandidate(accountID: accountID)
        ) ?? nil
        let stagedNames = (try? strings(
            """
            SELECT staged_name FROM ordinary_attachment_outbox
            WHERE account_id = ?
            UNION SELECT staged_name FROM composer_media_draft_files
            WHERE account_id = ?
            """,
            bindings: [.text(accountID.rawValue), .text(accountID.rawValue)]
        )) ?? []
        try transaction {
            let binding: [DatabaseValue] = [.text(accountID.rawValue)]
            try execute(
                "DELETE FROM app_navigation_restoration WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM ordinary_attachment_accounts WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM special_media_snapshots WHERE account_id = ?",
                bindings: binding
            )
            try execute(
                "DELETE FROM special_media_contexts WHERE account_id = ?",
                bindings: binding
            )
            try execute("DELETE FROM feed_command_outbox WHERE account_id = ?", bindings: [.text(accountID.rawValue.lowercased())])
            try execute("DELETE FROM server_comment_drafts WHERE account_id = ?", bindings: [.text(accountID.rawValue.lowercased())])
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
        if let attachmentDirectory {
            Self.discardOwnedAttachmentDirectory(
                attachmentDirectory,
                root: ordinaryAttachmentRoot
            )
        }
        if !stagedNames.isEmpty {
            for directory in Self.ownedAttachmentAccountDirectories(
                root: ordinaryAttachmentRoot
            ) {
                for name in stagedNames where
                    Self.isGeneratedAttachmentName(name)
                {
                    Self.discardOwnedAttachmentFile(
                        directory.appendingPathComponent(name),
                        accountDirectory: directory,
                        root: ordinaryAttachmentRoot
                    )
                }
            }
        }
        try truncateWriteAheadLog()
    }

    /// Emergency local privacy boundary for an unreadable deletion journal,
    /// where no account identifier can be trusted. Normal deletion always uses
    /// `purgeAccount` and preserves other signed-in accounts.
    public func purgeAllAccounts() throws {
        Self.accountWriteTombstones.tombstoneAll(scope: tombstoneScope)
        try ServerFeedJournalStorage.purge(in: ordinaryAttachmentRoot, accountID: nil)
        let attachmentDirectories = Set(
            ((try? ordinaryAttachmentAccountDirectoryCandidates()) ?? [])
                + Self.ownedAttachmentAccountDirectories(
                    root: ordinaryAttachmentRoot
                )
        )
        try transaction {
            try execute("DELETE FROM app_navigation_restoration")
            try execute("DELETE FROM ordinary_attachment_accounts")
            try execute("DELETE FROM special_media_snapshots")
            try execute("DELETE FROM special_media_contexts")
            try execute("DELETE FROM feed_command_outbox")
            try execute("DELETE FROM server_comment_drafts")
            try execute("DELETE FROM drafts")
            try execute("DELETE FROM messages")
            try execute("DELETE FROM chats")
            try execute("DELETE FROM processed_events")
            try execute("DELETE FROM entity_versions")
            try execute("DELETE FROM realtime_state")
        }
        for directory in attachmentDirectories {
            Self.discardOwnedAttachmentDirectory(
                directory,
                root: ordinaryAttachmentRoot
            )
        }
        try truncateWriteAheadLog()
    }

    func sqlitePrivacyConfigurationSnapshot() throws
        -> SQLitePrivacyConfigurationSnapshot
    {
        try Self.privacyConfigurationSnapshot(try database())
    }

    /// Rust owns both the editor and its network-operation receipt. Hold the
    /// existing account write permit until that SQLite transaction has committed.
    public func performServerPostJournal(accountID: AccountID, command: Data) throws -> Data {
        try performFeedJournal(.post, accountID: accountID, command: command)
    }

    /// The forward journal uses the same account permit and protected directory as post drafts.
    public func performServerForwardJournal(accountID: AccountID, command: Data) throws -> Data {
        try performFeedJournal(.forward, accountID: accountID, command: command)
    }

    private func performFeedJournal(_ kind: ServerFeedJournalStorage.Kind, accountID: AccountID,
                                    command: Data) throws -> Data {
        guard UUID(uuidString: accountID.rawValue)?.uuidString.lowercased() == accountID.rawValue
        else { throw DatabaseError.decode }
        let result: Data? = try withFeedAccountPermit(accountID, denied: nil) {
            try ServerFeedJournalStorage.perform(kind, in: ordinaryAttachmentRoot, accountID: accountID, command: command)
        }
        guard let result else { throw NexusError.cancelled }
        return result
    }

    func withFeedAccountPermit<Result>(_ accountID: AccountID, denied: @autoclosure () -> Result,
                                       _ operation: () throws -> Result) rethrows -> Result {
        try Self.accountWriteTombstones.withPermittedFeedAccount(accountID, scope: tombstoneScope, denied: denied, operation)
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

    public func appNavigationRestoration(
        accountID: AccountID
    ) throws -> DurableAppNavigationRestorationRecord? {
        guard Self.isValidAppNavigationRestorationAccount(accountID) else {
            throw DatabaseError.decode
        }
        return try withAccountWritePermit(accountID, denied: nil) {
            do {
                return try appNavigationRestorationRow(accountID: accountID)
            } catch DatabaseError.decode {
                // Structural corruption is quarantined atomically under the
                // same exact-account permit as the read. A logout/deletion
                // gate returns before this block, so cleanup cannot bypass it.
                try execute(
                    "DELETE FROM app_navigation_restoration WHERE account_id = ?",
                    bindings: [.text(accountID.rawValue)]
                )
                return nil
            }
        }
    }

    @discardableResult
    public func replaceAppNavigationRestoration(
        _ record: DurableAppNavigationRestorationRecord
    ) throws -> Bool {
        guard Self.isValidAppNavigationRestorationAccount(record.accountID),
              record.schemaVersion
                == Self.appNavigationRestorationSchemaVersion,
              (1...Self.maximumAppNavigationRestorationTimestampMilliseconds)
                .contains(record.savedAtMilliseconds),
              (1...Self.maximumAppNavigationRestorationPayloadBytes)
                .contains(record.payload.count)
        else { throw DatabaseError.decode }

        return try withAccountWritePermit(record.accountID, denied: false) {
            try execute(
                """
                INSERT INTO app_navigation_restoration(
                    account_id, schema_version, saved_at_ms, payload
                ) VALUES(?, ?, ?, ?)
                ON CONFLICT(account_id) DO UPDATE SET
                    schema_version = excluded.schema_version,
                    saved_at_ms = excluded.saved_at_ms,
                    payload = excluded.payload
                WHERE excluded.saved_at_ms
                        > app_navigation_restoration.saved_at_ms
                   OR (
                        excluded.saved_at_ms
                            = app_navigation_restoration.saved_at_ms
                        AND excluded.payload
                            = app_navigation_restoration.payload
                   )
                """,
                bindings: [
                    .text(record.accountID.rawValue),
                    .integer(record.schemaVersion),
                    .integer(record.savedAtMilliseconds),
                    .blob(record.payload),
                ]
            )
            return sqlite3_changes(try database()) > 0
        }
    }

    @discardableResult
    public func removeAppNavigationRestoration(
        matching record: DurableAppNavigationRestorationRecord
    ) throws -> Bool {
        guard Self.isValidAppNavigationRestorationAccount(record.accountID),
              record.schemaVersion
                == Self.appNavigationRestorationSchemaVersion,
              (1...Self.maximumAppNavigationRestorationTimestampMilliseconds)
                .contains(record.savedAtMilliseconds),
              (1...Self.maximumAppNavigationRestorationPayloadBytes)
                .contains(record.payload.count)
        else { throw DatabaseError.decode }
        return try withAccountWritePermit(record.accountID, denied: false) {
            try execute(
                """
                DELETE FROM app_navigation_restoration
                WHERE account_id = ?
                  AND schema_version = ?
                  AND saved_at_ms = ?
                  AND payload = ?
                """,
                bindings: [
                    .text(record.accountID.rawValue),
                    .integer(record.schemaVersion),
                    .integer(record.savedAtMilliseconds),
                    .blob(record.payload),
                ]
            )
            return sqlite3_changes(try database()) > 0
        }
    }

    private func appNavigationRestorationRow(
        accountID: AccountID
    ) throws -> DurableAppNavigationRestorationRecord? {
        let db = try database()
        let sql = """
            SELECT schema_version, saved_at_ms, payload
            FROM app_navigation_restoration
            WHERE account_id = ?
            LIMIT 1
            """
        var statement: OpaquePointer?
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
        guard step == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER,
              sqlite3_column_type(statement, 1) == SQLITE_INTEGER,
              sqlite3_column_type(statement, 2) == SQLITE_BLOB
        else { throw DatabaseError.decode }
        let schemaVersion = sqlite3_column_int64(statement, 0)
        let savedAtMilliseconds = sqlite3_column_int64(statement, 1)
        let payloadCount = Int(sqlite3_column_bytes(statement, 2))
        guard schemaVersion == Self.appNavigationRestorationSchemaVersion,
              (1...Self.maximumAppNavigationRestorationTimestampMilliseconds)
                .contains(savedAtMilliseconds),
              (1...Self.maximumAppNavigationRestorationPayloadBytes)
                .contains(payloadCount),
              let payloadBytes = sqlite3_column_blob(statement, 2)
        else { throw DatabaseError.decode }
        return DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: schemaVersion,
            savedAtMilliseconds: savedAtMilliseconds,
            payload: Data(bytes: payloadBytes, count: payloadCount)
        )
    }

    private static func isValidAppNavigationRestorationAccount(
        _ accountID: AccountID
    ) -> Bool {
        NexusAccountIdentifierPolicy.isValid(accountID.rawValue)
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
        try withAccountWritePermit(accountID, denied: ()) {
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
                // Processed realtime receipts and their cumulative cursor form
                // one consistency boundary. Keeping the cursor after deleting
                // every receipt could make a replayed older event look corrupt
                // instead of duplicate and permanently stall ACK progression.
                try execute(
                    "DELETE FROM realtime_state WHERE account_id = ?",
                    bindings: binding
                )
            }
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
        try withAccountWritePermit(accountID, denied: ()) {
            let binding: [DatabaseValue] = [.text(accountID.rawValue)]
            try transaction {
                // The retained chat is an authorization/safety input to GIF
                // sync, not merely presentation cache. Clearing chats
                // invalidates it and every chat-bound conditional base.
                try execute(
                    "DELETE FROM special_media_snapshots WHERE account_id = ?",
                    bindings: binding
                )
                try execute(
                    "DELETE FROM special_media_contexts WHERE account_id = ?",
                    bindings: binding
                )
                try execute(
                    "DELETE FROM chats WHERE account_id = ?",
                    bindings: binding
                )
            }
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
        try withAccountWritePermit(accountID, denied: ()) {
            try clearComposerMediaDraftRow(accountID: accountID, chatID: chatID, matchingID: nil)
            try transaction {
                try execute(
                    "DELETE FROM chats WHERE account_id = ? AND chat_id = ?",
                    bindings: [
                        .text(accountID.rawValue),
                        .text(chatID.rawValue),
                    ]
                )
                // ON DELETE CASCADE removes both account-level library
                // snapshots if this was the retained authorization context.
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
                for message in permittedMessages {
                    try upsertMessage(message)
                }
            }
        }
    }

    public func sentDraftRevision(accountID: AccountID, chatID: ChatID, text: String) throws -> Int64? {
        try optionalInteger(
            "SELECT revision FROM drafts WHERE account_id=? AND chat_id=? AND body=?",
            bindings: [.text(accountID.rawValue), .text(chatID.rawValue), .text(text)])
    }

    /// Commits the optimistic row and its never-dispatched Rust reservation
    /// together. A concurrent edit cannot be cleared by this enqueue.
    public func enqueueRESTText(_ message: Message, sentDraft: String, draftRevision: Int64?) throws {
        _ = try restTextTransaction(message) { identity in
            guard
                try self.integer(
                    "SELECT COUNT(*) FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                    bindings: identity) == 0
            else { throw NexusError.conflict(code: "client_id_in_use") }
            try self.upsertMessage(message)
            let claim = try self.restTextDecision(
                message, identity: identity, action: ["kind": "stage", "token": UUID().uuidString])
            if let draftRevision {
                try self.execute(
                    "DELETE FROM drafts WHERE account_id=? AND chat_id=? AND body=? AND revision=?",
                    bindings: [
                        .text(message.accountID.rawValue), .text(message.chatID.rawValue), .text(sentDraft),
                        .integer(draftRevision),
                    ])
            }
            return claim
        }
    }

    public func inspectRESTText(_ message: Message) throws -> RESTTextDispatchTicket {
        try restTextTransaction(message) { identity in
            guard
                let data = try self.blobs(
                    "SELECT payload FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                    bindings: identity
                ).first
            else { throw NexusError.cancelled }
            let saved = try self.decode(Message.self, from: data)
            guard saved.isOutgoing, saved.senderID == message.senderID,
                saved.clientMessageID == message.clientMessageID, saved.chatID == message.chatID,
                saved.accountID == message.accountID
            else { throw NexusError.storage }
            // An existing server projection also fences older pending work,
            // even if it arrived via realtime before this particular callback.
            if saved.messageID != nil { return RESTTextDispatchTicket(token: "", accepted: saved) }
            guard
                saved.deliveryState == .queued || saved.deliveryState == .submitting
                    || saved.deliveryState == .failed,
                case let .text(savedText) = saved.content, case let .text(text) = message.content,
                savedText.utf8.elementsEqual(text.utf8), saved.replyToMessageID == message.replyToMessageID
            else { throw NexusError.storage }
            let decision = try self.restTextDecision(
                message, identity: identity, action: ["kind": "inspect", "token": UUID().uuidString])
            guard decision.server == nil else { throw NexusError.storage }
            return RESTTextDispatchTicket(token: decision.token, accepted: nil)
        }
    }

    public func claimRESTText(_ message: Message, token: String) throws -> Bool {
        try restTextTransaction(message) { identity in
            guard
                try self.text(
                    "SELECT server_id FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                    bindings: identity) == nil
            else { return false }
            return try self.restTextDecision(
                message, identity: identity, action: ["kind": "claim", "token": token]
            ).post
        }
    }

    public func confirmRESTText(_ message: Message, receipt: Message, token: String) throws -> Message {
        try restTextTransaction(message) { identity in
            guard let id = receipt.messageID, receipt.isOutgoing, receipt.accountID == message.accountID,
                receipt.chatID == message.chatID, receipt.senderID == message.senderID,
                receipt.clientMessageID == message.clientMessageID
            else { throw NexusError.decoding }
            let current = try self.blobs(
                "SELECT payload FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                bindings: identity
            ).first
            guard let current else { throw NexusError.cancelled }
            let saved = try self.decode(Message.self, from: current)
            if let existing = saved.messageID, existing != id { throw NexusError.decoding }
            let decision = try self.restTextDecision(
                message, identity: identity,
                action: ["kind": "confirm", "token": token, "server": id.rawValue])
            guard decision.server == id.rawValue else { throw NexusError.storage }
            if saved.messageID == id, saved.version >= receipt.version { return saved }
            guard receipt.version >= saved.version else { throw NexusError.conflict(code: "superseded_message") }
            try self.upsertMessage(receipt)
            return receipt
        }
    }

    public func releaseRefusedRESTPost(_ message: Message, token: String, status: Int) throws {
        _ = try restTextTransaction(message) { identity in
            try self.restTextDecision(
                message, identity: identity,
                action: [
                    "kind": "http_refused", "token": token,
                    "status": String(status), "next_token": UUID().uuidString,
                ])
        }
    }

    public func rejectRESTText(_ message: Message, token: String) throws -> Message {
        try restTextTransaction(message) { identity in
            guard
                let data = try self.blobs(
                    "SELECT payload FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                    bindings: identity
                ).first
            else { throw NexusError.cancelled }
            var saved = try self.decode(Message.self, from: data)
            if saved.messageID != nil { return saved }
            let current = try self.restTextDecision(
                message, identity: identity, action: ["kind": "check", "token": token])
            guard current.token == token && current.server == nil else { throw NexusError.cancelled }
            saved.deliveryState = .failed
            try self.upsertMessage(saved)
            return saved
        }
    }

    private func restTextTransaction<T>(_ message: Message, _ body: ([DatabaseValue]) throws -> T) throws -> T {
        try Task.checkCancellation()
        let result: T? = try withAccountWritePermit(message.accountID, denied: nil) {
            try transaction {
                try body([
                    .text(message.accountID.rawValue), .text(message.chatID.rawValue),
                    .text(message.clientMessageID.rawValue),
                ])
            }
        }
        guard let result else { throw NexusError.cancelled }
        return result
    }

    private func restTextDecision(_ message: Message, identity: [DatabaseValue], action: [String: String]) throws
        -> RESTTextDispatch.Decision
    {
        let whereID = " WHERE account_id=? AND chat_id=? AND client_id=?"
        let previous = try text("SELECT rest_text_dispatch FROM messages" + whereID, bindings: identity)
        let result = try RESTTextDispatch.transition(message, previous: previous, action: action)
        if previous != result.state {
            try execute(
                "UPDATE messages SET rest_text_dispatch=?" + whereID, bindings: [.text(result.state)] + identity)
            guard sqlite3_changes(try database()) == 1 else { throw NexusError.cancelled }
        }
        return result
    }

    private func upsertMessage(_ incoming: Message, requireAppliedVersion: Bool = false) throws {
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
        if let currentPayload, let current = try? decode(Message.self, from: currentPayload) {
            if message.isOutgoing, current.isOutgoing, current.messageID != nil, message.messageID == nil,
               case .text = message.content,
               [.queued, .submitting, .failed, .preparing].contains(message.deliveryState) {
                // A delayed queue/bootstrap write cannot regress a server-confirmed row.
                return
            }
            if message.version >= current.version {
                message = message.preservingNewerMediaDocuments(from: current)
            }
        }
        let payload = try encode(message)
        try execute(
            """
            INSERT INTO messages(
                account_id, chat_id, stable_id, server_id, client_id,
                sequence, created_at, version, tombstone, payload,
                outbox_pending
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(account_id, chat_id, stable_id) DO UPDATE SET
                server_id = COALESCE(excluded.server_id, messages.server_id),
                sequence = COALESCE(excluded.sequence, messages.sequence),
                created_at = excluded.created_at,
                version = excluded.version,
                tombstone = excluded.tombstone,
                payload = excluded.payload,
                outbox_pending = excluded.outbox_pending
            WHERE excluded.version >= messages.version
            """,
            bindings: [
                .text(message.accountID.rawValue),
                .text(message.chatID.rawValue),
                .text(stableID),
                message.messageID.map { .text($0.rawValue) } ?? .null,
                .text(message.clientMessageID.rawValue),
                message.sequence.map(DatabaseValue.integer) ?? .null,
                .double(message.createdAt.timeIntervalSince1970),
                .integer(message.version),
                .integer(message.deliveryState == .deleted ? 1 : 0),
                .blob(payload),
                .integer(Self.isPendingOutboxMessage(message) ? 1 : 0),
            ]
        )
        // A newer sync row can win between receipt validation and finalization.
        // Leave the staged source in place until that winning row is verified.
        if requireAppliedVersion, sqlite3_changes(try database()) != 1 {
            throw NexusError.decoding
        }
        if !Self.isPendingOutboxMessage(message) {
            try clearCompletedOutboxRetry(
                accountID: message.accountID,
                chatID: message.chatID,
                clientMessageID: message.clientMessageID
            )
        }
    }

    private static func isPendingOutboxMessage(_ message: Message) -> Bool {
        message.isOutgoing
            && (message.deliveryState == .queued
                || message.deliveryState == .submitting)
    }

    // Shared with plan/benchmark tests so they exercise the production SQL.
    static func messagePageSQL(hasCursor: Bool) -> String {
        let cursorClause = hasCursor
            ? "AND COALESCE(sequence, 9223372036854775807) < ?" : ""
        return """
            SELECT payload FROM messages
            WHERE account_id = ? AND chat_id = ? \(cursorClause)
            ORDER BY COALESCE(sequence, 9223372036854775807) DESC,
                     created_at DESC, stable_id DESC
            LIMIT ?
            """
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
        if let beforeSequence {
            bindings.append(.integer(beforeSequence))
        }
        bindings.append(.integer(Int64(max(1, min(limit, 500)))))
        let rows = try blobs(
            Self.messagePageSQL(hasCursor: beforeSequence != nil),
            bindings: bindings
        )
        return try rows.reversed().map { try decode(Message.self, from: $0) }
    }

    static func cachedHistoryPageSQL(hasCursor: Bool) -> String {
        let sequence = "COALESCE(sequence, 9223372036854775807)"
        let scope = "WHERE account_id=?1 AND chat_id=?2"
        let order = "ORDER BY sort_sequence DESC, created_at DESC, stable_id COLLATE BINARY DESC"
        guard hasCursor else {
            return "SELECT sequence, created_at, stable_id, payload, \(sequence) AS sort_sequence FROM messages \(scope) \(order) LIMIT ?3"
        }
        let rows = "SELECT sequence, created_at, stable_id, \(sequence) AS sort_sequence FROM messages INDEXED BY messages_history_page \(scope)"
        // SQLite does not seek all the way into a row-value comparison on an
        // expression index. Split the strictly older tuple into disjoint seeks.
        let sameDate = "\(rows) AND \(sequence)=?3 AND created_at=?4 AND stable_id COLLATE BINARY<?5 ORDER BY stable_id COLLATE BINARY DESC LIMIT ?6"
        let olderDate = "\(rows) AND \(sequence)=?3 AND created_at<?4 ORDER BY created_at DESC, stable_id COLLATE BINARY DESC LIMIT ?6"
        let olderSequence = "\(rows) AND \(sequence)<?3 \(order) LIMIT ?6"
        return """
            WITH older AS MATERIALIZED (
                SELECT * FROM (SELECT * FROM (\(sameDate))
                               UNION ALL SELECT * FROM (\(olderDate))
                               UNION ALL SELECT * FROM (\(olderSequence)))
                \(order) LIMIT ?6
            )
            SELECT sequence, created_at, stable_id,
                   (SELECT payload FROM messages WHERE account_id=?1 AND chat_id=?2 AND stable_id=older.stable_id)
            FROM older \(order)
            """
    }

    public func cachedHistoryPage(accountID: AccountID, chatID: ChatID, before: CachedMessageHistoryCursor?, limit: Int) throws -> CachedMessageHistoryPage {
        let result: CachedMessageHistoryPage? = try withAccountWritePermit(accountID, denied: nil) {
            let pageSize = max(1, min(500, limit))
            let sql = Self.cachedHistoryPageSQL(hasCursor: before != nil)
            var bindings: [DatabaseValue] = [.text(accountID.rawValue), .text(chatID.rawValue)]
            if let before {
                guard before.accountID.rawValue.utf8.elementsEqual(accountID.rawValue.utf8),
                      before.chatID.rawValue.utf8.elementsEqual(chatID.rawValue.utf8),
                      before.createdAt.isFinite
                else { throw DatabaseError.decode }
                bindings += [.integer(before.sequenceSort), .double(before.createdAt), .text(before.stableID)]
            }
            bindings.append(.integer(Int64(pageSize + 1)))
            return try withBoundStatement(sql, bindings: bindings) { statement in
                var keys: [CachedMessageHistoryCursor] = []
                var messages: [Message] = []
                while true {
                    let step = sqlite3_step(statement)
                    if step == SQLITE_DONE { break }
                    guard step == SQLITE_ROW else {
                        throw DatabaseError.execute(code: step, message: String(cString: sqlite3_errmsg(sqlite3_db_handle(statement))), sql: sql)
                    }
                    let sequenceType = sqlite3_column_type(statement, 0)
                    guard sequenceType == SQLITE_INTEGER || sequenceType == SQLITE_NULL,
                          sqlite3_column_type(statement, 1) == SQLITE_FLOAT,
                          sqlite3_column_type(statement, 2) == SQLITE_TEXT,
                          let stableID = sqliteText(statement, column: 2),
                          stableID.utf8.count == sqlite3_column_bytes(statement, 2)
                    else { throw DatabaseError.decode }
                    let sequence = sequenceType == SQLITE_NULL ? nil : sqlite3_column_int64(statement, 0)
                    let createdAt = sqlite3_column_double(statement, 1)
                    keys.append(.init(accountID: accountID, chatID: chatID, sequence: sequence, createdAt: createdAt, stableID: stableID))
                    if keys.count <= pageSize {
                        guard let payload = sqliteBlob(statement, column: 3) else { throw DatabaseError.decode }
                        var message = try decode(Message.self, from: payload)
                        guard message.accountID.rawValue.utf8.elementsEqual(accountID.rawValue.utf8),
                              message.chatID.rawValue.utf8.elementsEqual(chatID.rawValue.utf8),
                              message.clientMessageID.rawValue.utf8.elementsEqual(stableID.utf8)
                        else { throw DatabaseError.decode }
                        // ISO-8601 payload dates lose fractions. Keep the indexed time
                        // when repository recovery persists an interrupted local send.
                        message.createdAt = Date(timeIntervalSince1970: createdAt)
                        messages.append(message)
                    }
                }
                let decision = try RustMessageHistoryPage.select(accountID: accountID, chatID: chatID, before: before, rows: keys, limit: pageSize)
                guard messages.count == decision.count else { throw DatabaseError.decode }
                return CachedMessageHistoryPage(messages: Array(messages.reversed()), next: decision.next)
            }
        }
        guard let result else { throw NexusError.cancelled }
        return result
    }

    public func cachedMessageWindow(accountID: AccountID, chatID: ChatID, messageID: MessageID, before: Int, after: Int) throws -> CachedMessageWindow? {
        try withAccountWritePermit(accountID, denied: nil) {
            let base: [DatabaseValue] = [.text(accountID.rawValue), .text(chatID.rawValue)]
            guard let payload = try blobs("SELECT payload FROM messages WHERE account_id = ? AND chat_id = ? AND server_id = ? AND tombstone = 0 LIMIT 1", bindings: base + [.text(messageID.rawValue)]).first else { return nil }
            let target = try decode(Message.self, from: payload)
            guard target.accountID == accountID, target.chatID == chatID,
                  target.messageID == messageID, target.deliveryState != .deleted else { throw DatabaseError.decode }
            let before = max(0, min(100, before))
            let after = max(0, min(100, after))
            let anchor: [DatabaseValue] = [.integer(target.sequence ?? Int64.max), .double(target.createdAt.timeIntervalSince1970), .text(target.clientMessageID.rawValue)]
            let older = try cachedMessageWindowSide(bindings: base + anchor, newer: false, count: before)
            let newer = try cachedMessageWindowSide(bindings: base + anchor, newer: true, count: after)
            let messages = Array(older.prefix(before).reversed()) + [target] + Array(newer.prefix(after))
            guard messages.allSatisfy({ $0.accountID == accountID && $0.chatID == chatID && $0.deliveryState != .deleted }) else { throw DatabaseError.decode }
            return .init(messages: messages, hasOlder: older.count > before, hasNewer: newer.count > after)
        }
    }

    private func cachedMessageWindowSide(bindings: [DatabaseValue], newer: Bool, count: Int) throws -> [Message] {
        let relation = newer ? ">" : "<"
        let order = newer ? "ASC" : "DESC"
        return try blobs("""
            SELECT payload FROM messages
            WHERE account_id = ? AND chat_id = ? AND tombstone = 0 AND server_id IS NOT NULL
              AND (COALESCE(sequence, 9223372036854775807), created_at, stable_id) \(relation) (?, ?, ?)
            ORDER BY COALESCE(sequence, 9223372036854775807) \(order), created_at \(order), stable_id \(order)
            LIMIT ?
            """, bindings: bindings + [.integer(Int64(count + 1))]).map { try decode(Message.self, from: $0) }
    }

    static let pendingOutboxSQL = """
        SELECT m.payload FROM messages m
        LEFT JOIN message_outbox_retries r
          ON r.account_id = m.account_id AND r.chat_id = m.chat_id
         AND r.client_id = m.client_id
        WHERE m.account_id = ? AND m.chat_id = ? AND m.outbox_pending = 1
          AND (r.next_attempt_at IS NULL OR r.next_attempt_at <= ?)
        ORDER BY m.created_at, m.client_id
        LIMIT ?
        """

    public func pendingOutboxMessages(
        accountID: AccountID,
        chatID: ChatID,
        dueAt: Date,
        limit: Int
    ) throws -> [Message] {
        try withAccountWritePermit(accountID, denied: []) {
            try blobs(
                Self.pendingOutboxSQL,
                bindings: [
                    .text(accountID.rawValue), .text(chatID.rawValue),
                    .double(dueAt.timeIntervalSince1970),
                    .integer(Int64(max(1, min(limit, 500)))),
                ]
            ).map { try decode(Message.self, from: $0) }
        }
    }

    public func pendingOutboxChatIDs(accountID: AccountID) throws -> [ChatID] {
        try withAccountWritePermit(accountID, denied: []) {
            try strings(
                """
                SELECT DISTINCT chat_id FROM messages
                WHERE account_id = ? AND outbox_pending = 1
                ORDER BY chat_id
                """,
                bindings: [.text(accountID.rawValue)]
            ).map { ChatID($0) }
        }
    }

    public func nextOutboxRetryAt(
        accountID: AccountID,
        chatID: ChatID
    ) throws -> Date? {
        try outboxRetryDeadline(accountID: accountID, chatID: chatID, latest: false)
    }

    public func outboxCooldownUntil(
        accountID: AccountID,
        chatID: ChatID
    ) throws -> Date? {
        try outboxRetryDeadline(accountID: accountID, chatID: chatID, latest: true)
    }

    private func outboxRetryDeadline(
        accountID: AccountID,
        chatID: ChatID,
        latest: Bool
    ) throws -> Date? {
        let aggregate = latest ? "MAX" : "MIN"
        return try withAccountWritePermit(accountID, denied: nil) {
            try scalar(
                """
                SELECT \(aggregate)(r.next_attempt_at) FROM message_outbox_retries r
                JOIN messages m
                  ON m.account_id = r.account_id AND m.chat_id = r.chat_id
                 AND m.client_id = r.client_id
                WHERE m.account_id = ? AND m.chat_id = ?
                  AND m.outbox_pending = 1
                """,
                bindings: [.text(accountID.rawValue), .text(chatID.rawValue)]
            ) { statement in
                sqlite3_column_type(statement, 0) == SQLITE_NULL ? nil
                    : Date(timeIntervalSince1970: sqlite3_column_double(statement, 0))
            }
        }
    }

    public func outboxRetryState(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID
    ) throws -> MessageOutboxRetryState? {
        try withAccountWritePermit(accountID, denied: nil) {
            try scalar(
                """
                SELECT attempt_count, next_attempt_at
                FROM message_outbox_retries
                WHERE account_id = ? AND chat_id = ? AND client_id = ?
                """,
                bindings: [
                    .text(accountID.rawValue), .text(chatID.rawValue),
                    .text(clientMessageID.rawValue),
                ]
            ) { statement in
                MessageOutboxRetryState(
                    accountID: accountID,
                    chatID: chatID,
                    clientMessageID: clientMessageID,
                    attemptCount: Int(sqlite3_column_int64(statement, 0)),
                    nextAttemptAt: Date(
                        timeIntervalSince1970: sqlite3_column_double(statement, 1)
                    )
                )
            }
        }
    }

    public func saveOutboxRetryState(_ state: MessageOutboxRetryState) throws {
        guard state.attemptCount >= 0,
              state.nextAttemptAt.timeIntervalSince1970.isFinite
        else { throw DatabaseError.decode }
        try withAccountWritePermit(state.accountID, denied: ()) {
            try execute(
                """
                INSERT INTO message_outbox_retries(
                    account_id, chat_id, client_id, attempt_count, next_attempt_at
                )
                SELECT account_id, chat_id, client_id, ?, ? FROM messages
                WHERE account_id = ? AND chat_id = ? AND client_id = ?
                  AND outbox_pending = 1
                ON CONFLICT(account_id, chat_id, client_id) DO UPDATE SET
                    attempt_count = excluded.attempt_count,
                    next_attempt_at = excluded.next_attempt_at
                """,
                bindings: [
                    .integer(Int64(state.attemptCount)),
                    .double(state.nextAttemptAt.timeIntervalSince1970),
                    .text(state.accountID.rawValue), .text(state.chatID.rawValue),
                    .text(state.clientMessageID.rawValue),
                ]
            )
        }
    }

    public func clearOutboxRetryState(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            try execute(
                """
                DELETE FROM message_outbox_retries
                WHERE account_id = ? AND chat_id = ? AND client_id = ?
                """,
                bindings: [
                    .text(accountID.rawValue), .text(chatID.rawValue),
                    .text(clientMessageID.rawValue),
                ]
            )
        }
    }

    private func clearCompletedOutboxRetry(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID
    ) throws {
        // Inspect the committed projection: a stale upsert must not clear a
        // newer pending row's backoff. Message deletion is covered by its FK.
        try execute(
            """
            DELETE FROM message_outbox_retries
            WHERE account_id = ? AND chat_id = ? AND client_id = ?
              AND EXISTS (
                  SELECT 1 FROM messages m
                  WHERE m.account_id = message_outbox_retries.account_id
                    AND m.chat_id = message_outbox_retries.chat_id
                    AND m.client_id = message_outbox_retries.client_id
                    AND m.outbox_pending = 0
              )
            """,
            bindings: [
                .text(accountID.rawValue), .text(chatID.rawValue),
                .text(clientMessageID.rawValue),
            ]
        )
    }

    public func composerMediaDraft(accountID: AccountID, chatID: ChatID) throws -> ComposerMediaDraftRecord? {
        try withAccountWritePermit(accountID, denied: nil) {
            try composerMediaDraftRow(accountID: accountID, chatID: chatID, requireFiles: true)
        }
    }

    public func saveComposerMediaDraft(
        accountID: AccountID, chatID: ChatID, id: UUID,
        sources: [ComposerMediaDraftFile], payload: Data
    ) throws -> ComposerMediaDraftRecord {
        guard isSafeSpecialMediaIdentifier(accountID.rawValue),
              isSafeSpecialMediaIdentifier(chatID.rawValue),
              (1...10).contains(sources.count),
              Set(sources.map { $0.fileURL.standardizedFileURL }).count == sources.count,
              sources.allSatisfy({ $0.byteCount > 0 && $0.byteCount <= Self.maximumOrdinaryAttachmentBytes }),
              !payload.isEmpty, payload.count <= Self.maximumOrdinaryAttachmentPayloadBytes
        else { throw DatabaseError.decode }
        try Task.checkCancellation()
        let saved = try withAccountWritePermit(accountID, denied: Optional<ComposerMediaDraftRecord>.none) {
            let old = try composerMediaDraftRow(accountID: accountID, chatID: chatID, requireFiles: false)
            let quotaBindings: [DatabaseValue] = [.text(accountID.rawValue), .text(chatID.rawValue)]
            let quotaSQL = """
                SELECT byte_count FROM composer_media_draft_files WHERE account_id = ? AND chat_id <> ?
                """
            let count = try integer("SELECT COUNT(*) FROM (\(quotaSQL))", bindings: quotaBindings)
            let bytes = try integer("SELECT COALESCE(SUM(byte_count), 0) FROM (\(quotaSQL))", bindings: quotaBindings)
            let incomingBytes = sources.reduce(Int64(0)) { $0 + $1.byteCount }
            guard count + Int64(sources.count) <= Self.maximumPendingOrdinaryAttachmentCount,
                  bytes <= Self.maximumPendingOrdinaryAttachmentBytes - incomingBytes else {
                throw NexusError.invalidInput(field: "attachment", message: "Слишком много сохранённых файлов. Удалите ненужные черновики или завершите отправку")
            }
            let directory = try prepareOrdinaryAttachmentAccountDirectory(accountID: accountID)
            var staged: [ComposerMediaDraftFile] = []
            var newlyCopied: [URL] = []
            do {
                for source in sources {
                    try Task.checkCancellation()
                    let sourceURL = source.fileURL.standardizedFileURL
                    if let reusable = old?.files.first(where: { $0.fileURL == sourceURL && $0.byteCount == source.byteCount }) {
                        try Self.requireComposerDraftFile(reusable)
                        staged.append(reusable)
                    } else {
                        // Never import another account/chat's durable file as a
                        // caller-controlled path. Existing own draft is the only
                        // allowed in-place source; temporary user input is copied.
                        guard !sourceURL.resolvingSymlinksInPath().pathComponents.starts(
                            with: ordinaryAttachmentRoot.resolvingSymlinksInPath().pathComponents
                        ) else { throw NexusError.forbidden }
                        let suffix = sourceURL.pathExtension.lowercased()
                        let safeSuffix = !suffix.isEmpty && suffix.utf8.count <= 12
                            && suffix.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
                        let name = "attachment-\(UUID().uuidString.lowercased())" + (safeSuffix ? "." + suffix : "")
                        let target = directory.appendingPathComponent(name)
                        try Self.copyOrdinaryAttachment(from: sourceURL, to: target, expectedByteCount: source.byteCount)
                        newlyCopied.append(target)
                        staged.append(.init(fileURL: target, byteCount: source.byteCount))
                    }
                }
                try Task.checkCancellation()
                try transaction {
                    let binding: [DatabaseValue] = [.text(accountID.rawValue), .text(chatID.rawValue)]
                    try execute("DELETE FROM composer_media_drafts WHERE account_id = ? AND chat_id = ?", bindings: binding)
                    try execute("""
                        INSERT INTO composer_media_drafts(account_id, chat_id, draft_id, payload, updated_at)
                        VALUES(?, ?, ?, ?, ?)
                        """, bindings: binding + [.text(id.uuidString), .blob(payload), .double(Date().timeIntervalSince1970)])
                    for (slot, file) in staged.enumerated() {
                        try execute("""
                            INSERT INTO composer_media_draft_files(account_id, chat_id, slot, staged_name, byte_count)
                            VALUES(?, ?, ?, ?, ?)
                            """, bindings: binding + [.integer(Int64(slot)), .text(file.fileURL.lastPathComponent), .integer(file.byteCount)])
                    }
                }
            } catch {
                for file in newlyCopied {
                    Self.discardOwnedAttachmentFile(file, accountDirectory: directory, root: ordinaryAttachmentRoot)
                }
                throw error
            }
            let retained = Set(staged.map(\.fileURL))
            for file in old?.files ?? [] where !retained.contains(file.fileURL) {
                Self.discardOwnedAttachmentFile(file.fileURL, accountDirectory: directory, root: ordinaryAttachmentRoot)
            }
            return ComposerMediaDraftRecord(accountID: accountID, chatID: chatID, id: id, files: staged, payload: payload)
        }
        guard let saved else { throw NexusError.forbidden }
        return saved
    }

    public func clearComposerMediaDraft(accountID: AccountID, chatID: ChatID, matchingID: UUID?) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            try clearComposerMediaDraftRow(accountID: accountID, chatID: chatID, matchingID: matchingID)
        }
    }

    private func clearComposerMediaDraftRow(accountID: AccountID, chatID: ChatID, matchingID: UUID?) throws {
        let old = try composerMediaDraftRow(accountID: accountID, chatID: chatID, requireFiles: false)
        guard let old, matchingID == nil || old.id == matchingID else { return }
        try execute("DELETE FROM composer_media_drafts WHERE account_id = ? AND chat_id = ?", bindings: [.text(accountID.rawValue), .text(chatID.rawValue)])
        for file in old.files {
            Self.discardOwnedAttachmentFile(file.fileURL, accountDirectory: file.fileURL.deletingLastPathComponent(), root: ordinaryAttachmentRoot)
        }
    }

    private func composerMediaDraftRow(accountID: AccountID, chatID: ChatID, requireFiles: Bool) throws -> ComposerMediaDraftRecord? {
        guard let directory = try ordinaryAttachmentAccountDirectoryCandidate(accountID: accountID) else { return nil }
        if requireFiles {
            _ = try Self.requireOwnedAttachmentAccountDirectory(directory, root: ordinaryAttachmentRoot, create: false)
        }
        let db = try database()
        let sql = """
            SELECT d.draft_id, d.payload, f.slot, f.staged_name, f.byte_count
            FROM composer_media_drafts d JOIN composer_media_draft_files f
              ON f.account_id = d.account_id AND f.chat_id = d.chat_id
            WHERE d.account_id = ? AND d.chat_id = ? ORDER BY f.slot
            """
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(code: status, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        try bind([.text(accountID.rawValue), .text(chatID.rawValue)], to: statement)
        var files: [ComposerMediaDraftFile] = []
        var slots: [Int] = []
        var id: UUID?
        var payload: Data?
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, files.count < 10,
                  let rawID = sqliteText(statement, column: 0), let decodedID = UUID(uuidString: rawID),
                  let data = sqliteBlob(statement, column: 1), !data.isEmpty,
                  data.count <= Self.maximumOrdinaryAttachmentPayloadBytes,
                  let name = sqliteText(statement, column: 3), Self.isGeneratedAttachmentName(name)
            else { throw DatabaseError.decode }
            let slot = sqlite3_column_int64(statement, 2)
            guard (0..<10).contains(slot), slots.last.map({ Int64($0) < slot }) ?? true else { throw DatabaseError.decode }
            let count = sqlite3_column_int64(statement, 4)
            guard count > 0, count <= Self.maximumOrdinaryAttachmentBytes else { throw DatabaseError.decode }
            let file = ComposerMediaDraftFile(fileURL: directory.appendingPathComponent(name).standardizedFileURL, byteCount: count)
            if requireFiles { try Self.requireComposerDraftFile(file) }
            id = decodedID
            payload = data
            files.append(file)
            slots.append(Int(slot))
        }
        guard let id, let payload, !files.isEmpty else { return nil }
        return .init(accountID: accountID, chatID: chatID, id: id, files: files, payload: payload, fileSlots: slots)
    }

    private static func requireComposerDraftFile(_ file: ComposerMediaDraftFile) throws {
        let attributes = try file.fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              Int64(attributes.fileSize ?? 0) == file.byteCount else { throw DatabaseError.decode }
    }

    public func stageOrdinaryAttachment(
        sourceFileURL: URL,
        expectedByteCount: Int64,
        message: Message,
        payload: Data
    ) throws -> OrdinaryAttachmentOutboxRecord {
        guard !message.accountID.rawValue.isEmpty,
              message.accountID.rawValue.utf8.count <= 512,
              !message.chatID.rawValue.isEmpty,
              message.chatID.rawValue.utf8.count <= 512,
              !message.clientMessageID.rawValue.isEmpty,
              message.clientMessageID.rawValue.utf8.count <= 512,
              message.isOutgoing,
              message.messageID == nil,
              message.pendingSpecialMedia == nil,
              case .media = message.content,
              expectedByteCount > 0,
              expectedByteCount <= Self.maximumOrdinaryAttachmentBytes,
              !payload.isEmpty,
              payload.count <= Self.maximumOrdinaryAttachmentPayloadBytes
        else { throw DatabaseError.decode }

        let staged = try withAccountWritePermit(
            message.accountID,
            denied: Optional<OrdinaryAttachmentOutboxRecord>.none
        ) {
            let quotaBindings: [DatabaseValue] = [
                .text(message.accountID.rawValue),
            ]
            let pendingCount = try integer(
                """
                SELECT COUNT(*) FROM ordinary_attachment_outbox
                WHERE account_id = ?
                """,
                bindings: quotaBindings
            )
            let pendingBytes = try integer(
                """
                SELECT COALESCE(SUM(byte_count), 0)
                FROM ordinary_attachment_outbox WHERE account_id = ?
                """,
                bindings: quotaBindings
            )
            guard pendingCount < Self.maximumPendingOrdinaryAttachmentCount,
                  pendingBytes
                    <= Self.maximumPendingOrdinaryAttachmentBytes
                        - expectedByteCount
            else {
                throw NexusError.invalidInput(
                    field: "attachment",
                    message: "Слишком много файлов ожидают отправки. Дождитесь завершения текущих загрузок"
                )
            }
            let directory = try prepareOrdinaryAttachmentAccountDirectory(
                accountID: message.accountID
            )
            let stagedName = "attachment-\(UUID().uuidString.lowercased())"
            guard Self.isGeneratedAttachmentName(stagedName) else {
                throw DatabaseError.decode
            }
            let destination = directory.appendingPathComponent(stagedName)
                .standardizedFileURL
            try Self.copyOrdinaryAttachment(
                from: sourceFileURL,
                to: destination,
                expectedByteCount: expectedByteCount
            )
            // A pre-Send file becomes an outbox item in this transaction. A
            // process death after commit must never restore it as unsent too.
            let source = sourceFileURL.standardizedFileURL
            let composerBindings: [DatabaseValue] = [
                .text(message.accountID.rawValue), .text(message.chatID.rawValue),
                .text(source.lastPathComponent), .integer(expectedByteCount),
            ]
            let ownsComposerSource = source.deletingLastPathComponent() == directory.standardizedFileURL
            var consumedComposerSource = false
            do {
                let resource = try RESTAttachmentDispatch.resourceDigest(destination, count: expectedByteCount)
                let intent = RESTAttachmentDispatch.Intent(message, resource: resource, payload: payload)
                let initial = try RESTAttachmentDispatch.transition(intent, token: stagedName, previous: nil, action: .init("stage"))
                try transaction {
                    guard try integer("SELECT COUNT(*) FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                                      bindings: [.text(message.accountID.rawValue), .text(message.chatID.rawValue),
                                                 .text(message.clientMessageID.rawValue)]) == 0 else {
                        throw NexusError.conflict(code: "client_id_in_use")
                    }
                    try upsertMessage(message)
                    try execute(
                        """
                        INSERT INTO ordinary_attachment_outbox(
                            account_id, chat_id, client_id, staged_name,
                            byte_count, payload, created_at, rest_attachment_dispatch
                        ) VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                        bindings: [
                            .text(message.accountID.rawValue),
                            .text(message.chatID.rawValue),
                            .text(message.clientMessageID.rawValue),
                            .text(stagedName),
                            .integer(expectedByteCount),
                            .blob(payload),
                            .double(Date().timeIntervalSince1970),
                            .text(initial.state),
                        ]
                    )
                    if ownsComposerSource {
                        consumedComposerSource = try integer("""
                            SELECT COUNT(*) FROM composer_media_draft_files
                            WHERE account_id = ? AND chat_id = ? AND staged_name = ? AND byte_count = ?
                            """, bindings: composerBindings) == 1
                        try execute("""
                            DELETE FROM composer_media_draft_files
                            WHERE account_id = ? AND chat_id = ? AND staged_name = ? AND byte_count = ?
                            """, bindings: composerBindings)
                        try execute("""
                            DELETE FROM composer_media_drafts
                            WHERE account_id = ? AND chat_id = ?
                              AND NOT EXISTS (
                                SELECT 1 FROM composer_media_draft_files f
                                WHERE f.account_id = composer_media_drafts.account_id
                                  AND f.chat_id = composer_media_drafts.chat_id
                              )
                            """, bindings: [.text(message.accountID.rawValue), .text(message.chatID.rawValue)])
                    }
                }
            } catch {
                Self.discardOwnedAttachmentFile(
                    destination,
                    accountDirectory: directory,
                    root: ordinaryAttachmentRoot
                )
                throw error
            }
            // Only the exact composer file may be released. Other durable
            // sources can belong to already queued messages and remain owned.
            if consumedComposerSource {
                Self.discardOwnedAttachmentFile(source, accountDirectory: directory, root: ordinaryAttachmentRoot)
            }
            return OrdinaryAttachmentOutboxRecord(
                accountID: message.accountID,
                chatID: message.chatID,
                clientMessageID: message.clientMessageID,
                fileURL: destination,
                byteCount: expectedByteCount,
                payload: payload,
                persistedMessage: message
            )
        }
        guard let staged else { throw NexusError.forbidden }
        return staged
    }

    public func ordinaryAttachments(
        accountID: AccountID,
        chatID: ChatID
    ) throws -> [OrdinaryAttachmentOutboxRecord] {
        try ordinaryAttachmentRows(
            accountID: accountID,
            chatID: chatID,
            requireExistingDirectory: false
        )
    }

    /// Pins the original envelope, actual staged bytes and immutable row owner once per submission.
    public func restAttachmentDispatch(
        _ original: Message, record: OrdinaryAttachmentOutboxRecord? = nil
    ) throws -> RESTAttachmentDispatchSession {
        guard let owned = try ordinaryAttachmentRows(accountID: original.accountID, chatID: original.chatID,
            clientMessageID: original.clientMessageID, requireExistingDirectory: true).first else { throw NexusError.cancelled }
        if let record {
            guard owned.fileURL == record.fileURL, owned.payload == record.payload, owned.byteCount == record.byteCount,
                  owned.accountID == record.accountID, owned.chatID == record.chatID,
                  owned.clientMessageID == record.clientMessageID else { throw NexusError.cancelled }
        }
        struct Envelope: Decodable { let message: Message }
        let decoded = try decode(Envelope.self, from: owned.payload).message
        guard original.messageID == nil, case .media = original.content, attachmentOriginMatches(original, decoded), decoded.messageID == nil else { throw NexusError.decoding }
        let resource = try RESTAttachmentDispatch.resourceDigest(owned.fileURL, count: owned.byteCount)
        return .init(database: self, record: owned, original: decoded,
                     intent: .init(decoded, resource: resource, payload: owned.payload))
    }

    private func attachmentOriginMatches(_ lhs: Message, _ rhs: Message) -> Bool {
        lhs.accountID == rhs.accountID && lhs.chatID == rhs.chatID && lhs.senderID == rhs.senderID
            && lhs.clientMessageID == rhs.clientMessageID && lhs.isOutgoing && rhs.isOutgoing
            && lhs.content == rhs.content && lhs.replyToMessageID == rhs.replyToMessageID
            && lhs.threadRootID == rhs.threadRootID && lhs.pendingSpecialMedia == nil && rhs.pendingSpecialMedia == nil
    }

    /// BEGIN IMMEDIATE serializes row inspection and the Rust decision across connections.
    /// The immutable envelope predicate also fences callbacks when a client ID is reused.
    private func withRESTAttachment<T>(_ session: RESTAttachmentDispatchSession,
        _ body: ([DatabaseValue], String?, Message) throws -> T) throws -> T {
        guard session.database === self else { throw NexusError.cancelled }
        let r = session.record
        let identity: [DatabaseValue] = [.text(r.accountID.rawValue), .text(r.chatID.rawValue), .text(r.clientMessageID.rawValue)]
        let owner = identity + [.text(r.fileURL.lastPathComponent), .integer(r.byteCount), .blob(r.payload)]
        let result = try withAccountWritePermit(r.accountID, denied: Optional<T>.none) {
            try transaction {
                guard try integer("SELECT COUNT(*) FROM ordinary_attachment_outbox" + Self.exactAttachmentOwner,
                                  bindings: owner) == 1,
                      let payload = try blobs("SELECT payload FROM messages WHERE account_id=? AND chat_id=? AND client_id=?",
                                              bindings: identity).first else { throw NexusError.cancelled }
                let saved = try decode(Message.self, from: payload)
                let storedID = try text("SELECT server_id FROM messages WHERE account_id=? AND chat_id=? AND client_id=?", bindings: identity)
                guard storedID == saved.messageID?.rawValue, session.matches(accountID: saved.accountID, chatID: saved.chatID, senderID: saved.senderID,
                                      clientMessageID: saved.clientMessageID), saved.isOutgoing, saved.pendingSpecialMedia == nil,
                      saved.messageID != nil || attachmentOriginMatches(session.original, saved) else { throw NexusError.decoding }
                let previous = try text("SELECT rest_attachment_dispatch FROM ordinary_attachment_outbox" + Self.exactAttachmentOwner, bindings: owner)
                return try body(owner, previous, saved)
            }
        }
        guard let result else { throw NexusError.cancelled }
        return result
    }

    private static let exactAttachmentOwner = """
         WHERE account_id=? AND chat_id=? AND client_id=? AND staged_name=? AND byte_count=? AND payload=?
           AND (rest_attachment_dispatch IS NULL OR (typeof(rest_attachment_dispatch)='text' AND instr(rest_attachment_dispatch, char(0))=0
                AND length(CAST(rest_attachment_dispatch AS BLOB)) BETWEEN 1 AND 16384))
        """

    func advanceRESTAttachment(_ session: RESTAttachmentDispatchSession, action: RESTAttachmentDispatch.Action) throws -> RESTAttachmentDispatch.Result {
        try withRESTAttachment(session) { owner, previous, saved in
            if let server = saved.messageID {
                guard action.kind == "inspect" || action.kind == "reconcile"
                        || (action.kind == "confirmed" && action.server == server.rawValue) else { throw NexusError.decoding }
            }
            let result = try RESTAttachmentDispatch.transition(session.intent, token: session.record.fileURL.lastPathComponent,
                                                               previous: previous, action: action)
            if result.state != previous {
                try execute("UPDATE ordinary_attachment_outbox SET rest_attachment_dispatch=?" + Self.exactAttachmentOwner,
                            bindings: [.text(result.state)] + owner)
                guard sqlite3_changes(try database()) == 1 else { throw NexusError.cancelled }
            }
            return result
        }
    }

    public func finalizeDeletedRESTAttachment(
        _ session: RESTAttachmentDispatchSession, attempt: UInt64, server: String
    ) throws -> Message {
        let failed = try withRESTAttachment(session) { owner, previous, saved in
            guard saved.messageID == nil, [.queued, .submitting].contains(saved.deliveryState) else { throw NexusError.decoding }
            let decision = try RESTAttachmentDispatch.transition(session.intent, token: session.record.fileURL.lastPathComponent,
                previous: previous, action: .init("confirmed", attempt: attempt, server: server))
            guard decision.phase == "accepted", decision.server == server else { throw NexusError.decoding }
            var failed = saved
            failed.deliveryState = .failed
            try upsertMessage(failed, requireAppliedVersion: true)
            try deleteRESTAttachmentRow(owner)
            return failed
        }
        let file = session.record.fileURL
        Self.discardOwnedAttachmentFile(file, accountDirectory: file.deletingLastPathComponent(), root: ordinaryAttachmentRoot)
        return failed
    }

    private func deleteRESTAttachmentRow(_ owner: [DatabaseValue]) throws {
        try execute("DELETE FROM ordinary_attachment_outbox" + Self.exactAttachmentOwner, bindings: owner)
        guard sqlite3_changes(try database()) == 1 else { throw NexusError.cancelled }
    }

    public func finalizeRESTAttachment(
        _ session: RESTAttachmentDispatchSession, receipt: Message,
        matchesReceipt: @Sendable (Message) -> Bool
    ) throws -> Message {
        guard let id = receipt.messageID, [.accepted, .delivered, .read].contains(receipt.deliveryState),
              receipt.isOutgoing, receipt.pendingSpecialMedia == nil, case .media = receipt.content, matchesReceipt(receipt),
              session.matches(accountID: receipt.accountID, chatID: receipt.chatID, senderID: receipt.senderID,
                              clientMessageID: receipt.clientMessageID) else { throw NexusError.decoding }
        let terminal = try withRESTAttachment(session) { owner, previous, saved in
            let decision = try RESTAttachmentDispatch.transition(session.intent, token: session.record.fileURL.lastPathComponent,
                                                                 previous: previous, action: .init("inspect"))
            guard decision.phase == "accepted", decision.server == id.rawValue else { throw NexusError.decoding }
            var terminal = receipt
            if let savedID = saved.messageID {
                guard savedID == id, matchesReceipt(saved) else { throw NexusError.decoding }
                if saved.version >= receipt.version { terminal = saved }
            }
            if terminal != saved { try upsertMessage(terminal, requireAppliedVersion: true) }
            try deleteRESTAttachmentRow(owner)
            return terminal
        }
        let file = session.record.fileURL
        Self.discardOwnedAttachmentFile(file, accountDirectory: file.deletingLastPathComponent(), root: ordinaryAttachmentRoot)
        return terminal
    }

    public func finalizeOrdinaryAttachment(_ message: Message) throws {
        let isAccepted: Bool
        switch message.deliveryState {
        case .accepted, .delivered, .read:
            // Handoff 0061 commits an authoritative message id but does not
            // expose a server sequence in message receipts. The optional
            // sequence remains useful with legacy/newer servers, but it cannot
            // be a prerequisite for releasing an accepted attachment outbox.
            isAccepted = message.messageID != nil
        case .failed, .deleted:
            isAccepted = true
        case .preparing, .queued, .submitting:
            isAccepted = false
        }
        guard isAccepted,
              !message.accountID.rawValue.isEmpty,
              !message.chatID.rawValue.isEmpty,
              !message.clientMessageID.rawValue.isEmpty,
              message.isOutgoing,
              message.pendingSpecialMedia == nil,
              case .media = message.content
        else { throw DatabaseError.decode }
        let record = (try? ordinaryAttachmentRows(
            accountID: message.accountID,
            chatID: message.chatID,
            clientMessageID: message.clientMessageID,
            requireExistingDirectory: false
        ))?.first
        let finalized = try withAccountWritePermit(
            message.accountID,
            denied: false
        ) {
            try transaction {
                try upsertMessage(message, requireAppliedVersion: true)
                try execute(
                    """
                    DELETE FROM ordinary_attachment_outbox
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                    """,
                    bindings: [
                        .text(message.accountID.rawValue),
                        .text(message.chatID.rawValue),
                        .text(message.clientMessageID.rawValue),
                    ]
                )
            }
            return true
        }
        guard finalized else { throw NexusError.forbidden }
        if let record {
            Self.discardOwnedAttachmentFile(
                record.fileURL,
                accountDirectory: record.fileURL.deletingLastPathComponent(),
                root: ordinaryAttachmentRoot
            )
        }
    }

    public func discardOrdinaryAttachment(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        removeMessage: Bool
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            let record = (try? ordinaryAttachmentRows(
                accountID: accountID,
                chatID: chatID,
                clientMessageID: clientMessageID,
                requireExistingDirectory: false
            ))?.first
            try transaction {
                if removeMessage {
                    try execute(
                        """
                        DELETE FROM messages
                        WHERE account_id = ? AND chat_id = ? AND client_id = ?
                              AND server_id IS NULL
                        """,
                        bindings: [
                            .text(accountID.rawValue),
                            .text(chatID.rawValue),
                            .text(clientMessageID.rawValue),
                        ]
                    )
                }
                try execute(
                    """
                    DELETE FROM ordinary_attachment_outbox
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                    """,
                    bindings: [
                        .text(accountID.rawValue),
                        .text(chatID.rawValue),
                        .text(clientMessageID.rawValue),
                    ]
                )
            }
            if let record {
                Self.discardOwnedAttachmentFile(
                    record.fileURL,
                    accountDirectory:
                        record.fileURL.deletingLastPathComponent(),
                    root: ordinaryAttachmentRoot
                )
            }
        }
    }

    public func purgeOrdinaryAttachments(
        accountID: AccountID,
        chatID: ChatID?
    ) throws {
        try withAccountWritePermit(accountID, denied: ()) {
            if let chatID {
                try clearComposerMediaDraftRow(accountID: accountID, chatID: chatID, matchingID: nil)
            }
            let records = (try? ordinaryAttachmentRows(
                accountID: accountID,
                chatID: chatID,
                requireExistingDirectory: false
            )) ?? []
            let accountDirectory = (try?
                ordinaryAttachmentAccountDirectoryCandidate(
                    accountID: accountID
                )
            ) ?? nil
            try transaction {
                if let chatID {
                    let bindings: [DatabaseValue] = [
                        .text(accountID.rawValue), .text(chatID.rawValue),
                    ]
                    try execute(
                        """
                        DELETE FROM messages
                        WHERE account_id = ? AND chat_id = ?
                          AND server_id IS NULL
                          AND client_id IN (
                            SELECT client_id FROM ordinary_attachment_outbox
                            WHERE account_id = ? AND chat_id = ?
                          )
                        """,
                        bindings: bindings + bindings
                    )
                    try execute(
                        """
                        DELETE FROM ordinary_attachment_outbox
                        WHERE account_id = ? AND chat_id = ?
                        """,
                        bindings: bindings
                    )
                } else {
                    let bindings: [DatabaseValue] = [
                        .text(accountID.rawValue),
                    ]
                    try execute(
                        """
                        DELETE FROM messages
                        WHERE account_id = ? AND server_id IS NULL
                          AND client_id IN (
                            SELECT client_id FROM ordinary_attachment_outbox
                            WHERE account_id = ?
                          )
                        """,
                        bindings: bindings + bindings
                    )
                    try execute(
                        "DELETE FROM ordinary_attachment_accounts WHERE account_id = ?",
                        bindings: bindings
                    )
                }
            }
            for record in records {
                Self.discardOwnedAttachmentFile(
                    record.fileURL,
                    accountDirectory:
                        record.fileURL.deletingLastPathComponent(),
                    root: ordinaryAttachmentRoot
                )
            }
            if chatID == nil,
               let accountDirectory
            {
                Self.discardOwnedAttachmentDirectory(
                    accountDirectory,
                    root: ordinaryAttachmentRoot
                )
            }
        }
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
        sequence: Int64?,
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
                        payload = ?, outbox_pending = 0
                    WHERE account_id = ? AND chat_id = ? AND client_id = ?
                      AND version <= ?
                    """,
                    bindings: [
                        .text(serverMessageID.rawValue),
                        sequence.map(DatabaseValue.integer) ?? .null,
                        .integer(version),
                        .blob(try encode(message)),
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(clientMessageID.rawValue), .integer(version),
                    ]
                )
                try clearCompletedOutboxRetry(
                    accountID: accountID,
                    chatID: chatID,
                    clientMessageID: clientMessageID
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
                    SET tombstone = 1, version = ?, payload = ?, outbox_pending = 0
                    WHERE account_id = ? AND chat_id = ? AND server_id = ?
                      AND version <= ?
                    """,
                    bindings: [
                        .integer(version), .blob(try encode(message)),
                        .text(accountID.rawValue), .text(chatID.rawValue),
                        .text(messageID.rawValue), .integer(version),
                    ]
                )
                try clearCompletedOutboxRetry(
                    accountID: accountID,
                    chatID: chatID,
                    clientMessageID: message.clientMessageID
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
        return try withAccountWritePermit(accountID, denied: nil) {
            try invalidateSpecialMediaContextIfCachedChatChanged(
                accountID: accountID
            )
            return try readSpecialMediaContext(accountID: accountID)
        }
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
        try withAccountWritePermit(accountID, denied: ()) {
            try execute(
                "DELETE FROM special_media_contexts WHERE account_id = ? AND chat_id = ?",
                bindings: [
                    .text(accountID.rawValue),
                    .text(chatID.rawValue),
                ]
            )
        }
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
        try withAccountWritePermit(accountID, denied: ()) {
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
        let stored = try storedRealtimeCheckpoint(accountID: accountID)
        let scopes = try stored.map {
            try decodeRealtimeScopes(from: $0.pendingScopesData)
        } ?? []
        return RealtimeCheckpoint(
            appliedCursor: stored?.appliedCursor,
            causalRevision: stored?.causalRevision ?? 0,
            pendingReconciliationScopes: scopes
        )
    }

    private func storedRealtimeCheckpoint(
        accountID: AccountID
    ) throws -> StoredRealtimeCheckpoint? {
        try scalar(
            """
            SELECT applied_cursor, pending_scopes, reconciliation_revision
            FROM realtime_state WHERE account_id = ?
            """,
            bindings: [.text(accountID.rawValue)]
        ) { statement in
            let cursor = sqlite3_column_type(statement, 0) == SQLITE_NULL
                ? nil : sqlite3_column_int64(statement, 0)
            guard sqlite3_column_type(statement, 1) == SQLITE_BLOB,
                  let bytes = sqlite3_column_blob(statement, 1)
            else { throw DatabaseError.decode }
            let count = Int(sqlite3_column_bytes(statement, 1))
            let revision = sqlite3_column_int64(statement, 2)
            guard count > 0, revision >= 0 else {
                throw DatabaseError.decode
            }
            return StoredRealtimeCheckpoint(
                appliedCursor: cursor,
                pendingScopesData: Data(bytes: bytes, count: count),
                causalRevision: revision
            )
        }
    }

    private static func nextRealtimeCausalRevision(_ current: Int64) throws
        -> Int64
    {
        guard current >= 0, current < Int64.max else {
            throw DatabaseError.decode
        }
        return current + 1
    }

    public func commitRealtimeEvent(
        accountID: AccountID,
        eventID: EventID,
        cursor: Int64,
        pendingReconciliationScopes: Set<DurableRealtimeReconciliationScope>,
        quarantineEvidence: RealtimeQuarantineEvidence?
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
            pendingReconciliationScopes,
            maximumInputCount: Self.maximumIncomingRealtimeScopeCount
        )
        let quarantinedEventName = try Self.validatedQuarantinedEventName(
            quarantineEvidence?.eventName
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

                let currentCheckpoint = try storedRealtimeCheckpoint(
                    accountID: accountID
                )
                let current = currentCheckpoint?.appliedCursor
                // Cursor values may have gaps, but a new event cannot move the
                // durable boundary backwards or reuse it.
                guard current.map({ cursor > $0 }) ?? true else {
                    throw DatabaseError.decode
                }

                let existing: Set<DurableRealtimeReconciliationScope>
                if let currentCheckpoint {
                    existing = try decodeRealtimeScopes(
                        from: currentCheckpoint.pendingScopesData
                    )
                } else {
                    existing = []
                }
                let pending = try Self.validatedRealtimeScopes(
                    existing.union(incoming),
                    maximumInputCount: Self.maximumDecodedRealtimeScopeCount
                )
                let pendingData = try encodeRealtimeScopes(pending)
                let nextRevision = try Self.nextRealtimeCausalRevision(
                    currentCheckpoint?.causalRevision ?? 0
                )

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
                if let quarantinedEventName {
                    try recordRealtimeQuarantine(
                        accountID: accountID,
                        eventID: eventID,
                        cursor: cursor,
                        eventName: quarantinedEventName
                    )
                }
                try pruneRealtimeReceipts(accountID: accountID)
                try execute(
                    """
                    INSERT INTO realtime_state(
                        account_id, applied_cursor, pending_scopes, updated_at,
                        reconciliation_revision
                    ) VALUES(?, ?, ?, ?, ?)
                    ON CONFLICT(account_id) DO UPDATE SET
                        applied_cursor = excluded.applied_cursor,
                        pending_scopes = excluded.pending_scopes,
                        updated_at = excluded.updated_at,
                        reconciliation_revision =
                            excluded.reconciliation_revision
                    """,
                    bindings: [
                        .text(accountID.rawValue), .integer(cursor),
                        .blob(pendingData),
                        .double(Date().timeIntervalSince1970),
                        .integer(nextRevision),
                    ]
                )
                return true
            }
        }
    }

    public func markRealtimeReconciled(
        accountID: AccountID,
        scopes: Set<DurableRealtimeReconciliationScope>,
        ifAppliedCursorEquals expectedCursor: Int64?,
        ifCausalRevisionEquals expectedRevision: Int64
    ) throws -> Int64? {
        guard !accountID.isEmpty,
              expectedCursor.map({ $0 >= 0 }) ?? true,
              expectedRevision >= 0
        else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Некорректная realtime-граница"
            )
        }
        let completed = try Self.validatedRealtimeScopes(
            scopes,
            maximumInputCount: Self.maximumIncomingRealtimeScopeCount
        )
        return try withAccountWritePermit(accountID, denied: nil) {
            try transaction {
                guard let checkpoint = try storedRealtimeCheckpoint(
                    accountID: accountID
                ),
                      checkpoint.appliedCursor == expectedCursor,
                      checkpoint.causalRevision == expectedRevision
                else { return nil }
                guard !completed.isEmpty else {
                    return checkpoint.causalRevision
                }
                let existing = try decodeRealtimeScopes(
                    from: checkpoint.pendingScopesData
                )
                let remaining = existing.subtracting(completed)
                guard remaining != existing else {
                    return checkpoint.causalRevision
                }
                let nextRevision = try Self.nextRealtimeCausalRevision(
                    checkpoint.causalRevision
                )
                try execute(
                    """
                    UPDATE realtime_state
                    SET pending_scopes = ?, updated_at = ?,
                        reconciliation_revision = ?
                    WHERE account_id = ? AND reconciliation_revision = ?
                    """,
                    bindings: [
                        .blob(try encodeRealtimeScopes(remaining)),
                        .double(Date().timeIntervalSince1970),
                        .integer(nextRevision),
                        .text(accountID.rawValue),
                        .integer(checkpoint.causalRevision),
                    ]
                )
                return nextRevision
            }
        }
    }

    public func completeRealtimeReplayReset(
        accountID: AccountID,
        reconciledCursor: Int64,
        ifAppliedCursorEquals expectedCursor: Int64?,
        ifCausalRevisionEquals expectedRevision: Int64
    ) throws -> Bool {
        guard !accountID.isEmpty, reconciledCursor >= 0,
              expectedCursor.map({ $0 >= 0 }) ?? true,
              expectedRevision >= 0
        else {
            throw NexusError.invalidInput(
                field: "cursor",
                message: "Некорректная realtime-граница"
            )
        }
        return try withAccountWritePermit(accountID, denied: false) {
            try transaction {
                guard let checkpoint = try storedRealtimeCheckpoint(
                    accountID: accountID
                ),
                      checkpoint.appliedCursor == expectedCursor,
                      checkpoint.causalRevision == expectedRevision
                else { return false }
                let pending = try decodeRealtimeScopes(
                    from: checkpoint.pendingScopesData
                )
                guard pending == ["replay_reset"] else { return false }
                let nextRevision = try Self.nextRealtimeCausalRevision(
                    checkpoint.causalRevision
                )
                try execute(
                    """
                    UPDATE realtime_state
                    SET applied_cursor = ?, pending_scopes = ?, updated_at = ?,
                        reconciliation_revision = ?
                    WHERE account_id = ? AND reconciliation_revision = ?
                    """,
                    bindings: [
                        .integer(reconciledCursor),
                        .blob(try encodeRealtimeScopes([])),
                        .double(Date().timeIntervalSince1970),
                        .integer(nextRevision),
                        .text(accountID.rawValue),
                        .integer(checkpoint.causalRevision),
                    ]
                )
                return true
            }
        }
    }

    public func requireRealtimeReconciliation(
        accountID: AccountID,
        scopes: Set<DurableRealtimeReconciliationScope>
    ) throws {
        guard !accountID.isEmpty else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Некорректный идентификатор аккаунта"
            )
        }
        let incoming = try Self.validatedRealtimeScopes(
            scopes,
            maximumInputCount: Self.maximumIncomingRealtimeScopeCount
        )
        guard !incoming.isEmpty else { return }
        try withAccountWritePermit(accountID, denied: ()) {
            try transaction {
                let checkpoint = try storedRealtimeCheckpoint(
                    accountID: accountID
                )
                let existing: Set<DurableRealtimeReconciliationScope>
                if let checkpoint {
                    existing = try decodeRealtimeScopes(
                        from: checkpoint.pendingScopesData
                    )
                } else {
                    existing = []
                }
                let pending = try Self.validatedRealtimeScopes(
                    existing.union(incoming),
                    maximumInputCount: Self.maximumDecodedRealtimeScopeCount
                )
                // Advance even when the union is semantically unchanged: a
                // second control invalidation is a newer causal requirement
                // and must defeat an older in-flight REST completion.
                let nextRevision = try Self.nextRealtimeCausalRevision(
                    checkpoint?.causalRevision ?? 0
                )
                try execute(
                    """
                    INSERT INTO realtime_state(
                        account_id, applied_cursor, pending_scopes, updated_at,
                        reconciliation_revision
                    ) VALUES(?, NULL, ?, ?, ?)
                    ON CONFLICT(account_id) DO UPDATE SET
                        pending_scopes = excluded.pending_scopes,
                        updated_at = excluded.updated_at,
                        reconciliation_revision =
                            excluded.reconciliation_revision
                    """,
                    bindings: [
                        .text(accountID.rawValue),
                        .blob(try encodeRealtimeScopes(pending)),
                        .double(Date().timeIntervalSince1970),
                        .integer(nextRevision),
                    ]
                )
            }
        }
    }

    /// Replaces an account-wide message invalidation with exact durable chat
    /// markers after the currently presented chats have refreshed. No message,
    /// draft or outbox row is removed. If the exact representation would
    /// exceed the storage bound, the broad marker deliberately remains.
    public func markBroadRealtimeMessagesReconciled(
        accountID: AccountID,
        refreshedChatIDs: Set<ChatID>,
        ifAppliedCursorEquals expectedCursor: Int64?,
        ifCausalRevisionEquals expectedRevision: Int64
    ) throws -> BroadRealtimeMessagesReconciliationResult {
        guard !accountID.isEmpty,
              expectedCursor.map({ $0 >= 0 }) ?? true,
              expectedRevision >= 0,
              refreshedChatIDs.count <= Self.maximumPendingRealtimeScopeCount
        else { throw DatabaseError.decode }
        let refreshed = try Set(refreshedChatIDs.map { chatID in
            try Self.validatedRealtimeChatID(chatID)
        })
        return try withAccountWritePermit(
            accountID,
            denied: .checkpointConflict
        ) {
            try transaction {
                guard let checkpoint = try storedRealtimeCheckpoint(
                    accountID: accountID
                ),
                      checkpoint.appliedCursor == expectedCursor,
                      checkpoint.causalRevision == expectedRevision
                else { return .checkpointConflict }
                var pending = try decodeRealtimeScopes(
                    from: checkpoint.pendingScopesData
                )
                let broad = DurableRealtimeReconciliationScope("messages")
                guard pending.contains(broad) else {
                    return .alreadyReconciled(
                        causalRevision: checkpoint.causalRevision
                    )
                }

                let cachedChatIDs = try strings(
                    """
                    SELECT chat_id FROM chats WHERE account_id = ?
                    UNION
                    SELECT chat_id FROM messages WHERE account_id = ?
                    ORDER BY chat_id ASC
                    LIMIT ?
                    """,
                    bindings: [
                        .text(accountID.rawValue),
                        .text(accountID.rawValue),
                        .integer(Int64(
                            Self.maximumPendingRealtimeScopeCount + 1
                        )),
                    ]
                )
                // LIMIT max+1 is a completeness probe, not a candidate page.
                // Never subtract refreshed chats from a truncated result: a
                // later row would otherwise lose its only stale marker.
                guard cachedChatIDs.count
                    <= Self.maximumPendingRealtimeScopeCount
                else {
                    return .retainedDueToScopeLimit(
                        causalRevision: checkpoint.causalRevision
                    )
                }
                let remainingChatIDs = try cachedChatIDs.compactMap {
                    rawValue -> ChatID? in
                    let chatID = try Self.validatedRealtimeChatID(
                        ChatID(rawValue)
                    )
                    return refreshed.contains(chatID) ? nil : chatID
                }
                let otherScopes = pending.filter { $0 != broad }
                guard otherScopes.count + remainingChatIDs.count
                    <= Self.maximumPendingRealtimeScopeCount
                else {
                    return .retainedDueToScopeLimit(
                        causalRevision: checkpoint.causalRevision
                    )
                }

                pending.remove(broad)
                pending.formUnion(remainingChatIDs.map {
                    DurableRealtimeReconciliationScope.messages(chatID: $0)
                })
                pending = try Self.validatedRealtimeScopes(
                    pending,
                    maximumInputCount: Self.maximumDecodedRealtimeScopeCount
                )
                guard pending.count <= Self.maximumPendingRealtimeScopeCount,
                      !pending.contains(broad)
                else {
                    return .retainedDueToScopeLimit(
                        causalRevision: checkpoint.causalRevision
                    )
                }
                let nextRevision = try Self.nextRealtimeCausalRevision(
                    checkpoint.causalRevision
                )
                try execute(
                    """
                    UPDATE realtime_state
                    SET pending_scopes = ?, updated_at = ?,
                        reconciliation_revision = ?
                    WHERE account_id = ? AND reconciliation_revision = ?
                    """,
                    bindings: [
                        .blob(try encodeRealtimeScopes(pending)),
                        .double(Date().timeIntervalSince1970),
                        .integer(nextRevision),
                        .text(accountID.rawValue),
                        .integer(checkpoint.causalRevision),
                    ]
                )
                return .applied(causalRevision: nextRevision)
            }
        }
    }

    public func realtimeQuarantinedEvents(
        accountID: AccountID
    ) throws -> [RealtimeQuarantinedEvent] {
        guard !accountID.isEmpty else { throw DatabaseError.decode }
        let db = try database()
        var statement: OpaquePointer?
        let sql = """
            SELECT event_id, realtime_cursor, event_name
            FROM realtime_quarantine
            WHERE account_id = ?
            ORDER BY realtime_cursor ASC, event_id ASC
            LIMIT ?
            """
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        try bind([
            .text(accountID.rawValue),
            .integer(Int64(Self.maximumRealtimeQuarantineCount)),
        ], to: statement)
        var result: [RealtimeQuarantinedEvent] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return result }
            guard step == SQLITE_ROW,
                  let eventID = sqliteText(statement, column: 0),
                  let eventName = sqliteText(statement, column: 2)
            else { throw DatabaseError.decode }
            let cursor = sqlite3_column_int64(statement, 1)
            guard !eventID.isEmpty,
                  eventID.utf8.count <= 256,
                  !eventID.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0)
                  }),
                  cursor >= 0,
                  try Self.validatedQuarantinedEventName(eventName)
                    == eventName
            else { throw DatabaseError.decode }
            result.append(RealtimeQuarantinedEvent(
                eventID: EventID(eventID),
                cursor: cursor,
                eventName: eventName
            ))
        }
    }

    public func realtimeReceiptCount(accountID: AccountID) throws -> Int {
        guard !accountID.isEmpty else { throw DatabaseError.decode }
        return Int(try integer(
            """
            SELECT COUNT(*) FROM processed_events
            WHERE account_id = ? AND realtime_cursor IS NOT NULL
            """,
            bindings: [.text(accountID.rawValue)]
        ))
    }

    private func recordRealtimeQuarantine(
        accountID: AccountID,
        eventID: EventID,
        cursor: Int64,
        eventName: String
    ) throws {
        try execute(
            """
            INSERT INTO realtime_quarantine(
                account_id, event_id, realtime_cursor, event_name, observed_at
            ) VALUES(?, ?, ?, ?, ?)
            """,
            bindings: [
                .text(accountID.rawValue), .text(eventID.rawValue),
                .integer(cursor), .text(eventName),
                .double(Date().timeIntervalSince1970),
            ]
        )
        try execute(
            """
            DELETE FROM realtime_quarantine
            WHERE account_id = ? AND event_id NOT IN (
                SELECT event_id FROM realtime_quarantine
                WHERE account_id = ?
                ORDER BY realtime_cursor DESC, event_id DESC
                LIMIT ?
            )
            """,
            bindings: [
                .text(accountID.rawValue), .text(accountID.rawValue),
                .integer(Int64(Self.maximumRealtimeQuarantineCount)),
            ]
        )
    }

    private func pruneRealtimeReceipts(accountID: AccountID) throws {
        // The cumulative applied cursor remains the integrity boundary. This
        // window exists only to recognize recent exact event-ID replays; an
        // event at or behind an applied cursor is still rejected after its
        // receipt ages out. Generic DurableEventStore receipts carry NULL and
        // are intentionally outside this retention policy.
        try execute(
            """
            DELETE FROM processed_events
            WHERE account_id = ? AND realtime_cursor IS NOT NULL
              AND event_id NOT IN (
                  SELECT event_id FROM processed_events
                  WHERE account_id = ? AND realtime_cursor IS NOT NULL
                  ORDER BY realtime_cursor DESC, event_id DESC
                  LIMIT ?
              )
            """,
            bindings: [
                .text(accountID.rawValue), .text(accountID.rawValue),
                .integer(Int64(Self.maximumRealtimeReceiptCount)),
            ]
        )
    }

    private func decodeRealtimeScopes(
        from data: Data
    ) throws -> Set<DurableRealtimeReconciliationScope> {
        guard data.count <= Self.maximumRealtimeScopeBlobBytes else {
            throw DatabaseError.decode
        }
        let decoded = try decode(
            [DurableRealtimeReconciliationScope].self,
            from: data
        )
        return try Self.validatedRealtimeScopes(
            Set(decoded),
            maximumInputCount: Self.maximumDecodedRealtimeScopeCount
        )
    }

    private func encodeRealtimeScopes(
        _ values: Set<DurableRealtimeReconciliationScope>
    ) throws -> Data {
        let sorted = values.sorted { lhs, rhs in
            Self.realtimeScopeSortKey(lhs) < Self.realtimeScopeSortKey(rhs)
        }
        let data = try encode(sorted)
        guard data.count <= Self.maximumRealtimeScopeBlobBytes else {
            throw DatabaseError.decode
        }
        return data
    }

    private static func validatedRealtimeScopes(
        _ values: Set<DurableRealtimeReconciliationScope>,
        maximumInputCount: Int
    ) throws -> Set<DurableRealtimeReconciliationScope> {
        guard values.count <= maximumInputCount else {
            throw DatabaseError.decode
        }
        var result = Set<DurableRealtimeReconciliationScope>()
        for scope in values {
            let value = scope.projection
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
            let normalizedScope: DurableRealtimeReconciliationScope
            switch scope.entity {
            case nil:
                normalizedScope = DurableRealtimeReconciliationScope(normalized)
            case let .chat(chatID) where normalized == "messages":
                normalizedScope = .messages(
                    chatID: try validatedRealtimeChatID(chatID)
                )
            case .chat:
                throw DatabaseError.decode
            }
            result.insert(normalizedScope)
        }

        let broadProjections = Set(result.compactMap {
            $0.isBroad ? $0.projection : nil
        })
        result = Set(result.filter {
            $0.isBroad || !broadProjections.contains($0.projection)
        })

        if result.count > maximumPendingRealtimeScopeCount {
            let entityProjections = Set(result.compactMap {
                $0.entity == nil ? nil : $0.projection
            })
            result = Set(result.filter { $0.entity == nil })
            result.formUnion(entityProjections.map {
                DurableRealtimeReconciliationScope($0)
            })
        }

        if result.count > maximumPendingRealtimeScopeCount {
            let known = Set([
                "profile", "chats", "messages", "unread", "sessions",
                "settings", "stories", "stickers", "gifs",
                "replay_reset", "future_projections",
            ])
            let retainsFutureEvidence = result.contains {
                !known.contains($0.projection)
            }
            result = Set(result.filter {
                $0.isBroad && known.contains($0.projection)
            })
            if retainsFutureEvidence {
                result.insert("future_projections")
            }
        }
        guard result.count <= maximumPendingRealtimeScopeCount else {
            throw DatabaseError.decode
        }
        return result
    }

    private static func validatedRealtimeChatID(
        _ chatID: ChatID
    ) throws -> ChatID {
        let value = chatID.rawValue
        guard !value.isEmpty,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              value.utf8.count <= maximumRealtimeEntityIdentifierBytes,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw DatabaseError.decode }
        // This opaque value is encoded in a JSON blob and used only as a bound
        // SQLite parameter. It is never interpolated into SQL or a file path.
        return chatID
    }

    private static func validatedQuarantinedEventName(
        _ value: String?
    ) throws -> String? {
        guard let value else { return nil }
        guard !value.isEmpty,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              value == value.lowercased(),
              value.utf8.count <= 64,
              value.unicodeScalars.allSatisfy({ scalar in
                  CharacterSet(
                      charactersIn:
                          "abcdefghijklmnopqrstuvwxyz0123456789_.:-"
                  ).contains(scalar)
              })
        else { throw DatabaseError.decode }
        return value
    }

    private static func realtimeScopeSortKey(
        _ scope: DurableRealtimeReconciliationScope
    ) -> String {
        let entity = scope.chatID?.rawValue ?? ""
        return "\(scope.projection)\u{1F}\(scope.isBroad ? "0" : "1")\u{1F}\(entity)"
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

    private func prepareOrdinaryAttachmentAccountDirectory(
        accountID: AccountID
    ) throws -> URL {
        if let existing = try ordinaryAttachmentAccountDirectory(
            accountID: accountID
        ) {
            return try Self.requireOwnedAttachmentAccountDirectory(
                existing,
                root: ordinaryAttachmentRoot,
                create: true
            )
        }
        let name = "account-\(UUID().uuidString.lowercased())"
        let directory = ordinaryAttachmentRoot.appendingPathComponent(
            name,
            isDirectory: true
        ).standardizedFileURL
        _ = try Self.requireOwnedAttachmentAccountDirectory(
            directory,
            root: ordinaryAttachmentRoot,
            create: true
        )
        do {
            try execute(
                """
                INSERT INTO ordinary_attachment_accounts(
                    account_id, directory_name, created_at
                ) VALUES(?, ?, ?)
                """,
                bindings: [
                    .text(accountID.rawValue),
                    .text(name),
                    .double(Date().timeIntervalSince1970),
                ]
            )
        } catch {
            Self.discardOwnedAttachmentDirectory(
                directory,
                root: ordinaryAttachmentRoot
            )
            throw error
        }
        return directory
    }

    private func ordinaryAttachmentAccountDirectory(
        accountID: AccountID
    ) throws -> URL? {
        guard let directory = try ordinaryAttachmentAccountDirectoryCandidate(
            accountID: accountID
        ) else { return nil }
        return try Self.requireOwnedAttachmentAccountDirectory(
            directory,
            root: ordinaryAttachmentRoot,
            create: false
        )
    }

    private func ordinaryAttachmentAccountDirectoryCandidate(
        accountID: AccountID
    ) throws -> URL? {
        guard let name = try text(
            """
            SELECT directory_name FROM ordinary_attachment_accounts
            WHERE account_id = ? LIMIT 1
            """,
            bindings: [.text(accountID.rawValue)]
        ), Self.isGeneratedAccountDirectoryName(name) else { return nil }
        let directory = ordinaryAttachmentRoot.appendingPathComponent(
            name,
            isDirectory: true
        ).standardizedFileURL
        guard directory.deletingLastPathComponent()
                == ordinaryAttachmentRoot.standardizedFileURL
        else { return nil }
        return directory
    }

    private func ordinaryAttachmentAccountDirectoryCandidates() throws
        -> [URL]
    {
        try strings(
            "SELECT directory_name FROM ordinary_attachment_accounts",
            bindings: []
        ).compactMap { name in
            guard Self.isGeneratedAccountDirectoryName(name) else {
                return nil
            }
            let directory = ordinaryAttachmentRoot.appendingPathComponent(
                name,
                isDirectory: true
            ).standardizedFileURL
            guard directory.deletingLastPathComponent()
                    == ordinaryAttachmentRoot.standardizedFileURL
            else { return nil }
            return directory
        }
    }

    private func ordinaryAttachmentRows(
        accountID: AccountID,
        chatID: ChatID?,
        clientMessageID: ClientMessageID? = nil,
        requireExistingDirectory: Bool = true
    ) throws -> [OrdinaryAttachmentOutboxRecord] {
        let directory: URL
        if requireExistingDirectory {
            guard let existing = try ordinaryAttachmentAccountDirectory(
                accountID: accountID
            ) else { return [] }
            directory = existing
        } else {
            guard let candidate = try
                ordinaryAttachmentAccountDirectoryCandidate(
                    accountID: accountID
                )
            else { return [] }
            if FileManager.default.fileExists(atPath: candidate.path) {
                directory = try Self.requireOwnedAttachmentAccountDirectory(
                    candidate,
                    root: ordinaryAttachmentRoot,
                    create: false
                )
            } else {
                directory = candidate
            }
        }
        var sql = """
            SELECT o.chat_id, o.client_id, o.staged_name, o.byte_count,
                   o.payload, m.payload
            FROM ordinary_attachment_outbox o
            LEFT JOIN messages m
              ON m.account_id = o.account_id
             AND m.chat_id = o.chat_id
             AND m.client_id = o.client_id
            WHERE o.account_id = ?
            """
        var bindings: [DatabaseValue] = [.text(accountID.rawValue)]
        if let chatID {
            sql += " AND o.chat_id = ?"
            bindings.append(.text(chatID.rawValue))
        }
        if let clientMessageID {
            sql += " AND o.client_id = ?"
            bindings.append(.text(clientMessageID.rawValue))
        }
        sql += " ORDER BY o.created_at, o.client_id"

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
        var records: [OrdinaryAttachmentOutboxRecord] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return records }
            guard step == SQLITE_ROW,
                  let chatRaw = sqliteText(statement, column: 0),
                  let clientRaw = sqliteText(statement, column: 1),
                  let stagedName = sqliteText(statement, column: 2),
                  let payload = sqliteBlob(statement, column: 4),
                  Self.isGeneratedAttachmentName(stagedName)
            else { throw DatabaseError.decode }
            let byteCount = sqlite3_column_int64(statement, 3)
            guard byteCount > 0,
                  byteCount <= Self.maximumOrdinaryAttachmentBytes,
                  !payload.isEmpty,
                  payload.count <= Self.maximumOrdinaryAttachmentPayloadBytes
            else { throw DatabaseError.decode }
            let fileURL = directory.appendingPathComponent(stagedName)
                .standardizedFileURL
            guard fileURL.deletingLastPathComponent() == directory else {
                throw DatabaseError.decode
            }
            let persistedMessage: Message?
            if let persistedPayload = sqliteBlob(statement, column: 5) {
                let decoded = try decode(
                    Message.self,
                    from: persistedPayload
                )
                guard decoded.accountID == accountID,
                      decoded.chatID == ChatID(chatRaw),
                      decoded.clientMessageID == ClientMessageID(clientRaw)
                else { throw DatabaseError.decode }
                persistedMessage = decoded
            } else {
                persistedMessage = nil
            }
            records.append(OrdinaryAttachmentOutboxRecord(
                accountID: accountID,
                chatID: ChatID(chatRaw),
                clientMessageID: ClientMessageID(clientRaw),
                fileURL: fileURL,
                byteCount: byteCount,
                payload: payload,
                persistedMessage: persistedMessage
            ))
        }
    }

    private static func prepareOrdinaryAttachmentRoot(
        databasePath: String
    ) throws -> URL {
        let root: URL
        if databasePath == ":memory:" {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "NexusAttachmentOutbox-memory-\(UUID().uuidString.lowercased())",
                    isDirectory: true
                )
        } else {
            let databaseURL = URL(fileURLWithPath: databasePath)
                .standardizedFileURL
                .resolvingSymlinksInPath()
            let digest = SHA256.hash(data: Data(databaseURL.path.utf8))
                .prefix(16)
                .map { String(format: "%02x", $0) }
                .joined()
            root = databaseURL.deletingLastPathComponent()
                .appendingPathComponent(
                    "NexusAttachmentOutbox-\(digest)",
                    isDirectory: true
                )
        }
        #if os(iOS)
        let rootAttributes: [FileAttributeKey: Any]? = [
            .protectionKey:
                FileProtectionType.completeUntilFirstUserAuthentication,
        ]
        #else
        let rootAttributes: [FileAttributeKey: Any]? = nil
        #endif
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: rootAttributes
        )
        var ownedRoot = root.standardizedFileURL
        let ownership = try ownedRoot.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard ownership.isDirectory == true,
              ownership.isSymbolicLink != true
        else {
            throw DatabaseError.open(
                code: SQLITE_CANTOPEN,
                message: "Unsafe ordinary attachment storage"
            )
        }
        var backupValues = URLResourceValues()
        backupValues.isExcludedFromBackup = true
        try ownedRoot.setResourceValues(backupValues)
        let values = try ownedRoot.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .isExcludedFromBackupKey,
        ])
        guard values.isDirectory == true,
              values.isSymbolicLink != true,
              values.isExcludedFromBackup == true
        else {
            throw DatabaseError.open(
                code: SQLITE_CANTOPEN,
                message: "Unsafe ordinary attachment storage"
            )
        }
        return ownedRoot
    }

    private static func discardOwnedInMemoryAttachmentRoot(_ root: URL) {
        let value = root.standardizedFileURL
        let expectedParent = FileManager.default.temporaryDirectory
            .standardizedFileURL
        let name = value.lastPathComponent
        guard value.deletingLastPathComponent() == expectedParent,
              name.hasPrefix("NexusAttachmentOutbox-memory-"),
              UUID(uuidString: String(name.dropFirst(29))) != nil,
              let attributes = try? value.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
              ]),
              attributes.isDirectory == true,
              attributes.isSymbolicLink != true
        else { return }
        guard let directories = try? FileManager.default.contentsOfDirectory(
            at: value,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for directory in directories {
            discardOwnedAttachmentDirectory(directory, root: value)
        }
        guard (try? FileManager.default.contentsOfDirectory(
            atPath: value.path
        ).isEmpty) == true else { return }
        try? FileManager.default.removeItem(at: value)
    }

    private static func requireOwnedAttachmentAccountDirectory(
        _ directory: URL,
        root: URL,
        create: Bool
    ) throws -> URL {
        let value = directory.standardizedFileURL
        guard value.deletingLastPathComponent() == root.standardizedFileURL,
              isGeneratedAccountDirectoryName(value.lastPathComponent)
        else { throw DatabaseError.decode }
        if create && !FileManager.default.fileExists(atPath: value.path) {
            try FileManager.default.createDirectory(
                at: value,
                withIntermediateDirectories: false
            )
        }
        let attributes = try value.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard attributes.isDirectory == true,
              attributes.isSymbolicLink != true,
              value.resolvingSymlinksInPath().deletingLastPathComponent()
                == root.resolvingSymlinksInPath()
        else { throw DatabaseError.decode }
        #if os(iOS)
        let expected = FileProtectionType.complete
        try FileManager.default.setAttributes(
            [.protectionKey: expected],
            ofItemAtPath: value.path
        )
        let protectedAttributes = try FileManager.default.attributesOfItem(
            atPath: value.path
        )
        guard protectedAttributes[.protectionKey] as? FileProtectionType
                == expected
        else { throw DatabaseError.decode }
        #else
        // FileProtectionType is an iOS contract. Normalizing old macOS test
        // directories prevents the attribute from denying direct/atomic test
        // writes while leaving the iOS parent-before-copy boundary unchanged.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.none],
            ofItemAtPath: value.path
        )
        #endif
        return value
    }

    private static func copyOrdinaryAttachment(
        from source: URL,
        to destination: URL,
        expectedByteCount: Int64
    ) throws {
        guard source.isFileURL else { throw DatabaseError.decode }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let before = try source.resourceValues(forKeys: [
            .isRegularFileKey, .isReadableKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard before.isRegularFile == true,
              before.isReadable != false,
              before.isSymbolicLink != true,
              Int64(before.fileSize ?? 0) == expectedByteCount
        else { throw DatabaseError.decode }
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            let copied = try destination.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            ])
            let after = try source.resourceValues(forKeys: [.fileSizeKey])
            guard copied.isRegularFile == true,
                  copied.isSymbolicLink != true,
                  Int64(copied.fileSize ?? 0) == expectedByteCount,
                  Int64(after.fileSize ?? 0) == expectedByteCount
            else { throw DatabaseError.decode }
            #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: destination.path
            )
            #endif
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func discardOwnedAttachmentFile(
        _ fileURL: URL,
        accountDirectory: URL,
        root: URL
    ) {
        guard (try? requireOwnedAttachmentAccountDirectory(
            accountDirectory,
            root: root,
            create: false
        )) != nil else { return }
        let file = fileURL.standardizedFileURL
        guard file.deletingLastPathComponent()
                == accountDirectory.standardizedFileURL,
              isGeneratedAttachmentName(file.lastPathComponent)
        else { return }
        guard let values = try? file.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey,
        ]), values.isRegularFile == true, values.isSymbolicLink != true
        else { return }
        try? FileManager.default.removeItem(at: file)
    }

    private static func discardOwnedAttachmentDirectory(
        _ directory: URL,
        root: URL
    ) {
        guard let owned = try? requireOwnedAttachmentAccountDirectory(
            directory,
            root: root,
            create: false
        ), let children = try? FileManager.default.contentsOfDirectory(
            at: owned,
            includingPropertiesForKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ],
            options: [.skipsHiddenFiles]
        ) else { return }
        for child in children {
            discardOwnedAttachmentFile(
                child,
                accountDirectory: owned,
                root: root
            )
        }
        guard (try? FileManager.default.contentsOfDirectory(
            atPath: owned.path
        ).isEmpty) == true else { return }
        try? FileManager.default.removeItem(at: owned)
    }

    private static func ownedAttachmentAccountDirectories(root: URL) -> [URL] {
        guard let values = try? root.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ]), values.isDirectory == true, values.isSymbolicLink != true,
              let directories = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey,
                ],
                options: [.skipsHiddenFiles]
              )
        else { return [] }
        return directories.filter { directory in
            guard isGeneratedAccountDirectoryName(
                directory.lastPathComponent
            ), let attributes = try? directory.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
            ]) else { return false }
            return attributes.isDirectory == true
                && attributes.isSymbolicLink != true
                && directory.standardizedFileURL.deletingLastPathComponent()
                    == root.standardizedFileURL
        }
    }

    private static func isGeneratedAccountDirectoryName(_ value: String)
        -> Bool
    {
        guard value.hasPrefix("account-") else { return false }
        return UUID(uuidString: String(value.dropFirst(8))) != nil
    }

    private static func isGeneratedAttachmentName(_ value: String) -> Bool {
        guard value.hasPrefix("attachment-") else { return false }
        let parts = value.dropFirst(11).split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), UUID(uuidString: String(parts[0])) != nil else { return false }
        guard parts.count == 2 else { return true }
        let suffix = parts[1]
        return !suffix.isEmpty && suffix.utf8.count <= 12
            && suffix.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
    }

    private static func cleanupOrdinaryAttachmentOrphans(
        _ db: OpaquePointer,
        root: URL
    ) throws {
        let active = try ordinaryAttachmentOwnership(db)
        guard let directories = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [
                .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
            ],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-ordinaryAttachmentOrphanGrace)
        for directory in directories {
            let name = directory.lastPathComponent
            guard isGeneratedAccountDirectoryName(name),
                  let values = try? directory.resourceValues(forKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey,
                    .contentModificationDateKey,
                  ]),
                  values.isDirectory == true,
                  values.isSymbolicLink != true
            else { continue }
            let activeFiles = active[name]
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey,
                    .contentModificationDateKey,
                ],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files {
                guard isGeneratedAttachmentName(file.lastPathComponent),
                      activeFiles?.contains(file.lastPathComponent) != true,
                      let fileValues = try? file.resourceValues(forKeys: [
                        .isRegularFileKey, .isSymbolicLinkKey,
                        .contentModificationDateKey,
                      ]),
                      fileValues.isRegularFile == true,
                      fileValues.isSymbolicLink != true,
                      (fileValues.contentModificationDate ?? .distantFuture)
                        < cutoff
                else { continue }
                try? FileManager.default.removeItem(at: file)
            }
            if activeFiles == nil,
               (values.contentModificationDate ?? .distantFuture) < cutoff
            {
                discardOwnedAttachmentDirectory(directory, root: root)
            }
        }
    }

    private static func ordinaryAttachmentOwnership(
        _ db: OpaquePointer
    ) throws -> [String: Set<String>] {
        let sql = """
            SELECT a.directory_name, o.staged_name
            FROM ordinary_attachment_accounts a
            LEFT JOIN (
                SELECT account_id, staged_name FROM ordinary_attachment_outbox
                UNION ALL SELECT account_id, staged_name FROM composer_media_draft_files
            ) o ON o.account_id = a.account_id
            """
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        var result: [String: Set<String>] = [:]
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return result }
            guard step == SQLITE_ROW,
                  let directoryBytes = sqlite3_column_text(statement, 0)
            else { throw DatabaseError.decode }
            let directory = String(cString: directoryBytes)
            if result[directory] == nil { result[directory] = [] }
            if let fileBytes = sqlite3_column_text(statement, 1) {
                result[directory, default: []].insert(
                    String(cString: fileBytes)
                )
            }
        }
    }

    private static func configure(
        _ db: OpaquePointer,
        usesPersistentFile: Bool
    ) throws {
        let busyStatus = sqlite3_busy_timeout(db, 5_000)
        guard busyStatus == SQLITE_OK else {
            throw DatabaseError.execute(
                code: busyStatus,
                message: String(cString: sqlite3_errmsg(db)),
                sql: "sqlite3_busy_timeout"
            )
        }
        try execute(db, "PRAGMA foreign_keys = ON")
        try execute(db, "PRAGMA secure_delete = ON")
        try execute(db, "PRAGMA trusted_schema = OFF")
        try execute(db, "PRAGMA mmap_size = 0")
        try execute(db, "PRAGMA cell_size_check = ON")
        try execute(db, "PRAGMA journal_mode = WAL")
        try execute(db, "PRAGMA synchronous = NORMAL")
        try execute(db, "PRAGMA temp_store = MEMORY")
        let snapshot = try privacyConfigurationSnapshot(db)
        guard snapshot.foreignKeysEnabled,
              snapshot.secureDeleteEnabled,
              !snapshot.trustedSchemaEnabled,
              snapshot.cellSizeCheckEnabled,
              snapshot.synchronousMode == 1,
              snapshot.temporaryStoreMode == 2,
              usesPersistentFile
                ? snapshot.memoryMapSize == 0
                    && snapshot.journalMode == "wal"
                : snapshot.memoryMapSize == nil
                    && snapshot.journalMode == "memory"
        else {
            throw DatabaseError.execute(
                code: SQLITE_ERROR,
                message: "Required SQLite privacy configuration is unavailable",
                sql: "PRAGMA privacy configuration"
            )
        }
    }

    private static func privacyConfigurationSnapshot(
        _ db: OpaquePointer
    ) throws -> SQLitePrivacyConfigurationSnapshot {
        SQLitePrivacyConfigurationSnapshot(
            foreignKeysEnabled: try pragmaInteger(
                db,
                sql: "PRAGMA foreign_keys"
            ) == 1,
            secureDeleteEnabled: try pragmaInteger(
                db,
                sql: "PRAGMA secure_delete"
            ) == 1,
            trustedSchemaEnabled: try pragmaInteger(
                db,
                sql: "PRAGMA trusted_schema"
            ) == 1,
            memoryMapSize: try pragmaOptionalInteger(
                db,
                sql: "PRAGMA mmap_size"
            ),
            cellSizeCheckEnabled: try pragmaInteger(
                db,
                sql: "PRAGMA cell_size_check"
            ) == 1,
            journalMode: try pragmaText(
                db,
                sql: "PRAGMA journal_mode"
            ).lowercased(),
            synchronousMode: try pragmaInteger(
                db,
                sql: "PRAGMA synchronous"
            ),
            temporaryStoreMode: try pragmaInteger(
                db,
                sql: "PRAGMA temp_store"
            )
        )
    }

    private static func pragmaInteger(
        _ db: OpaquePointer,
        sql: String
    ) throws -> Int64 {
        guard let value = try pragmaOptionalInteger(db, sql: sql) else {
            throw DatabaseError.execute(
                code: SQLITE_ERROR,
                message: "Required SQLite pragma is unavailable",
                sql: sql
            )
        }
        return value
    }

    private static func pragmaOptionalInteger(
        _ db: OpaquePointer,
        sql: String
    ) throws -> Int64? {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return nil }
        guard step == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER
        else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        return sqlite3_column_int64(statement, 0)
    }

    private static func pragmaText(
        _ db: OpaquePointer,
        sql: String
    ) throws -> String {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        let step = sqlite3_step(statement)
        guard step == SQLITE_ROW,
              let bytes = sqlite3_column_text(statement, 0)
        else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        return String(cString: bytes)
    }

    private static func rejectVirtualTables(_ db: OpaquePointer) throws {
        let count = try scalarInteger(
            db,
            sql: """
                SELECT COUNT(*)
                FROM sqlite_master
                WHERE type = 'table'
                  AND lower(ltrim(sql)) LIKE 'create virtual table%'
                """
        )
        guard count == 0 else {
            throw DatabaseError.execute(
                code: SQLITE_SCHEMA,
                message: "Virtual tables are outside the secure-delete model",
                sql: "sqlite_master virtual-table audit"
            )
        }
    }

    private static func scalarInteger(
        _ db: OpaquePointer,
        sql: String
    ) throws -> Int64 {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(
                code: status,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        defer { sqlite3_finalize(statement) }
        let step = sqlite3_step(statement)
        guard step == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER
        else {
            throw DatabaseError.execute(
                code: step,
                message: String(cString: sqlite3_errmsg(db)),
                sql: sql
            )
        }
        return sqlite3_column_int64(statement, 0)
    }

    private static func migrate(_ db: OpaquePointer) throws {
        var version = pragmaVersion(db)
        guard version <= currentSchemaVersion else {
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
        if version < 7 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS ordinary_attachment_accounts(
                        account_id TEXT NOT NULL PRIMARY KEY,
                        directory_name TEXT NOT NULL UNIQUE,
                        created_at REAL NOT NULL,
                        CHECK(length(account_id) BETWEEN 1 AND 512),
                        CHECK(length(directory_name) = 44)
                    ) WITHOUT ROWID;

                    CREATE TABLE IF NOT EXISTS ordinary_attachment_outbox(
                        account_id TEXT NOT NULL,
                        chat_id TEXT NOT NULL,
                        client_id TEXT NOT NULL,
                        staged_name TEXT NOT NULL UNIQUE,
                        byte_count INTEGER NOT NULL
                            CHECK(byte_count BETWEEN 1 AND 104857600),
                        payload BLOB NOT NULL,
                        created_at REAL NOT NULL,
                        PRIMARY KEY(account_id, chat_id, client_id),
                        FOREIGN KEY(account_id)
                            REFERENCES ordinary_attachment_accounts(account_id)
                            ON DELETE CASCADE,
                        CHECK(length(account_id) BETWEEN 1 AND 512),
                        CHECK(length(chat_id) BETWEEN 1 AND 512),
                        CHECK(length(client_id) BETWEEN 1 AND 512),
                        CHECK(length(staged_name) = 47),
                        CHECK(length(payload) BETWEEN 1 AND 524288)
                    ) WITHOUT ROWID;
                    CREATE INDEX IF NOT EXISTS ordinary_attachment_chat
                    ON ordinary_attachment_outbox(account_id, chat_id, created_at);

                    PRAGMA user_version = 7;
                    """
                )
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 8 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS processed_events(
                        account_id TEXT NOT NULL,
                        event_id TEXT NOT NULL,
                        processed_at REAL NOT NULL,
                        realtime_cursor INTEGER
                            CHECK(
                                realtime_cursor IS NULL
                                OR realtime_cursor >= 0
                            ),
                        PRIMARY KEY(account_id, event_id)
                    ) WITHOUT ROWID;

                    CREATE TABLE IF NOT EXISTS realtime_quarantine(
                        account_id TEXT NOT NULL,
                        event_id TEXT NOT NULL,
                        realtime_cursor INTEGER NOT NULL
                            CHECK(realtime_cursor >= 0),
                        event_name TEXT NOT NULL,
                        observed_at REAL NOT NULL,
                        PRIMARY KEY(account_id, event_id),
                        FOREIGN KEY(account_id, event_id)
                            REFERENCES processed_events(account_id, event_id)
                            ON DELETE CASCADE,
                        CHECK(length(account_id) BETWEEN 1 AND 512),
                        CHECK(length(event_id) BETWEEN 1 AND 256),
                        CHECK(length(event_name) BETWEEN 1 AND 64)
                    ) WITHOUT ROWID;
                    CREATE INDEX IF NOT EXISTS realtime_quarantine_order
                    ON realtime_quarantine(
                        account_id, realtime_cursor DESC, event_id DESC
                    );
                    CREATE INDEX IF NOT EXISTS processed_realtime_order
                    ON processed_events(
                        account_id, realtime_cursor DESC, event_id DESC
                    ) WHERE realtime_cursor IS NOT NULL;

                    PRAGMA user_version = 8;
                    """
                )
                try execute(db, "COMMIT")
                version = 8
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 9 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                // The revision is independent from the WebSocket cursor: a
                // replay-reset/control invalidation can re-require the same
                // scope without consuming an event. In-flight REST work must
                // observe that causal change before clearing anything.
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS realtime_state(
                        account_id TEXT NOT NULL PRIMARY KEY,
                        applied_cursor INTEGER,
                        pending_scopes BLOB NOT NULL,
                        updated_at REAL NOT NULL,
                        reconciliation_revision INTEGER NOT NULL DEFAULT 0
                            CHECK(reconciliation_revision >= 0),
                        CHECK(applied_cursor IS NULL OR applied_cursor >= 0)
                    ) WITHOUT ROWID;
                    """
                )
                if !tableHasColumn(
                    db,
                    table: "realtime_state",
                    column: "reconciliation_revision"
                ) {
                    try execute(
                        db,
                        """
                        ALTER TABLE realtime_state
                        ADD COLUMN reconciliation_revision INTEGER NOT NULL
                            DEFAULT 0
                            CHECK(reconciliation_revision >= 0)
                        """
                    )
                }
                try execute(db, "PRAGMA user_version = 9")
                try execute(db, "COMMIT")
                version = 9
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 10 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(
                    db,
                    """
                    CREATE TABLE IF NOT EXISTS app_navigation_restoration(
                        account_id TEXT NOT NULL PRIMARY KEY,
                        schema_version INTEGER NOT NULL
                            CHECK(schema_version = 1),
                        saved_at_ms INTEGER NOT NULL
                            CHECK(saved_at_ms BETWEEN 1 AND 253402300799999),
                        payload BLOB NOT NULL,
                        CHECK(
                            length(CAST(account_id AS BLOB))
                                BETWEEN 1 AND 512
                        ),
                        CHECK(length(payload) BETWEEN 1 AND 2048)
                    ) WITHOUT ROWID;
                    PRAGMA user_version = 10;
                    """
                )
                try execute(db, "COMMIT")
                version = 10
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 11 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                // Keep the exact null-sequence ordering used by history:
                // optimistic rows sort after sequenced messages in the UI.
                // The old raw-sequence index required sorting the whole chat
                // before LIMIT, including when loading a deep cursor page.
                try execute(db, """
                    CREATE INDEX IF NOT EXISTS messages_history_page
                    ON messages(
                        account_id, chat_id,
                        COALESCE(sequence, 9223372036854775807) DESC,
                        created_at DESC, stable_id DESC
                    );
                    DROP INDEX IF EXISTS messages_page;
                    PRAGMA user_version = 11;
                    """)
                try execute(db, "COMMIT")
                version = 11
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 12 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                if !tableHasColumn(db, table: "messages", column: "outbox_pending") {
                    try execute(db, """
                        ALTER TABLE messages ADD COLUMN outbox_pending INTEGER
                            NOT NULL DEFAULT 0 CHECK(outbox_pending IN (0, 1))
                        """)
                }
                try backfillPendingOutbox(db)
                try execute(db, """
                    CREATE INDEX IF NOT EXISTS messages_outbox_pending
                    ON messages(account_id, chat_id, created_at, client_id)
                    WHERE outbox_pending = 1;
                    CREATE TABLE IF NOT EXISTS message_outbox_retries(
                        account_id TEXT NOT NULL,
                        chat_id TEXT NOT NULL,
                        client_id TEXT NOT NULL,
                        attempt_count INTEGER NOT NULL CHECK(attempt_count >= 0),
                        next_attempt_at REAL NOT NULL,
                        PRIMARY KEY(account_id, chat_id, client_id),
                        FOREIGN KEY(account_id, chat_id, client_id)
                            REFERENCES messages(account_id, chat_id, client_id)
                            ON DELETE CASCADE
                    ) WITHOUT ROWID;
                    PRAGMA user_version = 12;
                    """)
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 13 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                    CREATE TABLE IF NOT EXISTS composer_media_drafts(
                        account_id TEXT NOT NULL,
                        chat_id TEXT NOT NULL,
                        draft_id TEXT NOT NULL,
                        payload BLOB NOT NULL,
                        updated_at REAL NOT NULL,
                        PRIMARY KEY(account_id, chat_id),
                        FOREIGN KEY(account_id) REFERENCES ordinary_attachment_accounts(account_id)
                            ON DELETE CASCADE
                    ) WITHOUT ROWID;
                    CREATE TABLE IF NOT EXISTS composer_media_draft_files(
                        account_id TEXT NOT NULL,
                        chat_id TEXT NOT NULL,
                        slot INTEGER NOT NULL CHECK(slot >= 0 AND slot < 10),
                        staged_name TEXT NOT NULL,
                        byte_count INTEGER NOT NULL CHECK(byte_count > 0),
                        PRIMARY KEY(account_id, chat_id, slot),
                        UNIQUE(account_id, staged_name),
                        FOREIGN KEY(account_id, chat_id) REFERENCES composer_media_drafts(account_id, chat_id)
                            ON DELETE CASCADE
                    ) WITHOUT ROWID;
                    PRAGMA user_version = 13;
                    """)
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 14 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                if !tableHasColumn(db, table: "messages", column: "rest_text_dispatch") {
                    try execute(db, "ALTER TABLE messages ADD COLUMN rest_text_dispatch TEXT")
                }
                try execute(db, "PRAGMA user_version = 14")
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 15 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                if !tableHasColumn(db, table: "ordinary_attachment_outbox", column: "rest_attachment_dispatch") {
                    try execute(db, "ALTER TABLE ordinary_attachment_outbox ADD COLUMN rest_attachment_dispatch TEXT")
                }
                try execute(db, "PRAGMA user_version = 15")
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 16 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, FeedCommandRecord.createTable)
                try execute(db, "PRAGMA user_version = 16")
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
        if version < 17 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, ServerCommentDraft.createTable)
                if tableHasColumn(db, table: "feed_command_outbox", column: "comment_id") {
                    try execute(db, "ALTER TABLE feed_command_outbox RENAME TO feed_command_outbox_v16")
                    try execute(db, FeedCommandRecord.createTable)
                    try execute(db, """
                        INSERT INTO feed_command_outbox(account_id, post_id, kind, target_id, operation_id, owner, generation, intent, state)
                        SELECT account_id, post_id, kind, comment_id, operation_id, owner, generation, intent, state
                        FROM feed_command_outbox_v16
                        """)
                    try execute(db, "DROP TABLE feed_command_outbox_v16")
                }
                try execute(db, "PRAGMA user_version = 17")
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
    }

    private static func backfillPendingOutbox(_ db: OpaquePointer) throws {
        // Decode only the two existing payload fields. This avoids depending
        // on SQLite JSON extensions and does not retain history in memory.
        struct Projection: Decodable {
            let isOutgoing: Bool
            let deliveryState: MessageDeliveryState
        }
        try execute(db, "UPDATE messages SET outbox_pending = 0 WHERE outbox_pending <> 0")
        let selectSQL = "SELECT account_id, chat_id, stable_id, payload FROM messages"
        let updateSQL = """
            UPDATE messages SET outbox_pending = ?
            WHERE account_id = ? AND chat_id = ? AND stable_id = ?
            """
        func prepare(_ sql: String) throws -> OpaquePointer {
            var statement: OpaquePointer?
            let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
            guard status == SQLITE_OK, let statement else {
                throw DatabaseError.prepare(
                    code: status,
                    message: String(cString: sqlite3_errmsg(db))
                )
            }
            return statement
        }
        let select = try prepare(selectSQL)
        defer { sqlite3_finalize(select) }
        let update = try prepare(updateSQL)
        defer { sqlite3_finalize(update) }
        let decoder = JSONDecoder()
        while true {
            let step = sqlite3_step(select)
            if step == SQLITE_DONE { return }
            guard step == SQLITE_ROW else { throw DatabaseError.decode }
            let payload: Data
            if let bytes = sqlite3_column_blob(select, 3) {
                payload = Data(bytes: bytes, count: Int(sqlite3_column_bytes(select, 3)))
            } else {
                payload = Data()
            }
            // An unreadable historical payload must not prevent opening the
            // whole account or become an automatically sendable row. Preserve
            // its bytes and leave it outside the outbox projection.
            let projection = try? decoder.decode(Projection.self, from: payload)
            let pending = projection?.isOutgoing == true
                && (projection?.deliveryState == .queued
                    || projection?.deliveryState == .submitting)
            guard pending else { continue }
            sqlite3_reset(update)
            sqlite3_clear_bindings(update)
            var status = sqlite3_bind_int(update, 1, 1)
            for column in 0..<3 {
                guard let text = sqlite3_column_text(select, Int32(column)) else {
                    throw DatabaseError.decode
                }
                let bindStatus = sqlite3_bind_text(
                    update, Int32(column + 2),
                    UnsafeRawPointer(text).assumingMemoryBound(to: CChar.self),
                    -1, nexusSQLiteTransient
                )
                if bindStatus != SQLITE_OK { status = bindStatus }
            }
            guard status == SQLITE_OK else { throw DatabaseError.bind(code: status) }
            let updateStatus = sqlite3_step(update)
            guard updateStatus == SQLITE_DONE else {
                throw DatabaseError.execute(
                    code: updateStatus,
                    message: String(cString: sqlite3_errmsg(db)),
                    sql: updateSQL
                )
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

    private static func tableHasColumn(
        _ db: OpaquePointer,
        table: String,
        column: String
    ) -> Bool {
        // Callers pass only compile-time schema identifiers. Keeping the
        // allowlist here prevents this helper from becoming dynamic SQL.
        guard (table == "realtime_state" && column == "reconciliation_revision")
                || (table == "messages" && ["outbox_pending", "rest_text_dispatch"].contains(column))
                || (table == "ordinary_attachment_outbox" && column == "rest_attachment_dispatch")
                || (table == "feed_command_outbox" && column == "comment_id")
        else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "PRAGMA table_info(\(table))",
            -1,
            &statement,
            nil
        ) == SQLITE_OK,
              let statement
        else { return false }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let name = sqlite3_column_text(statement, 1) else {
                continue
            }
            if String(cString: name) == column { return true }
        }
        return false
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
        let expected = FileProtectionType.completeUntilFirstUserAuthentication
        #if targetEnvironment(simulator)
        try? fileManager.setAttributes(
            [.protectionKey: expected],
            ofItemAtPath: path
        )
        #else
        try fileManager.setAttributes(
            [.protectionKey: expected],
            ofItemAtPath: path
        )
        let attributes = try fileManager.attributesOfItem(atPath: path)
        guard matchesFileProtection(
            attributes[.protectionKey],
            expected: expected
        )
        else {
            throw DatabaseError.open(
                code: SQLITE_CANTOPEN,
                message: "Database file protection is unavailable"
            )
        }
        #endif
    }
    #endif

    static func matchesFileProtection(
        _ value: Any?,
        expected: FileProtectionType
    ) -> Bool {
        if let typed = value as? FileProtectionType {
            return typed == expected
        }
        if let raw = value as? String {
            return raw == expected.rawValue
        }
        return false
    }

    private func truncateWriteAheadLog() throws {
        guard path != ":memory:" else { return }
        let db = try database()
        var logFrameCount: Int32 = -1
        var checkpointedFrameCount: Int32 = -1
        let status = sqlite3_wal_checkpoint_v2(
            db,
            nil,
            SQLITE_CHECKPOINT_TRUNCATE,
            &logFrameCount,
            &checkpointedFrameCount
        )
        try Self.validateTruncateCheckpoint(
            status: status,
            logFrameCount: logFrameCount,
            checkpointedFrameCount: checkpointedFrameCount,
            message: String(cString: sqlite3_errmsg(db))
        )
        try Self.applyFileProtectionIfNeeded(path: path)
    }

    static func validateTruncateCheckpoint(
        status: Int32,
        logFrameCount: Int32,
        checkpointedFrameCount: Int32,
        message: String
    ) throws {
        let operation = "sqlite3_wal_checkpoint_v2(TRUNCATE)"
        guard status == SQLITE_OK else {
            throw DatabaseError.execute(
                code: status,
                message: message,
                sql: operation
            )
        }
        guard logFrameCount >= 0, checkpointedFrameCount >= 0 else {
            throw DatabaseError.execute(
                code: SQLITE_ERROR,
                message: "SQLite connection is not using a WAL journal",
                sql: operation
            )
        }
        guard logFrameCount == 0, checkpointedFrameCount == 0 else {
            // A busy handler may allow checkpoint APIs to return SQLITE_OK
            // after making only partial progress. Treat that result exactly as
            // a retryable busy outcome; privacy cleanup is complete only after
            // TRUNCATE reports the documented zero/zero result.
            throw DatabaseError.execute(
                code: SQLITE_BUSY,
                message: "WAL truncation was incomplete",
                sql: operation
            )
        }
    }

    private func database() throws -> OpaquePointer {
        guard let connection = handle.pointer else {
            throw DatabaseError.closed
        }
        return connection
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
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
        try withBoundStatement(sql, bindings: bindings) { statement in
            let step = sqlite3_step(statement)
            guard step == SQLITE_DONE || step == SQLITE_ROW else {
                throw DatabaseError.execute(
                    code: step,
                    message: String(cString: sqlite3_errmsg(sqlite3_db_handle(statement))),
                    sql: sql
                )
            }
        }
    }

    func withBoundStatement<T>(
        _ sql: String,
        bindings: [DatabaseValue],
        _ operation: (OpaquePointer) throws -> T
    ) throws -> T {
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
        return try operation(statement)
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

    private func strings(
        _ sql: String,
        bindings: [DatabaseValue]
    ) throws -> [String] {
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
        var values: [String] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return values }
            guard step == SQLITE_ROW,
                  let value = sqlite3_column_text(statement, 0)
            else { throw DatabaseError.decode }
            values.append(String(cString: value))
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

enum DatabaseValue {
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
