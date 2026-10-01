import Foundation
import NexusDomain
import SQLite3
import Testing
@testable import NexusPersistence

@Suite("App navigation restoration persistence", .serialized)
struct AppNavigationRestorationPersistenceTests {
    @Test("Records are exact-account isolated and survive a reopen")
    func roundTripIsolationAndReopen() async throws {
        let fixture = try NavigationPersistenceFixture("round-trip")
        defer { fixture.remove() }
        let firstAccount = AccountID("navigation-account-a")
        let secondAccount = AccountID("navigation-account-b")
        let first = record(
            accountID: firstAccount,
            timestamp: 100,
            payload: Data("first-route".utf8)
        )
        let second = record(
            accountID: secondAccount,
            timestamp: 200,
            payload: Data("second-route".utf8)
        )

        do {
            let database = try NexusDatabase(path: fixture.path)
            #expect(try await database.replaceAppNavigationRestoration(first))
            #expect(try await database.replaceAppNavigationRestoration(second))
            #expect(try await database.appNavigationRestoration(
                accountID: firstAccount
            ) == first)
            #expect(try await database.appNavigationRestoration(
                accountID: secondAccount
            ) == second)
        }

        let reopened = try NexusDatabase(path: fixture.path)
        #expect(try await reopened.appNavigationRestoration(
            accountID: firstAccount
        ) == first)
        #expect(try await reopened.appNavigationRestoration(
            accountID: secondAccount
        ) == second)
        #expect(!String(describing: first).contains("first-route"))
        #expect(!String(describing: first).contains(firstAccount.rawValue))
    }

    @Test("String and reflection diagnostics redact account and payload")
    func diagnosticReflectionIsRedacted() {
        let accountMarker = "navigation-private-account"
        let payloadMarker = "navigation-private-anchor"
        let value = record(
            accountID: AccountID(accountMarker),
            timestamp: 100,
            payload: Data(payloadMarker.utf8)
        )
        let childValues = Mirror(reflecting: value).children
            .map { String(reflecting: $0.value) }
            .joined(separator: "|")
        var dumpValue = ""
        dump(value, to: &dumpValue)

        for diagnostic in [
            String(describing: value),
            String(reflecting: value),
            childValues,
            dumpValue,
        ] {
            #expect(!diagnostic.contains(accountMarker))
            #expect(!diagnostic.contains(payloadMarker))
        }
    }

    @Test("Older and equal-different writes cannot win an ABA race")
    func monotonicTimestampCAS() async throws {
        let fixture = try NavigationPersistenceFixture("timestamp-cas")
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let accountID = AccountID("navigation-cas-account")
        let newest = record(
            accountID: accountID,
            timestamp: 500,
            payload: Data("newest".utf8)
        )
        let older = record(
            accountID: accountID,
            timestamp: 499,
            payload: Data("older".utf8)
        )
        let equalDifferent = record(
            accountID: accountID,
            timestamp: 500,
            payload: Data("different".utf8)
        )

        #expect(try await database.replaceAppNavigationRestoration(newest))
        #expect(!(try await database.replaceAppNavigationRestoration(older)))
        #expect(!(try await database.replaceAppNavigationRestoration(
            equalDifferent
        )))
        #expect(try await database.appNavigationRestoration(
            accountID: accountID
        ) == newest)
    }

    @Test("Navigation records use the exact shared account-ID boundary")
    func exactAccountIdentifierBoundary() async throws {
        let fixture = try NavigationPersistenceFixture("account-boundary")
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let invalidIDs = [
            " padded-navigation-account ",
            "navigation\u{0000}control",
            String(repeating: "x", count: 161),
        ]

        for invalidID in invalidIDs {
            let accountID = AccountID(invalidID)
            let value = record(
                accountID: accountID,
                timestamp: 1,
                payload: Data("route".utf8)
            )
            await #expect(throws: DatabaseError.decode) {
                _ = try await database.replaceAppNavigationRestoration(value)
            }
            await #expect(throws: DatabaseError.decode) {
                _ = try await database.appNavigationRestoration(
                    accountID: accountID
                )
            }
            await #expect(throws: DatabaseError.decode) {
                _ = try await database.removeAppNavigationRestoration(
                    matching: value
                )
            }
        }

        let boundary = AccountID(String(repeating: "y", count: 160))
        let accepted = record(
            accountID: boundary,
            timestamp: 2,
            payload: Data("boundary-route".utf8)
        )
        #expect(try await database.replaceAppNavigationRestoration(accepted))
        #expect(try await database.appNavigationRestoration(
            accountID: boundary
        ) == accepted)
        #expect(try await database.removeAppNavigationRestoration(
            matching: accepted
        ))
    }

    @Test("A version-nine install migrates additively and reopens")
    func versionNineInstallOverAndReopen() async throws {
        let fixture = try NavigationPersistenceFixture("install-over")
        defer { fixture.remove() }
        let accountID = AccountID("navigation-migration-account")
        let chatID = ChatID("navigation-migration-chat")

        do {
            let current = try NexusDatabase(path: fixture.path)
            try await current.saveDraft(
                "migration-draft",
                accountID: accountID,
                chatID: chatID
            )
        }
        try downgradeNavigationFixtureToVersionNine(at: fixture.path)

        do {
            let migrated = try NexusDatabase(path: fixture.path)
            #expect(try await migrated.draft(
                accountID: accountID,
                chatID: chatID
            ) == "migration-draft")
            #expect(try await migrated.replaceAppNavigationRestoration(record(
                accountID: accountID,
                timestamp: 1_000,
                payload: Data("migrated-route".utf8)
            )))
        }

        let reopened = try NexusDatabase(path: fixture.path)
        #expect(try await reopened.appNavigationRestoration(
            accountID: accountID
        )?.payload == Data("migrated-route".utf8))
        #expect(try rawUserVersion(at: fixture.path) == NexusDatabase.currentSchemaVersion)
    }

    @Test("SQLite enforces account, version, timestamp and payload bounds")
    func schemaChecksRejectInvalidRows() throws {
        let fixture = try NavigationPersistenceFixture("schema-checks")
        defer { fixture.remove() }
        do { _ = try NexusDatabase(path: fixture.path) }

        #expect(try rawInsert(
            at: fixture.path,
            accountID: String(repeating: "a", count: 513),
            version: 1,
            timestamp: 1,
            payload: Data([1])
        ) == SQLITE_CONSTRAINT)
        #expect(try rawInsert(
            at: fixture.path,
            accountID: "bad-version",
            version: 2,
            timestamp: 1,
            payload: Data([1])
        ) == SQLITE_CONSTRAINT)
        #expect(try rawInsert(
            at: fixture.path,
            accountID: "bad-time",
            version: 1,
            timestamp: 0,
            payload: Data([1])
        ) == SQLITE_CONSTRAINT)
        #expect(try rawInsert(
            at: fixture.path,
            accountID: "excessive-time",
            version: 1,
            timestamp: 253_402_300_800_000,
            payload: Data([1])
        ) == SQLITE_CONSTRAINT)
        #expect(try rawInsert(
            at: fixture.path,
            accountID: "empty-payload",
            version: 1,
            timestamp: 1,
            payload: Data()
        ) == SQLITE_CONSTRAINT)
        #expect(try rawInsert(
            at: fixture.path,
            accountID: "large-payload",
            version: 1,
            timestamp: 1,
            payload: Data(repeating: 1, count: 2_049)
        ) == SQLITE_CONSTRAINT)
    }

    @Test("A structurally corrupt row is cleared under the account permit")
    func structuralCorruptionIsAtomicallyCleared() async throws {
        let fixture = try NavigationPersistenceFixture("structural-corrupt")
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let accountID = AccountID("navigation-corrupt-row")
        try rawInsertTextPayload(
            at: fixture.path,
            accountID: accountID.rawValue
        )
        #expect(try rawNavigationRowCount(
            at: fixture.path,
            accountID: accountID.rawValue
        ) == 1)

        #expect(try await database.appNavigationRestoration(
            accountID: accountID
        ) == nil)
        #expect(try rawNavigationRowCount(
            at: fixture.path,
            accountID: accountID.rawValue
        ) == 0)
    }

    @Test("Logout quarantine denies late save and clear until awaited purge")
    func reversibleLogoutQuarantine() async throws {
        let fixture = try NavigationPersistenceFixture("logout-quarantine")
        defer { fixture.remove() }
        let owner = try NexusDatabase(path: fixture.path)
        let lateProducer = try NexusDatabase(path: fixture.path)
        let accountID = AccountID("navigation-logout-account")
        let original = record(
            accountID: accountID,
            timestamp: 100,
            payload: Data("logout-route".utf8)
        )
        #expect(try await owner.replaceAppNavigationRestoration(original))
        #expect(owner.quarantineAccountWritesForLogout(accountID))

        let late = record(
            accountID: accountID,
            timestamp: 101,
            payload: Data("late-route".utf8)
        )
        #expect(!(try await lateProducer.replaceAppNavigationRestoration(late)))
        #expect(!(try await lateProducer.removeAppNavigationRestoration(
            matching: original
        )))
        #expect(try await lateProducer.appNavigationRestoration(
            accountID: accountID
        ) == nil)
        #expect(try await owner.purgeLoggedOutAccount(accountID))
        owner.releaseAccountWriteQuarantineAfterLogout(accountID)

        #expect(try await owner.appNavigationRestoration(
            accountID: accountID
        ) == nil)
        #expect(try await owner.replaceAppNavigationRestoration(late))
    }

    @Test("A stale corrupt-record clear cannot delete a newer navigation row")
    func conditionalClearRejectsStaleSnapshot() async throws {
        let fixture = try NavigationPersistenceFixture("conditional-clear")
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let accountID = AccountID("navigation-clear-race")
        let stale = record(
            accountID: accountID,
            timestamp: 100,
            payload: Data("stale-corrupt-route".utf8)
        )
        let current = record(
            accountID: accountID,
            timestamp: 101,
            payload: Data("current-route".utf8)
        )

        #expect(try await database.replaceAppNavigationRestoration(stale))
        #expect(try await database.replaceAppNavigationRestoration(current))
        #expect(!(try await database.removeAppNavigationRestoration(
            matching: stale
        )))
        #expect(try await database.appNavigationRestoration(
            accountID: accountID
        ) == current)
        #expect(try await database.removeAppNavigationRestoration(
            matching: current
        ))
    }

    @Test("Permanent and all-account tombstones prevent resurrection")
    func deletionTombstonesAndPurgeIsolation() async throws {
        let fixture = try NavigationPersistenceFixture("deletion-tombstones")
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let lateProducer = try NexusDatabase(path: fixture.path)
        let firstAccount = AccountID("navigation-deleted")
        let secondAccount = AccountID("navigation-retained")
        let first = record(
            accountID: firstAccount,
            timestamp: 10,
            payload: Data("deleted-route".utf8)
        )
        let second = record(
            accountID: secondAccount,
            timestamp: 20,
            payload: Data("retained-route".utf8)
        )
        #expect(try await database.replaceAppNavigationRestoration(first))
        #expect(try await database.replaceAppNavigationRestoration(second))

        try await database.purgeAccount(firstAccount)
        #expect(try await database.appNavigationRestoration(
            accountID: firstAccount
        ) == nil)
        #expect(try await database.appNavigationRestoration(
            accountID: secondAccount
        ) == second)
        #expect(!(try await lateProducer.replaceAppNavigationRestoration(record(
            accountID: firstAccount,
            timestamp: 30,
            payload: Data("resurrection".utf8)
        ))))

        try await database.purgeAllAccounts()
        #expect(try await database.appNavigationRestoration(
            accountID: secondAccount
        ) == nil)
        #expect(!(try await lateProducer.replaceAppNavigationRestoration(record(
            accountID: secondAccount,
            timestamp: 40,
            payload: Data("all-resurrection".utf8)
        ))))
    }

    @Test("Account purge removes route bytes from database and WAL files")
    func purgeScrubsPersistentMarker() async throws {
        let fixture = try NavigationPersistenceFixture("privacy-marker")
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let accountID = AccountID("navigation-marker-account")
        let marker = "NEXUS_NAVIGATION_MARKER_\(UUID().uuidString)"
        #expect(try await database.replaceAppNavigationRestoration(record(
            accountID: accountID,
            timestamp: 1_000,
            payload: Data(marker.utf8)
        )))

        try await database.purgeAccount(accountID)

        for path in [fixture.path, "\(fixture.path)-wal", "\(fixture.path)-shm"]
            where FileManager.default.fileExists(atPath: path)
        {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            #expect(data.range(of: Data(marker.utf8)) == nil)
        }
    }
}

private struct NavigationPersistenceFixture {
    let directory: URL
    let path: String

    init(_ label: String) throws {
        directory = FileManager.default.temporaryDirectory.appending(
            path: "nexus-navigation-\(label)-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false
        )
        path = directory.appending(path: "database.sqlite").path
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

private func record(
    accountID: AccountID,
    timestamp: Int64,
    payload: Data
) -> DurableAppNavigationRestorationRecord {
    DurableAppNavigationRestorationRecord(
        accountID: accountID,
        schemaVersion: 1,
        savedAtMilliseconds: timestamp,
        payload: payload
    )
}

private func downgradeNavigationFixtureToVersionNine(at path: String) throws {
    let database = try openSQLite(path)
    defer { sqlite3_close(database) }
    try executeSQLite(database, "DROP TABLE app_navigation_restoration")
    try executeSQLite(database, "PRAGMA user_version = 9")
}

private func rawUserVersion(at path: String) throws -> Int32 {
    let database = try openSQLite(path)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(
        database,
        "PRAGMA user_version",
        -1,
        &statement,
        nil
    ) == SQLITE_OK, let statement else {
        throw NavigationPersistenceTestError.sqlite
    }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_step(statement) == SQLITE_ROW else {
        throw NavigationPersistenceTestError.sqlite
    }
    return sqlite3_column_int(statement, 0)
}

private func rawInsert(
    at path: String,
    accountID: String,
    version: Int64,
    timestamp: Int64,
    payload: Data
) throws -> Int32 {
    let database = try openSQLite(path)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    let sql = """
        INSERT INTO app_navigation_restoration(
            account_id, schema_version, saved_at_ms, payload
        ) VALUES(?, ?, ?, ?)
        """
    guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
          let statement
    else { throw NavigationPersistenceTestError.sqlite }
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    let textStatus = accountID.withCString {
        sqlite3_bind_text(statement, 1, $0, -1, transient)
    }
    guard textStatus == SQLITE_OK,
          sqlite3_bind_int64(statement, 2, version) == SQLITE_OK,
          sqlite3_bind_int64(statement, 3, timestamp) == SQLITE_OK
    else { throw NavigationPersistenceTestError.sqlite }
    let blobStatus = payload.withUnsafeBytes { bytes in
        sqlite3_bind_blob(
            statement,
            4,
            bytes.baseAddress,
            Int32(bytes.count),
            transient
        )
    }
    guard blobStatus == SQLITE_OK else {
        throw NavigationPersistenceTestError.sqlite
    }
    let status = sqlite3_step(statement)
    return status == SQLITE_DONE
        ? SQLITE_OK : sqlite3_extended_errcode(database) & 0xFF
}

private func rawInsertTextPayload(
    at path: String,
    accountID: String
) throws {
    let database = try openSQLite(path)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    let sql = """
        INSERT INTO app_navigation_restoration(
            account_id, schema_version, saved_at_ms, payload
        ) VALUES(?, 1, 1, 'wrong-sqlite-type')
        """
    guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
          let statement
    else { throw NavigationPersistenceTestError.sqlite }
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    guard accountID.withCString({
        sqlite3_bind_text(statement, 1, $0, -1, transient)
    }) == SQLITE_OK,
          sqlite3_step(statement) == SQLITE_DONE
    else { throw NavigationPersistenceTestError.sqlite }
}

private func rawNavigationRowCount(
    at path: String,
    accountID: String
) throws -> Int32 {
    let database = try openSQLite(path)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(
        database,
        "SELECT COUNT(*) FROM app_navigation_restoration WHERE account_id = ?",
        -1,
        &statement,
        nil
    ) == SQLITE_OK, let statement
    else { throw NavigationPersistenceTestError.sqlite }
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    guard accountID.withCString({
        sqlite3_bind_text(statement, 1, $0, -1, transient)
    }) == SQLITE_OK,
          sqlite3_step(statement) == SQLITE_ROW
    else { throw NavigationPersistenceTestError.sqlite }
    return sqlite3_column_int(statement, 0)
}

private func openSQLite(_ path: String) throws -> OpaquePointer {
    try FileManager.default.createDirectory(
        at: URL(fileURLWithPath: path).deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    var database: OpaquePointer?
    guard sqlite3_open_v2(
        path,
        &database,
        SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
        nil
    ) == SQLITE_OK, let database else {
        throw NavigationPersistenceTestError.sqlite
    }
    sqlite3_extended_result_codes(database, 1)
    return database
}

private func executeSQLite(_ database: OpaquePointer, _ sql: String) throws {
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
        throw NavigationPersistenceTestError.sqlite
    }
}

private enum NavigationPersistenceTestError: Error {
    case sqlite
}
