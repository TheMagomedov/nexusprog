import Foundation
import CryptoKit

private struct ProducerCheckError: Error, CustomStringConvertible { let description: String }
private func expect(_ value: @autoclosure () -> Bool, _ message: String) throws {
    if !value() { throw ProducerCheckError(description: message) }
}
private enum ProducerFixture {
    static let digest = String(repeating: "a", count: 64)
    static var scope: [String: Any] { ["peerID": "17", "threadID": NSNull()] }
    static func json(_ value: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self) }
    static var status: [String: Any] { ["authority": "rust-live-command-owner", "networkAuthorized": false, "revision": 1, "sequence": 1, "pendingCount": 0, "preparationCount": 1] }
    static var member: [String: Any] { ["kind": "message", "text": "hello🙂", "destinationPeerID": "17", "destinationThreadID": NSNull(), "forwardSource": NSNull(), "groupKey": NSNull(),
        "entities": [["offset": 5, "length": 2, "kind": "bold", "data": NSNull()]], "reply": NSNull(), "storyReply": NSNull(),
        "options": ["silent": false, "scheduleTime": NSNull(), "sendAsPeerID": NSNull(), "effectID": NSNull(), "forwardHideNames": false, "forwardHideCaptions": false],
        "mediaReferences": [], "extensions": []] }
    static var request: [String: Any] { ["operationID": "send-1", "kind": "send", "scope": scope, "draft": NSNull(), "consumptionProjectionBase64": NSNull(),
        "preparationFingerprint": NSNull(), "payload": ["codec": "nexus.native.projection.v1", "bytesBase64": "AQ==", "messages": [member]], "targets": [], "media": []] }
    static var command: [String: Any] {
        var v = request; v.removeValue(forKey: "media")
        v.merge(["sequence": 1, "fingerprint": digest, "clientIDs": [digest], "randomIDs": ["17"], "groupIDs": [:], "leases": [],
            "resendProvenance": NSNull(), "projectionState": "pending", "receipt": NSNull(), "cancelled": false, "cancelledClientIDs": [], "replayed": false, "networkAuthorized": false]) { _, n in n }
        return v
    }
    static var prepare: [String: Any] { ["operationID": "prepare-1", "scope": scope, "draft": NSNull(), "consumptionProjectionBase64": NSNull(),
        "inputFingerprint": digest, "codec": "nexus.native.enqueue.prepare.v1", "payloadBase64": "AQ==", "media": []] }
    static var preparation: [String: Any] {
        var v = prepare; v.removeValue(forKey: "media"); v["fingerprint"] = digest; v["leases"] = []; v["admitted"] = false; return v
    }
    static var emptyDraft: [String: Any] { ["revision": 0, "head": NSNull(), "snapshotBase64": NSNull(), "consumed": false, "consumedBy": NSNull(), "consumptionProjectionBase64": NSNull()] }
    static var fields: [String: Any] { ["require_existing": false, "anchor": ["revision": 0, "sequence": 0, "preparationCount": 0]] }
}
private final class ProducerABI: @unchecked Sendable {
    static let shared = ProducerABI()
    private let lock = NSLock()
    private var next: (String, Data)?
    private var responses: [UInt64: Data] = [:]
    private var serial: UInt64 = 100
    private var fault: String?
    private(set) var calls = 0
    private(set) var closes = 0
    private(set) var releases = 0
    func queue(_ operation: String, object: Any) { queueRaw(operation, raw: ProducerFixture.json(object)) }
    func queueRaw(_ operation: String, raw: String) {
        lock.lock(); defer { lock.unlock() }
        let result: [String: Any] = operation == "open" ? ["session": 71, "result_json": raw] : ["result_json": raw]
        next = ("messaging_live_command_" + operation, try! JSONSerialization.data(withJSONObject: ["version": 1, "ok": true, "result": result]))
    }
    func queueMissing(_ operation: String) {
        lock.lock(); defer { lock.unlock() }
        next = ("messaging_live_command_" + operation, try! JSONSerialization.data(withJSONObject: ["version": 1, "ok": false, "error": ["code": "not_found", "reload_required": false]]))
    }
    func call(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        guard let pointer, let envelope = try? JSONSerialization.jsonObject(with: Data(bytes: pointer, count: count)) as? [String: Any],
              let request = envelope["command"] as? [String: Any], let operation = request["op"] as? String else { fault = "bad C request"; return 0 }
        calls += 1
        if operation == "messaging_live_command_close" { closes += 1 }
        let bytes: Data
        if let queued = next, queued.0 == operation { bytes = queued.1; next = nil }
        else {
            let result: [String: Any]
            switch operation {
            case "messaging_live_command_open":
                let context = request["context"] as? [String: String]
                if context != ["accountID": "account", "actorID": "actor"] || request["require_existing"] as? Bool != false { fault = "open owner fields or requirement changed" }
                result = ["session": 71, "result_json": ProducerFixture.json(ProducerFixture.status)]
            case "messaging_live_command_close": result = ["closed": true]
            case "messaging_live_command_status": result = ["result_json": ProducerFixture.json(ProducerFixture.status)]
            case "messaging_live_command_dispatch_check": result = ["result_json": ProducerFixture.json(["owned": false, "eligible": false, "operationID": NSNull(), "clientID": NSNull(), "reason": "unowned"])]
            default: fault = "unscripted \(operation)"; return 0
            }
            bytes = try! JSONSerialization.data(withJSONObject: ["version": 1, "ok": true, "result": result])
        }
        serial += 1; responses[serial] = bytes; return serial
    }
    func size(_ handle: UInt64) -> Int { lock.lock(); defer { lock.unlock() }; return responses[handle]?.count ?? 0 }
    func copy(_ handle: UInt64, _ pointer: UnsafeMutablePointer<UInt8>?, _ count: Int) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        guard let data = responses[handle], let pointer, count >= data.count else { return 1 }
        data.copyBytes(to: pointer, count: data.count); return 0
    }
    func release(_ handle: UInt64) -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        guard responses.removeValue(forKey: handle) != nil else { fault = "duplicate handle release"; return 1 }
        releases += 1; return 0
    }
    func verify() throws {
        lock.lock(); defer { lock.unlock() }
        try expect(next == nil, "scripted response was not requested")
        try expect(responses.isEmpty && calls == releases, "C response leaked")
        try expect(fault == nil, fault ?? "")
    }
}
@_cdecl("nexus_bridge_call")
func producerCall(_ request: UnsafePointer<UInt8>?, _ count: Int) -> UInt64 { ProducerABI.shared.call(request, count) }
@_cdecl("nexus_bridge_response_size")
func producerSize(_ handle: UInt64) -> Int { ProducerABI.shared.size(handle) }
@_cdecl("nexus_bridge_response_copy")
func producerCopy(_ handle: UInt64, _ destination: UnsafeMutablePointer<UInt8>?, _ capacity: Int) -> UInt32 { ProducerABI.shared.copy(handle, destination, capacity) }
@_cdecl("nexus_bridge_response_release")
func producerRelease(_ handle: UInt64) -> UInt32 { ProducerABI.shared.release(handle) }

@main private enum NativeProducerTransportChecks {
    static func main() throws {
        let abi = ProducerABI.shared
        var count = 0
        func call(_ operation: String, fields: [String: Any] = [:], response: Any? = nil, raw: String? = nil, rejected: Bool = false) throws -> Data? {
            let transport = NexusLiveProducerTransport(path: "/unused/producer.sqlite", accountID: "account", actorID: "actor", sourceID: "source", sourceEpoch: "epoch")
            var fields = fields; fields.merge(ProducerFixture.fields) { old, _ in old }
            if let response { abi.queue(operation, object: response) }
            if let raw { abi.queueRaw(operation, raw: raw) }
            var error: Error?; var value: Data?
            do { value = try transport.request(operation: operation, fieldsJSON: Data(ProducerFixture.json(fields).utf8)) } catch let caught { error = caught }
            transport.close()
            try abi.verify()
            try expect(rejected == (error != nil), "\(operation) expected rejection \(rejected), error \(String(describing: error))")
            count += 1; return value
        }
        _ = try call("status")
        _ = try call("dispatch_check", fields: ["native_id": "17:0:1"])
        _ = try call("draft_current", fields: ["scope": ProducerFixture.scope], response: ProducerFixture.emptyDraft)
        _ = try call("command", fields: ["operation_id": "send-1"], response: ProducerFixture.command)
        _ = try call("admit", fields: ["request_json": ProducerFixture.json(ProducerFixture.request)], response: ProducerFixture.command)
        _ = try call("prepare", fields: ["request_json": ProducerFixture.json(ProducerFixture.prepare)], response: ProducerFixture.preparation)
        _ = try call("preparation", fields: ["operation_id": "prepare-1"], response: ProducerFixture.preparation)
        _ = try call("pending", response: ["commands": [ProducerFixture.command], "nextSequence": NSNull()])
        _ = try call("preparations", response: ["preparations": [ProducerFixture.preparation], "nextOperationID": "prepare-1"])
        for operation in ["command", "preparation"] {
            abi.queueMissing(operation)
            let result = try call(operation, fields: ["operation_id": "missing"])
            try expect(result == Data("null".utf8), "lookup absence differs from transport failure")
        }
        let receipt: [String: Any] = ["operationID": "send-1", "fingerprint": ProducerFixture.digest, "nativeIDs": ["17:0:1"], "disposition": "applied"]
        var projected = ProducerFixture.command; projected["projectionState"] = "projected"; projected["receipt"] = receipt
        _ = try call("projected", fields: ["receipt_json": ProducerFixture.json(receipt)], response: projected)
        var wrongReceipt = receipt; wrongReceipt["nativeIDs"] = ["17:0:2"]
        _ = try call("projected", fields: ["receipt_json": ProducerFixture.json(wrongReceipt)], response: projected, rejected: true)
        let snapshot = Data("editor snapshot".utf8)
        let snapshotHash = SHA256.hash(data: snapshot).map { String(format: "%02x", $0) }.joined()
        let witness: [String: Any] = ["scope": ProducerFixture.scope, "editorID": "editor", "generation": 2, "draftID": "draft", "revision": 1, "snapshotHash": snapshotHash]
        let current: [String: Any] = ["revision": 1, "head": witness, "snapshotBase64": snapshot.base64EncodedString(), "consumed": false, "consumedBy": NSNull(), "consumptionProjectionBase64": NSNull()]
        let save: [String: Any] = ["scope": ProducerFixture.scope, "editorID": "editor", "generation": 2, "draftID": "draft", "expectedRevision": 0, "snapshotBase64": snapshot.base64EncodedString()]
        _ = try call("draft_save", fields: ["request_json": ProducerFixture.json(save)], response: ["witness": witness, "current": current, "replayed": false])
        var consumed = current; consumed["consumed"] = true; consumed["consumedBy"] = "send-1"; consumed["consumptionProjectionBase64"] = "AQ=="
        _ = try call("draft_current", fields: ["scope": ProducerFixture.scope], response: consumed)
        consumed["snapshotBase64"] = "AQ=="
        _ = try call("draft_current", fields: ["scope": ProducerFixture.scope], response: consumed, rejected: true)
        let media: [String: Any] = ["resourceID": "local", "sourcePath": "/input/file", "size": 1]
        let lease: [String: Any] = ["resourceID": "local", "ownedPath": "/unused/producer.sqlite.media/" + ProducerFixture.digest, "size": 1, "sha256": ProducerFixture.digest]
        var richMember = ProducerFixture.member
        richMember["reply"] = ["messageID": "17:0:2", "quote": ["text": "quote", "offset": 0, "entities": []]]
        richMember["storyReply"] = ["peerID": "17", "id": 1]
        richMember["mediaReferences"] = [["id": "image", "kind": "image", "resourceIDs": ["local"], "remoteResourceIDs": ["remote"]]]
        richMember["extensions"] = [["typeName": "Native.Attribute", "codec": "postbox.attribute.v1", "bytesBase64": "AQ=="]]
        var richRequest = ProducerFixture.request
        richRequest["draft"] = witness; richRequest["consumptionProjectionBase64"] = "AQ=="; richRequest["media"] = [media]
        richRequest["payload"] = ["codec": "nexus.native.projection.v1", "bytesBase64": "AQ==", "messages": [richMember]]
        var richCommand = ProducerFixture.command
        for key in ["draft", "consumptionProjectionBase64", "payload"] { richCommand[key] = richRequest[key] }
        richCommand["leases"] = [lease]
        _ = try call("admit", fields: ["request_json": ProducerFixture.json(richRequest)], response: richCommand)
        var wrongLease = lease; wrongLease["size"] = 2; richCommand["leases"] = [wrongLease]
        _ = try call("admit", fields: ["request_json": ProducerFixture.json(richRequest)], response: richCommand, rejected: true)
        wrongLease = lease; wrongLease["ownedPath"] = "/other/" + ProducerFixture.digest; richCommand["leases"] = [wrongLease]
        _ = try call("command", fields: ["operation_id": "send-1"], response: richCommand, rejected: true)
        let target: [String: Any] = ["operationID": NSNull(), "clientID": NSNull(), "nativeID": "17:0:1"]
        let historyCursor: [String: Any] = ["sourceID": "source", "sourceEpoch": "epoch", "lastSequence": 1, "lastTransactionID": "epoch:1", "lastFingerprint": ProducerFixture.digest]
        let draftCursor: [String: Any] = ["sourceID": "draft-source", "lastSequence": 1, "lastEventID": "draft-source:1", "lastFingerprint": ProducerFixture.digest]
        let cursor: [String: Any] = ["sourceID": "source", "sourceEpoch": "epoch", "sequence": 1, "fingerprint": ProducerFixture.digest, "historyCursor": historyCursor, "draftCursor": draftCursor, "candidateCount": 1]
        let provenance: [String: Any] = ["context": ["accountID": "account", "actorID": "actor"], "sourceID": "source", "sourceEpoch": "epoch", "cursor": cursor, "ownerGeneration": 1, "revision": 1,
            "targets": [["nativeID": "17:0:1", "queueKeyBase64": Data(repeating: 0, count: 16).base64EncodedString(), "candidateIDs": [ProducerFixture.digest], "neverDispatched": true, "reason": "never_dispatched"]]]
        var resend = ProducerFixture.command; resend["kind"] = "resend"; resend["targets"] = [target]; resend["resendProvenance"] = provenance
        _ = try call("command", fields: ["operation_id": "send-1"], response: resend)
        var foreignProvenance = provenance; foreignProvenance["context"] = ["accountID": "foreign", "actorID": "actor"]; resend["resendProvenance"] = foreignProvenance
        _ = try call("command", fields: ["operation_id": "send-1"], response: resend, rejected: true)
        let mutations: [(String, Any)] = [("networkAuthorized", true), ("networkAuthorized", 0), ("sequence", true), ("sequence", 1.25),
            ("sequence", -1), ("unknownField", true), ("clientIDs", ["bad"]), ("randomIDs", ["017"]), ("groupIDs", ["stray": "1"]),
            ("scope", ["peerID": "18", "threadID": NSNull()]), ("draft", ["unexpected": true]), ("cancelled", true), ("cancelledClientIDs", ["foreign"]),
            ("preparationFingerprint", "bad"), ("projectionState", "sent"), ("receipt", receipt), ("leases", [1]), ("replayed", 1)]
        for (key, replacement) in mutations {
            var v = ProducerFixture.command; v[key] = replacement
            _ = try call("admit", fields: ["request_json": ProducerFixture.json(ProducerFixture.request)], response: v, rejected: true)
        }
        for (key, replacement) in [("entities", [["offset": 6, "length": 2, "kind": "bold", "data": NSNull()]] as Any),
            ("options", ["silent": false] as Any), ("extensions", [["typeName": "x", "codec": "other", "bytesBase64": "AQ=="]] as Any),
            ("mediaReferences", [["id": "media", "kind": "image", "resourceIDs": ["missing"], "remoteResourceIDs": []]] as Any),
            ("destinationPeerID", "other" as Any), ("destinationThreadID", "+2" as Any), ("storyReply", ["peerID": "17", "id": true] as Any)] {
            var m = ProducerFixture.member; m[key] = replacement
            var v = ProducerFixture.command; var p = v["payload"] as! [String: Any]; p["messages"] = [m]; v["payload"] = p
            _ = try call("command", fields: ["operation_id": "send-1"], response: v, rejected: true)
        }
        _ = try call("command", fields: ["operation_id": "different"], response: ProducerFixture.command, rejected: true)
        _ = try call("command", fields: ["operation_id": "send-1"], raw: ProducerFixture.json(ProducerFixture.command).replacingOccurrences(of: "\"kind\":\"send\"", with: "\"kind\":\"send\",\"kind\":\"send\""), rejected: true)
        for key in ["operationID", "inputFingerprint", "payloadBase64"] {
            var p = ProducerFixture.preparation; p[key] = key == "inputFingerprint" ? String(repeating: "b", count: 64) : "different"
            _ = try call("prepare", fields: ["request_json": ProducerFixture.json(ProducerFixture.prepare)], response: p, rejected: true)
        }
        for bad: Any in [[1], [ProducerFixture.command, ProducerFixture.command]] {
            _ = try call("pending", response: ["commands": bad, "nextSequence": NSNull()], rejected: true)
        }
        _ = try call("pending", response: ["commands": [ProducerFixture.command], "nextSequence": 2], rejected: true)
        _ = try call("preparations", response: ["preparations": [1], "nextOperationID": NSNull()], rejected: true)
        _ = try call("preparations", fields: ["after_operation_id": "z"], response: ["preparations": [ProducerFixture.preparation], "nextOperationID": NSNull()], rejected: true)
        for bad: Any in [1, "false", NSNull()] {
            _ = try call("dispatch_check", fields: ["native_id": "17:0:1"], response: ["owned": bad, "eligible": false, "operationID": NSNull(), "clientID": NSNull(), "reason": "unowned"], rejected: true)
        }
        _ = try call("dispatch_check", fields: ["native_id": "17:0:1"], response: ["owned": true, "eligible": false, "operationID": "cancel", "clientID": ProducerFixture.digest, "reason": "cancelled"])
        _ = try call("dispatch_check", fields: ["native_id": "17:0:1"], response: ["owned": true, "eligible": true, "operationID": "send-1", "clientID": ProducerFixture.digest, "reason": "projected"])
        let record = ["keyBase64": Data(repeating: 1, count: 20).base64EncodedString(), "payloadBase64": "AA=="]
        let checked: [String: Any] = ["native_id": "17:0:1", "history_record": record]
        for (reason, eligible) in [("projected_text_identity", true), ("projection_identity_mismatch", false)] {
            let result: [String: Any] = ["owned": true, "eligible": eligible, "operationID": "send-1", "clientID": ProducerFixture.digest, "reason": reason]
            _ = try call("dispatch_check", fields: checked, response: result)
            _ = try call("dispatch_check", fields: ["native_id": "17:0:1"], response: result, rejected: true)
        }
        _ = try call("dispatch_check", fields: ["native_id": "17:0:1"], response: ["owned": false, "eligible": true, "operationID": NSNull(), "clientID": NSNull(), "reason": "unowned"], rejected: true)
        _ = try call("status", fields: ["anchor": ["revision": 2, "sequence": 2, "preparationCount": 0]], rejected: true)
        _ = try call("status", fields: ["anchor": ["revision": 1, "sequence": 1, "preparationCount": 2]], rejected: true)
        abi.queue("open", object: ["authority": "rust-live-command-owner", "networkAuthorized": false, "revision": true, "sequence": 0, "pendingCount": 0, "preparationCount": 1])
        _ = try call("status", rejected: true)
        try expect(abi.closes == count, "each opened producer session must be released on success and failure")
        print("PASS: \(count) production producer transport cases; exact owner/open ABI, typed rich commands, preparation, ACK binding, cancellation, malformed responses and \(abi.releases) C handles released")
    }
}
