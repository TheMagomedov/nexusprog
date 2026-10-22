import Foundation
import CryptoKit

private struct JournalProbeFailure: Error { let reason: String }
private func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw JournalProbeFailure(reason: reason) }
}

@main
struct NativeJournalParity {
    static let source = "82f92317-3877-4775-9931-e4b20dc1c303"
    static let chat = "-9223372036854775808"
    static func event(_ sequence: Int64, kind: String = "chat", thread: String? = nil,
                      before: Data?, after: Data?) -> NexusDraftJournalEvent {
        NexusDraftJournalEvent(sequence: sequence, eventID: "\(source):\(sequence)", kind: kind,
                               chatID: chat, threadID: thread, beforeBase64: before?.base64EncodedString(),
                               afterBase64: after?.base64EncodedString())
    }
    static func batch(_ events: [NexusDraftJournalEvent]) throws -> Data {
        try JSONEncoder().encode(NexusDraftJournalBatch(sourceID: source, events: events))
    }
    // Independently compute the native receipt framing across the real C ABI.
    static func fingerprint(_ sequence: Int64, kind: String, thread: String?, before: Data?, after: Data?) -> String {
        let fields: [String?] = [source, String(sequence), "\(source):\(sequence)", kind, chat, thread,
                                  before?.base64EncodedString(), after?.base64EncodedString()]
        var hash = SHA256()
        for field in fields {
            if let field {
                let data = Data(field.utf8)
                hash.update(data: Data("\(data.count):".utf8)); hash.update(data: data)
            } else { hash.update(data: Data("-1:".utf8)) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    static func row(_ store: NexusLiveDraftTransport, kind: String = "chat", thread: String? = nil) throws -> [String: Any] {
        let raw = try store.read(kind: kind, chatID: chat, threadID: thread)
        guard let value = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            throw JournalProbeFailure(reason: "Invalid row")
        }
        return value
    }
    static func rejects(_ action: () throws -> Void) throws {
        do { try action() }
        catch is NexusLiveDraftTransportError { return }
        throw JournalProbeFailure(reason: "Invalid operation unexpectedly succeeded")
    }
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-live-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("journal.sqlite").path
        func open() throws -> NexusLiveDraftTransport {
            try NexusLiveDraftTransport(path: path, accountID: "probe-account", actorID: "self", sourceID: source)
        }
        var store = try open()
        defer { store.close() }
        try require(try store.status().lastSequence == 0, "Fresh cursor")
        try require(try row(store)["observed"] as? Bool == false, "Absent is distinct from clear")
        let original = Data([0, 255, 17, 128]) + Data("Привет 👩🏽‍💻\ne\u{0301} unknown-field\u{0000}".utf8)
        let changed = Data([254, 0, 1]) + Data("Черновик 2\n".utf8)
        let first = try batch([event(1, before: nil, after: original)])
        let cursor = try store.apply(batchJSON: first)
        try require(cursor.lastSequence == 1 && cursor.lastFingerprint == fingerprint(1, kind: "chat", thread: nil, before: nil, after: original), "Swift/Rust receipt mismatch")
        try require(try row(store)["afterBase64"] as? String == original.base64EncodedString(), "Binary draft altered")
        store.close(); store = try open()
        let replay = try store.apply(batchJSON: first)
        try require(replay.lastSequence == 1 && replay.lastFingerprint == cursor.lastFingerprint, "Replay after committed-but-unacknowledged restart")
        _ = try store.apply(batchJSON: batch([event(2, before: original, after: changed),
                                            event(3, kind: "thread", thread: "9223372036854775807", before: nil, after: original)]))
        try require(try row(store)["initialBase64"] as? String == original.base64EncodedString(), "Initial bytes changed")
        try require(try row(store, kind: "thread", thread: "9223372036854775807")["afterBase64"] as? String == original.base64EncodedString(), "Thread scope not independent")
        try rejects { _ = try store.apply(batchJSON: batch([event(4, before: changed, after: nil), event(5, kind: "thread", thread: "9223372036854775807", before: changed, after: nil)])) }
        try require(try store.status().lastSequence == 3 && row(store)["afterBase64"] as? String == changed.base64EncodedString(), "Conflicting batch partially committed")
        _ = try store.apply(batchJSON: batch([event(4, before: changed, after: nil)]))
        store.close(); store = try open()
        let cleared = try row(store)
        try require(cleared["observed"] as? Bool == true && cleared["afterBase64"] is NSNull, "Clear resurrected on reopen")
        _ = try store.apply(batchJSON: first)
        try require(try row(store)["afterBase64"] is NSNull, "Old replay resurrected draft")
        try rejects { _ = try store.apply(batchJSON: batch([event(6, before: nil, after: changed)])) }
        try rejects { _ = try store.apply(batchJSON: batch([event(4, before: changed, after: original)])) }
        try require(try store.status().lastSequence == 4, "Failed event advanced cursor")
        try rejects { _ = try NexusLiveDraftTransport(path: path, accountID: "probe-account", actorID: "self", sourceID: source) }
        store.close()
        try rejects { _ = try NexusLiveDraftTransport(path: path, accountID: "other", actorID: "self", sourceID: source) }
        try rejects { _ = try NexusLiveDraftTransport(path: path, accountID: "probe-account", actorID: "self", sourceID: "d35d751d-76ec-4a50-9fb8-578ab536efb9") }
        store = try open()
        try require(try store.status().lastSequence == 4, "Refused open changed data")
        print("PASS production live-draft Swift→C→Rust: binary/Unicode bytes, large IDs, thread scope, exact receipt, restart/replay, atomic conflict rollback, durable clear, gap/stale rejection, owner/source isolation")
    }
}
