import Foundation

// Only the four caller-buffer C entry points are doubled. The production
// transport is compiled as a separate, byte-identical reviewed source file.
// No persistent store or networking is used by this adversarial boundary test.
private struct HistoryTransportCheckFailure: Error, CustomStringConvertible {
    let description: String
}

private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw HistoryTransportCheckFailure(description: message) }
}

private enum Fixture {
    static let source = "11111111-2222-3333-4444-555555555555"
    static let epoch = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    static let draftSource = "99999999-8888-7777-6666-555555555555"
    static let hash = String(repeating: "a", count: 64)
    static let tables = ["ft41", "t11", "t2", "t3", "t4", "t7"]
    static let session: UInt64 = 71

    static func cursor(_ sequence: Int64 = 2) -> [String: Any] {
        ["sourceID": source, "sourceEpoch": epoch, "lastSequence": sequence,
         "lastTransactionID": sequence == 0 ? NSNull() : "\(epoch):\(sequence)" as Any,
         "lastFingerprint": sequence == 0 ? NSNull() : hash as Any]
    }
    static func typedCursor(_ sequence: Int64 = 2) -> NexusLiveHistoryCursor {
        .init(sourceID: source, sourceEpoch: epoch, lastSequence: sequence,
              lastTransactionID: sequence == 0 ? nil : "\(epoch):\(sequence)",
              lastFingerprint: sequence == 0 ? nil : hash)
    }
    static var draft: [String: Any] {
        ["sourceID": draftSource, "lastSequence": 7,
         "lastEventID": "\(draftSource):7", "lastFingerprint": hash]
    }
    static func pending(_ sequence: Int64 = 3) -> [String: Any] {
        ["sequence": sequence, "transactionID": "\(epoch):\(sequence)",
         "transactionFingerprint": hash, "chunkCount": 3, "receivedChunks": 1]
    }
    static func status(_ sequence: Int64 = 2) -> [String: Any] {
        ["cursor": cursor(sequence), "tables": tables,
         "draftCursor": sequence == 0 ? NSNull() : draft as Any,
         "pending": NSNull(), "authority": "native", "networkAuthorized": false]
    }
    static func applied() -> [String: Any] {
        var result = status()
        result["committed"] = true
        result["replayed"] = false
        result["ackCursor"] = cursor()
        return result
    }
    static var rows: [[String: Any]] {
        [["table": "t2", "keyBase64": "AQ==", "payloadBase64": "AAE="],
         ["table": "t2", "keyBase64": "Ag==", "payloadBase64": "AP8="]]
    }
    static func page() -> [String: Any] {
        ["cursor": cursor(), "records": rows, "next": NSNull(), "rowCount": 2,
         "snapshotFingerprint": hash, "authority": "native", "networkAuthorized": false]
    }
    static func json(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
    static func envelope(_ raw: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": 1, "ok": true, "result": ["result_json": raw]])
    }
    static func reply(_ object: Any) throws -> Data { try envelope(json(object)) }
    static func dispatchReply() -> [String: Any] {
        ["authority": "rust-initial-dispatch", "executor": "retained-native-pending", "dispatchAuthorized": true,
         "networkAuthorized": false, "candidateID": hash, "ownerGeneration": 1,
         "attempt": ["ownerGeneration": 1, "generation": 1, "token": String(repeating: "b", count: 64)],
         "replayed": false, "reason": "admitted"]
    }
}

private final class MockHistoryABI: @unchecked Sendable {
    static let shared = MockHistoryABI()
    struct Response {
        var bytes: Data
        var size: Int?
        var copyCode: UInt32 = 0
        var zeroHandle = false
    }
    private let lock = NSLock()
    private var queued: (operation: String, response: Response)?
    private var responses: [UInt64: Response] = [:]
    private var nextHandle: UInt64 = 1000
    private var allocations = 0
    private var releases = 0
    private var copies = 0
    private var closes = 0
    private var calls: [[String: Any]] = []
    private var faults: [String] = []
    private var outboxFault: String?
    func setOutboxFault(_ value: String?) { lock.lock(); defer { lock.unlock() }; outboxFault = value }
    private func outboxReceipt() -> [String: Any] {
        ["sourceID": Fixture.source, "sourceEpoch": Fixture.epoch, "sequence": 1,
         "fingerprint": Fixture.hash, "historyCursor": Fixture.cursor(), "draftCursor": Fixture.draft, "candidateCount": 2]
    }
    private func outboxStatus() -> [String: Any] {
        ["cursor": outboxReceipt(), "pending": NSNull(), "authority": "rust-candidate-ledger",
         "networkAuthorized": false, "ownerGeneration": 1, "revision": 1, "queueCount": 2]
    }

    func queue(_ operation: String, _ response: Response) {
        lock.lock(); defer { lock.unlock() }
        if queued != nil { faults.append("Unconsumed mock response replaced") }
        queued = (operation, response)
    }
    func call(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        guard let pointer, count > 0,
              let request = try? JSONSerialization.jsonObject(with: Data(bytes: pointer, count: count)) as? [String: Any],
              let command = request["command"] as? [String: Any], let operation = command["op"] as? String,
              request["version"] as? Int == 1 else { faults.append("Malformed production request"); return 0 }
        calls.append(command)
        if operation == "messaging_native_history_close" { closes += 1 }
        let response: Response
        if let next = queued {
            queued = nil
            if next.operation != operation { faults.append("Expected \(next.operation), received \(operation)") }
            response = next.response
        } else {
            let result: [String: Any]
            switch operation {
            case "messaging_native_history_open":
                result = ["session": Fixture.session, "result_json": try! Fixture.json(Fixture.status(0))]
            case "messaging_native_history_status":
                result = ["result_json": try! Fixture.json(Fixture.status(0))]
            case "messaging_native_history_close", "messaging_native_outbox_close": result = ["closed": true]
            case "messaging_native_outbox_open":
                result = ["session": 72, "result_json": outboxFault == "malformed_open" ? "not json" : try! Fixture.json(outboxStatus())]
            case "messaging_native_outbox_status", "messaging_native_outbox_commit":
                var status = outboxStatus()
                if operation == "messaging_native_outbox_commit" { status["replayed"] = false }
                if outboxFault == "foreign_pending" {
                    var pending = outboxReceipt(); pending["draftCursor"] = ["sourceID": "foreign", "lastSequence": 0, "lastEventID": NSNull(), "lastFingerprint": NSNull()]
                    status["pending"] = pending
                }
                if outboxFault == "network" { status["networkAuthorized"] = true }
                if outboxFault == "extra_status" { status["delivery"] = true }
                if outboxFault == "missing_pending" { status.removeValue(forKey: "pending") }
                if outboxFault == "extra_session" { result = ["result_json": try! Fixture.json(status), "session": 73] }
                else { result = ["result_json": try! Fixture.json(status)] }
            case "messaging_native_outbox_prepare":
                result = ["result_json": try! Fixture.json(["receipt": outboxReceipt(), "committed": false, "replayed": false, "networkAuthorized": false])]
            case "messaging_native_outbox_dispatch_admit":
                result = ["result_json": try! Fixture.json(Fixture.dispatchReply())]
            case "messaging_native_outbox_page":
                let keys = [Data(repeating: 255, count: 16).base64EncodedString(), Data(repeating: 0, count: 16).base64EncodedString()]
                var rows: [[String: Any]] = keys.map { ["queueKeyBase64": $0, "candidateID": Fixture.hash, "state": "queued", "revision": 1] }
                if outboxFault == "binary_order" { rows.reverse() }
                if outboxFault == "duplicates" { rows[1] = rows[0] }
                if outboxFault == "key_size" { rows[0]["queueKeyBase64"] = "AA==" }
                if outboxFault == "state" { rows[0]["state"] = "delivered_by_magic" }
                var page: [String: Any] = ["cursor": outboxReceipt(), "records": rows, "nextQueueKey": NSNull(), "networkAuthorized": false]
                if outboxFault == "continuation" { page["nextQueueKey"] = "not-last" }
                if outboxFault == "count" { page["records"] = [rows[0]] }
                result = ["result_json": try! Fixture.json(page)]
            default:
                faults.append("Unscripted operation \(operation)")
                return 0
            }
            response = Response(bytes: try! JSONSerialization.data(withJSONObject: ["version": 1, "ok": true, "result": result]))
        }
        if response.zeroHandle { return 0 }
        let handle = nextHandle
        nextHandle += 1
        allocations += 1
        responses[handle] = response
        return handle
    }
    func size(_ handle: UInt64) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let response = responses[handle] else { faults.append("Size of unknown response"); return 0 }
        return response.size ?? response.bytes.count
    }
    func copy(_ handle: UInt64, _ pointer: UnsafeMutablePointer<UInt8>?, _ capacity: Int) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        copies += 1
        guard let response = responses[handle] else { faults.append("Copy of unknown response"); return 2 }
        if response.copyCode != 0 { return response.copyCode }
        guard let pointer else { return 1 }
        guard capacity >= response.bytes.count else { faults.append("Insufficient production destination"); return 3 }
        response.bytes.copyBytes(to: pointer, count: response.bytes.count)
        return 0
    }
    func release(_ handle: UInt64) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        guard responses.removeValue(forKey: handle) != nil else { faults.append("Duplicate/unknown response release"); return 2 }
        releases += 1
        return 0
    }
    func counts() -> (allocated: Int, released: Int, copied: Int, closed: Int, calls: Int) {
        lock.lock(); defer { lock.unlock() }
        return (allocations, releases, copies, closes, calls.count)
    }
    func lastCommand() -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return calls.last ?? [:]
    }
    func verify() throws {
        lock.lock(); defer { lock.unlock() }
        try check(queued == nil, "Expected C ABI call did not occur")
        try check(responses.isEmpty && allocations == releases, "A C response handle leaked")
        try check(faults.isEmpty, faults.joined(separator: "; "))
    }
}

@_cdecl("nexus_bridge_call")
func mockHistoryCall(_ request: UnsafePointer<UInt8>?, _ count: Int) -> UInt64 {
    MockHistoryABI.shared.call(request, count)
}
@_cdecl("nexus_bridge_response_size")
func mockHistoryResponseSize(_ handle: UInt64) -> Int { MockHistoryABI.shared.size(handle) }
@_cdecl("nexus_bridge_response_copy")
func mockHistoryResponseCopy(_ handle: UInt64, _ destination: UnsafeMutablePointer<UInt8>?, _ capacity: Int) -> UInt32 {
    MockHistoryABI.shared.copy(handle, destination, capacity)
}
@_cdecl("nexus_bridge_response_release")
func mockHistoryResponseRelease(_ handle: UInt64) -> UInt32 { MockHistoryABI.shared.release(handle) }

@main
private enum NativeHistoryTransportChecks {
    static func open() throws -> NexusLiveHistoryTransport {
        try NexusLiveHistoryTransport(path: "/unused/mock-history.sqlite", accountID: "mock-account", actorID: "mock-actor",
            sourceID: Fixture.source, sourceEpoch: Fixture.epoch, tables: Fixture.tables, acknowledged: nil)
    }
    static func main() throws {
        let abi = MockHistoryABI.shared
        var failures: [String] = []
        var count = 0
        func test(_ label: String, _ action: () throws -> Void) {
            count += 1
            do { try action(); try abi.verify() }
            catch { failures.append("\(label): \(error)") }
        }
        func rejected(_ label: String, operation: String = "status", response: MockHistoryABI.Response,
                      after: NexusLiveHistoryPage.Key? = nil, expectedCode: String? = nil, copyExpected: Bool? = nil) {
            test(label) {
                let transport = try open()
                defer { transport.close() }
                let before = abi.counts()
                abi.queue("messaging_native_history_" + operation, response)
                var caught: Error?
                do {
                    switch operation {
                    case "status": _ = try transport.status()
                    case "apply_chunk": _ = try transport.apply(chunkJSON: Data("{}".utf8))
                    case "page": _ = try transport.page(expected: Fixture.typedCursor(), after: after, limit: 2)
                    default: throw HistoryTransportCheckFailure(description: "Unknown harness operation")
                    }
                } catch { caught = error }
                try abi.verify()
                let now = abi.counts()
                try check(now.allocated - before.allocated == now.released - before.released, "Failed response was not released")
                if let copyExpected {
                    try check(now.copied - before.copied == (copyExpected ? 1 : 0), "Response copy crossed the expected size fence")
                }
                try check(caught != nil, "Malformed response was accepted")
                if let expectedCode {
                    try check((caught as? NexusLiveHistoryTransportError)?.code == expectedCode, "Wrong transport error: \(String(describing: caught))")
                }
            }
        }
        func badStatus(_ label: String, _ mutation: (inout [String: Any]) -> Void) throws {
            var object = Fixture.status(); mutation(&object)
            rejected(label, response: .init(bytes: try Fixture.reply(object)))
        }
        func badApply(_ label: String, _ mutation: (inout [String: Any]) -> Void) throws {
            var object = Fixture.applied(); mutation(&object)
            rejected(label, operation: "apply_chunk", response: .init(bytes: try Fixture.reply(object)))
        }
        func badPage(_ label: String, after: NexusLiveHistoryPage.Key? = nil, _ mutation: (inout [String: Any]) -> Void) throws {
            var object = Fixture.page(); mutation(&object)
            rejected(label, operation: "page", response: .init(bytes: try Fixture.reply(object)), after: after)
        }

        test("Normal zero/committed/pending status and request framing") {
            let transport = try open(); defer { transport.close() }
            try check(try transport.status().cursor == Fixture.typedCursor(0), "Zero cursor changed")
            var pending = Fixture.status(); pending["pending"] = Fixture.pending()
            abi.queue("messaging_native_history_status", .init(bytes: try Fixture.reply(pending)))
            let status = try transport.status()
            try check(status.cursor == Fixture.typedCursor() && status.pending?.receivedChunks == 1, "Valid pending rejected")
            try check(abi.lastCommand()["session"] as? UInt64 == Fixture.session, "Session handle lost precision")
            var initial = Fixture.status(0); initial["pending"] = Fixture.pending(1)
            abi.queue("messaging_native_history_status", .init(bytes: try Fixture.reply(initial)))
            try check(try transport.status().pending?.sequence == 1, "Valid staged baseline rejected")
        }
        test("Current ACK, old exact replay ACK, staged duplicate without ACK") {
            let transport = try open(); defer { transport.close() }
            abi.queue("messaging_native_history_apply_chunk", .init(bytes: try Fixture.reply(Fixture.applied())))
            try check(try transport.apply(chunkJSON: Data("{}".utf8)).ackCursor == Fixture.typedCursor(), "Current ACK rejected")
            var replay = Fixture.applied(); replay["replayed"] = true; replay["ackCursor"] = Fixture.cursor(1)
            abi.queue("messaging_native_history_apply_chunk", .init(bytes: try Fixture.reply(replay)))
            try check(try transport.apply(chunkJSON: Data("{}".utf8)).ackCursor == Fixture.typedCursor(1), "Historical exact ACK rejected")
            var staged = Fixture.applied(); staged["committed"] = false; staged["replayed"] = true
            staged["ackCursor"] = NSNull(); staged["pending"] = Fixture.pending()
            abi.queue("messaging_native_history_apply_chunk", .init(bytes: try Fixture.reply(staged)))
            let result = try transport.apply(chunkJSON: Data("{}".utf8))
            try check(result.committed == false && result.ackCursor == nil, "Staged duplicate became ACK")
        }
        test("Valid complete and continued pages, raw bytes, empty snapshot") {
            let transport = try open(); defer { transport.close() }
            abi.queue("messaging_native_history_page", .init(bytes: try Fixture.reply(Fixture.page())))
            let page = try transport.page(expected: Fixture.typedCursor(), limit: 2)
            try check(page.records[1].payloadBase64 == "AP8=" && page.next == nil, "Page bytes changed")
            let request = abi.lastCommand()
            try check(request["after"] is NSNull && request["limit"] as? Int == 2, "Required nullable page key omitted")
            var partial = Fixture.page(); partial["records"] = [Fixture.rows[0]]
            partial["next"] = ["table": "t2", "keyBase64": "AQ=="]
            abi.queue("messaging_native_history_page", .init(bytes: try Fixture.reply(partial)))
            let first = try transport.page(expected: Fixture.typedCursor(), limit: 2)
            try check(first.next == .init(table: "t2", keyBase64: "AQ=="), "Continuation lost")
            var tail = Fixture.page(); tail["records"] = [Fixture.rows[1]]
            abi.queue("messaging_native_history_page", .init(bytes: try Fixture.reply(tail)))
            try check(try transport.page(expected: Fixture.typedCursor(), after: first.next).records.count == 1, "Tail rejected")
            var empty = Fixture.page(); empty["records"] = []; empty["rowCount"] = 0
            abi.queue("messaging_native_history_page", .init(bytes: try Fixture.reply(empty)))
            try check(try transport.page(expected: Fixture.typedCursor()).records.isEmpty, "Empty snapshot rejected")
        }

        // Exact nested fields, including required nulls, are checked before a
        // decoder could collapse unknown fields or treat omission as null.
        for key in ["cursor", "tables", "draftCursor", "pending", "authority", "networkAuthorized"] {
            try badStatus("Missing status \(key)") { $0.removeValue(forKey: key) }
        }
        try badStatus("Unknown status field") { $0["future"] = true }
        for key in ["sourceID", "sourceEpoch", "lastSequence", "lastTransactionID", "lastFingerprint"] {
            try badStatus("Missing cursor \(key)") { var cursor = Fixture.cursor(); cursor.removeValue(forKey: key); $0["cursor"] = cursor }
        }
        try badStatus("Unknown cursor field") { var cursor = Fixture.cursor(); cursor["future"] = 1; $0["cursor"] = cursor }
        for (key, value) in [("sourceID", "different"), ("sourceEpoch", "different"), ("lastTransactionID", "wrong:2"), ("lastFingerprint", String(repeating: "A", count: 64))] {
            try badStatus("Wrong cursor \(key)") { var cursor = Fixture.cursor(); cursor[key] = value; $0["cursor"] = cursor }
        }
        try badStatus("Negative cursor") { var cursor = Fixture.cursor(); cursor["lastSequence"] = -1; $0["cursor"] = cursor }
        try badStatus("Zero cursor with witness") { var cursor = Fixture.cursor(); cursor["lastSequence"] = 0; $0["cursor"] = cursor }
        try badStatus("Committed cursor without draft witness") { $0["draftCursor"] = NSNull() }
        try badStatus("Zero cursor with draft witness") { $0["cursor"] = Fixture.cursor(0) }
        try badStatus("Wrong table order") { $0["tables"] = Array(Fixture.tables.reversed()) }
        try badStatus("Wrong authority") { $0["authority"] = "rust" }
        try badStatus("Network authority escalation") { $0["networkAuthorized"] = true }
        for key in ["sourceID", "lastSequence", "lastEventID", "lastFingerprint"] {
            try badStatus("Missing draft \(key)") { var draft = Fixture.draft; draft.removeValue(forKey: key); $0["draftCursor"] = draft }
        }
        try badStatus("Unknown draft field") { var draft = Fixture.draft; draft["future"] = 1; $0["draftCursor"] = draft }
        try badStatus("Non-UUID draft source") { var draft = Fixture.draft; draft["sourceID"] = "x"; $0["draftCursor"] = draft }
        try badStatus("Wrong draft witness") { var draft = Fixture.draft; draft["lastEventID"] = "\(Fixture.draftSource):8"; $0["draftCursor"] = draft }
        for key in ["sequence", "transactionID", "transactionFingerprint", "chunkCount", "receivedChunks"] {
            try badStatus("Missing pending \(key)") { var pending = Fixture.pending(); pending.removeValue(forKey: key); $0["pending"] = pending }
        }
        try badStatus("Unknown pending field") { var pending = Fixture.pending(); pending["future"] = 1; $0["pending"] = pending }
        for (key, value) in [("sequence", 2), ("sequence", 4), ("chunkCount", 0), ("chunkCount", 65537), ("receivedChunks", 0), ("receivedChunks", 3), ("receivedChunks", -1)] {
            try badStatus("Invalid pending \(key)=\(value)") { var pending = Fixture.pending(); pending[key] = value; $0["pending"] = pending }
        }
        try badStatus("Wrong pending transaction") { var pending = Fixture.pending(); pending["transactionID"] = "wrong"; $0["pending"] = pending }
        try badStatus("Wrong pending hash") { var pending = Fixture.pending(); pending["transactionFingerprint"] = "bad"; $0["pending"] = pending }
        try badStatus("Pending overflow") { $0["cursor"] = Fixture.cursor(Int64.max); $0["pending"] = Fixture.pending() }

        for key in ["committed", "replayed", "ackCursor"] {
            try badApply("Missing apply \(key)") { $0.removeValue(forKey: key) }
        }
        try badApply("Unknown apply field") { $0["future"] = 1 }
        try badApply("Committed without ACK") { $0["ackCursor"] = NSNull() }
        try badApply("Committed zero ACK") { $0["ackCursor"] = Fixture.cursor(0) }
        try badApply("Future ACK") { $0["ackCursor"] = Fixture.cursor(3) }
        try badApply("Old ACK without replay") { $0["ackCursor"] = Fixture.cursor(1) }
        try badApply("Wrong current ACK hash") { var ack = Fixture.cursor(); ack["lastFingerprint"] = String(repeating: "b", count: 64); $0["ackCursor"] = ack }
        try badApply("Foreign ACK") { var ack = Fixture.cursor(); ack["sourceID"] = "foreign"; $0["ackCursor"] = ack }
        try badApply("Unknown ACK field") { var ack = Fixture.cursor(); ack["future"] = 1; $0["ackCursor"] = ack }
        try badApply("Missing ACK nullable field") { var ack = Fixture.cursor(); ack.removeValue(forKey: "lastFingerprint"); $0["ackCursor"] = ack }
        try badApply("Uncommitted ACK") { $0["committed"] = false; $0["pending"] = Fixture.pending() }
        try badApply("Uncommitted without pending") { $0["committed"] = false; $0["ackCursor"] = NSNull() }

        for key in ["cursor", "records", "next", "rowCount", "snapshotFingerprint", "authority", "networkAuthorized"] {
            try badPage("Missing page \(key)") { $0.removeValue(forKey: key) }
        }
        try badPage("Unknown page field") { $0["future"] = 1 }
        try badPage("Wrong page cursor") { $0["cursor"] = Fixture.cursor(1) }
        try badPage("Unknown page cursor field") { var cursor = Fixture.cursor(); cursor["future"] = 1; $0["cursor"] = cursor }
        try badPage("Page exceeds requested count") { $0["records"] = Fixture.rows + [Fixture.rows[1]]; $0["rowCount"] = 3 }
        try badPage("Negative row count") { $0["rowCount"] = -1 }
        try badPage("Rows exceed snapshot count") { $0["rowCount"] = 1 }
        try badPage("Invalid snapshot hash") { $0["snapshotFingerprint"] = "bad" }
        try badPage("Wrong page authority") { $0["authority"] = "rust" }
        try badPage("Page network escalation") { $0["networkAuthorized"] = true }
        try badPage("Unsorted rows") { $0["records"] = Array(Fixture.rows.reversed()) }
        try badPage("Duplicate rows") { $0["records"] = [Fixture.rows[0], Fixture.rows[0]] }
        try badPage("Unsorted table scope") { var rows = Fixture.rows; rows[0]["table"] = "t3"; $0["records"] = rows }
        try badPage("Foreign row table") { var rows = Fixture.rows; rows[0]["table"] = "t9"; $0["records"] = rows }
        for key in ["table", "keyBase64", "payloadBase64"] {
            try badPage("Missing row \(key)") { var rows = Fixture.rows; rows[0].removeValue(forKey: key); $0["records"] = rows }
        }
        try badPage("Unknown row field") { var rows = Fixture.rows; rows[0]["future"] = 1; $0["records"] = rows }
        for (key, value) in [("keyBase64", "AQ"), ("keyBase64", "AR=="), ("payloadBase64", "AA E="), ("payloadBase64", "AAF=")] {
            try badPage("Invalid/noncanonical \(key): \(value)") { var rows = Fixture.rows; rows[0][key] = value; $0["records"] = rows }
        }
        try badPage("Oversized decoded key") { var rows = Fixture.rows; rows[0]["keyBase64"] = Data(repeating: 0, count: 1024 * 1024 + 1).base64EncodedString(); $0["records"] = rows }
        try badPage("Oversized decoded payload") { var rows = Fixture.rows; rows[0]["payloadBase64"] = Data(repeating: 0, count: 8 * 1024 * 1024 + 1).base64EncodedString(); $0["records"] = rows }
        try badPage("Continuation does not match last returned row") { $0["next"] = ["table": "t2", "keyBase64": "AQ=="] }
        try badPage("Unknown continuation field") { $0["next"] = ["table": "t2", "keyBase64": "Ag==", "future": 1] }
        try badPage("Continuation on empty page") { $0["records"] = []; $0["next"] = ["table": "t2", "keyBase64": "Ag=="] }
        try badPage("Continuation after complete first page") { $0["next"] = ["table": "t2", "keyBase64": "Ag=="] }
        try badPage("Truncated first page without continuation") { $0["records"] = [Fixture.rows[0]] }
        try badPage("Empty first page with nonzero snapshot count") { $0["records"] = [] }
        try badPage("Rows must strictly follow requested continuation", after: .init(table: "t2", keyBase64: "AQ==")) { _ in }

        let rawStatus = try Fixture.json(Fixture.status())
        let rawPage = try Fixture.json(Fixture.page())
        var pendingStatus = Fixture.status(); pendingStatus["pending"] = Fixture.pending()
        let rawPending = try Fixture.json(pendingStatus)
        let rawApply = try Fixture.json(Fixture.applied())
        for (label, raw, operation) in [
            ("Duplicate status field", rawStatus.replacingOccurrences(of: "\"authority\":", with: "\"authority\":\"native\",\"authority\":"), "status"),
            ("Escaped duplicate cursor field", rawStatus.replacingOccurrences(of: "\"lastSequence\":2", with: "\"lastSequence\":2,\"last\\u0053equence\":2"), "status"),
            ("Duplicate nested draft field", rawStatus.replacingOccurrences(of: "\"lastSequence\":7", with: "\"lastSequence\":7,\"lastSequence\":7"), "status"),
            ("Escaped duplicate pending field", rawPending.replacingOccurrences(of: "\"receivedChunks\":1", with: "\"receivedChunks\":1,\"received\\u0043hunks\":1"), "status"),
            ("Duplicate ACK source field", rawApply.replacingOccurrences(of: "\"ackCursor\":{", with: "\"ackCursor\":{\"sourceID\":\"\(Fixture.source)\","), "apply_chunk"),
            ("Escaped duplicate committed flag", rawApply.replacingOccurrences(of: "\"committed\":true", with: "\"committed\":true,\"comm\\u0069tted\":true"), "apply_chunk"),
            ("Duplicate page row field", rawPage.replacingOccurrences(of: "\"keyBase64\":\"AQ==\"", with: "\"keyBase64\":\"AQ==\",\"keyBase64\":\"AQ==\""), "page"),
            ("Trailing JSON", rawStatus + "{}", "status"),
            ("Malformed JSON", "{\"cursor\":", "status"),
            ("Non-JSON number", rawStatus.replacingOccurrences(of: "\"lastSequence\":2", with: "\"lastSequence\":NaN"), "status"),
            ("Deep duplicate scanner input", String(repeating: "[", count: 18) + "0" + String(repeating: "]", count: 18), "status")
        ] {
            rejected(label, operation: operation, response: .init(bytes: try Fixture.envelope(raw)))
        }
        let goodEnvelope = String(decoding: try Fixture.reply(Fixture.status()), as: UTF8.self)
        for (label, raw) in [
            ("Duplicate envelope field", goodEnvelope.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"version\":1")),
            ("Escaped duplicate envelope field", goodEnvelope.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"ver\\u0073ion\":1")),
            ("Unknown envelope field", "{\"future\":1," + goodEnvelope.dropFirst()),
            ("Unknown reply field", goodEnvelope.replacingOccurrences(of: "\"result\":{", with: "\"result\":{\"future\":1,")),
            ("Wrong envelope version", goodEnvelope.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")),
            ("Missing envelope result", "{\"version\":1,\"ok\":true}"),
            ("Invalid UTF8 envelope", "not JSON")
        ] {
            rejected(label, response: .init(bytes: Data(raw.utf8)))
        }
        rejected("Unknown error field", response: .init(bytes: Data(#"{"version":1,"ok":false,"error":{"code":"fixture_error","reload_required":false,"future":1}}"#.utf8)), expectedCode: "invalid_response")
        rejected("Duplicate error code", response: .init(bytes: Data(#"{"version":1,"ok":false,"error":{"code":"fixture_error","code":"changed","reload_required":false}}"#.utf8)), expectedCode: "invalid_response")
        rejected("Missing error reload witness", response: .init(bytes: Data(#"{"version":1,"ok":false,"error":{"code":"fixture_error"}}"#.utf8)), expectedCode: "invalid_response")
        rejected("Invalid error code characters", response: .init(bytes: Data(#"{"version":1,"ok":false,"error":{"code":"invalid code","reload_required":false}}"#.utf8)), expectedCode: "invalid_response")
        rejected("Error/success envelope contradiction", response: .init(bytes: Data(#"{"version":1,"ok":true,"result":{"result_json":"{}"},"error":{"code":"fixture_error","reload_required":false}}"#.utf8)), expectedCode: "invalid_response")
        rejected("Known Rust error forwarded", response: .init(bytes: Data(#"{"version":1,"ok":false,"error":{"code":"fixture_error","reload_required":true}}"#.utf8)), expectedCode: "fixture_error")
        rejected("Known Rust error with optional diagnostic", response: .init(bytes: Data(#"{"version":1,"ok":false,"error":{"code":"fixture_error","reload_required":true,"message":"Synthetic test failure"}}"#.utf8)), expectedCode: "fixture_error")
        rejected("Invalid UTF8 bytes", response: .init(bytes: Data([0xff, 0xfe])))
        rejected("Zero response handle", response: .init(bytes: Data(), zeroHandle: true), expectedCode: "unknown_outcome", copyExpected: false)
        rejected("Zero response length", response: .init(bytes: Data(), size: 0), expectedCode: "invalid_response", copyExpected: false)
        rejected("Oversized response length", response: .init(bytes: Data(), size: 2 * 1024 * 1024 + 1), expectedCode: "invalid_response", copyExpected: false)
        rejected("Oversized page response length", operation: "page", response: .init(bytes: Data(), size: 64 * 1024 * 1024 + 1), expectedCode: "invalid_response", copyExpected: false)
        rejected("Response copy failure", response: .init(bytes: Data("{}".utf8), copyCode: 3), expectedCode: "invalid_response")
        rejected("Status inner size limit", response: .init(bytes: try Fixture.envelope(String(repeating: " ", count: 1024 * 1024 + 1))), expectedCode: "invalid_response")
        rejected("Page inner size limit", operation: "page", response: .init(bytes: try Fixture.envelope(String(repeating: " ", count: 32 * 1024 * 1024 + 1))), expectedCode: "invalid_response")

        test("Failed initial status closes session and releases both responses") {
            let before = abi.counts()
            // A valid open creates a handle. The following default status has a
            // different source, so init must close the handle before throwing.
            let openReply = try JSONSerialization.data(withJSONObject: ["version": 1, "ok": true,
                "result": ["session": Fixture.session, "result_json": try Fixture.json(Fixture.status(0))]])
            abi.queue("messaging_native_history_open", .init(bytes: openReply))
            // A foreign source makes the normal default status invalid while
            // still giving init a real session handle to clean up.
            var caught = false
            do {
                _ = try NexusLiveHistoryTransport(path: "/unused/mock-history.sqlite", accountID: "mock", actorID: "mock",
                    sourceID: "foreign-source", sourceEpoch: Fixture.epoch, tables: Fixture.tables, acknowledged: nil)
            } catch { caught = true }
            try check(caught && abi.counts().closed == before.closed + 1, "Failed init leaked the opened session")
        }
        test("Explicit close is idempotent; closed methods never cross ABI") {
            let transport = try open()
            let before = abi.counts()
            transport.close(); transport.close()
            try check(abi.counts().closed == before.closed + 1, "Session closed twice")
            let closedCount = abi.counts().calls
            var caught = false
            do { _ = try transport.status() }
            catch let error as NexusLiveHistoryTransportError { caught = error.code == "session_closed" }
            try check(caught && abi.counts().calls == closedCount, "Closed session reached the C ABI")
        }
        test("Deinit closes its session once") {
            let before = abi.counts()
            do { let transport = try open(); _ = try transport.status() }
            try check(abi.counts().closed == before.closed + 1, "Deinit did not release session")
        }
        test("Failed close response is released and never reuses the session") {
            let transport = try open()
            let before = abi.counts()
            abi.queue("messaging_native_history_close", .init(bytes: Data("{".utf8)))
            transport.close(); transport.close()
            try check(abi.counts().closed == before.closed + 1, "Failed close was retried implicitly")
            try abi.verify()
        }
        test("Invalid local arguments never call C ABI") {
            let transport = try open(); defer { transport.close() }
            let before = abi.counts().calls
            var rejectedCount = 0
            for limit in [0, 513] {
                do { _ = try transport.page(expected: Fixture.typedCursor(), limit: limit) }
                catch { rejectedCount += 1 }
            }
            do { _ = try transport.apply(chunkJSON: Data([0xff])) } catch { rejectedCount += 1 }
            do { _ = try transport.apply(chunkJSON: Data(repeating: 32, count: 32 * 1024 * 1024 + 1)) } catch { rejectedCount += 1 }
            try check(rejectedCount == 4 && abi.counts().calls == before, "Invalid request crossed ABI")
        }
        // P10 pinned read hydration must reject false cursors, missing fields,
        // encoded-key ordering and stale tokens before a native cache sees data.
        let readID: UInt64 = 9_007_199_254_740_993
        func readLease() -> [String: Any] {
            ["readID": readID, "cursor": Fixture.cursor(), "draftCursor": Fixture.draft,
             "tables": [["table": "t11", "keyPolicy": "blob-v1"], ["table": "t4", "keyPolicy": "blob-v1"], ["table": "t7", "keyPolicy": "blob-v1"]],
             "storage": "rust", "networkAuthorized": false]
        }
        func readPage() -> [String: Any] {
            // AA== sorts before /w== as bytes, in the opposite Base64 order.
            ["readID": readID, "cursor": Fixture.cursor(), "table": "t7", "includesValues": true,
             "records": [["keyBase64": "AA==", "payloadBase64": ""], ["keyBase64": "/w==", "payloadBase64": "AAE="]],
             "nextBase64": NSNull()]
        }
        func beginRead(_ transport: NexusLiveHistoryTransport) throws {
            abi.queue("messaging_native_history_read_begin", .init(bytes: try Fixture.reply(readLease())))
            _ = try transport.beginReadJSON(expectedCursorJSON: Data(Fixture.json(Fixture.cursor()).utf8),
                                           expectedDraftJSON: Data(Fixture.json(Fixture.draft).utf8))
        }
        func badRead(_ label: String, begin: Bool, _ mutation: (inout [String: Any]) -> Void) throws {
            var object = begin ? readLease() : readPage(); mutation(&object)
            test(label) {
                let transport = try open(); defer { transport.close() }
                if !begin { try beginRead(transport) }
                abi.queue(begin ? "messaging_native_history_read_begin" : "messaging_native_history_read_query",
                          .init(bytes: try Fixture.reply(object)))
                var rejected = false
                do {
                    if begin {
                        _ = try transport.beginReadJSON(expectedCursorJSON: Data(Fixture.json(Fixture.cursor()).utf8),
                                                        expectedDraftJSON: Data(Fixture.json(Fixture.draft).utf8))
                    } else { _ = try transport.queryReadJSON(readID: String(readID), table: "t7", afterBase64: nil) }
                } catch { rejected = true }
                try check(rejected, "Invalid read result escaped into history")
            }
        }
        test("Pinned read round trip, wide token, decoded byte order and explicit nulls") {
            let transport = try open(); defer { transport.close() }
            try beginRead(transport)
            abi.queue("messaging_native_history_read_query", .init(bytes: try Fixture.reply(readPage())))
            _ = try transport.queryReadJSON(readID: String(readID), table: "t7", afterBase64: nil)
            let command = abi.lastCommand()
            try check(command["read_id"] as? UInt64 == readID, "Read token lost precision")
            try check(command["lower"] is NSNull && command["upper"] is NSNull && command["after_base64"] is NSNull,
                      "Pinned scan omitted null bounds")
            try check(command["include_plain_messages"] as? Bool == true, "t7 hydration omitted the plain message projection")
            try check(command["include_values"] as? Bool == true && command["direction"] as? String == "ascending", "Wrong read policy")
            abi.queue("messaging_native_history_read_end", .init(bytes: try Fixture.reply(["readID": readID, "ended": true])))
            try transport.endRead(readID: String(readID))
            let before = abi.counts().calls
            var rejected = false
            do { _ = try transport.queryReadJSON(readID: String(readID), table: "t7", afterBase64: nil) }
            catch { rejected = true }
            try check(rejected && before == abi.counts().calls, "Ended read token crossed ABI")
        }
        for field in ["readID", "cursor", "draftCursor", "tables", "storage", "networkAuthorized"] {
            try badRead("Read lease missing \(field)", begin: true) { $0.removeValue(forKey: field) }
        }
        for field in ["readID", "cursor", "table", "records", "nextBase64", "includesValues"] {
            try badRead("Read page missing \(field)", begin: false) { $0.removeValue(forKey: field) }
        }
        try badRead("Read zero token", begin: true) { $0["readID"] = 0 }
        try badRead("Read foreign cursor", begin: true) { $0["cursor"] = Fixture.cursor(1) }
        try badRead("Read wrong draft", begin: true) { $0["draftCursor"] = NSNull() }
        try badRead("Read extra policy", begin: true) { $0["tables"] = [["table": "t7", "keyPolicy": "blob-v1"]] }
        try badRead("Read native storage", begin: true) { $0["storage"] = "native" }
        try badRead("Read network authority", begin: true) { $0["networkAuthorized"] = true }
        try badRead("Read stale token", begin: false) { $0["readID"] = readID - 1 }
        try badRead("Read old cursor", begin: false) { $0["cursor"] = Fixture.cursor(1) }
        try badRead("Read foreign table", begin: false) { $0["table"] = "t4" }
        try badRead("Read key-only instead of payload", begin: false) { $0["includesValues"] = false }
        try badRead("Read payload null", begin: false) { $0["records"] = [["keyBase64": "AA==", "payloadBase64": NSNull()]] }
        try badRead("Read encoded sorting instead of byte order", begin: false) {
            $0["records"] = [["keyBase64": "/w==", "payloadBase64": ""], ["keyBase64": "AA==", "payloadBase64": ""]]
        }
        try badRead("Read duplicate byte key", begin: false) {
            $0["records"] = [["keyBase64": "AA==", "payloadBase64": ""], ["keyBase64": "AA==", "payloadBase64": ""]]
        }
        try badRead("Read noncanonical bytes", begin: false) { $0["records"] = [["keyBase64": "AB==", "payloadBase64": ""]] }
        try badRead("Read false continuation", begin: false) { $0["nextBase64"] = "AA==" }
        try badRead("Read empty page continues", begin: false) { $0["records"] = []; $0["nextBase64"] = "AA==" }
        try badRead("Read extra field", begin: false) { $0["nativeFallback"] = true }
        test("Duplicate keys in read result cannot collapse") {
            let transport = try open(); defer { transport.close() }
            try beginRead(transport)
            let raw = try Fixture.json(readPage())
            let duplicate = "{\"table\":\"t7\"," + raw.dropFirst()
            abi.queue("messaging_native_history_read_query", .init(bytes: try Fixture.envelope(duplicate)))
            var rejected = false
            do { _ = try transport.queryReadJSON(readID: String(readID), table: "t7", afterBase64: nil) }
            catch { rejected = true }
            try check(rejected, "Duplicate read keys accepted")
        }
        func outboxRun(_ acknowledged: Data? = nil, failBeforeCommit: Bool = false) throws -> Data {
            let transport = NexusLiveOutboxTransport(path: "/unused/outbox.sqlite", accountID: "mock-account", actorID: "mock-actor",
                sourceID: Fixture.source, sourceEpoch: Fixture.epoch)
            defer { transport.close() }
            return try transport.synchronize(historySession: Fixture.session,
                expectedCursorJSON: Data(Fixture.json(Fixture.cursor()).utf8), expectedDraftJSON: Data(Fixture.json(Fixture.draft).utf8),
                acknowledgedJSON: acknowledged, failBeforeCommit: failBeforeCommit)
        }
        test("NXO exact source, Base64 pagination order, immutable intake and reopen marker") {
            let data = try outboxRun()
            let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            try check((object["queueKeys"] as? [String])?.count == 2, "NXO queue truncated")
            let marker = try JSONSerialization.data(withJSONObject: object["receipt"]!)
            _ = try outboxRun(marker)
            let duplicate = Data(("{\"sequence\":1," + String(decoding: marker, as: UTF8.self).dropFirst()).utf8)
            var rejected = false
            do { _ = try outboxRun(duplicate) } catch { rejected = true }
            try check(rejected, "Duplicate acknowledgement keys accepted")
        }
        for fault in ["foreign_pending", "network", "extra_status", "missing_pending", "binary_order", "duplicates", "key_size", "continuation", "count", "state", "malformed_open", "extra_session"] {
            test("NXO rejects \(fault)") {
                abi.setOutboxFault(fault); defer { abi.setOutboxFault(nil) }
                var rejected = false
                do { _ = try outboxRun() } catch { rejected = true }
                try check(rejected, "Invalid NXO snapshot accepted: \(fault)")
            }
        }
        test("NXO failure before commit preserves prepared command without queue publication") {
            var rejected = false
            do { _ = try outboxRun(failBeforeCommit: true) } catch { rejected = true }
            try check(rejected, "Before-commit failure published queue")
        }
        func dispatchRun(_ reply: [String: Any]? = nil, raw: String? = nil) throws -> (Data, [String: Any]) {
            let transport = NexusLiveOutboxTransport(path: "/unused/outbox.sqlite", accountID: "mock-account", actorID: "mock-actor",
                sourceID: Fixture.source, sourceEpoch: Fixture.epoch)
            defer { transport.close() }
            let snapshot = try transport.synchronize(historySession: Fixture.session,
                expectedCursorJSON: Data(Fixture.json(Fixture.cursor()).utf8), expectedDraftJSON: Data(Fixture.json(Fixture.draft).utf8),
                acknowledgedJSON: nil, failBeforeCommit: false)
            let object = try JSONSerialization.jsonObject(with: snapshot) as! [String: Any]
            let receipt = try JSONSerialization.data(withJSONObject: object["receipt"]!)
            let native: [String: String] = ["queueKeyBase64": Data(repeating: 255, count: 16).base64EncodedString(), "queuePayloadBase64": "",
                "indexKeyBase64": "AQ==", "indexPayloadBase64": "Ag==", "historyKeyBase64": "Aw==", "historyPayloadBase64": "BA=="]
            if let raw { abi.queue("messaging_native_outbox_dispatch_admit", .init(bytes: try Fixture.envelope(raw))) }
            else if let reply { abi.queue("messaging_native_outbox_dispatch_admit", .init(bytes: try Fixture.reply(reply))) }
            let data = try transport.admitDispatch(expectedReceiptJSON: receipt, nativeJSON: JSONSerialization.data(withJSONObject: native))
            return (data, abi.lastCommand())
        }
        test("NXO initial dispatch binds exact receipt, native bytes and one-use attempt") {
            let (data, command) = try dispatchRun()
            let reply = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            try check(reply["dispatchAuthorized"] as? Bool == true && reply["networkAuthorized"] as? Bool == false, "Dispatch fabricated network permission")
            try check(command["op"] as? String == "messaging_native_outbox_dispatch_admit", "Wrong production operation")
            let body = try JSONSerialization.jsonObject(with: Data((command["command_json"] as! String).utf8)) as! [String: Any]
            try check(Set(body.keys) == Set(["operationID", "candidateID", "ownerGeneration", "expectedRevision", "expectedCursor", "native"]), "Grant request fields changed")
            try check(body["ownerGeneration"] as? Int == 1 && body["expectedRevision"] as? Int == 1 && body["candidateID"] as? String == Fixture.hash, "Grant request lost owner/revision/candidate fence")
            try check(UUID(uuidString: body["operationID"] as! String) != nil, "Missing immutable operation identifier")
            let native = body["native"] as! [String: String]
            try check(native["historyPayloadBase64"] == "BA==" && native["queuePayloadBase64"] == "" && native.count == 6, "Exact source proof lost bytes")
        }
        for fault in ["network", "authority", "executor", "candidate", "owner", "replay", "attempt", "attempt_owner", "generation", "token", "reason", "extra", "missing"] {
            test("NXO initial dispatch rejects \(fault)") {
                var reply = Fixture.dispatchReply()
                switch fault {
                case "network": reply["networkAuthorized"] = true
                case "authority": reply["authority"] = "native"
                case "executor": reply["executor"] = "network"
                case "candidate": reply["candidateID"] = String(repeating: "e", count: 64)
                case "owner": reply["ownerGeneration"] = 2
                case "replay": reply["replayed"] = true
                case "attempt": reply["attempt"] = NSNull()
                case "attempt_owner": reply["attempt"] = ["ownerGeneration": 2, "generation": 1, "token": String(repeating: "b", count: 64)]
                case "generation": reply["attempt"] = ["ownerGeneration": 1, "generation": 0, "token": String(repeating: "b", count: 64)]
                case "token": reply["attempt"] = ["ownerGeneration": 1, "generation": 1, "token": "bad"]
                case "reason": reply["reason"] = "not_queued"
                case "extra": reply["accepted"] = true
                case "missing": reply.removeValue(forKey: "attempt")
                default: break
                }
                var rejected = false
                do { _ = try dispatchRun(reply) } catch { rejected = true }
                try check(rejected, "Unsafe initial dispatch reply accepted: \(fault)")
            }
        }
        for reason in ["already_admitted", "previously_admitted", "not_queued"] {
            test("NXO \(reason) does not authorize executor") {
                var reply = Fixture.dispatchReply(); reply["dispatchAuthorized"] = false; reply["reason"] = reason
                reply["replayed"] = reason == "already_admitted"
                reply["attempt"] = NSNull()
                let (data, _) = try dispatchRun(reply)
                let result = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                try check(result["dispatchAuthorized"] as? Bool == false, "Denied dispatch became authorized")
            }
        }
        test("NXO duplicate dispatch keys cannot collapse") {
            let raw = try Fixture.json(Fixture.dispatchReply())
            let duplicate = "{\"dispatchAuthorized\":false," + raw.dropFirst()
            var rejected = false
            do { _ = try dispatchRun(raw: duplicate) } catch { rejected = true }
            try check(rejected, "Duplicate dispatch response collapsed")
        }
        try abi.verify()
        if !failures.isEmpty {
            throw HistoryTransportCheckFailure(description: "\(failures.count)/\(count) transport cases failed:\n" + failures.joined(separator: "\n"))
        }
        let stats = abi.counts()
        print("PASS: \(count) exact production history transport cases; strict JSON/cursors/ACKs/pages/limits, \(stats.released) C responses released, session cleanup")
    }
}
