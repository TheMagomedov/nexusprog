import Foundation
import SQLite3
import Testing
import NexusDomain
@testable import NexusPersistence

@Suite("Indexed message history and durable outbox")
struct MessageHistoryOutboxPersistenceTests {
    @Test("The scoped history cursor uses SQLite binary keys and unrounded timestamps across reopen")
    func scopedHistoryCursorAcrossReopen() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        let account = AccountID("a"), chat = ChatID("c")
        let accents = ["e\u{301}", "\u{e9}"]
        let base = historyMessage("base", sequence: 6)
        var tiedRows = (accents + ["x", "z"]).map { id in
            var row = historyMessage(id)
            row.messageID = MessageID("server-" + id)
            row.createdAt = Date(timeIntervalSince1970: 100.125)
            row.sequence = id == "x" ? .max : nil
            return row
        }
        tiedRows[3].createdAt = Date(timeIntervalSince1970: 100.875)
        let first: CachedMessageHistoryPage
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert(tiedRows + [base, historyMessage("foreign", account: "b"), historyMessage("foreign", chat: "d")])
            first = try await database.cachedHistoryPage(accountID: account, chatID: chat, before: nil, limit: 1)
        }
        let firstCursor = try #require(first.next)
        #expect(first.messages.map(\.id) == ["z"])
        #expect(firstCursor.createdAt.bitPattern == 100.875.bitPattern)
        for hasCursor in [false, true] {
            let plan = try fixture.plan(NexusDatabase.cachedHistoryPageSQL(hasCursor: hasCursor))
            #expect(plan.contains { $0.contains("messages_history_page") })
            if hasCursor {
                #expect(plan.filter { $0.contains("SEARCH messages USING INDEX messages_history_page") }.count == 3)
            } else {
                #expect(!plan.contains { $0.contains("TEMP B-TREE") })
            }
        }
        let database = try NexusDatabase(path: fixture.path)
        var cursor: CachedMessageHistoryCursor? = firstCursor
        var ids = first.messages.map { Array($0.id.utf8) }
        for _ in 0..<4 {
            let next = try #require(cursor)
            let page = try await database.cachedHistoryPage(accountID: account, chatID: chat, before: next, limit: 1)
            ids += page.messages.map { Array($0.id.utf8) }
            cursor = page.next
        }
        #expect(ids == ["z", accents[1], "x", accents[0], "base"].map { Array($0.utf8) })
        #expect(cursor == nil)
        for (wrongAccount, wrongChat) in [(AccountID("b"), chat), (account, ChatID("d"))] {
            await #expect(throws: (any Error).self) {
                try await database.cachedHistoryPage(accountID: wrongAccount, chatID: wrongChat, before: firstCursor, limit: 1)
            }
        }
        #expect(database.quarantineAccountWritesForLogout(account))
        defer { database.releaseAccountWriteQuarantineAfterLogout(account) }
        await #expect(throws: (any Error).self) {
            try await database.cachedHistoryPage(accountID: account, chatID: chat, before: firstCursor, limit: 1)
        }
    }

    @Test("An older page near the bottom of a large tied history seeks the index with bounded VM work")
    func deepPageUsesBoundedIndexWork() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert([historyMessage("seed")])
        }
        try fixture.execute("""
            WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<30000)
            INSERT INTO messages(account_id,chat_id,stable_id,client_id,sequence,created_at,payload)
            SELECT 'a','c',printf('%06d',i),printf('%06d',i),NULL,100.125,x'7b7d' FROM n
            """)
        try fixture.connection { connection in
            let statement = try historyPrepare(connection, NexusDatabase.cachedHistoryPageSQL(hasCursor: true))
            defer { sqlite3_finalize(statement) }
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (position, value) in [(1, "a"), (2, "c"), (5, "000100")] {
                #expect(sqlite3_bind_text(statement, Int32(position), value, -1, copy) == SQLITE_OK)
            }
            #expect(sqlite3_bind_int64(statement, 3, Int64.max) == SQLITE_OK)
            #expect(sqlite3_bind_double(statement, 4, 100.125) == SQLITE_OK)
            #expect(sqlite3_bind_int(statement, 6, 51) == SQLITE_OK)
            var found: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                found.append(String(cString: sqlite3_column_text(statement, 2)))
            }
            #expect(found == (49...99).reversed().map { String(format: "%06d", $0) })
            #expect(sqlite3_stmt_status(statement, SQLITE_STMTSTATUS_VM_STEP, 0) < 10_000)
        }
    }

    @Test("Cached history rejects a payload stored under another account or chat")
    func scopedHistoryRejectsMismatchedPayload() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert([historyMessage("same"), historyMessage("same", account: "b")])
        }
        try fixture.execute("UPDATE messages SET payload=(SELECT payload FROM messages WHERE account_id='b') WHERE account_id='a'")
        let database = try NexusDatabase(path: fixture.path)
        await #expect(throws: (any Error).self) {
            try await database.cachedHistoryPage(accountID: AccountID("a"), chatID: ChatID("c"), before: nil, limit: 50)
        }
    }

    @Test("Version ten migrates without changing pending placement or cursor pages")
    func migrateHistoryAndPendingRows() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        let original = (1...240).map { historyMessage("s\($0)", sequence: Int64($0)) }
            + [historyMessage("pending-a", state: .queued),
               historyMessage("pending-b", state: .submitting)]
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert(original)
            try await database.saveDraft("draft survives", accountID: AccountID("a"), chatID: ChatID("c"))
        }
        try fixture.downgradeToVersionTen()
        let oldPlan = try fixture.plan(NexusDatabase.messagePageSQL(hasCursor: true))
        #expect(oldPlan.contains { $0.contains("TEMP B-TREE") })
        let migrated = try NexusDatabase(path: fixture.path)
        #expect(try await migrated.draft(accountID: AccountID("a"), chatID: ChatID("c")) == "draft survives")
        let newest = try await migrated.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: nil, limit: 52)
        #expect(newest.suffix(2).map(\.id) == ["pending-a", "pending-b"])
        #expect(newest.compactMap(\.sequence) == Array(191...240).map(Int64.init))
        var sequencePages = newest.compactMap(\.sequence)
        var cursor: Int64 = 191
        while true {
            let older = try await migrated.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: cursor, limit: 50)
            guard !older.isEmpty else { break }
            #expect(older.allSatisfy { $0.sequence != nil })
            let sequences = older.compactMap(\.sequence)
            sequencePages.insert(contentsOf: sequences, at: 0)
            cursor = try #require(sequences.first)
        }
        #expect(sequencePages == Array(1...240).map(Int64.init))
        #expect(try await migrated.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: .distantFuture, limit: 20).map(\.id) == ["pending-a", "pending-b"])
        for hasCursor in [false, true] {
            let plan = try fixture.plan(NexusDatabase.messagePageSQL(hasCursor: hasCursor))
            #expect(plan.contains { $0.contains("messages_history_page") })
            #expect(!plan.contains { $0.contains("TEMP B-TREE") })
        }
        let reopened = try NexusDatabase(path: fixture.path)
        #expect(try await reopened.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: nil, limit: 52) == newest)
    }

    @Test("History tie ordering, account isolation and acknowledgement identity stay stable")
    func stableHistoryOrderAndAcknowledgement() async throws {
        let database = try NexusDatabase(path: ":memory:")
        let tied = ["z", "a", "m"].map { historyMessage($0, state: .queued) }
        try await database.upsert(tied + [historyMessage("other", account: "other", state: .queued)])
        #expect(try await database.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: nil, limit: 20).map(\.id) == ["a", "m", "z"])
        try await database.acknowledge(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("m"), serverMessageID: MessageID("server-m"), sequence: 1, version: 1)
        let messages = try await database.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: nil, limit: 20)
        #expect(messages.map(\.id) == ["m", "a", "z"])
        #expect(messages.first?.messageID == MessageID("server-m"))
        #expect(try await database.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: 1, limit: 20).isEmpty)
    }

    @Test("The indexed outbox finds old work, bounds results and excludes terminal/incoming rows")
    func pendingOutboxIsIndependentOfHistoryWindow() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let history = (1...700).map { historyMessage("s\($0)", sequence: Int64($0)) }
        let pending = (1...510).map { historyMessage(String(format: "q%04d", $0), state: .queued) }
        var incoming = historyMessage("incoming", state: .queued)
        incoming.isOutgoing = false
        try await database.upsert(history + pending + [
            incoming,
            historyMessage("submitting", chat: "other-chat", state: .submitting),
            historyMessage("preparing", state: .preparing),
            historyMessage("failed", state: .failed),
            historyMessage("deleted", state: .deleted),
            historyMessage("read", state: .read),
            historyMessage("other-account", account: "other", state: .queued),
        ])
        #expect(try await database.pendingOutboxChatIDs(accountID: AccountID("a")) == [ChatID("c"), ChatID("other-chat")])
        let bounded = try await database.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: .distantFuture, limit: 1_000)
        #expect(bounded.count == 500)
        #expect(bounded.map(\.id) == pending.prefix(500).map(\.id))
        #expect(try await database.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: .distantFuture, limit: 1).map(\.id) == ["q0001"])
        let plan = try fixture.plan(NexusDatabase.pendingOutboxSQL)
        #expect(plan.contains { $0.contains("messages_outbox_pending") })
        #expect(!plan.contains { $0.contains("TEMP B-TREE") })
    }

    @Test("Retry dates and attempts survive reopen, preserve UUIDs and exclude deferred rows")
    func retryDurabilityAndDueFiltering() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        let now = Date(timeIntervalSince1970: 1_000)
        let state = historyRetry("q", attempt: 3, at: now.addingTimeInterval(60))
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert([historyMessage("q", state: .queued), historyMessage("s", state: .submitting)])
            try await database.saveOutboxRetryState(state)
        }
        let reopened = try NexusDatabase(path: fixture.path)
        #expect(try await reopened.outboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q")) == state)
        #expect(try await reopened.nextOutboxRetryAt(accountID: AccountID("a"), chatID: ChatID("c")) == state.nextAttemptAt)
        #expect(try await reopened.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: now, limit: 20).map(\.id) == ["s"])
        #expect(try await reopened.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: state.nextAttemptAt, limit: 20).map(\.id) == ["q", "s"])
        try await reopened.clearOutboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q"))
        #expect(try await reopened.nextOutboxRetryAt(accountID: AccountID("a"), chatID: ChatID("c")) == nil)
        #expect(try await reopened.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: now, limit: 20).count == 2)
    }

    @Test("A stale completion cannot clear newer pending backoff; acknowledgement does")
    func versionGuardAlsoProtectsRetryState() async throws {
        let database = try NexusDatabase(path: ":memory:")
        var pending = historyMessage("q", state: .queued)
        pending.version = 5
        try await database.upsert([pending])
        let state = historyRetry("q", attempt: 2)
        try await database.saveOutboxRetryState(state)
        var stale = pending
        stale.version = 4
        stale.deliveryState = .accepted
        try await database.upsert([stale])
        try await database.acknowledge(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q"), serverMessageID: MessageID("q-server"), sequence: 1, version: 4)
        #expect(try await database.outboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q")) == state)
        try await database.acknowledge(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q"), serverMessageID: MessageID("q-server"), sequence: 1, version: 5)
        #expect(try await database.pendingOutboxChatIDs(accountID: AccountID("a")).isEmpty)
        #expect(try await database.outboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q")) == nil)
        try await database.saveOutboxRetryState(state)
        #expect(try await database.nextOutboxRetryAt(accountID: AccountID("a"), chatID: ChatID("c")) == nil)
    }

    @Test("A later pending cooldown survives reopen even when an older retry is overdue")
    func latestCooldownSurvivesEarlierOverdueRetry() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        let early = Date(timeIntervalSince1970: 1_000)
        let later = Date(timeIntervalSince1970: 4_600)
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert([historyMessage("early", state: .queued), historyMessage("later", state: .queued)])
            try await database.saveOutboxRetryState(historyRetry("early", at: early))
            try await database.saveOutboxRetryState(historyRetry("later", at: later))
        }
        let reopened = try NexusDatabase(path: fixture.path)
        #expect(try await reopened.nextOutboxRetryAt(accountID: AccountID("a"), chatID: ChatID("c")) == early)
        #expect(try await reopened.outboxCooldownUntil(accountID: AccountID("a"), chatID: ChatID("c")) == later)
        try await reopened.acknowledge(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("later"), serverMessageID: MessageID("later-server"), sequence: 1, version: 1)
        #expect(try await reopened.outboxCooldownUntil(accountID: AccountID("a"), chatID: ChatID("c")) == early)
    }

    @Test("Failure, tombstone and message-cache deletion clean retry metadata")
    func terminalTransitionsAndDeletionCleanRetries() async throws {
        let database = try NexusDatabase(path: ":memory:")
        var deletion = historyMessage("delete", state: .queued)
        deletion.messageID = MessageID("server-delete")
        try await database.upsert([historyMessage("fail", state: .queued), deletion, historyMessage("purge", state: .queued)])
        for id in ["fail", "delete", "purge"] { try await database.saveOutboxRetryState(historyRetry(id)) }
        try await database.upsert([historyMessage("fail", state: .failed)])
        try await database.tombstone(accountID: AccountID("a"), chatID: ChatID("c"), messageID: MessageID("server-delete"), version: 1)
        for id in ["fail", "delete"] {
            #expect(try await database.outboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID(id)) == nil)
        }
        try await database.purgeMessageCache(AccountID("a"))
        #expect(try await database.outboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("purge")) == nil)
    }

    @Test("Logout gates late retry writes and erases only its account's retry metadata")
    func logoutErasesAndGatesRetryWrites() async throws {
        let database = try NexusDatabase(path: ":memory:")
        try await database.upsert([historyMessage("q", state: .queued), historyMessage("q", account: "other", state: .queued)])
        try await database.saveOutboxRetryState(historyRetry("q"))
        let retained = historyRetry("q", account: "other")
        try await database.saveOutboxRetryState(retained)
        #expect(database.quarantineAccountWritesForLogout(AccountID("a")))
        #expect(try await database.pendingOutboxChatIDs(accountID: AccountID("a")).isEmpty)
        try await database.saveOutboxRetryState(historyRetry("q", attempt: 99))
        #expect(try await database.purgeLoggedOutAccount(AccountID("a")))
        database.releaseAccountWriteQuarantineAfterLogout(AccountID("a"))
        #expect(try await database.outboxRetryState(accountID: AccountID("a"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q")) == nil)
        #expect(try await database.outboxRetryState(accountID: AccountID("other"), chatID: ChatID("c"), clientMessageID: ClientMessageID("q")) == retained)
        try await database.purgeAccount(AccountID("other"))
        try await database.saveOutboxRetryState(retained)
        #expect(try await database.pendingOutboxChatIDs(accountID: AccountID("other")).isEmpty)
    }

    @Test("Unreadable legacy history cannot block migration or become sendable")
    func unreadableLegacyPayloadStaysOutsideOutbox() async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        do {
            let database = try NexusDatabase(path: fixture.path)
            try await database.upsert([historyMessage("valid", state: .queued), historyMessage("invalid", state: .queued)])
        }
        try fixture.downgradeToVersionTen()
        try fixture.execute("UPDATE messages SET payload = x'7b' WHERE client_id = 'invalid'")
        let migrated = try NexusDatabase(path: fixture.path)
        #expect(try await migrated.pendingOutboxMessages(accountID: AccountID("a"), chatID: ChatID("c"), dueAt: .distantFuture, limit: 20).map(\.id) == ["valid"])
        #expect(try fixture.integer("SELECT count(*) FROM messages WHERE client_id = 'invalid' AND payload = x'7b'") == 1)
    }

    @Test("Retry state rejects nonfinite dates and negative attempts")
    func rejectsInvalidRetryState() async throws {
        let database = try NexusDatabase(path: ":memory:")
        try await database.upsert([historyMessage("q", state: .queued)])
        for state in [historyRetry("q", attempt: -1), historyRetry("q", at: Date(timeIntervalSince1970: .infinity))] {
            await #expect(throws: DatabaseError.decode) { try await database.saveOutboxRetryState(state) }
        }
    }
}

/// Opt-in, deterministic dataset; timings are reported, never pass/fail gates.
/// Run: NEXUS_HISTORY_BENCHMARK=1 swift test --filter MessageHistoryBenchmarkTests
@Suite("Message history SQL benchmark", .serialized)
struct MessageHistoryBenchmarkTests {
    @Test(
        "Compare legacy and indexed queries on the same on-disk messages",
        .enabled(if: ProcessInfo.processInfo.environment["NEXUS_HISTORY_BENCHMARK"] == "1"),
        arguments: [10_000, 100_000]
    )
    func benchmark(rowCount: Int) async throws {
        let fixture = try HistoryOutboxFixture()
        defer { fixture.remove() }
        do {
            let database = try NexusDatabase(path: fixture.path)
            for offset in stride(from: 0, to: rowCount, by: 500) {
                let batch = ((offset + 1)...min(offset + 500, rowCount)).map {
                    var message = historyMessage("m\($0)", sequence: Int64($0))
                    message.content = .text(String(repeating: "message ", count: 100))
                    message.createdAt = Date(timeIntervalSince1970: Double($0))
                    return message
                }
                try await database.upsert(batch)
            }
            try await database.upsert([historyMessage("pending", state: .queued)])
        }
        try fixture.downgradeToVersionTen()
        let deepCursor = Int64(rowCount / 10)
        let legacyLatest = try fixture.measurePages(beforeSequence: nil)
        let legacyDeep = try fixture.measurePages(beforeSequence: deepCursor)
        let clock = ContinuousClock()
        let start = clock.now
        let migrated = try NexusDatabase(path: fixture.path)
        let migrationMilliseconds = historyMilliseconds(start.duration(to: clock.now))
        let indexedLatest = try fixture.measurePages(beforeSequence: nil)
        let indexedDeep = try fixture.measurePages(beforeSequence: deepCursor)
        #expect(try await migrated.messages(accountID: AccountID("a"), chatID: ChatID("c"), beforeSequence: deepCursor, limit: 50).count == 50)
        for (page, legacy, indexed) in [
            ("latest", legacyLatest, indexedLatest),
            ("deep", legacyDeep, indexedDeep),
        ] {
            print(String(format: "HISTORY_SQL_BENCHMARK rows=%d page=%@ samples=25 legacy_p50_ms=%.3f legacy_p95_ms=%.3f indexed_p50_ms=%.3f indexed_p95_ms=%.3f migration_ms=%.3f", rowCount, page, legacy[12], legacy[23], indexed[12], indexed[23], migrationMilliseconds))
        }
    }
}

private func historyMilliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1_000
        + Double(duration.components.attoseconds) / 1_000_000_000_000_000
}

private func historyMessage(
    _ id: String,
    account: String = "a",
    chat: String = "c",
    sequence: Int64? = nil,
    state: MessageDeliveryState = .accepted
) -> Message {
    Message(
        accountID: AccountID(account), chatID: ChatID(chat),
        messageID: sequence.map { MessageID("server-\($0)") },
        clientMessageID: ClientMessageID(id), senderID: UserID("me"),
        content: .text("message \(id)"), createdAt: Date(timeIntervalSince1970: 100),
        sequence: sequence, deliveryState: state, isOutgoing: true
    )
}

private func historyRetry(
    _ id: String,
    account: String = "a",
    attempt: Int = 1,
    at: Date = Date(timeIntervalSince1970: 1_060)
) -> MessageOutboxRetryState {
    MessageOutboxRetryState(accountID: AccountID(account), chatID: ChatID("c"), clientMessageID: ClientMessageID(id), attemptCount: attempt, nextAttemptAt: at)
}

private struct HistoryOutboxFixture {
    let directory: URL
    var path: String { directory.appendingPathComponent("messages.sqlite").path }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-history-outbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    func connection<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        var pointer: OpaquePointer?
        let status = sqlite3_open_v2(path, &pointer, SQLITE_OPEN_READWRITE, nil)
        guard status == SQLITE_OK, let pointer else { throw HistorySQLiteError(code: status) }
        defer { sqlite3_close(pointer) }
        return try body(pointer)
    }

    func execute(_ sql: String) throws {
        try connection { pointer in
            let status = sqlite3_exec(pointer, sql, nil, nil, nil)
            guard status == SQLITE_OK else { throw HistorySQLiteError(code: status) }
        }
    }

    func integer(_ sql: String) throws -> Int64 {
        try connection { pointer in
            let statement = try historyPrepare(pointer, sql)
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW else { throw HistorySQLiteError(code: sqlite3_errcode(pointer)) }
            return sqlite3_column_int64(statement, 0)
        }
    }

    func plan(_ sql: String) throws -> [String] {
        try connection { pointer in
            let statement = try historyPrepare(pointer, "EXPLAIN QUERY PLAN " + sql)
            defer { sqlite3_finalize(statement) }
            var rows: [String] = []
            while true {
                let status = sqlite3_step(statement)
                if status == SQLITE_DONE { return rows }
                guard status == SQLITE_ROW, let detail = sqlite3_column_text(statement, 3) else { throw HistorySQLiteError(code: status) }
                rows.append(String(cString: detail))
            }
        }
    }

    func downgradeToVersionTen() throws {
        try execute("""
            DROP TABLE message_outbox_retries;
            DROP INDEX messages_outbox_pending;
            ALTER TABLE messages DROP COLUMN outbox_pending;
            DROP INDEX messages_history_page;
            CREATE INDEX messages_page ON messages(account_id, chat_id, sequence DESC, created_at DESC);
            PRAGMA user_version = 10;
            """)
    }

    /// Warm prepared/read/copy path matching the production page query; JSON
    /// decoding and rendering are intentionally outside this SQL comparison.
    func measurePages(beforeSequence: Int64?) throws -> [Double] {
        try connection { pointer in
            let sql = NexusDatabase.messagePageSQL(hasCursor: beforeSequence != nil)
            let clock = ContinuousClock()
            var measurements: [Double] = []
            for sample in 0..<28 {
                let start = clock.now
                let statement = try historyPrepare(pointer, sql)
                defer { sqlite3_finalize(statement) }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                guard sqlite3_bind_text(statement, 1, "a", -1, transient) == SQLITE_OK,
                      sqlite3_bind_text(statement, 2, "c", -1, transient) == SQLITE_OK
                else { throw HistorySQLiteError(code: sqlite3_errcode(pointer)) }
                if let beforeSequence {
                    sqlite3_bind_int64(statement, 3, beforeSequence)
                }
                sqlite3_bind_int(statement, beforeSequence == nil ? 3 : 4, 50)
                var rows: [Data] = []
                while true {
                    let status = sqlite3_step(statement)
                    if status == SQLITE_DONE { break }
                    guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw HistorySQLiteError(code: status) }
                    rows.append(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
                }
                guard rows.count == 50 else { throw HistorySQLiteError(code: SQLITE_ERROR) }
                if sample >= 3 {
                    measurements.append(historyMilliseconds(start.duration(to: clock.now)))
                }
            }
            return measurements.sorted()
        }
    }
}

private func historyPrepare(_ database: OpaquePointer, _ sql: String) throws -> OpaquePointer {
    var statement: OpaquePointer?
    let status = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
    guard status == SQLITE_OK, let statement else { throw HistorySQLiteError(code: status) }
    return statement
}

private struct HistorySQLiteError: Error { let code: Int32 }
