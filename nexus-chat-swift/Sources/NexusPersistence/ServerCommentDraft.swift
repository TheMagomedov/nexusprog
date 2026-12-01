import Foundation
import NexusCore
import NexusDomain
import SQLite3

/// A device-local composer for an authenticated Feed post. An empty payload keeps
/// the last generation so that an earlier editor cannot recreate a cleared draft.
public struct ServerCommentDraft: Equatable, Sendable {
    public let accountID: AccountID
    public let postID: String
    public let id: UUID
    public let revision: UUID
    public let payload: Data?

    static let createTable = """
        CREATE TABLE IF NOT EXISTS server_comment_drafts (
            account_id TEXT NOT NULL, post_id TEXT NOT NULL,
            draft_id TEXT NOT NULL CHECK(length(draft_id) = 36),
            revision TEXT NOT NULL CHECK(length(revision) = 36),
            payload BLOB CHECK(payload IS NULL OR (typeof(payload) = 'blob' AND length(payload) BETWEEN 1 AND 2097152)),
            PRIMARY KEY(account_id, post_id)
        ) WITHOUT ROWID
        """

    fileprivate static func checkSlot(_ accountID: AccountID, _ postID: String) throws {
        guard UUID(uuidString: accountID.rawValue)?.uuidString.lowercased() == accountID.rawValue,
              UUID(uuidString: postID)?.uuidString.lowercased() == postID else { throw DatabaseError.decode }
    }

    fileprivate func validatePayload() throws {
        struct Header: Decodable { let id: UUID; let postID: String }
        guard let payload else { return }
        guard (1...2_097_152).contains(payload.count),
              let header = try? JSONDecoder().decode(Header.self, from: payload),
              header.id == id, header.postID == postID else { throw DatabaseError.decode }
    }
}

extension NexusDatabase {
    public func serverCommentDraft(accountID: AccountID, postID: String) throws -> ServerCommentDraft? {
        try ServerCommentDraft.checkSlot(accountID, postID)
        return try withFeedAccountPermit(accountID, denied: nil) {
            let sql = "SELECT draft_id, revision, payload FROM server_comment_drafts WHERE account_id = ? AND post_id = ?"
            return try withBoundStatement(sql, bindings: [.text(accountID.rawValue), .text(postID)]) { statement in
                let result = sqlite3_step(statement)
                if result == SQLITE_DONE { return nil }
                guard result == SQLITE_ROW else {
                    throw DatabaseError.execute(code: result, message: "Cannot read the Feed comment draft", sql: sql)
                }
                func uuid(_ index: Int32) throws -> UUID {
                    guard sqlite3_column_type(statement, index) == SQLITE_TEXT,
                          sqlite3_column_bytes(statement, index) == 36,
                          let value = sqlite3_column_text(statement, index),
                          let id = UUID(uuidString: String(cString: value)) else { throw DatabaseError.decode }
                    return id
                }
                var payload: Data?
                if sqlite3_column_type(statement, 2) != SQLITE_NULL {
                    let size = Int(sqlite3_column_bytes(statement, 2))
                    guard sqlite3_column_type(statement, 2) == SQLITE_BLOB,
                          (1...2_097_152).contains(size), let bytes = sqlite3_column_blob(statement, 2) else {
                        throw DatabaseError.decode
                    }
                    payload = Data(bytes: bytes, count: size)
                }
                let record = try ServerCommentDraft(accountID: accountID, postID: postID, id: uuid(0),
                                                    revision: uuid(1), payload: payload)
                try record.validatePayload()
                return record
            }
        }
    }

    /// Issue a generation before editing starts, including for a new post. A delayed
    /// editor from a prior sign-in can never insert text into a newly absent slot.
    public func openServerCommentDraft(accountID: AccountID, postID: String) throws -> ServerCommentDraft {
        if let current = try serverCommentDraft(accountID: accountID, postID: postID) { return current }
        if let inserted = try writeServerCommentDraft(accountID: accountID, postID: postID, id: UUID(), payload: nil,
                                                      replacing: nil) { return inserted }
        guard let winner = try serverCommentDraft(accountID: accountID, postID: postID) else { throw NexusError.cancelled }
        return winner
    }

    /// Only the editor that observed this generation can replace its contents.
    public func saveServerCommentDraft(accountID: AccountID, postID: String, id: UUID, payload: Data?,
                                       replacing prior: UUID) throws -> ServerCommentDraft? {
        try writeServerCommentDraft(accountID: accountID, postID: postID, id: id, payload: payload, replacing: prior)
    }

    private func writeServerCommentDraft(accountID: AccountID, postID: String, id: UUID, payload: Data?,
                                         replacing prior: UUID?) throws -> ServerCommentDraft? {
        try ServerCommentDraft.checkSlot(accountID, postID)
        let next = ServerCommentDraft(accountID: accountID, postID: postID, id: id, revision: UUID(), payload: payload)
        try next.validatePayload()
        return try withFeedAccountPermit(accountID, denied: nil) {
            let fields: [DatabaseValue] = [.text(id.uuidString.lowercased()), .text(next.revision.uuidString.lowercased()),
                                           payload.map(DatabaseValue.blob) ?? .null, .text(accountID.rawValue), .text(postID)]
            let changed: Bool
            if let prior {
                changed = try updateFeedCommand("""
                    UPDATE server_comment_drafts SET draft_id = ?, revision = ?, payload = ?
                    WHERE account_id = ? AND post_id = ? AND revision = ?
                    """, bindings: fields + [.text(prior.uuidString.lowercased())])
            } else {
                changed = try updateFeedCommand("""
                    INSERT INTO server_comment_drafts(draft_id, revision, payload, account_id, post_id)
                    VALUES(?, ?, ?, ?, ?) ON CONFLICT(account_id, post_id) DO NOTHING
                    """, bindings: fields)
            }
            return changed ? next : nil
        }
    }

    /// Recovery may hold an old accepted publication while the user is writing again.
    /// Match all four fields from its Rust clear instruction in a single SQLite write.
    public func clearPublishedCommentDraft(accountID: AccountID, postID: String, id: UUID, revision: UUID) throws -> Bool {
        try ServerCommentDraft.checkSlot(accountID, postID)
        return try withFeedAccountPermit(accountID, denied: false) {
            try clearServerCommentDraftRow(accountID: accountID, postID: postID, id: id, revision: revision)
        }
    }

    func clearServerCommentDraftRow(accountID: AccountID, postID: String, id: UUID, revision: UUID) throws -> Bool {
        try updateFeedCommand("""
            UPDATE server_comment_drafts SET draft_id = ?, revision = ?, payload = NULL
            WHERE account_id = ? AND post_id = ? AND draft_id = ? AND revision = ? AND payload IS NOT NULL
            """, bindings: [.text(UUID().uuidString.lowercased()), .text(UUID().uuidString.lowercased()),
                            .text(accountID.rawValue), .text(postID), .text(id.uuidString.lowercased()),
                            .text(revision.uuidString.lowercased())])
    }

    /// Called within the staging transaction. The new intent must describe every
    /// part of the current text composer; a draft with an attachment cannot enter
    /// this text-only route even when it also contains a caption.
    func matchesPublicationDraft(_ expected: ServerCommentDraft, intent: Data) throws -> Bool {
        guard let payload = expected.payload,
              let draft = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let wire = try JSONSerialization.jsonObject(with: intent) as? [String: Any],
              let change = wire["change"] as? [String: Any], let body = change["body"] as? [String: Any],
              let text = draft["body"] as? String, let submitted = body["text"] as? String,
              text.utf8.elementsEqual(submitted.utf8),
              let media = draft["media"] as? [Any], media.isEmpty,
              draft["voice"] == nil || draft["voice"] is NSNull, draft["sticker"] == nil || draft["sticker"] is NSNull
        else { return false }
        func identifier(_ value: Any?) throws -> UUID? {
            if value == nil || value is NSNull { return nil }
            guard let raw = value as? String, let id = UUID(uuidString: raw) else { throw DatabaseError.decode }
            return id
        }
        let reply = try identifier(draft["replyToCommentID"])
        let quote = try identifier(change["quote_comment_id"])
        guard try identifier(change["reply_to_comment_id"]) == reply,
              quote == nil || quote == reply else { return false }

        let sql = """
            SELECT 1 FROM server_comment_drafts
            WHERE account_id = ? AND post_id = ? AND draft_id = ? AND revision = ? AND payload = ?
            """
        return try withBoundStatement(sql, bindings: [.text(expected.accountID.rawValue), .text(expected.postID),
            .text(expected.id.uuidString.lowercased()), .text(expected.revision.uuidString.lowercased()), .blob(payload)]) {
            let result = sqlite3_step($0)
            if result == SQLITE_DONE { return false }
            guard result == SQLITE_ROW else { throw DatabaseError.execute(code: result, message: "Cannot bind comment draft", sql: sql) }
            return true
        }
    }
}
