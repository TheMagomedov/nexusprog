import Foundation

// Minimal storage test double. The production journal is compiled verbatim from
// the native checkout. This checks its durable-record protocol, not SQLite or
// the native transaction hook; those require the separate simulator checks.
enum ValueBoxKeyType { case binary, int64 }
struct ValueBoxTable {
    let id: Int32
    let keyType: ValueBoxKeyType
    let compactValuesOnCreation: Bool
}
final class ValueBoxKey {
    var bytes: Data
    init(length: Int) { bytes = Data(repeating: 0, count: length) }
    func setInt32(_ offset: Int, value: Int32) {
        var integer = value.bigEndian
        withUnsafeBytes(of: &integer) { bytes.replaceSubrange(offset..<(offset + 4), with: $0) }
    }
    func setInt64(_ offset: Int, value: Int64) {
        var integer = value.bigEndian
        withUnsafeBytes(of: &integer) { bytes.replaceSubrange(offset..<(offset + 8), with: $0) }
    }
}
final class ReadBuffer {
    let data: Data
    init(data: Data) { self.data = data }
    func makeData() -> Data { data }
}
final class TestValueBox {
    private var tables: [Int32: [Data: Data]] = [:]
    func exists(_ table: ValueBoxTable, key: ValueBoxKey) -> Bool { tables[table.id]?[key.bytes] != nil }
    func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? { tables[table.id]?[key.bytes].map(ReadBuffer.init) }
    func set(_ table: ValueBoxTable, key: ValueBoxKey, value: ReadBuffer) { tables[table.id, default: [:]][key.bytes] = value.data }
    func remove(_ table: ValueBoxTable, key: ValueBoxKey, secure: Bool) { tables[table.id]?[key.bytes] = nil }
    func count(_ table: ValueBoxTable) -> Int { tables[table.id]?.count ?? 0 }
}
class Table {
    let valueBox: TestValueBox
    let table: ValueBoxTable
    let useCaches: Bool
    init(valueBox: TestValueBox, table: ValueBoxTable, useCaches: Bool) {
        self.valueBox = valueBox; self.table = table; self.useCaches = useCaches
    }
}

private struct CheckFailure: Error { let description: String }
private func expect(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
    if try !condition() { throw CheckFailure(description: description) }
}
private func rejected(_ description: String, _ action: () throws -> Void) throws {
    do { try action() }
    catch is NexusDraftJournalError { return }
    throw CheckFailure(description: description)
}

@main
private enum NativeDraftJournalChecks {
    static func main() throws {
        let box = TestValueBox()
        let table = NexusDraftJournalTable.tableSpec()
        let journal = NexusDraftJournalTable(valueBox: box, table: table, useCaches: false)
        try expect(!journal.isEnabled, "reading disabled journal creates no table")
        try expect(box.count(table) == 0, "no hidden initial writes")
        try expect(try journal.begin(prefix: 45), "first activation")
        let baseline = try journal.info()
        try expect(baseline.lastSequence == 0 && baseline.acknowledgedSequence == 0, "empty source cursor")
        try expect(!(try journal.begin(prefix: 45)), "same activation is idempotent")
        try rejected("prefix drift must fail") { _ = try journal.begin(prefix: 46) }

        let chat = NexusDraftJournalKey(kind: "chat", chatID: 90000001, threadID: nil)
        let thread = NexusDraftJournalKey(kind: "thread", chatID: 90000001, threadID: Int64.max)
        let preferences = NexusDraftJournalKey(kind: "persistent", chatID: 90000001, threadID: nil)
        let original = Data([0, 255, 1, 254]) + Data("черновик🙂".utf8)
        let edited = Data("edited\nsecond line".utf8)
        try journal.append(chat, before: nil, after: original)
        try journal.append(chat, before: original, after: edited)
        try journal.append(chat, before: edited, after: nil)
        try journal.append(thread, before: nil, after: Data())
        try journal.append(preferences, before: nil, after: original)
        try journal.append(chat, before: nil, after: nil)
        let batch = try journal.batch()
        try expect(batch.events.count == 5, "equal/no-op values do not create events")
        try expect(batch.events.map(\.sequence) == [1, 2, 3, 4, 5], "contiguous order")
        try expect(batch.events[0].afterBase64 == original.base64EncodedString(), "opaque binary exact")
        try expect(batch.events[2].beforeBase64 == edited.base64EncodedString() && batch.events[2].afterBase64 == nil, "clear remains tombstone")
        try expect(batch.events[3].afterBase64 == "", "empty payload is distinct from absent")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(batch)) as! [String: Any]
        let wire = json["events"] as! [[String: Any]]
        try expect(wire[0]["beforeBase64"] is NSNull && wire[0]["threadID"] is NSNull, "explicit baseline nulls")
        try expect(wire[2]["afterBase64"] is NSNull, "explicit clear null")

        let first = batch.events[0]
        try rejected("wrong source must not prune") {
            try journal.acknowledge(sourceID: UUID().uuidString, sequence: first.sequence, eventID: first.eventID, fingerprint: first.fingerprint(sourceID: batch.sourceID))
        }
        try rejected("wrong fingerprint must not prune") {
            try journal.acknowledge(sourceID: batch.sourceID, sequence: first.sequence, eventID: first.eventID, fingerprint: String(repeating: "0", count: 64))
        }
        try expect(try journal.batch().events.count == 5, "rejected acknowledgements retain all rows")
        try journal.acknowledge(sourceID: batch.sourceID, sequence: first.sequence, eventID: first.eventID, fingerprint: first.fingerprint(sourceID: batch.sourceID))
        try journal.acknowledge(sourceID: batch.sourceID, sequence: first.sequence, eventID: first.eventID, fingerprint: first.fingerprint(sourceID: batch.sourceID))
        try expect(try journal.batch().events.map(\.sequence) == [2, 3, 4, 5], "exact acknowledged prefix pruned")
        try expect(box.count(table) == 5, "metadata and unacknowledged rows remain")

        let reopened = NexusDraftJournalTable(valueBox: box, table: table, useCaches: false)
        let reopenedInfo = try reopened.info()
        try expect(reopenedInfo.sourceID == baseline.sourceID && reopenedInfo.acknowledgedSequence == 1, "source and receipt survive reopen")
        try expect(try reopened.batch().events.count == 4, "unacknowledged tail survives reopen")
        let last = batch.events.last!
        try reopened.acknowledge(sourceID: batch.sourceID, sequence: last.sequence, eventID: last.eventID, fingerprint: last.fingerprint(sourceID: batch.sourceID))
        try expect(try reopened.batch().events.isEmpty, "caught up")
        try expect(box.count(table) == 1, "acknowledged event bytes pruned; receipt retained")
        try rejected("old ack cannot roll cursor backwards") {
            try reopened.acknowledge(sourceID: batch.sourceID, sequence: first.sequence, eventID: first.eventID, fingerprint: first.fingerprint(sourceID: batch.sourceID))
        }

        for index in 0..<70 {
            try reopened.append(NexusDraftJournalKey(kind: "chat", chatID: Int64(index), threadID: nil), before: nil, after: Data([UInt8(index)]))
        }
        try expect(try reopened.batch().events.count == 64, "bounded entry count")
        let boundedLast = try reopened.batch().events.last!
        try reopened.acknowledge(sourceID: batch.sourceID, sequence: boundedLast.sequence, eventID: boundedLast.eventID, fingerprint: boundedLast.fingerprint(sourceID: batch.sourceID))
        try expect(try reopened.batch().events.count == 6, "bounded remainder retained")

        let byteBox = TestValueBox()
        let byteJournal = NexusDraftJournalTable(valueBox: byteBox, table: table, useCaches: false)
        _ = try byteJournal.begin(prefix: 45)
        let large = Data(repeating: 23, count: 6 * 1024 * 1024)
        for index in 0..<3 {
            try byteJournal.append(NexusDraftJournalKey(kind: "chat", chatID: Int64(index), threadID: nil), before: large, after: large + Data([0]))
        }
        try expect(try byteJournal.batch().events.count == 1, "byte budget batches without truncating a record")
        try expect(byteBox.count(table) == 4, "all oversized tail rows remain")

        let countBeforeFence = box.count(table)
        reopened.markCaptureFailure()
        try rejected("failure fence survives reopen") {
            _ = try NexusDraftJournalTable(valueBox: box, table: table, useCaches: false).info()
        }
        try rejected("failure fence prevents misleading replay") { _ = try reopened.batch() }
        try expect(box.count(table) == countBeforeFence + 1, "fence retains pending data")
        print("PASS: 7 native draft journal protocol groups; production source compiled verbatim")
    }
}
