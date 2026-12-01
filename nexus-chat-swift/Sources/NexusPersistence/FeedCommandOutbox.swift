import Foundation
import NexusCore
import NexusDomain
import SQLite3

public enum FeedCommandKind: String, Decodable, Sendable {
    case postReaction = "post_reaction"
    case commentReaction = "comment_reaction"
    case bookmark
}

public enum FeedCommandStage: Sendable {
    case inserted(FeedCommandRecord)
    case existing(FeedCommandRecord)
}

public struct FeedCommandRecord: Sendable {
    public let accountID: AccountID
    public let postID: String
    public let kind: FeedCommandKind
    public let commentID: String?
    public let operationID: String
    public let intent: Data
    public fileprivate(set) var state: String

    // A generation guards A → B → A. A new owner also distinguishes removal and reinsertion.
    fileprivate let owner: String
    fileprivate var generation: Int64

    static let createTable = """
        CREATE TABLE IF NOT EXISTS feed_command_outbox (
            account_id TEXT NOT NULL, post_id TEXT NOT NULL, kind TEXT NOT NULL,
            comment_id TEXT NOT NULL, operation_id TEXT NOT NULL, owner TEXT NOT NULL,
            generation INTEGER NOT NULL CHECK(generation >= 0),
            intent BLOB NOT NULL CHECK(typeof(intent) = 'blob' AND length(intent) BETWEEN 1 AND 16384),
            state BLOB NOT NULL CHECK(typeof(state) = 'blob' AND length(state) BETWEEN 1 AND 2048),
            PRIMARY KEY(account_id, post_id, kind, comment_id),
            UNIQUE(account_id, operation_id),
            CHECK((kind = 'comment_reaction' AND length(comment_id) = 36)
                  OR (kind IN ('post_reaction','bookmark') AND comment_id = ''))
        ) WITHOUT ROWID
        """

    fileprivate static func isUUID(_ value: String) -> Bool {
        value.utf8.count == 36 && UUID(uuidString: value)?.uuidString.lowercased() == value
    }

    fileprivate static func isOperation(_ value: String) -> Bool {
        value.hasPrefix("feed:") && isUUID(String(value.dropFirst(5)))
    }

    fileprivate static func isState(_ value: String) -> Bool {
        (1...2048).contains(value.utf8.count)
    }

    fileprivate var slot: [DatabaseValue] {
        [.text(accountID.rawValue), .text(postID), .text(kind.rawValue), .text(commentID ?? "")]
    }

    fileprivate static let slotFilter = "account_id = ? AND post_id = ? AND kind = ? AND comment_id = ?"
    fileprivate static let snapshotFilter = slotFilter
        + " AND operation_id = ? AND owner = ? AND generation = ? AND intent = ? AND state = ?"
    fileprivate var snapshot: [DatabaseValue] {
        slot + [.text(operationID), .text(owner), .integer(generation), .blob(intent), .blob(Data(state.utf8))]
    }

    private struct WireIntent: Decodable {
        let account: String
        let post: String
        let operation: String
        let change: Change

        struct Change: Decodable {
            let kind: FeedCommandKind
            let comment: String?

            enum Key: CodingKey { case kind, comment, reaction, enabled }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Key.self)
                kind = try fields.decode(FeedCommandKind.self, forKey: .kind)
                if kind == .commentReaction {
                    let id = try fields.decode(String.self, forKey: .comment)
                    guard FeedCommandRecord.isUUID(id) else { throw DatabaseError.decode }
                    comment = id
                } else {
                    guard !fields.contains(.comment) else { throw DatabaseError.decode }
                    comment = nil
                }
                if kind == .bookmark {
                    guard !fields.contains(.reaction) else { throw DatabaseError.decode }
                    _ = try fields.decode(Bool.self, forKey: .enabled)
                } else {
                    guard !fields.contains(.enabled), fields.contains(.reaction) else {
                        throw DatabaseError.decode
                    }
                    if let reaction = try fields.decodeIfPresent(String.self, forKey: .reaction),
                       !["heart", "thumbsUp", "fire", "laugh", "wow"].contains(reaction) {
                        throw DatabaseError.decode
                    }
                }
            }
        }
    }

    fileprivate init(accountID: AccountID, intent: Data, state: String, owner: String, generation: Int64) throws {
        guard (1...16384).contains(intent.count), Self.isState(state), Self.isUUID(owner),
              generation >= 0, let wire = try? JSONDecoder().decode(WireIntent.self, from: intent),
              wire.account == accountID.rawValue, Self.isUUID(wire.account),
              Self.isUUID(wire.post), Self.isOperation(wire.operation)
        else { throw DatabaseError.decode }
        self.accountID = accountID
        self.postID = wire.post
        self.kind = wire.change.kind
        self.commentID = wire.change.comment
        self.operationID = wire.operation
        self.intent = intent
        self.state = state
        self.owner = owner
        self.generation = generation
    }

    fileprivate init(statement: OpaquePointer, accountID: AccountID) throws {
        func bytes(_ column: Int32, type: Int32, max: Int) throws -> Data {
            guard sqlite3_column_type(statement, column) == type else { throw DatabaseError.decode }
            let count = Int(sqlite3_column_bytes(statement, column))
            guard count <= max else { throw DatabaseError.decode }
            if count == 0 { return Data() }
            guard let pointer = sqlite3_column_blob(statement, column) else { throw DatabaseError.decode }
            return Data(bytes: pointer, count: count)
        }
        func string(_ column: Int32, type: Int32 = SQLITE_TEXT, max: Int = 41) throws -> String {
            guard let s = String(data: try bytes(column, type: type, max: max), encoding: .utf8) else {
                throw DatabaseError.decode
            }
            return s
        }
        guard sqlite3_column_type(statement, 6) == SQLITE_INTEGER else { throw DatabaseError.decode }
        try self.init(accountID: accountID, intent: bytes(7, type: SQLITE_BLOB, max: 16384),
                      state: string(8, type: SQLITE_BLOB, max: 2048), owner: string(5),
                      generation: sqlite3_column_int64(statement, 6))
        guard try string(0) == accountID.rawValue, try string(1) == postID,
              try string(2) == kind.rawValue, try string(3) == (commentID ?? ""),
              try string(4) == operationID else { throw DatabaseError.decode }
    }
}

extension NexusDatabase {
    /// An occupied slot always returns its durable intent, even when the caller requested a different change.
    public func stageFeedCommand(accountID: AccountID, intent: Data, initialState: String) throws -> FeedCommandStage {
        let candidate = try FeedCommandRecord(accountID: accountID, intent: intent, state: initialState,
                                              owner: UUID().uuidString.lowercased(), generation: 0)
        let result: FeedCommandStage? = try withFeedAccountPermit(accountID, denied: nil) {
            try transaction {
                if let existing = try feedCommands(accountID: accountID, filter: FeedCommandRecord.slotFilter,
                                                   bindings: candidate.slot).first {
                    return .existing(existing)
                }
                let inserted = try updateFeedCommand("""
                    INSERT INTO feed_command_outbox(account_id, post_id, kind, comment_id, operation_id,
                                                    owner, generation, intent, state)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, bindings: candidate.snapshot)
                guard inserted else { throw NexusError.storage }
                return .inserted(candidate)
            }
        }
        guard let result else { throw NexusError.cancelled }
        return result
    }

    public func pendingFeedCommand(accountID: AccountID, postID: String, kind: FeedCommandKind,
                                   commentID: String?) throws -> FeedCommandRecord? {
        guard FeedCommandRecord.isUUID(accountID.rawValue), FeedCommandRecord.isUUID(postID),
              (kind == .commentReaction) == (commentID != nil),
              commentID.map(FeedCommandRecord.isUUID) ?? true else { throw DatabaseError.decode }
        return try withFeedAccountPermit(accountID, denied: nil) {
            try feedCommands(accountID: accountID, filter: FeedCommandRecord.slotFilter, bindings: [
                .text(accountID.rawValue), .text(postID), .text(kind.rawValue), .text(commentID ?? "")
            ]).first
        }
    }

    /// Reads up to 100 operations after the supplied account-scoped key.
    public func pendingFeedCommands(accountID: AccountID, afterOperationID: String? = nil,
                                    limit: Int = 100) throws -> [FeedCommandRecord] {
        guard FeedCommandRecord.isUUID(accountID.rawValue), (1...100).contains(limit),
              afterOperationID.map(FeedCommandRecord.isOperation) ?? true else { throw DatabaseError.decode }
        return try withFeedAccountPermit(accountID, denied: []) {
            try feedCommands(accountID: accountID,
                             filter: "account_id = ? AND operation_id > ? ORDER BY operation_id LIMIT ?",
                             bindings: [.text(accountID.rawValue), .text(afterOperationID ?? ""), .integer(Int64(limit))])
        }
    }

    /// The caller performs a Rust-dispatched side effect only after its changed receipt wins this CAS.
    public func compareAndSwapFeedCommand(_ expected: FeedCommandRecord, nextState: String) throws -> FeedCommandRecord? {
        guard FeedCommandRecord.isState(nextState), expected.generation < Int64.max,
              !expected.state.utf8.elementsEqual(nextState.utf8) else { throw DatabaseError.decode }
        return try withFeedAccountPermit(expected.accountID, denied: nil) {
            let updated = try updateFeedCommand(
                "UPDATE feed_command_outbox SET state = ?, generation = generation + 1 WHERE "
                    + FeedCommandRecord.snapshotFilter,
                bindings: [.blob(Data(nextState.utf8))] + expected.snapshot
            )
            guard updated else { return nil }
            var next = expected
            next.state = nextState
            next.generation += 1
            return next
        }
    }

    /// Called after authoritative terminal rejection or canonical readback. A stale completion is a no-op.
    public func removeFeedCommand(_ expected: FeedCommandRecord) throws -> Bool {
        try withFeedAccountPermit(expected.accountID, denied: false) {
            try updateFeedCommand("DELETE FROM feed_command_outbox WHERE " + FeedCommandRecord.snapshotFilter,
                                  bindings: expected.snapshot)
        }
    }

    private func feedCommands(accountID: AccountID, filter: String, bindings: [DatabaseValue]) throws -> [FeedCommandRecord] {
        let sql = """
            SELECT account_id, post_id, kind, comment_id, operation_id, owner, generation, intent, state
            FROM feed_command_outbox WHERE \(filter)
            """
        return try withBoundStatement(sql, bindings: bindings) { statement in
            var rows = [FeedCommandRecord]()
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE { return rows }
                guard code == SQLITE_ROW else {
                    throw DatabaseError.execute(code: code, message: "Feed queue read failed", sql: sql)
                }
                rows.append(try FeedCommandRecord(statement: statement, accountID: accountID))
            }
        }
    }

    @discardableResult
    private func updateFeedCommand(_ sql: String, bindings: [DatabaseValue]) throws -> Bool {
        try withBoundStatement(sql, bindings: bindings) { statement in
            let code = sqlite3_step(statement)
            guard code == SQLITE_DONE else {
                throw DatabaseError.execute(code: code, message: "Feed queue write failed", sql: sql)
            }
            return sqlite3_changes(sqlite3_db_handle(statement)) == 1
        }
    }
}
