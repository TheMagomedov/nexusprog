import Foundation

private struct HistoryCheckFailure: Error { let message: String }
private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw HistoryCheckFailure(message: message) }
}

@main
struct NativeHistoryParity {
    private struct Info: Decodable { let sourceID: String; let sourceEpoch: String; let tables: [String] }
    private struct Snapshot: Decodable { let liveRowCount: Int64; let snapshotFingerprint: String }
    private struct Change: Decodable { let table: String; let keyBase64: String; let beforeBase64: String?; let afterBase64: String? }
    private struct Chunk: Decodable { let changes: [Change] }

    static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw HistoryCheckFailure(message: "Fixture directory required") }
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        let info = try JSONDecoder().decode(Info.self, from: Data(contentsOf: fixture.appendingPathComponent("info.json")))
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixture.appendingPathComponent("snapshot-baseline.json")))
        func data(_ name: String) throws -> Data { try Data(contentsOf: fixture.appendingPathComponent(name + ".json")) }
        let chunks = try ["baseline-0", "baseline-1", "delta-0", "delta-1"].map(data)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-history-bridge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("history.sqlite").path
        let zero = NexusLiveHistoryCursor(sourceID: info.sourceID, sourceEpoch: info.sourceEpoch,
            lastSequence: 0, lastTransactionID: nil, lastFingerprint: nil)
        func open(_ acknowledged: NexusLiveHistoryCursor, path: String = path, account: String = "history-qa") throws -> NexusLiveHistoryTransport {
            try NexusLiveHistoryTransport(path: path, accountID: account, actorID: "actor-qa",
                sourceID: info.sourceID, sourceEpoch: info.sourceEpoch, tables: info.tables, acknowledged: acknowledged)
        }
        func fails(_ operation: () throws -> Void, _ message: String) throws {
            do { try operation() } catch { return }
            throw HistoryCheckFailure(message: message)
        }
        var oracle: [String: String] = [:]
        func advance(_ contents: [Data]) throws {
            for content in contents {
                for change in try JSONDecoder().decode(Chunk.self, from: content).changes {
                    let key = change.table + ":" + change.keyBase64
                    try check(oracle[key] == change.beforeBase64, "Native fixture before-image mismatch")
                    oracle[key] = change.afterBase64
                }
            }
        }
        func verify(_ transport: NexusLiveHistoryTransport, _ cursor: NexusLiveHistoryCursor) throws -> NexusLiveHistoryPage {
            var actual: [String: String] = [:]
            var next: NexusLiveHistoryPage.Key?
            var first: NexusLiveHistoryPage?
            repeat {
                let page = try transport.page(expected: cursor, after: next, limit: 17)
                if let first {
                    try check(first.rowCount == page.rowCount && first.snapshotFingerprint == page.snapshotFingerprint, "Page changed snapshot")
                } else { first = page }
                for record in page.records {
                    let key = record.table + ":" + record.keyBase64
                    try check(actual[key] == nil, "Duplicate page row")
                    actual[key] = record.payloadBase64
                }
                next = page.next
            } while next != nil
            guard let first else { throw HistoryCheckFailure(message: "Missing page") }
            try check(actual == oracle && first.rowCount == Int64(oracle.count), "Actual Swift/Rust rows differ from native fixture bytes")
            return first
        }

        var transport = try open(zero)
        try check(try transport.status().cursor == zero, "New store must start uncommitted")
        let partial = try transport.apply(chunkJSON: chunks[0])
        try check(partial.committed == false && partial.ackCursor == nil && partial.cursor == zero && partial.pending?.receivedChunks == 1,
            "Partial baseline must be durable but invisible and unacknowledgeable")
        _ = try verify(transport, zero)
        transport.close()
        transport = try open(zero)
        try check(try transport.status().pending?.receivedChunks == 1, "Restart lost staged chunk")
        let duplicate = try transport.apply(chunkJSON: chunks[0])
        try check(duplicate.replayed == true && duplicate.ackCursor == nil, "Duplicate staged prefix must not ACK")
        let baseline = try transport.apply(chunkJSON: chunks[1])
        try check(baseline.committed == true && baseline.ackCursor == baseline.cursor && baseline.cursor.lastSequence == 1,
            "Complete baseline lacks exact durable ACK")
        try advance(Array(chunks[0...1]))
        let baselinePage = try verify(transport, baseline.cursor)
        try check(baselinePage.rowCount == snapshot.liveRowCount && baselinePage.snapshotFingerprint == snapshot.snapshotFingerprint,
            "Independent native source hash differs from actual Rust snapshot")
        transport.close()
        transport = try open(zero) // process died after Rust commit and before native ACK
        try check(try transport.status().cursor == baseline.cursor, "Unknown-outcome reopen lost committed baseline")
        let deltaPartial = try transport.apply(chunkJSON: chunks[2])
        try check(deltaPartial.ackCursor == nil && deltaPartial.cursor == baseline.cursor, "Staged delta leaked partial state")
        _ = try verify(transport, baseline.cursor)
        transport.close()
        transport = try open(baseline.cursor)
        let delta = try transport.apply(chunkJSON: chunks[3])
        try check(delta.committed == true && delta.cursor.lastSequence == 2 && delta.ackCursor == delta.cursor, "Delta receipt mismatch")
        try advance(Array(chunks[2...3]))
        _ = try verify(transport, delta.cursor)
        try fails({ _ = try transport.page(expected: baseline.cursor) }, "Stale page cursor was accepted")
        transport.close()
        transport = try open(delta.cursor)
        let old = try transport.apply(chunkJSON: chunks[0])
        try check(old.replayed == true && old.ackCursor == baseline.cursor && old.cursor == delta.cursor,
            "Old exact replay must return its original ACK without rolling back the current cursor")
        var corrupted = try JSONSerialization.jsonObject(with: chunks[3]) as! [String: Any]
        corrupted["chunkFingerprint"] = String(repeating: "0", count: 64)
        let corruptedBytes = try JSONSerialization.data(withJSONObject: corrupted)
        try fails({ _ = try transport.apply(chunkJSON: corruptedBytes) }, "Corrupted source replay was accepted")
        transport.close()
        transport = try open(delta.cursor)
        _ = try verify(transport, delta.cursor)
        transport.close()
        try fails({ let other = try open(delta.cursor, account: "wrong-account"); other.close() }, "Wrong account opened the journal")
        try fails({ let missing = try open(delta.cursor, path: directory.appendingPathComponent("missing.sqlite").path); missing.close() },
            "Missing acknowledged store was silently recreated")
        transport = try open(delta.cursor)
        _ = try verify(transport, delta.cursor)
        transport.close()
        print("PASS: actual native NXH1 chunks -> Swift -> Rust; staging/restart/replay/ACK, linked drafts, byte parity, pagination and source snapshot hash")
    }
}
