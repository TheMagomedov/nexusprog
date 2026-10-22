import Foundation
import CryptoKit

private struct SnapshotProbeFailure: Error { let reason: String }
private func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw SnapshotProbeFailure(reason: reason) }
}
private func rejects(_ reason: String, _ action: () throws -> Void) throws {
    do { try action() }
    catch { return }
    throw SnapshotProbeFailure(reason: reason)
}

@main
struct NativeSnapshotParity {
    static let source = "8BEF0C41-2863-44E6-9195-E7656E37D6B7"

    static func event(_ sequence: Int64, kind: String, chat: String, thread: String? = nil,
                      before: String? = nil, after: String?) -> [String: Any] {
        ["sequence": sequence, "eventID": "\(source):\(sequence)", "kind": kind, "chatID": chat,
         "threadID": thread as Any? ?? NSNull(), "beforeBase64": before as Any? ?? NSNull(),
         "afterBase64": after as Any? ?? NSNull()]
    }
    static func batch(_ events: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["sourceID": source, "events": events], options: [.sortedKeys])
    }
    static func decode(_ data: Data, _ cursor: NexusLiveDraftCursor) throws -> NexusLiveDraftSnapshot {
        try NexusLiveDraftSnapshot.verified(data, sourceID: source, expectedSequence: cursor.lastSequence,
                                           eventID: cursor.lastEventID, fingerprint: cursor.lastFingerprint)
    }
    // Recompute checksums for deliberately malformed fixtures so validation of
    // canonical rows/order is tested independently of a checksum mismatch.
    static func signed(_ object: [String: Any]) throws -> Data {
        var object = object
        let cursor = object["cursor"] as! [String: Any]
        let rows = object["records"] as! [[String: Any]]
        var fields: [String?] = ["NXJ1.snapshot.v1", cursor["sourceID"] as? String,
                                (cursor["lastSequence"] as! NSNumber).stringValue,
                                cursor["lastEventID"] as? String, cursor["lastFingerprint"] as? String,
                                String(rows.count)]
        for row in rows {
            fields += [row["kind"] as? String, row["chatID"] as? String, row["threadID"] as? String,
                       (row["sequence"] as! NSNumber).stringValue,
                       (row["initialSequence"] as! NSNumber).stringValue,
                       row["initialBase64"] as? String, row["payloadBase64"] as? String]
        }
        var hash = SHA256()
        for field in fields {
            if let field {
                hash.update(data: Data("\(field.utf8.count):".utf8))
                hash.update(data: Data(field.utf8))
            } else { hash.update(data: Data("-1:".utf8)) }
        }
        object["snapshotFingerprint"] = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-snapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() throws -> NexusLiveDraftTransport {
            try NexusLiveDraftTransport(path: directory.appendingPathComponent("drafts.sqlite").path,
                                       accountID: "snapshot-probe", actorID: "self", sourceID: source)
        }
        var store = try open()
        defer { store.close() }
        let zero = try store.status()
        let zeroJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(zero)) as! [String: Any]
        try require(zeroJSON["lastEventID"] is NSNull && zeroJSON["lastFingerprint"] is NSNull, "Cursor encoding must preserve explicit nullable witnesses")
        let empty = try store.snapshotJSON(expectedSequence: 0, eventID: nil, fingerprint: nil)
        try require(try decode(empty, zero).records.isEmpty, "Empty snapshot")
        let cursor = try store.apply(batchJSON: batch([
            event(1, kind: "chat", chat: "9223372036854775807", after: "AAECA/8="),
            event(2, kind: "thread", chat: "-9223372036854775808", thread: "9007199254740993", after: "8J+Zgg=="),
            event(3, kind: "persistent", chat: "чат:e\u{301}🙂", after: ""),
            event(4, kind: "chat", chat: "0", after: nil),
            event(5, kind: "chat", chat: "9223372036854775807", before: "AAECA/8=", after: nil)
        ]))
        let raw = try store.snapshotJSON(expectedSequence: cursor.lastSequence, eventID: cursor.lastEventID,
                                         fingerprint: cursor.lastFingerprint)
        let snapshot = try decode(raw, cursor)
        try require(snapshot.snapshotFingerprint == "776eb8081ffd110bc5a38178c185df8ae48fd2e8fab9708d1957720083f64a8f", "Independent Rust/Swift framing fixture")
        try require(snapshot.records.count == 4 && snapshot.records[1].initialBase64 == "AAECA/8=" && snapshot.records[1].payloadBase64 == nil, "Initial value and tombstone retained")
        try require(snapshot.records[2].payloadBase64 == "" && snapshot.records[3].threadID == "9007199254740993", "Empty/binary/wide thread values retained")
        store.close(); store = try open()
        let reopened = try store.snapshotJSON(expectedSequence: cursor.lastSequence, eventID: cursor.lastEventID,
                                             fingerprint: cursor.lastFingerprint)
        try require(reopened == raw, "Snapshot must survive restart byte-for-byte")
        try rejects("Stale cursor accepted") { _ = try store.snapshotJSON(expectedSequence: 0, eventID: nil, fingerprint: nil) }
        let original = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
        var changed = original
        changed["snapshotFingerprint"] = String(repeating: "0", count: 64)
        try rejects("Wrong digest accepted") { _ = try decode(JSONSerialization.data(withJSONObject: changed), cursor) }
        changed = original; changed["unexpected"] = true
        try rejects("Unknown field accepted") { _ = try decode(signed(changed), cursor) }
        var rows = original["records"] as! [[String: Any]]
        rows[0].removeValue(forKey: "payloadBase64")
        changed = original; changed["records"] = rows
        try rejects("Missing nullable field accepted") { _ = try decode(signed(changed), cursor) }
        rows = original["records"] as! [[String: Any]]; rows.reverse()
        changed = original; changed["records"] = rows
        try rejects("Unsorted records accepted") { _ = try decode(signed(changed), cursor) }
        rows = original["records"] as! [[String: Any]]; rows.insert(rows[0], at: 0)
        changed = original; changed["records"] = rows
        try rejects("Duplicate scope accepted") { _ = try decode(signed(changed), cursor) }
        rows = original["records"] as! [[String: Any]]; rows[0]["payloadBase64"] = "YR=="
        changed = original; changed["records"] = rows
        try rejects("Noncanonical base64 accepted") { _ = try decode(signed(changed), cursor) }
        rows = original["records"] as! [[String: Any]]; rows[0]["sequence"] = 0
        changed = original; changed["records"] = rows
        try rejects("Invalid sequence accepted") { _ = try decode(signed(changed), cursor) }
        let duplicate = "{\"storage\":\"rust\"," + String(decoding: raw.dropFirst(), as: UTF8.self)
        try rejects("Duplicate JSON key accepted") { _ = try decode(Data(duplicate.utf8), cursor) }
        let escapedDuplicate = "{\"sto\\u0072age\":\"rust\"," + String(decoding: raw.dropFirst(), as: UTF8.self)
        try rejects("Escaped duplicate JSON key accepted") { _ = try decode(Data(escapedDuplicate.utf8), cursor) }
        let unicodeCursor = try store.apply(batchJSON: batch([
            event(6, kind: "chat", chat: "e\u{301}", after: "YQ=="),
            event(7, kind: "chat", chat: "é", after: "Yg==")
        ]))
        let unicode = try decode(store.snapshotJSON(expectedSequence: unicodeCursor.lastSequence, eventID: unicodeCursor.lastEventID,
                                                   fingerprint: unicodeCursor.lastFingerprint), unicodeCursor)
        try require(unicode.records.count == 6, "Canonically equivalent Unicode IDs were merged")
        print("PASS native snapshot Swift→C→Rust: exact cursor, independent digest, complete tombstones, restart, binary/Unicode/wide IDs; strict shape, duplicate keys, canonical ordering/base64 and corruption rejection")
    }
}
