import Foundation

// Platform/codec doubles only. The production cache, adapter and coordinator
// are compiled verbatim; no retained native table implementation is copied.
public class MemoryBuffer {
    private let bytes: Data
    init(data: Data) { bytes = data }
    public func makeData() -> Data { bytes }
    public var length: Int { bytes.count }
}
public final class ReadBuffer: MemoryBuffer {}
public final class ValueBoxKey: Equatable, Comparable {
    public let memory: UnsafeMutableRawPointer
    public let length: Int
    public init(length: Int) { self.length = length; memory = .allocate(byteCount: max(1, length), alignment: 8); memory.initializeMemory(as: UInt8.self, repeating: 0, count: length) }
    deinit { memory.deallocate() }
    var bytes: Data { Data(bytes: memory, count: length) }
    var predecessor: ValueBoxKey { adjusted(-1) }
    var successor: ValueBoxKey { adjusted(1) }
    private func adjusted(_ delta: Int) -> ValueBoxKey {
        var bytes = [UInt8](self.bytes)
        for index in bytes.indices.reversed() {
            let old = bytes[index]; bytes[index] = delta > 0 ? old &+ 1 : old &- 1
            if delta > 0 ? old != 255 : old != 0 { break }
        }
        return makeKey(Data(bytes))
    }
    func getInt64(_ offset: Int) -> Int64 { Int64(bitPattern: bytes[offset..<(offset + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }) }
    func getInt32(_ offset: Int) -> Int32 { Int32(bitPattern: bytes[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }) }
    func setInt32(_ offset: Int, value: Int32) { var value = value.bigEndian; withUnsafeBytes(of: &value) { _ = memcpy(memory + offset, $0.baseAddress!, 4) } }
    func setInt64(_ offset: Int, value: Int64) { var value = value.bigEndian; withUnsafeBytes(of: &value) { _ = memcpy(memory + offset, $0.baseAddress!, 8) } }
    public static func == (a: ValueBoxKey, b: ValueBoxKey) -> Bool { a.bytes == b.bytes }
    public static func < (a: ValueBoxKey, b: ValueBoxKey) -> Bool { a.bytes.lexicographicallyPrecedes(b.bytes) }
}
func makeKey(_ bytes: Data) -> ValueBoxKey {
    let key = ValueBoxKey(length: bytes.count)
    bytes.withUnsafeBytes { if let base = $0.baseAddress { memcpy(key.memory, base, bytes.count) } }
    return key
}
public enum ValueBoxKeyType { case binary, int64 }
public struct ValueBoxTable { let id: Int32; let keyType: ValueBoxKeyType; let compactValuesOnCreation: Bool }
public struct ValueBoxFullTextTable { let id: Int32 }
public struct ValueBoxEncryptionParameters {}
public enum ValueBoxFilterResult { case accept, skip, stop }
public protocol ValueBox {
    func begin(); func commit(); func checkpoint(); func beginStats(); func endStats()
    func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer?
    func exists(_ table: ValueBoxTable, key: ValueBoxKey) -> Bool
    func set(_ table: ValueBoxTable, key: ValueBoxKey, value: MemoryBuffer)
    func remove(_ table: ValueBoxTable, key: ValueBoxKey, secure: Bool)
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> Bool, limit: Int)
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> Bool, limit: Int)
    func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> ValueBoxFilterResult, limit: Int)
    func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> ValueBoxFilterResult, limit: Int)
    func scan(_ table: ValueBoxTable, values: (ValueBoxKey, ReadBuffer) -> Bool)
    func scan(_ table: ValueBoxTable, keys: (ValueBoxKey) -> Bool)
    func scanInt64(_ table: ValueBoxTable, values: (Int64, ReadBuffer) -> Bool)
    func scanInt64(_ table: ValueBoxTable, keys: (Int64) -> Bool)
    func read(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void) -> Void)
    func readWrite(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void, (UnsafeRawPointer, Int, Int) -> Void) -> Void)
    func copy(fromTable: ValueBoxTable, fromKey: ValueBoxKey, toTable: ValueBoxTable, toKey: ValueBoxKey)
    func removeRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey)
    func removeAllFromTable(_ table: ValueBoxTable); func removeTable(_ table: ValueBoxTable)
    func renameTable(_ table: ValueBoxTable, to toTable: ValueBoxTable)
    func fullTextSet(_ table: ValueBoxFullTextTable, collectionId: String, itemId: String, contents: String, tags: String)
    func fullTextMatch(_ table: ValueBoxFullTextTable, collectionId: String?, query: String, tags: String?, values: (String, String) -> Bool)
    func fullTextRemove(_ table: ValueBoxFullTextTable, itemId: String, secure: Bool)
    func drop(); func count(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> Int; func count(_ table: ValueBoxTable) -> Int
    func exportEncrypted(to exportBasePath: String, encryptionParameters: ValueBoxEncryptionParameters)
}

final class SqliteValueBox: ValueBox {
    var rows: [Int32: [Data: Data]] = [:]
    var reads = 0
    var readForbidden = false
    private func observed() { precondition(!readForbidden, "committed read touched retained projection"); reads += 1 }
    func get(_ t: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? { observed(); return rows[t.id]?[key.bytes].map(ReadBuffer.init(data:)) }
    func exists(_ t: ValueBoxTable, key: ValueBoxKey) -> Bool { get(t, key: key) != nil }
    func set(_ t: ValueBoxTable, key: ValueBoxKey, value: MemoryBuffer) { rows[t.id, default: [:]][key.bytes] = value.makeData() }
    func remove(_ t: ValueBoxTable, key: ValueBoxKey, secure: Bool) { rows[t.id]?.removeValue(forKey: key.bytes) }
    func range(_ t: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> Bool, limit: Int) {
        observed()
        let asc = start < end
        let lower = asc ? start.bytes : end.bytes, upper = asc ? end.bytes : start.bytes
        let keys = (rows[t.id] ?? [:]).keys.filter { lower.lexicographicallyPrecedes($0) && $0.lexicographicallyPrecedes(upper) }.sorted { asc ? $0.lexicographicallyPrecedes($1) : $1.lexicographicallyPrecedes($0) }
        for key in limit > 0 ? Array(keys.prefix(limit)) : keys { if !values(makeKey(key), ReadBuffer(data: rows[t.id]![key]!)) { break } }
    }
    func range(_ t: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> Bool, limit: Int) { range(t, start: start, end: end, values: { key, _ in keys(key) }, limit: limit) }
    func filteredRange(_ t: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> ValueBoxFilterResult, limit: Int) {
        var accepted = 0
        range(t, start: start, end: end, values: { key, value in
            switch values(key, value) {
            case .accept: accepted += 1; return limit <= 0 || accepted < limit
            case .skip: return true
            case .stop: return false
            }
        }, limit: 0)
    }
    func filteredRange(_ t: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> ValueBoxFilterResult, limit: Int) { filteredRange(t, start: start, end: end, values: { key, _ in keys(key) }, limit: limit) }
    func scan(_ t: ValueBoxTable, values: (ValueBoxKey, ReadBuffer) -> Bool) {
        observed()
        for key in (rows[t.id] ?? [:]).keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            if !values(makeKey(key), ReadBuffer(data: rows[t.id]![key]!)) { break }
        }
    }
    func scan(_ t: ValueBoxTable, keys: (ValueBoxKey) -> Bool) { scan(t, values: { key, _ in keys(key) }) }
    func scanInt64(_ t: ValueBoxTable, values: (Int64, ReadBuffer) -> Bool) { scan(t, values: { key, value in values(key.getInt64(0), value) }) }
    func scanInt64(_ t: ValueBoxTable, keys: (Int64) -> Bool) { scanInt64(t, values: { key, _ in keys(key) }) }
    func read(_ t: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void) -> Void) {
        guard let bytes = get(t, key: key)?.makeData() else { return }
        process(bytes.count, { dest, offset, length in bytes.withUnsafeBytes { _ = memcpy(dest, $0.baseAddress! + offset, length) } })
    }
    func readWrite(_ t: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void, (UnsafeRawPointer, Int, Int) -> Void) -> Void) {
        guard var bytes = get(t, key: key)?.makeData() else { return }
        process(bytes.count, { dest, offset, length in bytes.withUnsafeBytes { _ = memcpy(dest, $0.baseAddress! + offset, length) } },
            { src, offset, length in bytes.withUnsafeMutableBytes { _ = memcpy($0.baseAddress! + offset, src, length) } })
        set(t, key: key, value: ReadBuffer(data: bytes))
    }
    func copy(fromTable: ValueBoxTable, fromKey: ValueBoxKey, toTable: ValueBoxTable, toKey: ValueBoxKey) {
        if let bytes = rows[fromTable.id]?[fromKey.bytes] { rows[toTable.id, default: [:]][toKey.bytes] = bytes }
    }
    func removeRange(_ t: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) {
        let a = min(start, end).bytes, b = max(start, end).bytes
        for key in Array((rows[t.id] ?? [:]).keys) where !key.lexicographicallyPrecedes(a) && !b.lexicographicallyPrecedes(key) { rows[t.id]?.removeValue(forKey: key) }
    }
    func removeAllFromTable(_ t: ValueBoxTable) { rows[t.id] = [:] }
    func removeTable(_ t: ValueBoxTable) { rows.removeValue(forKey: t.id) }
    func renameTable(_ t: ValueBoxTable, to destination: ValueBoxTable) { rows[destination.id] = rows.removeValue(forKey: t.id) }
    func count(_ t: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> Int { observed(); return (rows[t.id] ?? [:]).keys.filter { start.bytes.lexicographicallyPrecedes($0) && $0.lexicographicallyPrecedes(end.bytes) }.count }
    func count(_ t: ValueBoxTable) -> Int { observed(); return rows[t.id]?.count ?? 0 }
    func begin() {}; func commit() {}; func checkpoint() {}; func beginStats() {}; func endStats() {}; func drop() {}
    func fullTextSet(_ table: ValueBoxFullTextTable, collectionId: String, itemId: String, contents: String, tags: String) {}
    func fullTextMatch(_ table: ValueBoxFullTextTable, collectionId: String?, query: String, tags: String?, values: (String, String) -> Bool) {}
    func fullTextRemove(_ table: ValueBoxFullTextTable, itemId: String, secure: Bool) {}
    func exportEncrypted(to exportBasePath: String, encryptionParameters: ValueBoxEncryptionParameters) {}
    func nexusHistoryScan(_ source: String, emit: (Data, Data) throws -> Void) throws { for (key, value) in rows[Int32(source.dropFirst())!] ?? [:] { try emit(key, value) } }
}

private struct CheckFailure: Error { let message: String }
private func expect(_ test: @autoclosure () throws -> Bool, _ message: String) throws { if try !test() { throw CheckFailure(message: message) } }
private func reject(_ message: String, _ action: () throws -> Void) throws { do { try action() } catch { return }; throw CheckFailure(message: message) }

// Coordinator doubles retain the shape of the queue/native-journal boundary.
struct PeerId: Equatable { let raw: Int64; init(_ raw: Int64) { self.raw = raw }; func toInt64() -> Int64 { raw } }
struct MessageId: Equatable { let peerId: PeerId; let namespace: Int32; let id: Int32 }
struct MessageIndex { let id: MessageId }
public struct Message { let id: MessageId; let timestamp: Int32 }
final class FakeHistoryTable {
    let table: ValueBoxTable
    var messageAvailable = true
    init(_ id: Int32) { table = .init(id: id, keyType: .binary, compactValuesOnCreation: false) }
    func clearMemoryCache() {}
    func getIndex(_ id: MessageId) -> MessageIndex? { MessageIndex(id: id) }
    func getMessage(_ index: MessageIndex) -> Int? { messageAvailable ? 1 : nil }
}
final class FakeQueue { func isCurrent() -> Bool { true } }
final class FakeMetadata { func transactionStateVersion() -> Int64 { 0 } }
final class FakeDraftJournal {
    func historyCursor() throws -> (sourceID: String, lastSequence: Int64, lastEventID: String?, lastFingerprint: String?) { ("11111111-1111-1111-1111-111111111111", 0, nil, nil) }
}
final class FakeHistoryJournal {
    var versionValid = true
    var outboxMarker: Data?
    func outboxAcknowledgement() throws -> Data? { outboxMarker }
    func acknowledgeOutbox(_ data: Data) throws { outboxMarker = data }
    var current = NexusHistoryJournalInfo(sourceID: "22222222-2222-2222-2222-222222222222", sourceEpoch: "33333333-3333-3333-3333-333333333333", tables: ["t4", "t7", "t11"], lastSequence: 1, lastTransactionID: "33333333-3333-3333-3333-333333333333:1", lastFingerprint: String(repeating: "a", count: 64), acknowledgedSequence: 1, acknowledgedTransactionID: "33333333-3333-3333-3333-333333333333:1", acknowledgedFingerprint: String(repeating: "a", count: 64))
    func info() throws -> NexusHistoryJournalInfo { current }
    func validateNativeVersion(_ version: Int64) throws { if !versionValid { throw CheckFailure(message: "source changed") } }
    func chunk(sequence: Int64, chunkIndex: Int) throws -> Data { throw CheckFailure(message: "unexpected chunk") }
    func acknowledge(sourceID: String, sourceEpoch: String, sequence: Int64, transactionID: String, fingerprint: String) throws {}
}
final class FakeUnsentTable {
    let table = ValueBoxTable(id: 11, keyType: .binary, compactValuesOnCreation: false)
    let valueBox: NexusHistoryAuthorityValueBox
    init(_ valueBox: NexusHistoryAuthorityValueBox) { self.valueBox = valueBox }
    func get() -> [Int] { Array(0..<valueBox.count(table)) }
}
final class FakeProducerReceipts {
    var isInitialized = true
    func anchor() throws -> [String: Any] { ["revision": 7, "sequence": 3, "preparationCount": 5] }
}
final class PostboxImpl {
    let queue = FakeQueue(), metadataTable = FakeMetadata(), nexusDraftJournal = FakeDraftJournal(), nexusHistoryJournal = FakeHistoryJournal()
    let valueBox = SqliteValueBox()
    let nexusProducerReceipts = FakeProducerReceipts()
    lazy var nexusHistoryValueBox = NexusHistoryAuthorityValueBox(base: valueBox)
    lazy var messageHistoryUnsentTable = FakeUnsentTable(nexusHistoryValueBox)
    let messageHistoryIndexTable = FakeHistoryTable(4), messageHistoryTable = FakeHistoryTable(7)
}

@main
private enum NativeHistoryAuthorityChecks {
    static func main() throws {
        let t4 = ValueBoxTable(id: 4, keyType: .binary, compactValuesOnCreation: true)
        let t7 = ValueBoxTable(id: 7, keyType: .binary, compactValuesOnCreation: false)
        do {
            let outgoing = try JSONDecoder().decode(NexusOutgoingMessageInfo.self, from: Data(#"{"index":1,"uniqueId":-9223372036854775808,"flags":-2147483648,"acknowledged":true,"correlationId":9223372036854775807,"collections":[{"namespace":-1,"id":-9223372036854775808}]}"#.utf8))
            try expect(outgoing.uniqueId == Int64.min && outgoing.correlationId == Int64.max && outgoing.flags == Int32.min
                && outgoing.acknowledged && outgoing.collections.first?.id == Int64.min, "outgoing signed fields survive JSON")
            let root = Data([1, 95, 5, 0xdc, 0x89, 0xeb, 0xc0, 0, 0, 0, 0])
            func matches(_ bytes: Data, index: Int32 = 1) -> Bool { bytes.withUnsafeBytes { outgoing.matches(at: index, object: $0) } }
            var other = root
            other[3] ^= 1
            try expect(matches(root) && !matches(root, index: 0) && !matches(other)
                && !matches(root.dropLast()) && !matches(root + Data([0])), "only the matching outgoing object slot and frame qualify")
            let bytes = Data([1, 2, 0, 0, 0, 0, 0, 0, 0, 0]), key = Data(repeating: 2, count: 20)
            let layout = NexusHistoryMessageLayout(stableId: 8, stableVersion: 3, flags: 0, tags: 0, globalTags: 0, localTags: 0,
                authorId: nil, globalId: 37, groupingKey: nil, threadId: nil, groupStableId: nil, textOffset: 0, textLength: 2,
                forward: nil, outgoingAttribute: nil, attributes: .init(offset: 2, length: 4), embeddedMedia: .init(offset: 6, length: 4),
                referencedMedia: [], customTags: [])
            let cache = try NexusHistoryAuthorityCache(rows: [4: [:], 7: [key: bytes], 11: [:]], messageLayouts: [key: layout])
            let box = NexusHistoryAuthorityValueBox(base: SqliteValueBox())
            box.install(cache)
            func point(_ input: Data) -> Int64? { input.withUnsafeBytes { box.messageLayout(makeKey(key), matching: $0)?.globalId } }
            var altered = bytes
            altered[3] = 1
            try expect(point(bytes) == 37 && point(altered) == nil, "layout tied to exact source bytes")
            box.set(t7, key: makeKey(key), value: ReadBuffer(data: bytes))
            try expect(point(bytes) == nil, "transaction overlay discards committed layout")
            box.beginOverlay()
            try expect(point(bytes) == 37, "new transaction reads committed layout")
            let invalid = try NexusHistoryAuthorityCache(rows: [4: [:], 7: [key: altered], 11: [:]], messageLayouts: [key: layout])
            box.install(invalid)
            try expect(point(altered) == nil, "incomplete opaque-object list retained only in raw form")
            try expect(box.get(t7, key: makeKey(key))?.makeData() == altered, "optional layout never removes raw history")
            let overflowing = NexusHistoryMessageLayout.Window(offset: Int.max, length: Int.max)
            try expect(!overflowing.fits(1024), "invalid window cannot overflow or access memory")
        }
        let keys = [Data([0, 0]), Data([0, 1]), Data([1]), Data([1, 0]), Data([127]), Data([128]), Data([255, 254])]
        let rows = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, Data([$0 == 0 ? 0 : UInt8($0)])) })
        let cache = try NexusHistoryAuthorityCache(rows: [4: rows, 7: [Data([10]): Data()], 11: [:]])
        let physical = SqliteValueBox(); physical.rows = [4: rows, 7: [Data([10]): Data()], 11: [:]]
        let box = NexusHistoryAuthorityValueBox(base: physical)
        try expect(box.get(t4, key: makeKey(keys[0]))?.makeData() == rows[keys[0]], "unpromoted branch")
        box.install(cache); physical.rows = [:]; physical.readForbidden = true
        for key in keys { try expect(box.get(t4, key: makeKey(key))?.makeData() == rows[key] && box.exists(t4, key: makeKey(key)), "Rust point without projection") }
        try expect(!box.exists(t4, key: makeKey(Data([42]))), "verified missing key")
        try expect(box.get(t7, key: makeKey(Data([10])))?.length == 0, "empty payload differs from absence")
        print("PASS committed point reads, absence, empty bytes, and projection suppression")

        let bounds = [Data()] + keys + [Data([255, 255])]
        for a in bounds { for b in bounds { for limit in [0, 1, 3, -1] {
            let lower = a.lexicographicallyPrecedes(b) ? a : b, upper = a.lexicographicallyPrecedes(b) ? b : a
            var expected = keys.filter { lower.lexicographicallyPrecedes($0) && $0.lexicographicallyPrecedes(upper) }
            if b.lexicographicallyPrecedes(a) { expected.reverse() }
            if limit > 0 { expected = Array(expected.prefix(limit)) }
            var actual: [Data] = []
            box.range(t4, start: makeKey(a), end: makeKey(b), values: { key, value in actual.append(key.bytes); return value.makeData() == rows[key.bytes] }, limit: limit)
            try expect(actual == expected, "exclusive range order/bounds/limit")
            var keyOnly: [Data] = []
            box.range(t4, start: makeKey(a), end: makeKey(b), keys: { keyOnly.append($0.bytes); return true }, limit: limit)
            try expect(keyOnly == expected, "key-only range parity")
            let count = keys.filter { a.lexicographicallyPrecedes($0) && $0.lexicographicallyPrecedes(b) }.count
            try expect(box.count(t4, start: makeKey(a), end: makeKey(b)) == count, "count never swaps bounds")
        } } }
        print("PASS exhaustive binary bounds, descending order, equal/reversed counts and limits")

        var accepted: [Data] = []
        box.filteredRange(t4, start: makeKey(Data()), end: makeKey(Data([255, 255])), values: { key, _ in
            if key.bytes == keys[0] { return .skip }; accepted.append(key.bytes); return .accept
        }, limit: 2)
        try expect(accepted == Array(keys.dropFirst().prefix(2)), "filtered skip does not consume limit")
        var stopped = 0
        box.range(t4, start: makeKey(Data()), end: makeKey(Data([255, 255])), keys: { _ in stopped += 1; return false }, limit: 0)
        try expect(stopped == 1, "callback stop")
        var scan: [Data] = []; box.scan(t4, keys: { scan.append($0.bytes); return true })
        try expect(scan == keys && box.count(t4) == keys.count, "full sorted scan and count")
        print("PASS callback stop, filtering, scans and counts")

        box.set(t4, key: makeKey(Data([2])), value: ReadBuffer(data: Data([9])))
        box.remove(t4, key: makeKey(keys[2]), secure: false)
        box.set(t4, key: makeKey(keys[0]), value: ReadBuffer(data: Data()))
        try expect(box.get(t4, key: makeKey(Data([2])))?.makeData() == Data([9]), "staged insert")
        try expect(box.get(t4, key: makeKey(keys[2])) == nil, "staged removal overrides committed row")
        try expect(box.get(t4, key: makeKey(keys[0]))?.length == 0, "staged empty value")
        box.copy(fromTable: t4, fromKey: makeKey(Data([2])), toTable: t7, toKey: makeKey(Data([11])))
        try expect(box.get(t7, key: makeKey(Data([11])))?.makeData() == Data([9]), "staged copy")
        var updated = UInt8(8)
        box.readWrite(t4, key: makeKey(Data([2]))) { length, _, write in if length == 1 { withUnsafePointer(to: &updated) { write($0, 0, 1) } } }
        try expect(box.get(t4, key: makeKey(Data([2])))?.makeData() == Data([8]), "staged byte write")
        var read = UInt8(0)
        box.read(t4, key: makeKey(Data([2]))) { length, readBytes in if length == 1 { withUnsafeMutablePointer(to: &read) { readBytes($0, 0, 1) } } }
        try expect(read == 8, "byte read uses staged memory")
        box.removeRange(t4, start: makeKey(Data([128])), end: makeKey(Data([1, 0])))
        try expect(!box.exists(t4, key: makeKey(Data([1, 0]))) && !box.exists(t4, key: makeKey(Data([128]))), "bulk remove inclusive boundaries")
        box.removeAllFromTable(t7); try expect(box.count(t7) == 0, "remove all hides committed plus staged rows")
        box.beginOverlay(); try expect(box.count(t4) == rows.count && box.count(t7) == 1, "fresh transaction restores immutable committed snapshot")
        print("PASS staged insert/update/empty/delete/copy/byte access/bulk and overlay reset")

        try reject("invalid scope rejected") { _ = try NexusHistoryAuthorityCache(rows: [4: [:]]) }
        try reject("oversized individual value rejected") { _ = try NexusHistoryAuthorityCache(rows: [4: [Data([1]): Data(count: 8 * 1024 * 1024 + 1)], 7: [:], 11: [:]]) }
        let shared = Data(count: 8 * 1024 * 1024)
        let oversized = Dictionary(uniqueKeysWithValues: (0..<17).map { (Data([UInt8($0)]), shared) })
        try reject("complete decoded-byte cap rejects account, never truncates") { _ = try NexusHistoryAuthorityCache(rows: [4: oversized, 7: [:], 11: [:]]) }
        print("PASS explicit complete-snapshot limits")
        try coordinatorChecks()
        try dispatchChecks()
        try publicationChecks()
        #if DEBUG
        try projectionProbeChecks()
        #endif
    }

    private static func publicationChecks() throws {
        final class ViewState { var text: String?; var id = 1; var unsent = true }
        final class Pipe { var values: [String] = [] }
        let table = ValueBoxTable(id: 7, keyType: .binary, compactValuesOnCreation: false)
        for change in ["edited", "deleted", "same", "rekeyed"] {
            let physical = SqliteValueBox(), box = NexusHistoryAuthorityValueBox(base: SqliteValueBox())
            let finalKey = Data([change == "rekeyed" ? 2 : 1])
            let finalText = change == "same" ? "captured insert" : "latest edit"
            let finalRows: [Data: Data] = change == "deleted" ? [:] : [finalKey: Data(finalText.utf8)]
            physical.rows = [7: finalRows]
            box.install(try NexusHistoryAuthorityCache(rows: [4: [:], 7: finalRows, 11: [:]]))
            physical.rows = [:] // Final refresh must use the installed Rust snapshot.
            let batch = NexusHistoryPublicationBatch(), history = ViewState(), point = ViewState(), chat = ViewState(), unsent = ViewState()
            let pipes = [Pipe(), Pipe(), Pipe(), Pipe()]
            let views = [history, point, chat, unsent]
            var callbackOrder: [Int] = []
            func notify(_ index: Int) {
                batch.submit(key: pipes[index]) {
                    callbackOrder.append(index)
                    if index == 3 { pipes[index].values.append(views[index].unsent ? "pending" : "absent") }
                    else { pipes[index].values.append("\(views[index].id):\(views[index].text ?? "absent")") }
                }
            }
            batch.coalesce {
                // Captured transaction replay can carry an insert that is no
                // longer in current Rust storage. No observer may see it.
                for index in views.indices { views[index].text = "captured insert"; views[index].unsent = true; notify(index) }
                precondition(pipes.allSatisfy { $0.values.isEmpty })
                // External refresh uses the exact committed snapshot, including
                // a deleted row, changed payload or changed server/local ID.
                for index in 0..<3 {
                    views[index].id = change == "rekeyed" ? 2 : 1
                    views[index].text = box.get(table, key: makeKey(finalKey)).flatMap { String(data: $0.makeData(), encoding: .utf8) }
                    notify(index)
                }
                unsent.unsent = change == "same"
                notify(3)
                precondition(pipes.allSatisfy { $0.values.isEmpty })
            }
            let expected = "\(change == "rekeyed" ? 2 : 1):\(change == "deleted" ? "absent" : finalText)"
            try expect(pipes[0].values == [expected] && pipes[1].values == [expected] && pipes[2].values == [expected], "only final history/point/chat notification for \(change)")
            try expect(pipes[3].values == [change == "same" ? "pending" : "absent"], "no stale pending membership for \(change)")
            try expect(callbackOrder == [0, 1, 2, 3], "first-seen pipe order retained")
        }
        let batch = NexusHistoryPublicationBatch(), pipe = Pipe()
        batch.submit(key: pipe) { pipe.values.append("first") }
        batch.submit(key: pipe) { pipe.values.append("second") }
        try expect(pipe.values == ["first", "second"], "unchanged/legacy path remains immediate")
        batch.coalesce {
            batch.coalesce { batch.submit(key: pipe) { pipe.values.append("nested") } }
            precondition(pipe.values.count == 2)
        }
        try expect(pipe.values.last == "nested", "nested batch flushes only at outer completion")
        batch.coalesce {
            batch.submit(key: pipe) {
                pipe.values.append("callback")
                batch.submit(key: pipe) { pipe.values.append("reentrant") }
            }
        }
        try expect(Array(pipe.values.suffix(2)) == ["callback", "reentrant"], "batch map cleared before callbacks")
        print("PASS captured insert + external edit/delete/rekey coalesce to final history/message/chat/unsent notifications")
    }

    #if DEBUG
    private static func projectionProbeChecks() throws {
        setenv("NEXUS_HISTORY_AUTHORITY_PROBE", "1", 1)
        defer { unsetenv("NEXUS_HISTORY_AUTHORITY_PROBE") }
        for failDecoder in [false, true] {
            let source = PostboxImpl()
            source.messageHistoryTable.messageAvailable = !failDecoder
            let edgeRows: [Int32: [Data: Data]] = [4: [Data(repeating: 0, count: 16): Data([1]), Data(repeating: 255, count: 16): Data([2])],
                                                 7: [Data(repeating: 0, count: 20): Data([3]), Data(repeating: 255, count: 20): Data([4])], 11: [Data(repeating: 1, count: 16): Data()]]
            source.valueBox.rows = edgeRows
            let backend = FixtureBackend(source)
            var proof: [String: Int]?
            let coordinator = NexusHistoryAuthorityCoordinator(postbox: source, factory: { _ in backend }, report: { proof = $0.projectionProof })
            if failDecoder {
                try reject("decoder proof failure propagates") { try coordinator.synchronize() }
            } else {
                try coordinator.synchronize(); coordinator.publishReadyStatus()
                try expect(proof?["noNativeFallback"] == 1 && proof?["points"] == 5 && proof?["ranges"] == 6 && proof?["decodedUnsent"] == 1, "projection proof records actual adapter reads")
            }
            try expect(source.valueBox.rows == edgeRows, "projection restored before either success or failure returns")
        }
        print("PASS DEBUG suppression/restoration on success and failure, including binary edge keys")
    }
    #endif

    private static func coordinatorChecks() throws {
        let source = PostboxImpl()
        source.valueBox.rows = [4: [Data([1]): Data([2])], 7: [Data([3]): Data()], 11: [:]]
        let backend = FixtureBackend(source)
        var states: [NexusHistoryAuthorityStatus] = []
        let coordinator = NexusHistoryAuthorityCoordinator(postbox: source, factory: { _ in backend }, report: { states.append($0) })
        try coordinator.synchronize(); coordinator.publishReadyStatus()
        try expect(try coordinator.matchesNativeCursor(), "promotion exact cursor")
        try expect(states.last?.state == "active" && states.last?.rowCount == 2 && backend.ends == 1, "complete snapshot installed once")
        let queries = backend.queries
        try coordinator.synchronize()
        try expect(backend.queries == queries, "same cursor reuses complete snapshot")
        source.valueBox.rows = [:]; source.valueBox.readForbidden = true
        try expect(source.nexusHistoryValueBox.get(source.messageHistoryIndexTable.table, key: makeKey(Data([1])))?.makeData() == Data([2]), "actual coordinator installs Rust rows")
        source.nexusHistoryJournal.versionValid = false
        try reject("unobserved source commit fenced") { _ = try coordinator.matchesNativeCursor() }
        print("PASS full coordinator hydration, exact witnesses, cursor reuse and external-source fence")

        for fault in ["query", "partial", "cursor", "scope", "end", "outbox_io", "outbox_cursor", "outbox_keys"] {
            let source = PostboxImpl(); source.valueBox.rows = [4: [Data([1]): Data([2])], 7: [:], 11: [:]]
            let backend = FixtureBackend(source); backend.fault = fault
            let coordinator = NexusHistoryAuthorityCoordinator(postbox: source, factory: { _ in backend }, report: { _ in })
            try reject("fault must reject complete hydration: \(fault)") { try coordinator.synchronize() }
            try expect(source.nexusHistoryValueBox.cache == nil, "fault cannot expose a partial/native provider: \(fault)")
        }
        print("PASS query IO, truncation, cursor, scope and lease-end failures never install partial reads")
    }

    private static func dispatchChecks() throws {
        let message = Message(id: MessageId(peerId: PeerId(17), namespace: 0, id: 23), timestamp: 99)
        let q = ValueBoxKey(length: 16); q.setInt32(0, value: 0); q.setInt32(4, value: 23); q.setInt64(8, value: 17)
        let i = ValueBoxKey(length: 16); i.setInt64(0, value: 17); i.setInt32(8, value: 0); i.setInt32(12, value: 23)
        let h = ValueBoxKey(length: 20); h.setInt64(0, value: 17); h.setInt32(8, value: 0); h.setInt32(12, value: 99); h.setInt32(16, value: 23)
        let source = PostboxImpl()
        source.valueBox.rows = [4: [i.bytes: Data([0, 99, 0, 0, 0])], 7: [h.bytes: Data([1, 9, 4, 7])], 11: [q.bytes: Data()]]
        let backend = FixtureBackend(source)
        let coordinator = NexusHistoryAuthorityCoordinator(postbox: source, factory: { _ in backend }, report: { _ in })
        try reject("startup cannot dispatch before authority installation") { _ = try coordinator.admitDispatch(message) }
        try coordinator.synchronize()
        source.valueBox.rows = [:]; source.valueBox.readForbidden = true
        let grant = try coordinator.admitDispatch(message)
        try expect(grant?.generation == 1 && grant?.ownerGeneration == 1 && grant?.isValid == true, "fresh grant preserves original attempt")
        try expect(backend.producerNativeID == "17:0:23" && backend.producerRequireExisting == true
            && backend.producerAnchorRevision == 7 && backend.producerAnchorSequence == 3 && backend.producerAnchorPreparationCount == 5,
            "producer dispatch check binds exact native identity and durable owner anchor")
        let proof = backend.dispatchNative!
        try expect(backend.producerHistoryRecord == ["keyBase64": proof["historyKeyBase64"]!, "payloadBase64": proof["historyPayloadBase64"]!],
            "producer nonce witness and outbox admission reference the same committed key and bytes")
        try expect(proof["queueKeyBase64"] == q.bytes.base64EncodedString() && proof["queuePayloadBase64"] == "", "exact queue proof from verified cache")
        try expect(proof["indexKeyBase64"] == i.bytes.base64EncodedString() && proof["indexPayloadBase64"] == Data([0, 99, 0, 0, 0]).base64EncodedString(), "exact index proof")
        try expect(proof["historyKeyBase64"] == h.bytes.base64EncodedString() && proof["historyPayloadBase64"] == Data([1, 9, 4, 7]).base64EncodedString(), "exact history proof without physical reread")
        try expect(try coordinator.admitDispatch(Message(id: message.id, timestamp: 100)) == nil, "changed decoded message cannot inherit old source proof")
        // This models a committed admission whose caller result is still
        // withheld by the later native/Rust publication barrier.
        coordinator.failure(CheckFailure(message: "publication failed after durable admission"))
        try expect(grant?.isValid == false, "withheld grant survived backend owner loss")
        source.valueBox.readForbidden = false
        source.valueBox.rows = [4: [i.bytes: Data([0, 99, 0, 0, 0])], 7: [h.bytes: Data([1, 9, 4, 7])], 11: [q.bytes: Data()]]
        try coordinator.synchronize()
        let recovered = try coordinator.admitDispatch(message)
        try expect(recovered?.isValid == true && grant?.isValid == false && recovered != grant,
            "new backend lifetime revived a grant captured before publication failure")
        let admittedBeforeCancel = backend.dispatchAdmissions
        backend.fault = "producer_cancelled"
        try expect(try coordinator.admitDispatch(message) == nil && backend.dispatchAdmissions == admittedBeforeCancel,
            "cancelled producer member must not reach initial dispatch admission")
        backend.fault = "projection_identity_mismatch"
        try expect(try coordinator.admitDispatch(message) == nil && backend.dispatchAdmissions == admittedBeforeCancel,
            "a changed outgoing identity cannot consume an outbox attempt")
        for fault in ["producer_io", "producer_malformed", "producer_projection_pending"] {
            backend.fault = fault
            try reject("producer check must fail closed: \(fault)") { _ = try coordinator.admitDispatch(message) }
            try expect(backend.dispatchAdmissions == admittedBeforeCancel, "failed producer check reached dispatch: \(fault)")
        }
        backend.fault = nil
        try expect(try coordinator.admitDispatch(message)?.isValid == true && backend.dispatchAdmissions == admittedBeforeCancel + 1,
            "projection-pending denial must permit retry after the producer acknowledgement")
        let cancellation = try JSONSerialization.data(withJSONObject: ["request_json": "{\"kind\":\"cancel\"}"])
        _ = try coordinator.producerRequest(operation: "admit", fieldsJSON: cancellation)
        try expect(recovered?.isValid == false, "committed producer cancellation must revoke captured dispatch grants")
        let resendGrant = try coordinator.admitDispatch(message)
        let resend = try JSONSerialization.data(withJSONObject: ["request_json": "{\"kind\":\"resend\"}"])
        _ = try coordinator.producerRequest(operation: "admit", fieldsJSON: resend)
        try expect(resendGrant?.isValid == false, "committed producer resend must revoke captured dispatch grants")
        for fault in ["dispatch_network", "dispatch_replay", "dispatch_attempt", "dispatch_owner", "dispatch_token", "dispatch_authority"] {
            backend.fault = fault
            try reject("malformed dispatch must fail closed: \(fault)") { _ = try coordinator.admitDispatch(message) }
        }
        backend.fault = "dispatch_denied"
        try expect(try coordinator.admitDispatch(message) == nil, "unknown/replayed authorization never yields payload")
        print("PASS initial dispatch startup fence, exact cache proof, producer cancellation and owner anchor, grant revocation and malformed/replayed grant rejection")
    }
}

private final class FixtureBackend: NexusHistoryAuthorityBackend {
    let source: PostboxImpl
    var fault: String?, queries = 0, ends = 0
    var dispatchNative: [String: String]?
    var dispatchAdmissions = 0
    var producerHistoryRecord: [String: String]?
    var producerNativeID: String?, producerRequireExisting: Bool?
    var producerAnchorRevision: Int?, producerAnchorSequence: Int?, producerAnchorPreparationCount: Int?
    init(_ source: PostboxImpl) { self.source = source }
    private func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
    func statusJSON() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["cursor": object(NexusHistoryAuthorityCursor(source.nexusHistoryJournal.current)),
            "tables": source.nexusHistoryJournal.current.tables, "draftCursor": object(NexusHistoryDraftCursor(native: source.nexusDraftJournal.historyCursor())),
            "authority": "native", "networkAuthorized": false])
    }
    func applyJSON(chunkJSON: Data) throws -> Data { throw CheckFailure(message: "unexpected apply") }
    func beginReadJSON(expectedCursorJSON: Data, expectedDraftJSON: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["readID": 1, "cursor": JSONSerialization.jsonObject(with: expectedCursorJSON),
            "draftCursor": JSONSerialization.jsonObject(with: expectedDraftJSON), "tables": [
                ["table": "t11", "keyPolicy": "blob-v1"], ["table": "t4", "keyPolicy": fault == "scope" ? "int64-be-v1" : "blob-v1"], ["table": "t7", "keyPolicy": "blob-v1"]],
            "storage": "rust", "networkAuthorized": false])
    }
    func queryReadJSON(readID: String, table: String, afterBase64: String?) throws -> Data {
        queries += 1
        if fault == "query" { throw CheckFailure(message: "injected IO") }
        let records = fault == "partial" ? [] : (source.valueBox.rows[Int32(table.dropFirst())!] ?? [:]).sorted { $0.key.lexicographicallyPrecedes($1.key) }.map { ["keyBase64": $0.key.base64EncodedString(), "payloadBase64": $0.value.base64EncodedString()] }
        return try JSONSerialization.data(withJSONObject: ["readID": fault == "cursor" ? 2 : 1,
            "cursor": object(NexusHistoryAuthorityCursor(source.nexusHistoryJournal.current)), "table": table,
            "records": records, "nextBase64": NSNull(), "includesValues": true])
    }
    func endRead(readID: String) throws { ends += 1; if fault == "end" { throw CheckFailure(message: "injected end") } }
    func synchronizeOutboxJSON(expectedCursorJSON: Data, expectedDraftJSON: Data,
                               acknowledgedJSON: Data?, failBeforeCommit: Bool) throws -> Data {
        if fault == "outbox_io" || failBeforeCommit { throw CheckFailure(message: "injected outbox IO") }
        let receipt = NexusOutboxAuthorityReceipt(sourceID: source.nexusHistoryJournal.current.sourceID,
            sourceEpoch: source.nexusHistoryJournal.current.sourceEpoch, sequence: 1,
            fingerprint: String(repeating: "b", count: 64),
            historyCursor: try JSONDecoder().decode(NexusHistoryAuthorityCursor.self, from: expectedCursorJSON),
            draftCursor: fault == "outbox_cursor" ? nil : try JSONDecoder().decode(NexusHistoryDraftCursor.self, from: expectedDraftJSON),
            candidateCount: source.valueBox.rows[11]?.count ?? 0)
        let keys = fault == "outbox_keys" ? ["bad"] : (source.valueBox.rows[11] ?? [:]).keys.map { $0.base64EncodedString() }
        return try JSONSerialization.data(withJSONObject: ["receipt": object(receipt), "queueKeys": keys, "networkAuthorized": false])
    }
    func admitOutboxDispatchJSON(expectedReceiptJSON: Data, nativeJSON: Data) throws -> Data {
        dispatchAdmissions += 1
        dispatchNative = try JSONDecoder().decode([String: String].self, from: nativeJSON)
        var reply: [String: Any] = ["authority": "rust-initial-dispatch", "executor": "retained-native-pending",
            "dispatchAuthorized": true, "networkAuthorized": false, "candidateID": String(repeating: "c", count: 64),
            "ownerGeneration": 1, "attempt": ["ownerGeneration": 1, "generation": 1, "token": String(repeating: "d", count: 64)],
            "replayed": false, "reason": "admitted"]
        switch fault {
        case "dispatch_network": reply["networkAuthorized"] = true
        case "dispatch_replay": reply["replayed"] = true
        case "dispatch_attempt": reply["attempt"] = NSNull()
        case "dispatch_owner": reply["ownerGeneration"] = 2
        case "dispatch_token": reply["attempt"] = ["ownerGeneration": 1, "generation": 1, "token": "bad"]
        case "dispatch_authority": reply["authority"] = "native"
        case "dispatch_denied": reply["dispatchAuthorized"] = false; reply["reason"] = "not_queued"; reply["attempt"] = NSNull()
        default: break
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
    func producerRequest(operation: String, fieldsJSON: Data) throws -> Data {
        if fault == "producer_io" { throw CheckFailure(message: "injected producer IO") }
        if operation == "admit" { return Data("{}".utf8) }
        guard operation == "dispatch_check", let fields = try JSONSerialization.jsonObject(with: fieldsJSON) as? [String: Any],
              let anchor = fields["anchor"] as? [String: Any] else { throw CheckFailure(message: "unexpected producer operation") }
        producerHistoryRecord = fields["history_record"] as? [String: String]
        producerNativeID = fields["native_id"] as? String
        producerRequireExisting = fields["require_existing"] as? Bool
        producerAnchorRevision = anchor["revision"] as? Int
        producerAnchorSequence = anchor["sequence"] as? Int
        producerAnchorPreparationCount = anchor["preparationCount"] as? Int
        if fault == "producer_malformed" { return Data("{\"owned\":true}".utf8) }
        if fault == "producer_cancelled" || fault == "producer_projection_pending" || fault == "projection_identity_mismatch" {
            return try JSONSerialization.data(withJSONObject: ["owned": true, "eligible": false,
                "operationID": "cancelled-operation", "clientID": String(repeating: "c", count: 64),
                "reason": fault == "projection_identity_mismatch" ? "projection_identity_mismatch" : (fault == "producer_cancelled" ? "cancelled" : "projection_pending")])
        }
        return try JSONSerialization.data(withJSONObject: ["owned": false, "eligible": true,
            "operationID": NSNull(), "clientID": NSNull(), "reason": "legacy"])
    }
    func close() {}
}
