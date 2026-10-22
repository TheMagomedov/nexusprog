import Foundation

// Minimal in-memory test double. The production journal is compiled verbatim;
// these checks do not substitute for real SQLite or native UI qualification.
enum ValueBoxKeyType { case binary, int64 }
struct ValueBoxTable {
    let id: Int32
    let keyType: ValueBoxKeyType
    let compactValuesOnCreation: Bool
}
final class ValueBoxKey {
    let memory: UnsafeMutableRawPointer
    let length: Int
    var bytes: Data { Data(bytes: memory, count: length) }
    init(length: Int) { self.length = length; memory = malloc(max(1, length))!; memset(memory, 0, length) }
    deinit { free(memory) }
    func setUInt8(_ offset: Int, value: UInt8) { memory.storeBytes(of: value, toByteOffset: offset, as: UInt8.self) }
    func setInt32(_ offset: Int, value: Int32) {
        var integer = value.bigEndian
        _ = withUnsafeBytes(of: &integer) { memcpy(memory.advanced(by: offset), $0.baseAddress!, 4) }
    }
    func setInt64(_ offset: Int, value: Int64) {
        var integer = value.bigEndian
        _ = withUnsafeBytes(of: &integer) { memcpy(memory.advanced(by: offset), $0.baseAddress!, 8) }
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
    private func keys(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> [Data] {
        (tables[table.id] ?? [:]).keys.filter {
            start.bytes.lexicographicallyPrecedes($0) && $0.lexicographicallyPrecedes(end.bytes)
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }
    func count(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> Int { keys(table, start: start, end: end).count }
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> Bool, limit: Int) {
        var count = 0
        for data in keys(table, start: start, end: end) {
            let key = ValueBoxKey(length: data.count)
            _ = data.withUnsafeBytes { memcpy(key.memory, $0.baseAddress!, data.count) }
            if !values(key, ReadBuffer(data: tables[table.id]![data]!)) { break }
            count += 1
            if limit > 0 && count >= limit { break }
        }
    }
    func removeRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) {
        for key in keys(table, start: start, end: end) { tables[table.id]?[key] = nil }
    }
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
    catch is NexusHistoryJournalError { return }
    throw CheckFailure(description: description)
}
private func object(_ data: Data) throws -> [String: Any] { try JSONSerialization.jsonObject(with: data) as! [String: Any] }
private func rawKey(_ id: Int64) -> Data {
    let key = ValueBoxKey(length: 8); key.setInt64(0, value: id); return key.bytes
}
private func draft(_ sequence: Int64 = 0) -> NexusHistoryDraftCursor {
    NexusHistoryDraftCursor(sourceID: "c6ee2fa0-1111-4444-8888-ccccdddd0000", lastSequence: sequence,
        lastEventID: sequence == 0 ? nil : "c6ee2fa0-1111-4444-8888-ccccdddd0000:\(sequence)",
        lastFingerprint: sequence == 0 ? nil : String(repeating: "a", count: 64))
}

#if !NEXUS_HISTORY_SQLITE_CHECKS
@main
private enum NativeHistoryJournalChecks {
    static func main() throws {
        let box = TestValueBox(), spec = NexusHistoryJournalTable.tableSpec()
        let journal = NexusHistoryJournalTable(valueBox: box, table: spec, useCaches: false)
        var rows: [String: [Data: Data]] = [:]
        // More than one chunk, binary bytes, signed integer keys, duplicate FTS
        // itemIDs kept separate by their native rowids, and empty unsent values.
        for id in 0..<260 { rows["t7", default: [:]][rawKey(Int64(id))] = Data([0, 255, UInt8(id % 256)]) }
        rows["t2"] = [rawKey(Int64.min): Data("peer🙂".utf8)]
        rows["t11"] = [rawKey(10): Data(), rawKey(20): Data()]
        rows["ft41"] = [rawKey(1): Data("1:c3:dup4:text0:".utf8), rawKey(2): Data("1:c3:dup-1:0:".utf8)]
        try expect(!journal.isEnabled && box.count(spec) == 0, "disabled journal has no writes")
        let baseline = try journal.start(draft: draft(), nativeVersion: 7) { table, emit in
            for key in (rows[table] ?? [:]).keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) { try emit(key, rows[table]![key]!) }
        }
        try journal.finishCapture(draft: draft(), nativeVersion: 7) { table, key in rows[table]?[key] }
        let first = try object(journal.chunk(sequence: 1, chunkIndex: 0))
        try expect(first["chunkCount"] as? Int == 2, "coherent baseline split into two complete chunks")
        try expect(first["previousTransactionID"] is NSNull && first["previousFingerprint"] is NSNull, "explicit initial cursor nulls")
        try expect((first["draftBefore"] as! [String: Any])["lastEventID"] is NSNull, "explicit draft cursor null")
        try expect(baseline.lastSequence == 1 && baseline.acknowledgedSequence == 0, "staging never acknowledges")
        let baselineChunks = try (0..<2).map { try journal.chunk(sequence: 1, chunkIndex: $0) }
        let source = baseline.sourceID, epoch = baseline.sourceEpoch
        let baselineSnapshot = try journal.sourceSnapshot { table, emit in
            for (key, value) in rows[table] ?? [:] { try emit(key, value) }
        }
        var snapshotFields: [String?] = ["NXH1.snapshot.v1", baseline.sourceID, baseline.sourceEpoch, "1",
            baseline.lastTransactionID, baseline.lastFingerprint, String(baseline.tables.count)]
        snapshotFields += baseline.tables.map(Optional.some)
        snapshotFields += ["265"]
        for table in baseline.tables {
            for key in (rows[table] ?? [:]).keys.sorted(by: { $0.base64EncodedString() < $1.base64EncodedString() }) {
                snapshotFields += [table, key.base64EncodedString(), rows[table]![key]!.base64EncodedString()]
            }
        }
        try expect(baselineSnapshot.liveRowCount == 265 && baselineSnapshot.snapshotFingerprint == NexusHistoryCodec.hash(snapshotFields), "coherent bounded snapshot sorts exactly as Rust")
        let beforeWrongACK = box.count(spec)
        try rejected("partial/out-of-order ack rejected") {
            try journal.acknowledge(sourceID: source, sourceEpoch: epoch, sequence: 2, transactionID: "\(epoch):2", fingerprint: String(repeating: "0", count: 64))
        }
        try rejected("wrong full ack rejected") {
            try journal.acknowledge(sourceID: source, sourceEpoch: epoch, sequence: 1, transactionID: "\(epoch):1", fingerprint: String(repeating: "0", count: 64))
        }
        try expect(box.count(spec) == beforeWrongACK, "failed ack retains all evidence")
        try journal.beginCapture(draft: draft(), nativeVersion: 7)
        for id in 0..<260 {
            let key = rawKey(Int64(id)), old = rows["t7"]![key]!
            journal.capture(table: "t7", key: key, before: old)
            rows["t7"]![key] = Data("intermediate".utf8)
            journal.capture(table: "t7", key: key, before: rows["t7"]![key])
            rows["t7"]![key] = id == 0 ? nil : Data([254, UInt8(id % 256)])
        }
        journal.capture(table: "t11", key: rawKey(10), before: Data())
        rows["t11"]?[rawKey(10)] = nil
        journal.capture(table: "ft41", key: rawKey(2), before: rows["ft41"]?[rawKey(2)])
        rows["ft41"]?[rawKey(2)] = nil
        try journal.finishCapture(draft: draft(1), nativeVersion: 8) { table, key in rows[table]?[key] }
        let deltaChunks = try (0..<2).map { try journal.chunk(sequence: 2, chunkIndex: $0) }
        let delta = try object(deltaChunks[0])
        try expect(delta["chunkCount"] as? Int == 2 && delta["previousFingerprint"] as? String == baseline.lastFingerprint, "delta has linked full predecessor")
        let changes = try deltaChunks.flatMap { try object($0)["changes"] as! [[String: Any]] }
        try expect(changes.count == 262, "one final change per identity; FTS and unsent included")
        let zero = changes.first { $0["table"] as? String == "t7" && $0["keyBase64"] as? String == rawKey(0).base64EncodedString() }!
        try expect(zero["beforeBase64"] as? String == Data([0, 255, 0]).base64EncodedString() && zero["afterBase64"] is NSNull, "first before/latest tombstone preserved")
        let reopened = NexusHistoryJournalTable(valueBox: box, table: spec, useCaches: false)
        try expect(try reopened.chunk(sequence: 2, chunkIndex: 1) == deltaChunks[1], "pending bytes survive restart")
        try reopened.beginCapture(draft: draft(1), nativeVersion: 8)
        try reopened.finishCapture(draft: draft(1), nativeVersion: 9) { table, key in rows[table]?[key] }
        try expect(try reopened.info().lastSequence == 2, "unrelated native commit updates witness without mirror recursion")
        try reopened.beginCapture(draft: draft(1), nativeVersion: 9)
        try reopened.finishCapture(draft: draft(2), nativeVersion: 10) { table, key in rows[table]?[key] }
        try expect(try object(reopened.chunk(sequence: 3, chunkIndex: 0))["changes"] as? [String] == [], "draft-only native commit retains linked empty delta")
        try reopened.acknowledge(sourceID: source, sourceEpoch: epoch, sequence: 1, transactionID: "\(epoch):1", fingerprint: baseline.lastFingerprint!)
        try reopened.acknowledge(sourceID: source, sourceEpoch: epoch, sequence: 1, transactionID: "\(epoch):1", fingerprint: baseline.lastFingerprint!)
        try rejected("ACKed bytes removed") { _ = try reopened.chunk(sequence: 1, chunkIndex: 0) }
        try expect(try reopened.chunk(sequence: 2, chunkIndex: 1) == deltaChunks[1], "ACK never removes pending tail")
        try rejected("unobserved external commit detected") { try reopened.beginCapture(draft: draft(2), nativeVersion: 11) }
        let countBeforeFence = box.count(spec)
        reopened.markCaptureFailure()
        try rejected("permanent capture failure survives restart") { _ = try NexusHistoryJournalTable(valueBox: box, table: spec, useCaches: false).info() }
        try expect(box.count(spec) == countBeforeFence + 1 && reopened.protectsSource, "fence preserves source and pending chunks")

        let failedBox = TestValueBox(), failed = NexusHistoryJournalTable(valueBox: failedBox, table: spec, useCaches: false)
        try rejected("oversized baseline fails without partial publication") {
            _ = try failed.start(draft: draft(), nativeVersion: 0) { table, emit in
                if table == "t7" { try emit(Data([1]), Data(repeating: 0, count: NexusHistoryCodec.maximumValue + 1)) }
            }
        }
        try expect(!failed.isEnabled && failed.protectsSource, "failed baseline is fenced, never silently recreated")
        try rejected("failed source cannot retry as a new epoch") { _ = try failed.start(draft: draft(), nativeVersion: 0) { _, _ in } }

        if let index = CommandLine.arguments.firstIndex(of: "--emit-fixture"), index + 1 < CommandLine.arguments.count {
            let destination = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for (index, chunk) in baselineChunks.enumerated() { try chunk.write(to: destination.appendingPathComponent("baseline-\(index).json")) }
            for (index, chunk) in deltaChunks.enumerated() { try chunk.write(to: destination.appendingPathComponent("delta-\(index).json")) }
            try NexusHistoryCodec.encoder().encode(baseline).write(to: destination.appendingPathComponent("info.json"))
            try NexusHistoryCodec.encoder().encode(baselineSnapshot).write(to: destination.appendingPathComponent("snapshot-baseline.json"))

            // P11 queue ingress uses real binary identities and exact production
            // NXH1 capture; message payload stays opaque and includes media refs.
            let outboxDestination = destination.appendingPathComponent("outbox-fixture", isDirectory: true)
            try FileManager.default.createDirectory(at: outboxDestination, withIntermediateDirectories: false)
            let outboxBox = TestValueBox()
            let outboxJournal = NexusHistoryJournalTable(valueBox: outboxBox, table: spec, useCaches: false)
            let namespace = Data([0, 0, 0, 0]), identifier = Data([0, 0, 0, 23]), peer = rawKey(-9)
            let queueKey = namespace + identifier + peer
            let indexKey = peer + namespace + identifier
            let historyKey = peer + namespace + Data([0, 0, 0, 42]) + identifier
            var outboxRows: [String: [Data: Data]] = ["t11": [queueKey: Data()],
                "t4": [indexKey: Data([0, 42, 0, 0, 0])],
                "t7": [historyKey: Data("message🙂;media:opaque-resource-42;reply:23;scheduled:false".utf8)]]
            let outboxInfo = try outboxJournal.start(draft: draft(), nativeVersion: 1) { table, emit in
                for (key, value) in outboxRows[table] ?? [:] { try emit(key, value) }
            }
            try outboxJournal.finishCapture(draft: draft(), nativeVersion: 1) { table, key in outboxRows[table]?[key] }
            try outboxJournal.chunk(sequence: 1, chunkIndex: 0).write(to: outboxDestination.appendingPathComponent("baseline.json"))
            try outboxJournal.beginCapture(draft: draft(), nativeVersion: 1)
            outboxJournal.capture(table: "t7", key: historyKey, before: outboxRows["t7"]?[historyKey])
            outboxRows["t7"]?[historyKey] = Data("edited🙂;media:opaque-resource-42;reply:23;scheduled:false".utf8)
            try outboxJournal.finishCapture(draft: draft(1), nativeVersion: 2) { table, key in outboxRows[table]?[key] }
            try outboxJournal.chunk(sequence: 2, chunkIndex: 0).write(to: outboxDestination.appendingPathComponent("edit.json"))
            try outboxJournal.beginCapture(draft: draft(1), nativeVersion: 2)
            outboxJournal.capture(table: "t11", key: queueKey, before: Data())
            outboxRows["t11"]?[queueKey] = nil
            try outboxJournal.finishCapture(draft: draft(1), nativeVersion: 3) { table, key in outboxRows[table]?[key] }
            try outboxJournal.chunk(sequence: 3, chunkIndex: 0).write(to: outboxDestination.appendingPathComponent("remove.json"))
            try NexusHistoryCodec.encoder().encode(outboxInfo).write(to: outboxDestination.appendingPathComponent("info.json"))

            // A separate P10 fixture leaves all P9 receipt/parity cases intact.
            // These are synthetic opaque records, not copied message codecs.
            // The exact production journal creates every baseline/delta chunk.
            let readDestination = destination.appendingPathComponent("read-fixture", isDirectory: true)
            try FileManager.default.createDirectory(at: readDestination, withIntermediateDirectories: false)
            let readBox = TestValueBox()
            let readJournal = NexusHistoryJournalTable(valueBox: readBox, table: spec, useCaches: false)
            var readRows: [String: [Data: Data]] = [:]
            func composite(_ id: Int64, timestamp: Int64 = 1_000_000) -> Data {
                Data([0x40]) + rawKey(timestamp) + rawKey(-1) + rawKey(id)
            }
            for table in ["t4", "t7"] {
                for id in 0..<600 {
                    readRows[table, default: [:]][composite(Int64(id))] = Data([0, 255, UInt8(id % 256)]) + Data("unknown🙂".utf8)
                }
                for id in [Int64.min, -1, 9_007_199_254_740_993, Int64.max] {
                    readRows[table, default: [:]][composite(id)] = rawKey(id) + Data([255, 0])
                }
                // Standard base64 order differs from raw-byte BLOB order here.
                readRows[table, default: [:]][Data([0xfb, 0])] = Data()
                readRows[table, default: [:]][Data([0xff])] = Data([0xff])
            }
            // Individually legal 8MiB records force read-query byte continuation
            // before its 512-row limit. Never pass them to an app/user database.
            for id in 0..<3 {
                readRows["t7", default: [:]][Data([0, UInt8(id)])] = Data(repeating: UInt8(id), count: NexusHistoryCodec.maximumValue)
            }
            let readBaseline = try readJournal.start(draft: draft(10), nativeVersion: 100) { table, emit in
                for key in (readRows[table] ?? [:]).keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                    try emit(key, readRows[table]![key]!)
                }
            }
            try readJournal.finishCapture(draft: draft(10), nativeVersion: 100) { table, key in readRows[table]?[key] }
            let readBaselineSnapshot = try readJournal.sourceSnapshot { table, emit in
                for (key, value) in readRows[table] ?? [:] { try emit(key, value) }
            }
            let firstReadChunk = try object(readJournal.chunk(sequence: 1, chunkIndex: 0))
            let readBaselineCount = firstReadChunk["chunkCount"] as! Int
            for index in 0..<readBaselineCount {
                try readJournal.chunk(sequence: 1, chunkIndex: index).write(to: readDestination.appendingPathComponent("baseline-\(index).json"))
            }
            try readJournal.beginCapture(draft: draft(10), nativeVersion: 100)
            func edit(_ table: String, _ key: Data, _ payload: Data?) {
                readJournal.capture(table: table, key: key, before: readRows[table]?[key])
                readRows[table, default: [:]][key] = payload
            }
            for table in ["t4", "t7"] {
                edit(table, composite(0), nil)
                let rekeyed = readRows[table]![composite(1)]!
                edit(table, composite(1), nil)
                edit(table, composite(1, timestamp: 1_000_001), rekeyed)
                edit(table, composite(2), Data())
                edit(table, composite(Int64.min), Data([128, 0, 255]))
            }
            try readJournal.finishCapture(draft: draft(11), nativeVersion: 101) { table, key in readRows[table]?[key] }
            let firstReadDelta = try object(readJournal.chunk(sequence: 2, chunkIndex: 0))
            let readDeltaCount = firstReadDelta["chunkCount"] as! Int
            for index in 0..<readDeltaCount {
                try readJournal.chunk(sequence: 2, chunkIndex: index).write(to: readDestination.appendingPathComponent("delta-\(index).json"))
            }
            let readDeltaSnapshot = try readJournal.sourceSnapshot { table, emit in
                for (key, value) in readRows[table] ?? [:] { try emit(key, value) }
            }
            try NexusHistoryCodec.encoder().encode(readBaseline).write(to: readDestination.appendingPathComponent("info.json"))
            try NexusHistoryCodec.encoder().encode(readBaselineSnapshot).write(to: readDestination.appendingPathComponent("snapshot-baseline.json"))
            try NexusHistoryCodec.encoder().encode(readDeltaSnapshot).write(to: readDestination.appendingPathComponent("snapshot-delta.json"))
            try JSONSerialization.data(withJSONObject: ["baselineChunks": readBaselineCount, "deltaChunks": readDeltaCount], options: [.sortedKeys])
                .write(to: readDestination.appendingPathComponent("chunks.json"))
        }
        print("PASS: 9 NXH1 native journal groups; exact production source, bounded baseline/delta, ACK, restart, coalescing, cursor gap and failure fences")
    }
}

#endif
