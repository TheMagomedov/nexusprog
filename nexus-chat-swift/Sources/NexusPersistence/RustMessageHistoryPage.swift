import Foundation
import NexusCore
import NexusDomain
import NexusRustC

enum RustMessageHistoryPage {
    private struct Key: Codable {
        let sequence: String?
        let created_bits: String
        let stable_id: String

        init(_ value: CachedMessageHistoryCursor) {
            sequence = value.sequence.map(String.init)
            let bits = String(value.createdAt.bitPattern, radix: 16)
            created_bits = String(repeating: "0", count: 16 - bits.count) + bits
            stable_id = value.stableID
        }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(sequence, forKey: .sequence)
            try fields.encode(created_bits, forKey: .created_bits)
            try fields.encode(stable_id, forKey: .stable_id)
        }

        func matches(_ value: CachedMessageHistoryCursor) -> Bool {
            let expected = Key(value)
            return sequence == expected.sequence && created_bits == expected.created_bits
                && stable_id.utf8.elementsEqual(expected.stable_id.utf8)
        }
    }

    private struct Cursor: Codable {
        let account: String
        let chat: String
        let key: Key

        init(_ value: CachedMessageHistoryCursor) {
            account = value.accountID.rawValue
            chat = value.chatID.rawValue
            key = Key(value)
        }
    }

    private struct Command: Encodable {
        let op = "app_chat_history_page"
        let account: String
        let chat: String
        let limit: Int
        let before: Cursor?
        let keys: [Key]
    }

    private struct Request: Encodable {
        let version = 1
        let command: Command
    }

    private struct Response: Decodable {
        struct Page: Decodable {
            let take: Int
            let next: Cursor?
        }
        let version: Int
        let ok: Bool
        let result: Page?
    }

    /// The caller obtains these index columns and their payloads from the same
    /// SQLite statement. Only index keys cross the Rust boundary.
    static func select(accountID: AccountID, chatID: ChatID, before: CachedMessageHistoryCursor?,
                       rows: [CachedMessageHistoryCursor], limit: Int) throws
        -> (count: Int, next: CachedMessageHistoryCursor?) {
        func belongs(_ cursor: CachedMessageHistoryCursor) -> Bool {
            cursor.accountID.rawValue.utf8.elementsEqual(accountID.rawValue.utf8)
                && cursor.chatID.rawValue.utf8.elementsEqual(chatID.rawValue.utf8)
        }
        guard (1...500).contains(limit), rows.count <= limit + 1,
              rows.allSatisfy(belongs), before.map(belongs) != false else { throw DatabaseError.decode }

        let command = Command(account: accountID.rawValue, chat: chatID.rawValue, limit: limit,
                              before: before.map(Cursor.init), keys: rows.map(Key.init))
        let encoded = try JSONEncoder().encode(Request(command: command))
        let handle = encoded.withUnsafeBytes { bytes in
            nexus_bridge_call(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
        guard handle != 0 else { throw NexusError.storage }
        defer { _ = nexus_bridge_response_release(handle) }
        let length = nexus_bridge_response_size(handle)
        // The reply includes at most three identifiers. JSON can escape each byte.
        guard (1...96 * 1024).contains(length) else { throw NexusError.storage }
        var data = Data(count: length)
        let copied = data.withUnsafeMutableBytes { bytes in
            nexus_bridge_response_copy(handle, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
        guard copied == 0 else { throw NexusError.storage }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.version == 1, response.ok, let page = response.result,
              page.take == min(rows.count, limit) else { throw DatabaseError.decode }
        if let next = page.next {
            guard rows.count > page.take, page.take > 0,
                  next.account.utf8.elementsEqual(accountID.rawValue.utf8),
                  next.chat.utf8.elementsEqual(chatID.rawValue.utf8),
                  next.key.matches(rows[page.take - 1]) else { throw DatabaseError.decode }
            return (page.take, rows[page.take - 1])
        }
        guard rows.count == page.take else { throw DatabaseError.decode }
        return (page.take, nil)
    }
}
