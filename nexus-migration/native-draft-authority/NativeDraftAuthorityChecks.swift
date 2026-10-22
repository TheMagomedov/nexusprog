import Foundation

// Minimal platform/codec doubles: no production native getter or table is copied.
final class ValueBoxKey: Hashable {
    var bytes: Data
    init(length: Int) { bytes = Data(repeating: 0, count: length) }
    var length: Int { bytes.count }
    func setInt32(_ offset: Int, value: Int32) {
        var integer = value.bigEndian
        withUnsafeBytes(of: &integer) { bytes.replaceSubrange(offset..<(offset + 4), with: $0) }
    }
    func setInt64(_ offset: Int, value: Int64) {
        var integer = value.bigEndian
        withUnsafeBytes(of: &integer) { bytes.replaceSubrange(offset..<(offset + 8), with: $0) }
    }
    func getInt32(_ offset: Int) -> Int32 {
        Int32(bitPattern: bytes[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }
    static func == (lhs: ValueBoxKey, rhs: ValueBoxKey) -> Bool { lhs.bytes == rhs.bytes }
    func hash(into hasher: inout Hasher) { hasher.combine(bytes) }
}
struct PeerId: Hashable { let value: Int64; init(_ value: Int64) { self.value = value } }
struct PeerChatThreadId: Hashable { let peerId: PeerId; let threadId: Int64 }
struct StoredPeerChatInterfaceState: Codable, Equatable { let text: String }
struct PreferencesEntry { let data: Data }
struct AdaptedPostboxDecoder {
    func decode<T: Decodable>(_ type: T.Type, from bytes: Data) throws -> T {
        try JSONDecoder().decode(type, from: bytes)
    }
}
private struct CheckFailure: Error { let description: String }
private func expect(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
    if try !condition() { throw CheckFailure(description: description) }
}
private func rejected(_ description: String, _ action: () throws -> Void) throws {
    do { try action() }
    catch is NexusDraftAuthorityError { return }
    throw CheckFailure(description: description)
}
private let fixture = #"""
{
  "cursor": {
    "sourceID": "11111111-2222-3333-4444-555555555555",
    "lastSequence": 5,
    "lastEventID": "11111111-2222-3333-4444-555555555555:5",
    "lastFingerprint": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "authority": "native",
    "networkAuthorized": false
  },
  "records": [
    {
      "kind": "chat",
      "chatID": "-9223372036854775808",
      "threadID": null,
      "sequence": 1,
      "initialSequence": 1,
      "initialBase64": null,
      "payloadBase64": "AAH/8J+Zgg=="
    },
    {
      "kind": "chat",
      "chatID": "9",
      "threadID": null,
      "sequence": 5,
      "initialSequence": 2,
      "initialBase64": "YQ==",
      "payloadBase64": null
    },
    {
      "kind": "persistent",
      "chatID": "9223372036854775807",
      "threadID": null,
      "sequence": 3,
      "initialSequence": 3,
      "initialBase64": null,
      "payloadBase64": ""
    },
    {
      "kind": "thread",
      "chatID": "-1",
      "threadID": "9223372036854775807",
      "sequence": 4,
      "initialSequence": 4,
      "initialBase64": null,
      "payloadBase64": "dG9waWM="
    }
  ],
  "snapshotFingerprint": "7098c758e2a4bfb01d388a21c66757edf44e62b40aacb1e7ae26ebb121e2badb",
  "storage": "rust",
  "writeIngress": "native_commit_journal",
  "networkAuthorized": false
}
"""#

// A synchronized test holder allows deterministic cross-thread events without
// granting Sendable to the production gate or exposing unsynchronized test data.
private final class ConcurrentGateProbe: @unchecked Sendable {
    let gate = NexusDraftPublicationGate()
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let completed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var values: [Int] = []
    func append(_ value: Int) { lock.lock(); values.append(value); lock.unlock() }
    func snapshot() -> [Int] { lock.lock(); defer { lock.unlock() }; return values }
}

@main
private enum NativeDraftAuthorityChecks {
    static func main() throws {
        let original = try JSONSerialization.jsonObject(with: Data(fixture.utf8)) as! [String: Any]
        let valid = try JSONDecoder().decode(NexusDraftAuthoritySnapshot.self, from: Data(fixture.utf8))
        let rows = try valid.validatedRows(expected: valid.cursor)
        let chat = NexusDraftJournalKey(kind: "chat", chatID: Int64.min, threadID: nil)
        let tombstone = NexusDraftJournalKey(kind: "chat", chatID: 9, threadID: nil)
        let preference = NexusDraftJournalKey(kind: "persistent", chatID: Int64.max, threadID: nil)
        let topic = NexusDraftJournalKey(kind: "thread", chatID: -1, threadID: Int64.max)
        try expect(rows.count == 3, "complete snapshot returns live rows and applies tombstone")
        try expect(rows[chat] == Data([0, 1, 255]) + Data("🙂".utf8), "binary and Unicode are exact")
        try expect(rows[tombstone] == nil && rows[preference] == Data(), "tombstone differs from empty payload")
        try expect(rows[topic] == Data("topic".utf8), "signed full-width topic identity")

        for fault in ["source", "cursor", "event", "cursor-fingerprint", "storage", "ingress", "network", "authority",
                      "digest", "payload", "duplicate", "order", "kind", "chat-id", "thread-id", "missing-thread",
                      "unexpected-thread", "initial-sequence", "future-sequence", "base64", "noncanonical-base64", "initial-base64"] {
            var body = original
            var cursor = body["cursor"] as! [String: Any]
            var records = body["records"] as! [[String: Any]]
            switch fault {
            case "source": cursor["sourceID"] = "different-source"
            case "cursor": cursor["lastSequence"] = 6
            case "event": cursor["lastEventID"] = "wrong-event"
            case "cursor-fingerprint": cursor["lastFingerprint"] = String(repeating: "b", count: 64)
            case "storage": body["storage"] = "native"
            case "ingress": body["writeIngress"] = "unapproved"
            case "network": body["networkAuthorized"] = true
            case "authority": cursor["authority"] = "sender"
            case "digest": body["snapshotFingerprint"] = String(repeating: "0", count: 64)
            case "payload": records[0]["payloadBase64"] = "Yg=="
            case "duplicate": records.append(records[0])
            case "order": records.swapAt(0, 1)
            case "kind": records[0]["kind"] = "unscoped"
            case "chat-id": records[0]["chatID"] = "01"
            case "thread-id": records[3]["threadID"] = "9223372036854775808"
            case "missing-thread": records[3]["threadID"] = NSNull()
            case "unexpected-thread": records[0]["threadID"] = "1"
            case "initial-sequence": records[0]["initialSequence"] = 0
            case "future-sequence": records[0]["sequence"] = 6
            case "base64": records[0]["payloadBase64"] = "bad!"
            case "noncanonical-base64": records[0]["payloadBase64"] = "YR=="
            default: records[0]["initialBase64"] = "bad!"
            }
            body["cursor"] = cursor; body["records"] = records
            let snapshot = try JSONDecoder().decode(NexusDraftAuthoritySnapshot.self, from: JSONSerialization.data(withJSONObject: body))
            try rejected("reject " + fault) { _ = try snapshot.validatedRows(expected: valid.cursor) }
        }
        let encoded = try JSONEncoder().encode(StoredPeerChatInterfaceState(text: "draft🙂"))
        let cache = try NexusDraftAuthorityCache(prefix: -45, rows: [chat: encoded, topic: encoded, preference: Data([0, 255])])
        try expect(cache.chats[PeerId(Int64.min)]?.text == "draft🙂", "cache decodes correct peer")
        try expect(cache.threads[PeerChatThreadId(peerId: PeerId(-1), threadId: Int64.max)]?.text == "draft🙂", "cache isolates topic")
        try expect(cache.preferences[preference.nativeKey(prefix: -45)]?.data == Data([0, 255]), "preference bytes remain opaque")
        try expect(cache.containsPreference(preference.nativeKey(prefix: -45)), "scoped preference recognized")
        try expect(!cache.containsPreference(preference.nativeKey(prefix: -44)) && !cache.containsPreference(ValueBoxKey(length: 4)), "foreign prefix/length excluded")
        do {
            _ = try NexusDraftAuthorityCache(prefix: -45, rows: [chat: Data("invalid codec".utf8)])
            throw CheckFailure(description: "cache must propagate decoder failure")
        } catch is DecodingError { }
        try expect(cache.rows[chat] == encoded, "failed new cache does not mutate the prior snapshot")

        let gate = NexusDraftPublicationGate()
        var output: [Int] = []
        gate.submit { output.append(1); gate.submit { output.append(3) } }
        gate.submit { output.append(2) }
        try expect(output.isEmpty, "no initial publication before receipt")
        gate.open()
        try expect(output == [1, 2, 3], "reentrant submission cannot overtake pending events")
        gate.open(); gate.submit { output.append(4) }
        try expect(output == [1, 2, 3, 4], "open is idempotent and future events publish")
        gate.cancel(); gate.submit { output.append(5) }
        try expect(output == [1, 2, 3, 4], "cancellation rejects future events")
        let cancelled = NexusDraftPublicationGate()
        cancelled.submit { output.append(99) }; cancelled.cancel(); cancelled.open()
        try expect(output == [1, 2, 3, 4], "cancel before receipt never publishes")
        let duringDrain = NexusDraftPublicationGate()
        duringDrain.submit { output.append(5); duringDrain.cancel() }
        duringDrain.submit { output.append(99) }; duringDrain.open()
        try expect(output == [1, 2, 3, 4, 5], "cancel during drain stops remaining callbacks")

        let concurrent = ConcurrentGateProbe()
        concurrent.gate.submit {
            concurrent.append(1); concurrent.started.signal()
            _ = concurrent.resume.wait(timeout: .now() + 5)
        }
        concurrent.gate.submit { concurrent.append(2) }
        DispatchQueue.global().async { concurrent.gate.open(); concurrent.completed.signal() }
        try expect(concurrent.started.wait(timeout: .now() + 5) == .success, "gate began draining")
        concurrent.gate.submit { concurrent.append(3) }
        concurrent.resume.signal()
        try expect(concurrent.completed.wait(timeout: .now() + 5) == .success, "gate completed drain")
        try expect(concurrent.snapshot() == [1, 2, 3], "concurrent submit cannot pass buffered events")
        print("PASS: 5 authority protocol groups (snapshot, rejection, cache, publication, concurrency)")
    }
}
