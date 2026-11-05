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
        guard CommandLine.arguments.count == 2 || (CommandLine.arguments.count == 3 && CommandLine.arguments[2] == "--outbox-only") else {
            throw HistoryCheckFailure(message: "Fixture directory required")
        }
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        if CommandLine.arguments.count == 3 {
            try verifyOutboxFixture(fixture.appendingPathComponent("outbox-fixture"))
            return
        }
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
        try verifyReadFixture(fixture.appendingPathComponent("read-fixture"))
        try verifyOutboxFixture(fixture.appendingPathComponent("outbox-fixture"))
        print("PASS: actual native NXH1 chunks -> Swift -> Rust; staging/restart/replay/ACK, linked drafts, byte parity, pagination and source snapshot hash")
    }

    private static func verifyOutboxFixture(_ fixture: URL) throws {
        let info = try JSONDecoder().decode(Info.self, from: Data(contentsOf: fixture.appendingPathComponent("info.json")))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-outbox-bridge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try NexusLiveHistoryTransport(path: directory.appendingPathComponent("history.sqlite").path,
            accountID: "outbox-qa", actorID: "actor-qa", sourceID: info.sourceID, sourceEpoch: info.sourceEpoch,
            tables: info.tables, acknowledged: nil)
        defer { history.close() }
        func open(_ name: String = "outbox.sqlite", account: String = "outbox-qa") -> NexusLiveOutboxTransport {
            NexusLiveOutboxTransport(path: directory.appendingPathComponent(name).path, accountID: account,
                actorID: "actor-qa", sourceID: info.sourceID, sourceEpoch: info.sourceEpoch)
        }
        func snapshot(_ transport: NexusLiveOutboxTransport, status: NexusLiveHistoryStatus,
                      marker: Data?, fail: Bool = false) throws -> [String: Any] {
            let draft = try JSONEncoder().encode(status.draftCursor)
            return try JSONSerialization.jsonObject(with: transport.synchronize(historySession: history.historySession!,
                expectedCursorJSON: JSONEncoder().encode(status.cursor), expectedDraftJSON: draft,
                acknowledgedJSON: marker, failBeforeCommit: fail)) as! [String: Any]
        }
        func marker(_ snapshot: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: snapshot["receipt"]!, options: [.sortedKeys])
        }
        func count(_ snapshot: [String: Any]) -> Int { (snapshot["queueKeys"] as! [String]).count }
        func reject(_ operation: () throws -> Void, _ label: String) throws {
            do { try operation() } catch { return }
            throw HistoryCheckFailure(message: label)
        }
        var sourceRows: [String: [String: String]] = [:]
        func advanceProof(_ data: Data) throws {
            for change in try JSONDecoder().decode(Chunk.self, from: data).changes {
                if let after = change.afterBase64 { sourceRows[change.table, default: [:]][change.keyBase64] = after }
                else { sourceRows[change.table]?.removeValue(forKey: change.keyBase64) }
            }
        }
        func nativeProof() throws -> Data {
            var result: [String: String] = [:]
            for (table, name) in [("t11", "queue"), ("t4", "index"), ("t7", "history")] {
                guard let rows = sourceRows[table], rows.count == 1, let row = rows.first else {
                    throw HistoryCheckFailure(message: "Native outbox fixture requires one exact source row per table")
                }
                result[name + "KeyBase64"] = row.key; result[name + "PayloadBase64"] = row.value
            }
            return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        }
        func dispatch(_ transport: NexusLiveOutboxTransport, marker: Data) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: transport.admitDispatch(expectedReceiptJSON: marker, nativeJSON: nativeProof())) as! [String: Any]
        }
        let baselineData = try Data(contentsOf: fixture.appendingPathComponent("baseline.json"))
        try advanceProof(baselineData)
        var status = try history.apply(chunkJSON: baselineData)
        var outbox = open()
        try reject({ _ = try snapshot(outbox, status: status, marker: nil, fail: true) }, "Prepared intake escaped the publication fence")
        outbox.close()
        outbox = open()
        let first = try snapshot(outbox, status: status, marker: nil)
        try check(count(first) == 1, "Committed native enqueue did not reach Rust queue")
        let firstMarker = try marker(first)
        var changedProof = try JSONSerialization.jsonObject(with: nativeProof()) as! [String: String]
        changedProof["historyPayloadBase64"] = Data("wrong immutable message".utf8).base64EncodedString()
        try reject({ _ = try outbox.admitDispatch(expectedReceiptJSON: firstMarker, nativeJSON: JSONSerialization.data(withJSONObject: changedProof)) },
            "Mismatched immutable native bytes obtained initial dispatch")
        let admitted = try dispatch(outbox, marker: firstMarker)
        try check(admitted["dispatchAuthorized"] as? Bool == true && admitted["networkAuthorized"] as? Bool == false,
            "Exact source did not receive fresh local initial-dispatch grant")
        try check(try dispatch(outbox, marker: firstMarker)["dispatchAuthorized"] as? Bool == false,
            "Second operation duplicated initial executor authorization")
        outbox.close(); outbox = open()
        try check(try marker(snapshot(outbox, status: status, marker: firstMarker)) == firstMarker,
                  "Reopened exact intake created a duplicate command")
        try check(try dispatch(outbox, marker: firstMarker)["dispatchAuthorized"] as? Bool == false,
            "Restart reauthorized a grant whose native handoff outcome was unknown")
        let editData = try Data(contentsOf: fixture.appendingPathComponent("edit.json"))
        try advanceProof(editData)
        status = try history.apply(chunkJSON: editData)
        let edited = try snapshot(outbox, status: status, marker: firstMarker)
        let editedMarker = try marker(edited)
        try check(count(edited) == 1 && editedMarker != firstMarker, "Changed opaque payload was not a new immutable candidate version")
        try check(try dispatch(outbox, marker: editedMarker)["dispatchAuthorized"] as? Bool == false,
            "Mutable source projection bypassed previous initial-dispatch evidence")
        // Simulates process death after Rust commit and before the native marker
        // transaction commits: restart presents the previous durable marker.
        outbox.close(); outbox = open()
        try check(try marker(snapshot(outbox, status: status, marker: firstMarker)) == editedMarker,
                  "Unknown commit recovery duplicated or discarded immutable intake")
        status = try history.apply(chunkJSON: Data(contentsOf: fixture.appendingPathComponent("remove.json")))
        let removed = try snapshot(outbox, status: status, marker: editedMarker)
        try check(count(removed) == 0, "Removed source membership remains in committed Rust queue")
        let finalMarker = try marker(removed)
        outbox.close()
        let missing = open("missing.sqlite"); defer { missing.close() }
        try reject({ _ = try snapshot(missing, status: status, marker: finalMarker) }, "Acknowledged queue store was silently recreated")
        let wrong = open(account: "foreign"); defer { wrong.close() }
        try reject({ _ = try snapshot(wrong, status: status, marker: finalMarker) }, "Foreign account reused the queue ledger")
        print("PASS: exact native capture -> NXH -> NXO -> Swift committed queue and initial dispatch; exact payload grant, second-operation/restart/version denial, pending recovery, source removal and account fencing")
    }

    private struct ReadFixture: Decodable { let baselineChunks: Int; let deltaChunks: Int }
    private struct ReadLease: Decodable { let readID: UInt64; let cursor: NexusLiveHistoryCursor }
    private struct ReadPage: Decodable {
        struct Row: Decodable { let keyBase64: String; let payloadBase64: String }
        let readID: UInt64
        let cursor: NexusLiveHistoryCursor
        let table: String
        let records: [Row]
        let nextBase64: String?
    }

    private static func verifyReadFixture(_ fixture: URL) throws {
        let info = try JSONDecoder().decode(Info.self, from: Data(contentsOf: fixture.appendingPathComponent("info.json")))
        let counts = try JSONDecoder().decode(ReadFixture.self, from: Data(contentsOf: fixture.appendingPathComponent("chunks.json")))
        try check(counts.baselineChunks > 1 && counts.deltaChunks > 0, "Missing multi-chunk native read fixture")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-history-read-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("history.sqlite").path
        let zero = NexusLiveHistoryCursor(sourceID: info.sourceID, sourceEpoch: info.sourceEpoch,
            lastSequence: 0, lastTransactionID: nil, lastFingerprint: nil)
        func open(_ acknowledged: NexusLiveHistoryCursor) throws -> NexusLiveHistoryTransport {
            try NexusLiveHistoryTransport(path: path, accountID: "read-qa", actorID: "read-actor",
                sourceID: info.sourceID, sourceEpoch: info.sourceEpoch, tables: info.tables, acknowledged: acknowledged)
        }
        func chunk(_ kind: String, _ index: Int) throws -> Data {
            try Data(contentsOf: fixture.appendingPathComponent("\(kind)-\(index).json"))
        }
        func reject(_ message: String, _ operation: () throws -> Void) throws {
            do { try operation() } catch { return }
            throw HistoryCheckFailure(message: message)
        }
        func draftJSON(_ status: NexusLiveHistoryStatus) throws -> Data {
            guard let draft = status.draftCursor else { return Data("null".utf8) }
            return try JSONSerialization.data(withJSONObject: ["sourceID": draft.sourceID, "lastSequence": draft.lastSequence,
                "lastEventID": draft.lastEventID as Any? ?? NSNull(), "lastFingerprint": draft.lastFingerprint as Any? ?? NSNull()], options: [.sortedKeys])
        }
        var oracle: [String: [Data: Data]] = [:]
        func advance(_ content: Data) throws {
            for change in try JSONDecoder().decode(Chunk.self, from: content).changes {
                guard let key = Data(base64Encoded: change.keyBase64) else { throw HistoryCheckFailure(message: "Bad native fixture key") }
                let before = change.beforeBase64.flatMap { Data(base64Encoded: $0) }
                let after = change.afterBase64.flatMap { Data(base64Encoded: $0) }
                try check(change.beforeBase64 == before?.base64EncodedString() && change.afterBase64 == after?.base64EncodedString(), "Native fixture payload must be canonical")
                try check(oracle[change.table]?[key] == before, "Native before-image mismatch during read fixture")
                oracle[change.table, default: [:]][key] = after
            }
        }
        func scan(_ transport: NexusLiveHistoryTransport, _ lease: ReadLease, table: String, after: Data? = nil) throws -> (pages: Int, firstCount: Int) {
            let expected = (oracle[table] ?? [:]).keys.filter { after == nil || after!.lexicographicallyPrecedes($0) }
                .sorted { $0.lexicographicallyPrecedes($1) }
            var next = after?.base64EncodedString()
            var consumed = 0
            var pageCount = 0
            var firstCount = 0
            repeat {
                let data = try transport.queryReadJSON(readID: String(lease.readID), table: table, afterBase64: next)
                try check(data.count <= 32 * 1024 * 1024, "Read page exceeded the wire budget")
                let page = try JSONDecoder().decode(ReadPage.self, from: data)
                try check(page.readID == lease.readID && page.cursor == lease.cursor && page.table == table, "Page escaped pinned cursor/scope")
                pageCount += 1
                if pageCount == 1 { firstCount = page.records.count }
                for row in page.records {
                    guard consumed < expected.count, let key = Data(base64Encoded: row.keyBase64), let payload = Data(base64Encoded: row.payloadBase64) else {
                        throw HistoryCheckFailure(message: "Extra or malformed read row")
                    }
                    try check(key == expected[consumed] && payload == oracle[table]?[key], "Read provider changed raw order/key/payload bytes")
                    consumed += 1
                }
                if page.nextBase64 != nil {
                    try check(!page.records.isEmpty && page.nextBase64 == page.records.last?.keyBase64, "Invalid continuation from real Rust query")
                }
                next = page.nextBase64
                try check(pageCount <= max(1, expected.count + 1), "Read pagination did not make progress")
            } while next != nil
            try check(consumed == expected.count, "Read provider truncated a table or skipped tombstone/rekey effects")
            return (pageCount, firstCount)
        }
        func verifyReads(_ transport: NexusLiveHistoryTransport, _ status: NexusLiveHistoryStatus, large: Bool) throws {
            let begin = try transport.beginReadJSON(expectedCursorJSON: JSONEncoder().encode(status.cursor), expectedDraftJSON: draftJSON(status))
            let lease = try JSONDecoder().decode(ReadLease.self, from: begin)
            defer { try? transport.endRead(readID: String(lease.readID)) }
            try check(lease.cursor == status.cursor && lease.readID > 0, "Incorrect begin-read lease")
            try check(try transport.status().cursor == lease.cursor, "Status changed during pinned read")
            try reject("A stale token accessed a live read") { _ = try transport.queryReadJSON(readID: String(lease.readID) + "0", table: "t4", afterBase64: nil) }
            try reject("A foreign table entered the promoted scope") { _ = try transport.queryReadJSON(readID: String(lease.readID), table: "t12", afterBase64: nil) }
            let t4 = try scan(transport, lease, table: "t4")
            let t7 = try scan(transport, lease, table: "t7")
            if large {
                try check(t4.pages >= 2 && t4.firstCount == 512, "Fixture did not exercise the real 512-row continuation")
                try check(t7.pages >= 3 && t7.firstCount == 2, "Fixture did not exercise byte continuation before the row limit")
                let keys = oracle["t4"]!.keys.sorted { $0.lexicographicallyPrecedes($1) }
                try check(keys.map { $0.base64EncodedString() } != keys.map { $0.base64EncodedString() }.sorted(), "Fixture cannot distinguish decoded BLOB and base64 order")
                _ = try scan(transport, lease, table: "t4", after: keys[511])
                _ = try scan(transport, lease, table: "t4", after: Data([0xff]))
            }
        }
        func verifyDigest(_ transport: NexusLiveHistoryTransport, _ cursor: NexusLiveHistoryCursor, phase: String) throws {
            let expected = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixture.appendingPathComponent("snapshot-\(phase).json")))
            let page = try transport.page(expected: cursor, limit: 1)
            try check(page.rowCount == expected.liveRowCount && page.snapshotFingerprint == expected.snapshotFingerprint,
                "Native source digest disagrees with complete committed Rust state")
        }

        var transport = try open(zero)
        let partial = try transport.apply(chunkJSON: chunk("baseline", 0))
        try check(partial.committed == false, "Large baseline first chunk unexpectedly committed")
        try verifyReads(transport, partial, large: false)
        var baseline = partial
        for index in 1..<counts.baselineChunks { baseline = try transport.apply(chunkJSON: chunk("baseline", index)) }
        try check(baseline.committed == true && baseline.cursor.lastSequence == 1, "Large baseline did not commit atomically")
        for index in 0..<counts.baselineChunks { try advance(chunk("baseline", index)) }
        try verifyDigest(transport, baseline.cursor, phase: "baseline")
        try verifyReads(transport, baseline, large: true)
        let baselineDraft = try draftJSON(baseline)
        let baselineCursor = try JSONEncoder().encode(baseline.cursor)
        transport.close()
        transport = try open(baseline.cursor)
        try verifyReads(transport, transport.status(), large: true)
        var delta = try transport.status()
        for index in 0..<counts.deltaChunks { delta = try transport.apply(chunkJSON: chunk("delta", index)) }
        try check(delta.committed == true && delta.cursor.lastSequence == 2, "Read fixture delta did not commit")
        for index in 0..<counts.deltaChunks { try advance(chunk("delta", index)) }
        try verifyDigest(transport, delta.cursor, phase: "delta")
        try verifyReads(transport, delta, large: true)
        try reject("A stale expected read cursor was accepted") {
            _ = try transport.beginReadJSON(expectedCursorJSON: baselineCursor, expectedDraftJSON: baselineDraft)
        }
        transport = try open(delta.cursor) // failed begin closes its uncertain session
        try reject("A changed draft witness was accepted") {
            _ = try transport.beginReadJSON(expectedCursorJSON: JSONEncoder().encode(delta.cursor), expectedDraftJSON: baselineDraft)
        }
        transport = try open(delta.cursor)
        let active = try JSONDecoder().decode(ReadLease.self, from: transport.beginReadJSON(
            expectedCursorJSON: JSONEncoder().encode(delta.cursor), expectedDraftJSON: draftJSON(delta)))
        try reject("An active read allowed a write") { _ = try transport.apply(chunkJSON: chunk("delta", 0)) }
        _ = try scan(transport, active, table: "t4")
        transport.close() // interrupted provider owner must release the core transaction
        transport = try open(delta.cursor)
        try verifyReads(transport, transport.status(), large: true)
        transport.close()
        print("PASS: native-produced t4/t7 fixture -> production Swift -> pinned Rust reads; decoded order, 512-row/32MiB pages, exact binary/empty/max-size payloads, draft/cursor fences, rekeys/deletes and reopen")
    }
}
