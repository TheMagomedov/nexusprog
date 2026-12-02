import Foundation
import Darwin
import NexusDomain
import SQLite3

/// Identity translation for an isolated, connected retained account container.
/// Import results carry the original domain values, including media and delivery state.
/// Only identifiers and chat kinds are written here.
public actor NexusRetainedProjectionStore {
    public struct ProjectedChat: Sendable {
        public let peerID: Int64
        public let source: ChatSummary
    }

    public struct ProjectedMessage: Sendable {
        public let peerID: Int64
        public let id: Int32
        public let authorPeerID: Int64
        public let source: Message
    }

    public enum Failure: Error {
        case wrongScope, invalidID, unsupportedChat, conflictingIdentity, storage
    }

    private final class Connection: @unchecked Sendable {
        // Used exclusively inside the store's actor after construction.
        let db: OpaquePointer
        init(_ url: URL) throws {
            guard url.isFileURL, !url.lastPathComponent.isEmpty else { throw Failure.storage }
            var result: OpaquePointer?
            let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
            // Darwin exposes the private app container through /var -> /private/var.
            // Resolve the caller's trusted directory, retaining NOFOLLOW for the database.
            guard let directory = realpath(url.deletingLastPathComponent().path, nil) else { throw Failure.storage }
            defer { free(directory) }
            let file = String(cString: directory) + "/" + url.lastPathComponent
            guard sqlite3_open_v2(file, &result, flags, nil) == SQLITE_OK, let result else {
                if let result { sqlite3_close(result) }
                throw Failure.storage
            }
            db = result
            sqlite3_busy_timeout(db, 3_000)
        }
        deinit { sqlite3_close(db) }

        func exec(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
        }
    }

    private enum Binding {
        case text(String), number(Int64), null
    }

    private let owner: String
    private let connection: Connection

    /// The caller supplies a dedicated file in the application's protected private directory.
    public init(databaseURL: URL, owner: AccountID) throws {
        self.owner = try Self.uuid(owner.rawValue)
        let connection = try Connection(databaseURL)
        self.connection = connection
        try connection.exec("PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF; BEGIN IMMEDIATE")
        do {
            try connection.exec("""
                CREATE TABLE IF NOT EXISTS retained_peer(
                    id INTEGER PRIMARY KEY CHECK(id BETWEEN 1 AND 2147483646),
                    owner TEXT NOT NULL, role TEXT NOT NULL, remote TEXT NOT NULL, kind TEXT NOT NULL,
                    UNIQUE(owner,role,remote)
                );
                CREATE TABLE IF NOT EXISTS retained_message(
                    id INTEGER PRIMARY KEY CHECK(id BETWEEN 1 AND 2147483646),
                    peer INTEGER NOT NULL REFERENCES retained_peer(id),
                    author INTEGER NOT NULL REFERENCES retained_peer(id),
                    remote TEXT, client TEXT,
                    CHECK(remote IS NOT NULL OR client IS NOT NULL),
                    UNIQUE(peer,remote), UNIQUE(peer,author,client)
                );
                COMMIT
                """)
        } catch {
            try? connection.exec("ROLLBACK")
            throw error
        }
    }

    private static func uuid(_ value: String) throws -> String {
        guard value.utf8.count == 36, let id = UUID(uuidString: value) else { throw Failure.invalidID }
        return id.uuidString.lowercased()
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try connection.exec("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try connection.exec("COMMIT")
            return result
        } catch {
            try? connection.exec("ROLLBACK")
            throw error
        }
    }

    private func statement<T>(_ sql: String, _ values: [Binding],
                              _ consume: (OpaquePointer, Int32) throws -> T) throws -> T {
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(connection.db, sql, -1, &query, nil) == SQLITE_OK,
              let query else { throw Failure.storage }
        defer { sqlite3_finalize(query) }
        for (index, value) in values.enumerated() {
            let slot = Int32(index + 1)
            let result: Int32
            switch value {
            case let .text(text):
                result = sqlite3_bind_text(query, slot, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let .number(number): result = sqlite3_bind_int64(query, slot, number)
            case .null: result = sqlite3_bind_null(query, slot)
            }
            guard result == SQLITE_OK else { throw Failure.storage }
        }
        let status = sqlite3_step(query)
        guard status == SQLITE_DONE || status == SQLITE_ROW else { throw Failure.storage }
        return try consume(query, status)
    }

    private func execute(_ sql: String, _ bindings: [Binding]) throws {
        try statement(sql, bindings) { _, status in
            guard status == SQLITE_DONE else { throw Failure.storage }
        }
    }

    private func text(_ sql: String, _ bindings: [Binding]) throws -> String? {
        try statement(sql, bindings) { q, status in
            guard status == SQLITE_ROW, let bytes = sqlite3_column_text(q, 0) else { return nil }
            return String(cString: bytes)
        }
    }

    private func peer(remote: String, role: String, kind: String) throws -> Int64 {
        let identity: [Binding] = [.text(owner), .text(role), .text(remote)]
        try execute("INSERT INTO retained_peer(owner,role,remote,kind) VALUES(?,?,?,?) ON CONFLICT(owner,role,remote) DO NOTHING",
                    identity + [.text(kind)])
        return try statement("SELECT id,kind FROM retained_peer WHERE owner=? AND role=? AND remote=?", identity) { q, status in
            guard status == SQLITE_ROW, let bytes = sqlite3_column_text(q, 1),
                  String(cString: bytes) == kind else { throw Failure.conflictingIdentity }
            return sqlite3_column_int64(q, 0)
        }
    }

    public func importChats(_ chats: [ChatSummary]) throws -> [ProjectedChat] {
        try transaction {
            try chats.map { chat in
                guard try Self.uuid(chat.accountID.rawValue) == owner else { throw Failure.wrongScope }
                guard chat.kind != .unknown else { throw Failure.unsupportedChat }
                let id = try peer(remote: Self.uuid(chat.chatID.rawValue), role: "chat", kind: chat.kind.rawValue)
                return ProjectedChat(peerID: id, source: chat)
            }
        }
    }

    public func importHistory(_ messages: [Message], chatID: ChatID) throws -> [ProjectedMessage] {
        let remoteChat = try Self.uuid(chatID.rawValue)
        return try transaction {
            let chat: Int64 = try statement("SELECT id,kind FROM retained_peer WHERE owner=? AND role='chat' AND remote=?",
                                            [.text(owner), .text(remoteChat)]) { q, status in
                guard status == SQLITE_ROW, let bytes = sqlite3_column_text(q, 1) else { throw Failure.wrongScope }
                guard String(cString: bytes) != ChatKind.secret.rawValue else { throw Failure.unsupportedChat }
                return sqlite3_column_int64(q, 0)
            }
            return try messages.map { message in
                guard try Self.uuid(message.accountID.rawValue) == owner,
                      try Self.uuid(message.chatID.rawValue) == remoteChat else { throw Failure.wrongScope }
                let sender = try Self.uuid(message.senderID.rawValue)
                let server = try message.messageID.map { try Self.uuid($0.rawValue) }
                guard server != nil || (message.isOutgoing && sender == owner) else { throw Failure.invalidID }
                let author = try peer(remote: sender, role: "user", kind: "user")
                // History codecs substitute the server ID when no client_temp_id was supplied.
                let client = message.clientMessageID.rawValue
                guard !client.isEmpty, client.utf8.count <= 256, !client.utf8.contains(0) else { throw Failure.invalidID }
                let isFallback = message.messageID.map { client.utf8.elementsEqual($0.rawValue.utf8) } ?? false
                let id = try messageID(chat: chat, author: author, server: server, client: isFallback ? nil : client)
                return ProjectedMessage(peerID: chat, id: id, authorPeerID: author, source: message)
            }
        }
    }

    private func messageID(chat: Int64, author: Int64, server: String?, client: String?) throws -> Int32 {
        func find(_ column: String, _ value: String?, authorScoped: Bool) throws -> Int64? {
            guard let value else { return nil }
            let sql = "SELECT id FROM retained_message WHERE peer=? AND " + column + "=?" + (authorScoped ? " AND author=?" : "")
            return try statement(sql, [.number(chat), .text(value)] + (authorScoped ? [.number(author)] : [])) { q, state in
                state == SQLITE_ROW ? sqlite3_column_int64(q, 0) : nil
            }
        }
        let byServer = try find("remote", server, authorScoped: false)
        let byClient = try find("client", client, authorScoped: true)
        if let byClient, let byServer, byClient != byServer { throw Failure.conflictingIdentity }
        let remote = server.map(Binding.text) ?? .null
        let local = client.map(Binding.text) ?? .null
        if let id = byClient ?? byServer {
            try execute("""
                UPDATE retained_message SET remote=COALESCE(remote,?),client=COALESCE(client,?)
                WHERE id=? AND peer=? AND author=? AND (remote IS NULL OR ? IS NULL OR remote=?)
                    AND (client IS NULL OR ? IS NULL OR client=?)
                """, [remote, local, .number(id), .number(chat), .number(author), remote, remote, local, local])
            guard sqlite3_changes(connection.db) == 1, let result = Int32(exactly: id) else { throw Failure.conflictingIdentity }
            return result
        }
        try execute("INSERT INTO retained_message(peer,author,remote,client) VALUES(?,?,?,?)", [.number(chat), .number(author), remote, local])
        guard let id = Int32(exactly: sqlite3_last_insert_rowid(connection.db)) else { throw Failure.storage }
        return id
    }

    public func chatID(for peerID: Int64) throws -> ChatID? {
        try text("SELECT remote FROM retained_peer WHERE owner=? AND role='chat' AND id=?", [.text(owner), .number(peerID)]).map(ChatID.init(rawValue:))
    }

    public func messageID(for id: Int32, in peerID: Int64) throws -> MessageID? {
        try text("""
            SELECT m.remote FROM retained_peer p JOIN retained_message m ON p.id=m.peer
            WHERE p.owner=? AND p.role='chat' AND p.id=? AND m.id=?
            """, [.text(owner), .number(peerID), .number(Int64(id))]).map(MessageID.init(rawValue:))
    }
}
