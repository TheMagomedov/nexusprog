import Foundation
import CryptoKit

struct NexusHistoryAuthorityError: Error { let code: String }
struct ValueBoxTable { enum KeyType { case binary }; let id: Int32; init(id: Int32, keyType: KeyType, compactValuesOnCreation: Bool) { self.id = id } }
final class ValueBoxKey: Equatable {
    let length: Int
    let memory: UnsafeMutableRawPointer
    init(length: Int) { self.length = length; self.memory = .allocate(byteCount: max(1, length), alignment: 1) }
    deinit { memory.deallocate() }
    var data: Data { Data(bytes: memory, count: length) }
    static func == (lhs: ValueBoxKey, rhs: ValueBoxKey) -> Bool { lhs.data == rhs.data }
}
final class ReadBuffer { let data: Data; init(data: Data) { self.data = data }; func makeData() -> Data { data } }
final class ValueBox {
    var rows: [Data: Data] = [:]
    func exists(_ table: ValueBoxTable, key: ValueBoxKey) -> Bool { rows[key.data] != nil }
    func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? { rows[key.data].map(ReadBuffer.init) }
    func set(_ table: ValueBoxTable, key: ValueBoxKey, value: ReadBuffer) { rows[key.data] = value.data }
    func scan(_ table: ValueBoxTable, values: (ValueBoxKey, ReadBuffer) -> Bool) {
        for (data, value) in rows.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
            let key = ValueBoxKey(length: data.count)
            data.withUnsafeBytes { if let base = $0.baseAddress { memcpy(key.memory, base, data.count) } }
            if !values(key, ReadBuffer(data: value)) { break }
        }
    }
}
class Table { let valueBox: ValueBox; let table: ValueBoxTable; init(valueBox: ValueBox, table: ValueBoxTable, useCaches: Bool) { self.valueBox = valueBox; self.table = table } }

@main struct NativeProducerReceiptChecks {
    static func require(_ condition: Bool, _ label: String) { if !condition { fatalError(label) } }
    static func rejects(_ label: String, _ body: () throws -> Void) { do { try body(); fatalError(label) } catch {} }
    static func main() throws {
        let context = NexusComposerCommandContext(editorID: UUID().uuidString.lowercased(), generation: 7,
            draftID: UUID().uuidString.lowercased(), snapshot: Data("A→B→A".utf8), peerID: 12, threadID: -4, clearedSnapshot: Data())
        var events = 0
        context.whenConsumed { events += 1 }
        require(!context.consumed && events == 0, "clear before committed receipt")
        context.markConsumed(); context.markConsumed()
        require(context.consumed && events == 1, "observer repeated")
        context.whenConsumed { events += 1 }
        require(events == 2, "late observer lost")
        let newer = NexusComposerCommandContext(editorID: context.editorID, generation: 9, draftID: context.draftID, snapshot: context.snapshot, peerID: 12, threadID: -4)
        require(!newer.consumed && newer.generation != context.generation, "ABA consumed newer generation")

        let box = ValueBox(), spec = NexusProducerReceiptTable.tableSpec()
        let table = NexusProducerReceiptTable(valueBox: box, table: spec, useCaches: false)
        require(!table.isInitialized, "fresh native marker")
        let status = Data(#"{"authority":"rust-live-command-owner","networkAuthorized":false,"revision":2,"sequence":3,"preparationCount":4,"pendingCount":1}"#.utf8)
        try table.markInitialized(status: status)
        let anchor = try table.anchor()
        require(table.isInitialized && (anchor["preparationCount"] as? NSNumber)?.int64Value == 4, "preparation anchor")
        let anchorKey = Data("!initialized".utf8), validAnchor = box.rows[anchorKey]!
        for corrupt in [#"{"preparationCount":4,"revision":true,"sequence":3}"#, #"{"preparationCount":4,"revision":2.5,"sequence":3}"#, #"{"preparationCount":4,"revision":2,"revision":2,"sequence":3}"#, #"{"preparationCount":4,"revision":2,"sequence":3,"extra":0}"#] {
            box.rows[anchorKey] = Data(corrupt.utf8)
            rejects("accepted corrupt native anchor") { _ = try table.anchor() }
        }
        box.rows[anchorKey] = validAnchor
        let receipt = NexusProducerProjectionReceipt(operationID: "operation", fingerprint: String(repeating: "a", count: 64), nativeIDs: ["12:0:7", "12:0:8"])
        let bytes = try receipt.encoded()
        table.store(receipt, encoded: bytes)
        require(try table.receipt("operation") == receipt, "receipt reload")
        require(try table.find("12:0:8") == receipt, "target membership")
        require(try table.all().count == 1, "anchor enumerated as receipt")
        let operationKey = Data("operation".utf8)
        box.rows[operationKey] = Data(String(data: bytes, encoding: .utf8)!.dropLast().appending(",\"fingerprint\":\"" + String(repeating: "a", count: 64) + "\"}").utf8)
        rejects("duplicate key receipt accepted") { _ = try table.receipt("operation") }
        box.rows[operationKey] = bytes
        for invalid in [NexusProducerProjectionReceipt(operationID: "x", fingerprint: String(repeating: "a", count: 64), nativeIDs: ["12:0:01"]), NexusProducerProjectionReceipt(operationID: "x", fingerprint: String(repeating: "a", count: 64), nativeIDs: ["12:0:7", "12:0:7"]), NexusProducerProjectionReceipt(operationID: "x", fingerprint: String(repeating: "A", count: 64), nativeIDs: []), NexusProducerProjectionReceipt(operationID: "x", fingerprint: String(repeating: "a", count: 64), nativeIDs: ["12:0:7"], disposition: "cancelled")] {
            rejects("invalid receipt accepted") { _ = try NexusProducerProjectionReceipt.decode(invalid.encoded()) }
        }
        let originalDraft = Data("A before recovery".utf8), clearedDraft = Data("cleared A".utf8)
        let originalHash = SHA256.hash(data: originalDraft).map { String(format: "%02x", $0) }.joined()
        let restored = NexusComposerDraftSnapshot(snapshot: originalDraft, consumptionProjection: clearedDraft, consumed: true,
            editorID: "editor-a", generation: 3, draftID: "draft-a", revision: 8, snapshotHash: originalHash,
            consumedBy: "operation", projectionAcknowledged: true, pendingOperationID: nil, pendingConsumptionProjection: nil)
        let head: [String: Any] = ["scope": ["peerID": "12", "threadID": "-4"], "editorID": "editor-a", "generation": 3,
            "draftID": "draft-a", "revision": 8, "snapshotHash": originalHash]
        let current: [String: Any] = ["revision": 8, "head": head, "snapshotBase64": originalDraft.base64EncodedString(),
            "consumed": true, "consumedBy": "operation", "consumptionProjectionBase64": clearedDraft.base64EncodedString()]
        let command: [String: Any] = ["operationID": "operation", "fingerprint": receipt.fingerprint, "projectionState": "projected",
            "draft": head, "consumptionProjectionBase64": clearedDraft.base64EncodedString(),
            "receipt": try JSONSerialization.jsonObject(with: receipt.encoded())]
        func permits(_ candidate: NexusComposerDraftSnapshot, _ current: [String: Any], _ command: [String: Any], _ native: NexusProducerProjectionReceipt?) throws -> Bool {
            try nexusRestoredComposerProjectionMatches(snapshot: candidate, peerID: 12, threadID: -4,
                currentJSON: JSONSerialization.data(withJSONObject: current), commandJSON: JSONSerialization.data(withJSONObject: command), nativeReceipt: native)
        }
        require(try permits(restored, current, command, receipt), "exact consumed ACK projection rejected")
        require(try !permits(restored, current, command, nil), "missing same-transaction native receipt accepted")
        let otherReceipt = NexusProducerProjectionReceipt(operationID: "operation", fingerprint: String(repeating: "b", count: 64), nativeIDs: receipt.nativeIDs)
        require(try !permits(restored, current, command, otherReceipt), "different native receipt accepted")
        for (key, value) in [("editorID", "editor-b" as Any), ("generation", 4 as Any), ("draftID", "draft-b" as Any),
                             ("revision", 9 as Any), ("snapshotHash", String(repeating: "b", count: 64) as Any),
                             ("scope", ["peerID": "13", "threadID": "-4"] as Any), ("scope", ["peerID": "12", "threadID": NSNull()] as Any)] {
            var changedHead = head; changedHead[key] = value
            var changed = current; changed["head"] = changedHead
            require(try !permits(restored, changed, command, receipt), "stale/restored head could overwrite newer native projection")
        }
        for (key, value) in [("revision", 9 as Any), ("consumed", false as Any), ("consumedBy", "other-operation" as Any),
                             ("snapshotBase64", Data("B".utf8).base64EncodedString() as Any),
                             ("consumptionProjectionBase64", Data("different clear".utf8).base64EncodedString() as Any),
                             ("head", NSNull() as Any)] {
            var changed = current; changed[key] = value
            require(try !permits(restored, changed, command, receipt), "mismatched current consumed state accepted")
        }
        for (key, value) in [("operationID", "other-operation" as Any), ("fingerprint", String(repeating: "b", count: 64) as Any),
                             ("projectionState", "pending" as Any), ("draft", NSNull() as Any),
                             ("consumptionProjectionBase64", Data("wrong clear".utf8).base64EncodedString() as Any),
                             ("receipt", NSNull() as Any)] {
            var changed = command; changed[key] = value
            require(try !permits(restored, current, changed, receipt), "unacknowledged/mismatched command accepted")
        }
        let unacknowledged = NexusComposerDraftSnapshot(snapshot: originalDraft, consumptionProjection: clearedDraft, consumed: true,
            editorID: restored.editorID, generation: restored.generation, draftID: restored.draftID, revision: restored.revision,
            snapshotHash: originalHash, consumedBy: "operation", projectionAcknowledged: false,
            pendingOperationID: "operation", pendingConsumptionProjection: clearedDraft)
        require(try !permits(unacknowledged, current, command, receipt), "unacknowledged restoration projection accepted")
        require(try table.receipt("operation") == receipt, "read-only projection guard changed native receipt")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-lease-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("large.bin").path
        FileManager.default.createFile(atPath: path, contents: nil)
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        let chunk = Data(repeating: 0x6e, count: 65536)
        var hash = SHA256()
        for _ in 0..<512 { try file.write(contentsOf: chunk); hash.update(data: chunk) }
        try file.close()
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        try nexusVerifyOwnedResourceFile(path: path, size: 32 * 1024 * 1024, sha256: digest)
        rejects("truncated media accepted") { try nexusVerifyOwnedResourceFile(path: path, size: 4, sha256: digest) }
        rejects("changed media accepted") { try nexusVerifyOwnedResourceFile(path: path, size: 32 * 1024 * 1024, sha256: String(repeating: "0", count: 64)) }
        let symlink = directory.appendingPathComponent("alias").path
        try FileManager.default.createSymbolicLink(atPath: symlink, withDestinationPath: path)
        rejects("symlink lease accepted") { try nexusVerifyOwnedResourceFile(path: symlink, size: 32 * 1024 * 1024, sha256: digest) }
        print("Native producer receipt/context/streaming-lease checks passed")
    }
}
