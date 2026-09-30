import Foundation
import SQLite3
import Testing
import NexusDomain
@testable import NexusPersistence

@Suite("SQLite privacy hardening", .serialized)
struct SQLitePrivacyHardeningTests {
    @Test("Every persistent connection verifies the privacy pragmas")
    func verifiedPrivacyPragmas() async throws {
        let fixture = try SQLitePrivacyFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath)

        let snapshot = try await database.sqlitePrivacyConfigurationSnapshot()

        #expect(snapshot.foreignKeysEnabled)
        #expect(snapshot.secureDeleteEnabled)
        #expect(!snapshot.trustedSchemaEnabled)
        #expect(snapshot.memoryMapSize == 0)
        #expect(snapshot.cellSizeCheckEnabled)
        #expect(snapshot.journalMode == "wal")
        #expect(snapshot.synchronousMode == 1)
        #expect(snapshot.temporaryStoreMode == 2)
    }

    @Test("The application database directory is local-only and not a symlink")
    func databaseDirectoryBackupExclusion() throws {
        let fixture = try SQLitePrivacyFixture()
        defer { fixture.remove() }

        let first = try NexusDatabase.prepareApplicationDatabaseDirectory(
            applicationSupportRoot: fixture.root
        )
        let second = try NexusDatabase.prepareApplicationDatabaseDirectory(
            applicationSupportRoot: fixture.root
        )
        let values = try second.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .isExcludedFromBackupKey,
        ])

        #expect(first == second)
        #expect(second.lastPathComponent == "NexusNative")
        #expect(values.isDirectory == true)
        #expect(values.isSymbolicLink != true)
        #expect(values.isExcludedFromBackup == true)
        #if os(iOS) && !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(
            atPath: second.path
        )
        #expect(
            NexusDatabase.matchesFileProtection(
                attributes[.protectionKey],
                expected: .completeUntilFirstUserAuthentication
            )
        )
        #endif
    }

    @Test("File protection readback accepts typed and raw exact values only")
    func fileProtectionReadbackNormalization() {
        let expected =
            FileProtectionType.completeUntilFirstUserAuthentication

        #expect(NexusDatabase.matchesFileProtection(
            expected,
            expected: expected
        ))
        #expect(NexusDatabase.matchesFileProtection(
            expected.rawValue,
            expected: expected
        ))
        #expect(!NexusDatabase.matchesFileProtection(
            FileProtectionType.complete,
            expected: expected
        ))
        #expect(!NexusDatabase.matchesFileProtection(
            FileProtectionType.complete.rawValue,
            expected: expected
        ))
        #expect(!NexusDatabase.matchesFileProtection(
            nil,
            expected: expected
        ))
    }

    @Test("A database containing a virtual table is rejected")
    func virtualTableFailsClosed() throws {
        let fixture = try SQLitePrivacyFixture()
        defer { fixture.remove() }
        try createVirtualTableDatabase(at: fixture.databasePath)

        #expect(throws: DatabaseError.execute(
            code: SQLITE_SCHEMA,
            message: "Virtual tables are outside the secure-delete model",
            sql: "sqlite_master virtual-table audit"
        )) {
            _ = try NexusDatabase(path: fixture.databasePath)
        }
    }

    @Test("TRUNCATE checkpoint validation surfaces busy and partial results")
    func truncateCheckpointResultValidation() throws {
        try NexusDatabase.validateTruncateCheckpoint(
            status: SQLITE_OK,
            logFrameCount: 0,
            checkpointedFrameCount: 0,
            message: "not an error"
        )
        #expect(throws: DatabaseError.execute(
            code: SQLITE_BUSY,
            message: "database is busy",
            sql: "sqlite3_wal_checkpoint_v2(TRUNCATE)"
        )) {
            try NexusDatabase.validateTruncateCheckpoint(
                status: SQLITE_BUSY,
                logFrameCount: 4,
                checkpointedFrameCount: 2,
                message: "database is busy"
            )
        }
        #expect(throws: DatabaseError.execute(
            code: SQLITE_BUSY,
            message: "WAL truncation was incomplete",
            sql: "sqlite3_wal_checkpoint_v2(TRUNCATE)"
        )) {
            try NexusDatabase.validateTruncateCheckpoint(
                status: SQLITE_OK,
                logFrameCount: 4,
                checkpointedFrameCount: 2,
                message: "not an error"
            )
        }
        #expect(throws: DatabaseError.execute(
            code: SQLITE_ERROR,
            message: "SQLite connection is not using a WAL journal",
            sql: "sqlite3_wal_checkpoint_v2(TRUNCATE)"
        )) {
            try NexusDatabase.validateTruncateCheckpoint(
                status: SQLITE_OK,
                logFrameCount: -1,
                checkpointedFrameCount: -1,
                message: "not an error"
            )
        }
    }

    @Test("Account purge scrubs its marker while retaining another account")
    func accountPurgeScrubsPersistentFilesAndPreservesIsolation() async throws {
        let fixture = try SQLitePrivacyFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath)
        let purgedAccount = AccountID("privacy-deleted")
        let retainedAccount = AccountID("privacy-retained")
        let purgedChat = ChatID("deleted-chat")
        let retainedChat = ChatID("retained-chat")
        let deletedMarker = "NEXUS_PURGED_SECRET_\(UUID().uuidString)"
        let retainedMarker = "NEXUS_RETAINED_SECRET_\(UUID().uuidString)"
        try await database.saveDraft(
            deletedMarker,
            accountID: purgedAccount,
            chatID: purgedChat
        )
        try await database.saveDraft(
            retainedMarker,
            accountID: retainedAccount,
            chatID: retainedChat
        )

        try await database.purgeAccount(purgedAccount)

        #expect(try await database.draft(
            accountID: purgedAccount,
            chatID: purgedChat
        ) == nil)
        #expect(try await database.draft(
            accountID: retainedAccount,
            chatID: retainedChat
        ) == retainedMarker)
        try expectMarkerAbsentFromDatabaseFiles(
            deletedMarker,
            databasePath: fixture.databasePath
        )
    }

    @Test("Emergency purge scrubs every account marker")
    func allAccountPurgeScrubsPersistentFiles() async throws {
        let fixture = try SQLitePrivacyFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath)
        let first = AccountID("privacy-first")
        let second = AccountID("privacy-second")
        let firstChat = ChatID("first-chat")
        let secondChat = ChatID("second-chat")
        let firstMarker = "NEXUS_PURGE_ALL_FIRST_\(UUID().uuidString)"
        let secondMarker = "NEXUS_PURGE_ALL_SECOND_\(UUID().uuidString)"
        try await database.saveDraft(
            firstMarker,
            accountID: first,
            chatID: firstChat
        )
        try await database.saveDraft(
            secondMarker,
            accountID: second,
            chatID: secondChat
        )

        try await database.purgeAllAccounts()

        #expect(try await database.draft(
            accountID: first,
            chatID: firstChat
        ) == nil)
        #expect(try await database.draft(
            accountID: second,
            chatID: secondChat
        ) == nil)
        try expectMarkerAbsentFromDatabaseFiles(
            firstMarker,
            databasePath: fixture.databasePath
        )
        try expectMarkerAbsentFromDatabaseFiles(
            secondMarker,
            databasePath: fixture.databasePath
        )
    }
}

private struct SQLitePrivacyFixture {
    let root: URL
    let databasePath: String

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(
            path: "nexus-sqlite-privacy-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: false
        )
        databasePath = root.appending(path: "database.sqlite").path
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private func createVirtualTableDatabase(at path: String) throws {
    var database: OpaquePointer?
    let openStatus = sqlite3_open_v2(
        path,
        &database,
        SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
        nil
    )
    guard openStatus == SQLITE_OK, let database else {
        throw SQLitePrivacyTestError.sqlite(openStatus)
    }
    defer { sqlite3_close(database) }
    let status = sqlite3_exec(
        database,
        "CREATE VIRTUAL TABLE privacy_probe USING fts5(secret)",
        nil,
        nil,
        nil
    )
    guard status == SQLITE_OK else {
        throw SQLitePrivacyTestError.sqlite(status)
    }
}

private func expectMarkerAbsentFromDatabaseFiles(
    _ marker: String,
    databasePath: String
) throws {
    let markerData = Data(marker.utf8)
    for suffix in ["", "-wal", "-shm"] {
        let url = URL(fileURLWithPath: databasePath + suffix)
        guard FileManager.default.fileExists(atPath: url.path) else {
            continue
        }
        let contents = try Data(contentsOf: url, options: .uncached)
        #expect(contents.range(of: markerData) == nil)
    }
}

private enum SQLitePrivacyTestError: Error {
    case sqlite(Int32)
}
