import Foundation
import CryptoKit

private struct Failure: Error, CustomStringConvertible { let description: String }
private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(description: message) }
}
private func rejected(_ codes: Set<String>, _ operation: @Sendable () async throws -> Void) async throws {
    do { try await operation(); throw Failure(description: "Expected rejection") }
    catch let error as MessagingStoreBridgeError { try require(codes.contains(error.code), "Unexpected bridge error: \(error.code)") }
}

/// Qualification comparator only: preserve number tokens instead of passing
/// unknown metadata through NSNumber/Double. Object key order is insignificant.
private indirect enum JSON: Equatable, Sendable {
    // Swift String equality normalizes canonically equivalent Unicode; JSON
    // object keys and opaque strings must instead remain byte-exact UTF-8.
    case object([Data: JSON]), array([JSON]), string(String), token(String)
    subscript(_ key: String) -> JSON {
        guard case let .object(value) = self else { return .token("null") }
        return value[Data(key.utf8)] ?? .token("null")
    }
    var text: String? { if case let .string(value) = self { return value }; return nil }
    var items: [JSON] { if case let .array(values) = self { return values }; return [] }
    var isNull: Bool { self == .token("null") }
    var canonical: String {
        switch self {
        case let .object(value): return "{" + value.keys.sorted { $0.lexicographicallyPrecedes($1) }.map { quote(String(decoding: $0, as: UTF8.self)) + ":" + value[$0]!.canonical }.joined(separator: ",") + "}"
        case let .array(value): return "[" + value.map(\.canonical).joined(separator: ",") + "]"
        case let .string(value): return quote(value)
        case let .token(value): return value
        }
    }
    static func == (lhs: JSON, rhs: JSON) -> Bool {
        lhs.canonical.utf8.elementsEqual(rhs.canonical.utf8)
    }
    private func quote(_ value: String) -> String { String(decoding: try! JSONEncoder().encode(value), as: UTF8.self) }
    static func parse(_ value: String) throws -> JSON {
        var parser = JSONParser(bytes: Array(value.utf8))
        let value = try parser.value(depth: 0)
        parser.whitespace()
        try require(parser.offset == parser.bytes.count, "Trailing JSON")
        return value
    }
}
private struct JSONParser {
    let bytes: [UInt8]
    var offset = 0
    mutating func whitespace() { while offset < bytes.count && [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 } }
    mutating func value(depth: Int) throws -> JSON {
        whitespace()
        try require(depth < 128 && offset < bytes.count, "Invalid JSON depth/end")
        switch bytes[offset] {
        case 123:
            offset += 1; whitespace()
            var object: [Data: JSON] = [:]
            if take(125) { return .object(object) }
            while true {
                whitespace()
                let key = Data(try string().utf8)
                whitespace(); try require(take(58), "Missing colon")
                try require(object[key] == nil, "Duplicate JSON key")
                object[key] = try value(depth: depth + 1)
                whitespace()
                if take(125) { return .object(object) }
                try require(take(44), "Missing object comma")
            }
        case 91:
            offset += 1; whitespace()
            var array: [JSON] = []
            if take(93) { return .array(array) }
            while true {
                array.append(try value(depth: depth + 1)); whitespace()
                if take(93) { return .array(array) }
                try require(take(44), "Missing array comma")
            }
        case 34: return .string(try string())
        default:
            let start = offset
            while offset < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[offset]) { offset += 1 }
            let token = String(decoding: bytes[start..<offset], as: UTF8.self)
            try require(token == "null" || token == "true" || token == "false" ||
                token.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil, "Invalid JSON token")
            return .token(token)
        }
    }
    mutating func take(_ byte: UInt8) -> Bool {
        if offset < bytes.count && bytes[offset] == byte { offset += 1; return true }; return false
    }
    mutating func string() throws -> String {
        let start = offset
        try require(take(34), "Expected string")
        while offset < bytes.count {
            let byte = bytes[offset]; offset += 1
            if byte == 34 { return try JSONDecoder().decode(String.self, from: Data(bytes[start..<offset])) }
            if byte == 92 { try require(offset < bytes.count, "Truncated escape"); offset += 1 }
        }
        throw Failure(description: "Truncated JSON string")
    }
}
private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
private func digestFile(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while let data = try handle.read(upToCount: 65_536), !data.isEmpty { hash.update(data: data) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}
private func lines(_ url: URL, _ consume: (JSON) throws -> Void) throws {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var buffer = Data()
    while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer[..<end]
            try require(line.count <= 8 * 1024 * 1024, "Export record too large")
            try consume(JSON.parse(String(decoding: line, as: UTF8.self)))
            buffer.removeSubrange(...end)
        }
        try require(buffer.count <= 8 * 1024 * 1024, "Export record too large")
    }
    if !buffer.isEmpty { try consume(JSON.parse(String(decoding: buffer, as: UTF8.self))) }
}
private func decode<T: Decodable>(_ type: T.Type, _ json: JSON) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.canonical.utf8))
}

@main struct MessagingStoreParity {
    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.count == 5 && arguments[1] == "--import-native" {
            try await verifyImport(source: URL(fileURLWithPath: arguments[2]), database: arguments[3], report: URL(fileURLWithPath: arguments[4]))
            print("PASS native export imported, lossless queries and reopen; native writer unchanged")
            return
        }
        try require(arguments.count == 1, "Usage: --import-native <exportPath> <dbPath> <reportPath>")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-messaging-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("native-export")
        try syntheticExport(source)
        try await verifyImport(source: source, database: root.appendingPathComponent("import.sqlite").path, report: root.appendingPathComponent("report.json"))
        print("PASS isolated native-shaped import, full JSON/number parity, immutable source, parent/thread pages and reopen")
        try await transactions(root: root)
        print("MessagingStoreParity: 3 scenario groups passed; native UI/writer/transport remain unchanged")
    }

    private static func verifyImport(source: URL, database: String, report: URL) async throws {
        let manifestData = try Data(contentsOf: source.appendingPathComponent("export.json"))
        try require(manifestData.count <= 8 * 1024 * 1024, "Manifest too large")
        let manifest = try JSON.parse(String(decoding: manifestData, as: UTF8.self))
        let context = try decode(MessagingStoreContext.self, manifest["context"])
        let files = manifest["files"].items
        var hashes: [String: String] = [:]
        for file in files {
            guard let path = file["path"].text else { throw Failure(description: "Missing stream path") }
            try require(!path.hasPrefix("/") && !path.split(separator: "/").contains(".."), "Unsafe stream path")
            hashes[path] = try digestFile(source.appendingPathComponent(path))
            try require(hashes[path] == file["sha256"].text, "Source SHA mismatch")
        }
        var expectedMessages: [String: String] = [:]
        var scopes: [String: MessagingStoreScope] = [:]
        var expectedByScope: [String: Set<String>] = [:]
        var expectedDrafts: [(MessagingStoreDraftScope, String)] = []
        var expectedPending: [String: String] = [:]
        for file in files {
            guard let path = file["path"].text else { throw Failure(description: "Missing path") }
            switch file["kind"].text {
            case "messages":
                try lines(source.appendingPathComponent(path)) { value in
                    guard let key = value["messageKey"].text else { throw Failure(description: "Missing message key") }
                    try require(expectedMessages[key] == nil, "Duplicate export message key")
                    expectedMessages[key] = digest(Data(value.canonical.utf8))
                    let scope = try decode(MessagingStoreScope.self, value)
                    let parent = MessagingStoreScope(accountID: scope.accountID, actorID: scope.actorID, chatID: scope.chatID, threadID: nil, lane: scope.lane)
                    for item in scope.threadID == nil ? [parent] : [parent, scope] {
                        let encoded = try MessagingStoreBridge.encoded(item)
                        scopes[encoded] = item
                        expectedByScope[encoded, default: []].insert(key)
                    }
                }
            case "drafts":
                try lines(source.appendingPathComponent(path)) { value in
                    expectedDrafts.append((try decode(MessagingStoreDraftScope.self, value["scope"]), digest(Data(value["document"].canonical.utf8))))
                }
            case "pending":
                try lines(source.appendingPathComponent(path)) { value in
                    guard let key = value["messageKey"].text else { throw Failure(description: "Missing pending key") }
                    try require(expectedPending[key] == nil, "Duplicate pending export")
                    expectedPending[key] = digest(Data(value.canonical.utf8))
                }
            default: break
            }
        }
        let bridge = try MessagingStoreBridge.open(path: database, context: context)
        let imported = try JSON.parse(await bridge.importPackage(path: source.path))
        try require(imported["qualificationOnly"] == .token("true") && imported["activeWriterChanged"] == .token("false"), "Import activated native writer")
        try await bridge.close()
        let reopened = try MessagingStoreBridge.open(path: database, context: context)
        let replay = try JSON.parse(await reopened.importPackage(path: source.path))
        try require(replay["snapshotID"] == imported["snapshotID"], "Import replay identity changed")
        var queriedScopes = 0
        for (key, scope) in scopes {
            var cursor: String?
            var seen = Set<String>()
            repeat {
                let page = try JSON.parse(await reopened.history(scope: scope, afterJSON: cursor, limit: 3))
                for message in page["messages"].items {
                    guard let id = message["messageKey"].text else { throw Failure(description: "Missing imported message key") }
                    try require(seen.insert(id).inserted, "Repeated keyset message")
                    try require(expectedMessages[id] == digest(Data(message.canonical.utf8)), "Imported message fields differ")
                }
                cursor = page["nextCursor"].isNull ? nil : page["nextCursor"].canonical
            } while cursor != nil
            try require(seen == expectedByScope[key], "History/thread membership differs")
            queriedScopes += 1
        }
        for (scope, expected) in expectedDrafts {
            let value = try JSON.parse(await reopened.draft(scope: scope, commandJSON: #"{"op":"read"}"#))
            try require(expected == digest(Data(value["draft"].canonical.utf8)), "Imported draft lost fields")
        }
        var pendingKeys = Set<String>()
        var pendingCursor: String?
        repeat {
            let page = try JSON.parse(await reopened.outboxPage(afterJSON: pendingCursor, limit: 3))
            for record in page["records"].items {
                guard let key = record["messageKey"].text else { throw Failure(description: "Missing outbox key") }
                try require(pendingKeys.insert(key).inserted, "Repeated pending key")
                try require(record["state"].text == "awaiting_reconciliation", "Imported send was retried or acknowledged")
                try require(expectedPending[key] == digest(Data(record["source"].canonical.utf8)), "Pending source evidence lost")
            }
            pendingCursor = page["nextCursor"].isNull ? nil : page["nextCursor"].canonical
        } while pendingCursor != nil
        try require(pendingKeys == Set(expectedPending.keys), "Missing imported pending sends")
        try await reopened.reload()
        try await reopened.close()
        for (path, hash) in hashes { try require(try digestFile(source.appendingPathComponent(path)) == hash, "Import modified source") }
        try require(try Data(contentsOf: source.appendingPathComponent("export.json")) == manifestData, "Import changed manifest")
        let result: [String: Any] = ["passed": true, "manifestSHA256": digest(manifestData), "messages": expectedMessages.count,
            "drafts": expectedDrafts.count, "pending": expectedPending.count, "historyScopes": queriedScopes,
            "fullJSONFieldComparison": true, "sourceFilesUnchanged": true, "reopened": true,
            "nativeWriterChanged": false, "networkAuthorized": false]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: report, options: .atomic)
    }

    private static func syntheticExport(_ source: URL) throws {
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        let huge = String(repeating: "9", count: 400)
        let scope = #""accountID":"qualification","actorID":"self","chatID":"chat:1","lane":"regular""#
        let messages = (0..<5).map { id in
            #"{\#(scope),"threadID":\#(id < 2 ? "null" : "\"topic:7\""),"messageKey":"native:\#(id)","order":{"timestamp":1700000000000,"namespace":0,"id":\#(id)},"content":{"text":"native 😀"},"source":{"rawRow":{"keyBase64":"AAEC","valueBase64":"AwQF"},"attributes":[{"type":"future","rawBase64":"BgcI"}]},"future":{"huge":\#(huge),"exact":0.123456789012345678901234567890,"é":"composed","e\u0301":"decomposed"}}"#
        }.joined(separator: "\n") + "\n"
        let draft = #"{"scope":{"accountID":"qualification","actorID":"self","chatID":"chat:1"},"document":{"id":"61000000-0000-4000-8000-000000000001","text":"draft 😀","nativeProjection":{"composeInputState":{"content":{"blocks":[{"kind":"table","rows":[]}]}}},"future":\#(huge)},"rawSource":{"keyBase64":"AQ==","valueBase64":"Ag=="}}"# + "\n"
        let streams: [(String, String, String)] = [
            ("messages", "messages.ndjson", messages), ("drafts", "drafts.ndjson", draft),
            ("pending", "pending.ndjson", #"{"messageKey":"native:4","sourceUnsent":true,"acknowledged":true,"raw":"AAEC"}"# + "\n"),
            ("rawTables", "raw.ndjson", #"{"table":"messages","keyBase64":"AA==","valueBase64":"AQ=="}"# + "\n"),
            ("resources", "resources.ndjson", #"{"id":"resource/1","relativePath":"resource.bin","status":"available"}"# + "\n")]
        var entries: [[String: Any]] = []
        for (kind, path, raw) in streams {
            let bytes = Data(raw.utf8)
            try bytes.write(to: source.appendingPathComponent(path))
            entries.append(["kind":kind,"path":path,"bytes":bytes.count,"records":raw.filter { $0 == "\n" }.count,"sha256":digest(bytes)])
        }
        let resource = Data([0, 1, 255, 42])
        try resource.write(to: source.appendingPathComponent("resource.bin"))
        entries.append(["kind":"media","path":"resource.bin","bytes":resource.count,"sha256":digest(resource)])
        let manifest: [String: Any] = ["format":"nexus.messaging.export","version":1,
            "context":["accountID":"qualification","actorID":"self"],"capturedAtMilliseconds":1700000000000 as Int64,"files":entries]
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]).write(to: source.appendingPathComponent("export.json"))
    }

    private static func lostReceiptChecks(_ store: MessagingStoreBridge, scope: MessagingStoreScope,
                                          database: String, operationID: String) async throws {
        let original = try Data(contentsOf: URL(fileURLWithPath: database))
        let messageID = "33000000-0000-4000-8000-000000000004"
        func body(_ status: String, terminal: Bool, refetch: Bool, refs: [String:String] = [:],
                  operation: String? = nil, nonacceptance: Bool = false) throws -> Data {
            let json: [String: Any] = ["schema_version": 2, "operation_id": operation ?? operationID, "status": status,
                "reason": status == "unknown" ? "receipt_unavailable" : "retained_receipt",
                "authoritative_nonacceptance": nonacceptance, "terminal_receipt_found": terminal,
                "refetch_required": refetch, "references": refs]
            return try JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
        }
        let accepted = try body("accepted", terminal: true, refetch: true, refs: ["message_id":messageID])
        let cases: [(UInt16, Data, MessagingReceiptDecision)] = try [
            (200, accepted, .refetchMessage(id: messageID, expectedChatID: scope.chatID)),
            (404, accepted, .awaitReconciliation),
            (200, body("unknown", terminal:false, refetch:true), .awaitReconciliation),
            (200, body("pending", terminal:false, refetch:true), .awaitReconciliation),
            (200, body("rejected", terminal:true, refetch:false), .rejectedForOperation),
            (200, body("accepted", terminal:true, refetch:true, refs:["unknown_ref":messageID]), .awaitReconciliation),
            (200, body("accepted", terminal:true, refetch:true, refs:["message_id":messageID, "chat_id":messageID]), .awaitReconciliation),
            (200, body("accepted", terminal:true, refetch:true, refs:["call_id":messageID]), .awaitReconciliation),
            (200, body("accepted", terminal:true, refetch:true, refs:["message_id":messageID], operation:"another"), .awaitReconciliation),
            (200, body("rejected", terminal:false, refetch:true, nonacceptance:true), .awaitReconciliation),
            (200, Data([255]), .awaitReconciliation)
        ]
        for (code, data, expected) in cases {
            let report = try await store.readOperationStatus(scope:scope, messageKey:"local/1", operationID:operationID,
                requestAccountID:scope.accountID, statusCode:code, body:data)
            try require(report == expected, "Wrong operation lookup decision")
        }
        try await rejected(["permission_denied"]) {
            _ = try await store.readOperationStatus(scope:scope, messageKey:"local/1", operationID:operationID,
                requestAccountID:"another-account", statusCode:200, body:accepted)
        }
        try await rejected(["stale_attempt"]) {
            _ = try await store.readOperationStatus(scope:scope, messageKey:"local/1", operationID:"client/1",
                requestAccountID:scope.accountID, statusCode:200, body:accepted)
        }
        let otherChat = MessagingStoreScope(accountID: scope.accountID, actorID: scope.actorID,
            chatID: messageID, threadID: scope.threadID, lane: scope.lane)
        try await rejected(["permission_denied"]) {
            _ = try await store.readOperationStatus(scope: otherChat, messageKey: "local/1", operationID: operationID,
                requestAccountID: scope.accountID, statusCode: 200, body: accepted)
        }
        try await rejected(["conflict"]) {
            _ = try await store.beginLedgerAttempt(scope: scope, messageKey: "another-message", operationID: operationID,
                expectedRevision: 0, token: "another-token", atMilliseconds: 3)
        }
        try require(try Data(contentsOf: URL(fileURLWithPath:database)) == original, "Read-only receipts mutated the outbox")
        print("PASS account and operation-bound v2 lost-ACK reads, canonical refetch, terminal rejection and unchanged SQLite")
    }

    private static func transactions(root: URL) async throws {
        let context = MessagingStoreContext(accountID: "qualified-Ж", actorID: "self-😀")
        let scope = MessagingStoreScope(accountID: context.accountID, actorID: context.actorID, chatID: "11000000-0000-4000-8000-000000000002", threadID: nil, lane: "regular")
        let path = root.appendingPathComponent("atomic.sqlite").path
        let id = "62000000-0000-4000-8000-000000000001"
        let huge = String(repeating: "9", count: 400)
        let document = #"{"id":"\#(id)","text":"A😀B","entities":[{"type":"bold","offset":1,"length":2}],"composeInputState":{"content":{"blocks":[{"kind":"table","rows":[]}]}},"future":\#(huge)}"#
        let save = #"{"op":"save","operationID":"save/1","expectedRevision":0,"atMilliseconds":1,"document":\#(document)}"#
        let message = #"{"accountID":"qualified-Ж","actorID":"self-😀","chatID":"\#(scope.chatID)","lane":"regular","messageKey":"local/1","clientID":"client/1","order":{"timestamp":2,"namespace":-1,"id":1},"content":{"text":"A😀B","entities":[{"type":"bold","offset":1,"length":2}]},"media":[{"type":"future","rawBase64":"AAEC"}],"source":{"richDraft":\#(document)},"future":{"huge":\#(huge),"exact":1.230000000000000000001}}"#
        let bridge = try MessagingStoreBridge.open(path: path, context: context)
        let saved = try await bridge.draft(scope: scope.draft, commandJSON: save)
        try require(saved.contains(huge), "Draft number narrowed")
        try await rejected(["invalid_input", "invalid_document"]) {
            _ = try await bridge.draft(scope: scope.draft, commandJSON: #"{"op":"read","op":"consume"}"#)
        }
        let badMessage = message.replacingOccurrences(of: "client/1", with: "client/2").replacingOccurrences(of: "\"length\":2", with: "\"length\":1")
        try await rejected(["invalid_input"]) {
            _ = try await bridge.enqueue(scope: scope, operationID: "enqueue/bad", expectedDraftRevision: 1, draftID: id, atMilliseconds: 2, messagesJSON: "[\(message),\(badMessage)]")
        }
        let stillSaved = try await bridge.draft(scope: scope.draft, commandJSON: #"{"op":"read"}"#)
        try require(try JSON.parse(stillSaved) == JSON.parse(saved), "Rejected enqueue consumed draft")
        let empty = try JSON.parse(await bridge.history(scope: scope))
        try require(empty["messages"].items.isEmpty, "Rejected enqueue partially inserted history")
        let duplicateClient = message.replacingOccurrences(of: "local/1", with: "local/2")
        try await rejected(["storage_error"]) {
            _ = try await bridge.enqueue(scope: scope, operationID: "enqueue/sql-failure", expectedDraftRevision: 1, draftID: id, atMilliseconds: 2, messagesJSON: "[\(message),\(duplicateClient)]")
        }
        try await bridge.reload()
        let rolledBack = try await bridge.draft(scope: scope.draft, commandJSON: #"{"op":"read"}"#)
        try require(try JSON.parse(rolledBack) == JSON.parse(saved), "SQL failure consumed the draft")
        try require(try JSON.parse(await bridge.history(scope: scope))["messages"].items.isEmpty, "SQL failure left a partial batch")
        let queued = try await bridge.enqueue(scope: scope, operationID: "enqueue/1", expectedDraftRevision: 1, draftID: id, atMilliseconds: 2, messagesJSON: "[\(message)]")
        let replay = try await bridge.enqueue(scope: scope, operationID: "enqueue/1", expectedDraftRevision: 1, draftID: id, atMilliseconds: 2, messagesJSON: "[\(message)]")
        try require(queued == replay, "Enqueue retry duplicated operation")
        let gate = AsyncStream<Void>.makeStream()
        let late = Task { for await _ in gate.stream { break }; return try await bridge.draft(scope: scope.draft, commandJSON: save.replacingOccurrences(of: "save/1", with: "save/late")) }
        gate.continuation.finish()
        try await rejected(["conflict", "stale_draft"]) { _ = try await late.value }
        let consumed = try JSON.parse(await bridge.draft(scope: scope.draft, commandJSON: #"{"op":"read"}"#))
        try require(consumed["draft"].isNull, "Late autosave revived consumed draft")
        let history = try JSON.parse(await bridge.history(scope: scope))
        try require(history["messages"].items == [JSON.parse(message)], "Enqueue narrowed rich message")
        print("PASS atomic rich draft enqueue, invalid-batch rollback, idempotency and late autosave fence")
        let operationID = " wire/Ж "
        _ = try await bridge.beginLedgerAttempt(scope: scope, messageKey: "local/1", operationID: operationID,
                                                expectedRevision: 0, token: "attempt/1", atMilliseconds: 3)
        try await bridge.close()
        let reopened = try MessagingStoreBridge.open(path: path, context: context)
        let resumed = try JSON.parse(await reopened.beginLedgerAttempt(scope: scope, messageKey: "local/1", operationID: operationID,
                                                                        expectedRevision: 0, token: "attempt/1", atMilliseconds: 3))
        try require(resumed["replayed"] == .token("true") && resumed["networkAuthorized"] == .token("false"), "Replay authorized sending")
        try require(resumed["currentOutbox"]["state"].text == "awaiting_reconciliation", "Restart retried unknown outcome")
        try await lostReceiptChecks(reopened, scope:scope, database:path, operationID:operationID)
        let uncertainRetry = #"{"op":"begin_attempt","expectedRevision":2,"atMilliseconds":4,"token":"attempt/2"}"#
        try await rejected(["invalid_transition"]) { _ = try await reopened.outboxExecute(scope: scope, messageKey: "local/1", operationID: "unsafe/retry", commandJSON: uncertainRetry) }
        let reconciliation = #"{"op":"reconcile","expectedRevision":2,"atMilliseconds":4,"generation":1,"token":"attempt/1","outcome":"not_accepted","evidence":{"lookup":"definitive absence"}}"#
        _ = try await reopened.outboxExecute(scope: scope, messageKey: "local/1", operationID: "reconcile/1", commandJSON: reconciliation)
        let second = uncertainRetry.replacingOccurrences(of: "\"expectedRevision\":2", with: "\"expectedRevision\":3")
        _ = try await reopened.outboxExecute(scope: scope, messageKey: "local/1", operationID: "start/2", commandJSON: second)
        try await rejected(["stale_attempt"]) {
            _ = try await reopened.readOperationStatus(scope:scope, messageKey:"local/1", operationID:operationID,
                requestAccountID:scope.accountID, statusCode:404, body:Data())
        }
        let stale = #"{"op":"accepted","expectedRevision":4,"atMilliseconds":5,"generation":1,"token":"attempt/1","serverID":"server/1","evidence":{"receipt":"ack/1"}}"#
        try await rejected(["stale_attempt"]) { _ = try await reopened.outboxExecute(scope: scope, messageKey: "local/1", operationID: "old/ack", commandJSON: stale) }
        let accepted = stale.replacingOccurrences(of: "\"generation\":1", with: "\"generation\":2").replacingOccurrences(of: "attempt/1", with: "attempt/2")
        let reply = try JSON.parse(await reopened.outboxExecute(scope: scope, messageKey: "local/1", operationID: "ack/2", commandJSON: accepted))
        try require(reply["outbox"]["state"].text == "accepted" && reply["networkAuthorized"] == .token("false"), "Acceptance result incorrect")
        let finalHistory = try JSON.parse(await reopened.history(scope: scope))
        let final = finalHistory["messages"].items[0]
        try require(final["messageKey"].text == "local/1" && final["clientID"].text == "client/1" && final["serverID"].text == "server/1", "Acceptance changed stable identity")
        try require(final["source"] == JSON.parse(message)["source"] && final["future"] == JSON.parse(message)["future"], "Acceptance dropped rich fields")
        try require(final["delivered"].isNull && final["read"].isNull, "Acceptance fabricated delivery")
        try await reopened.close()
        print("PASS restart uncertainty, non-sending replay, explicit reconciliation, stale-attempt rejection and acceptance identity")
    }
}
