import Foundation

private struct ProducerParityFailure: Error { let message: String }
private func verify(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw ProducerParityFailure(message: message) }
}

@main private enum NativeProducerParity {
    static func main() throws {
        try verifyControlGrouping()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-producer-parity-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("producer.sqlite").path
        let transport = NexusLiveProducerTransport(path: path, accountID: "producer-qa", actorID: "actor-qa", sourceID: "source-qa", sourceEpoch: "epoch-qa")
        defer { transport.close() }
        var anchor: [String: Any] = ["revision": 0, "sequence": 0, "preparationCount": 0]
        var requireExisting = false
        func json(_ object: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self) }
        func raw(_ operation: String, _ fields: [String: Any] = [:]) throws -> [String: Any] {
            var fields = fields; fields["anchor"] = anchor; fields["require_existing"] = requireExisting
            let data: Data
            do { data = try transport.request(operation: operation, fieldsJSON: Data(json(fields).utf8)) }
            catch { throw ProducerParityFailure(message: "\(operation): \(error)") }
            guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ProducerParityFailure(message: "missing response") }
            return result
        }
        func call(_ operation: String, _ fields: [String: Any] = [:]) throws -> [String: Any] {
            let result = try raw(operation, fields)
            requireExisting = true
            let status = try raw("status")
            anchor = ["revision": status["revision"]!, "sequence": status["sequence"]!, "preparationCount": status["preparationCount"]!]
            return result
        }
        func fail(_ action: () throws -> Void, _ message: String) throws {
            do { try action() } catch { return }
            throw ProducerParityFailure(message: message)
        }
        let scope: [String: Any] = ["peerID": "17", "threadID": NSNull()]
        let a = Data("composer A".utf8), b = Data("composer B".utf8)
        let saved = try call("draft_save", ["request_json": json(["scope": scope, "editorID": "editor", "generation": 0, "draftID": "draft", "expectedRevision": 0, "snapshotBase64": a.base64EncodedString()])])
        let witness = saved["witness"]!
        let input = directory.appendingPathComponent("original-recording")
        let audio = Data([0, 255, 1, 254, 2])
        try audio.write(to: input)
        let media: [String: Any] = ["resourceID": "recording", "sourcePath": input.path, "size": audio.count]
        let preparation = try call("prepare", ["request_json": json(["operationID": "send-A", "scope": scope, "draft": witness,
            "consumptionProjectionBase64": "", "inputFingerprint": String(repeating: "a", count: 64), "codec": "nexus.native.enqueue.prepare.v1", "payloadBase64": "AQ==", "media": [media]])])
        try verify(anchor["preparationCount"] as? Int == 1, "preparation did not advance durable anchor")
        _ = try call("draft_save", ["request_json": json(["scope": scope, "editorID": "editor", "generation": 1, "draftID": "draft", "expectedRevision": 1, "snapshotBase64": b.base64EncodedString()])])
        transport.close()
        try FileManager.default.removeItem(at: input)
        let recovered = try call("preparation", ["operation_id": "send-A"])
        try verify(recovered["fingerprint"] as? String == preparation["fingerprint"] as? String, "preparation changed after reopen")
        // Production replay decodes the persisted witness to its Swift DTO and
        // re-encodes it through nexusObject before calling Rust admission. A
        // dictionary-only probe misses Codable's omission of a nil threadID.
        let recoveredWitness = try JSONDecoder().decode(NexusProducerDraftWitness.self,
            from: JSONSerialization.data(withJSONObject: recovered["draft"]!))
        let replayWitness = try nexusObject(recoveredWitness)
        let leases = recovered["leases"] as! [[String: Any]]
        let owned = leases[0]["ownedPath"] as! String
        try verify(try Data(contentsOf: URL(fileURLWithPath: owned)) == audio, "owned recording did not survive original deletion")
        let member: [String: Any] = ["kind": "message", "text": "voice caption", "destinationPeerID": "17", "destinationThreadID": NSNull(),
            "forwardSource": NSNull(), "groupKey": NSNull(), "entities": [], "reply": NSNull(), "storyReply": NSNull(),
            "options": ["silent": true, "scheduleTime": NSNull(), "sendAsPeerID": NSNull(), "effectID": NSNull(), "forwardHideNames": false, "forwardHideCaptions": false],
            "mediaReferences": [["id": "voice", "kind": "voice", "resourceIDs": ["recording"], "remoteResourceIDs": []]], "extensions": []]
        let admit: [String: Any] = ["operationID": "send-A", "kind": "send", "scope": scope, "draft": replayWitness, "consumptionProjectionBase64": "",
            "preparationFingerprint": recovered["fingerprint"]!, "payload": ["codec": "nexus.native.projection.v1", "bytesBase64": "AQ==", "messages": [member]],
            "targets": [], "media": [["resourceID": "recording", "sourcePath": owned, "size": audio.count]]]
        var missingThread = witness as! [String: Any]
        missingThread["scope"] = ["peerID": "17"]
        var malformedAdmission = admit; malformedAdmission["draft"] = missingThread
        try fail({ _ = try call("admit", ["request_json": json(malformedAdmission)]) },
            "missing thread identity was accepted as explicit null")
        let command = try call("admit", ["request_json": json(admit)])
        try verify(NSDictionary(dictionary: replayWitness as! [String: Any]).isEqual(to: witness as! [String: Any]),
            "Swift recovered witness changed required nullable fields")
        let current = try call("draft_current", ["scope": scope])
        try verify(current["snapshotBase64"] as? String == b.base64EncodedString() && current["consumed"] as? Bool == false, "consuming A changed newer B")
        transport.close()
        let replay = try call("admit", ["request_json": json(admit)])
        try verify(replay["fingerprint"] as? String == command["fingerprint"] as? String && replay["randomIDs"] as? [String] == command["randomIDs"] as? [String]
            && replay["clientIDs"] as? [String] == command["clientIDs"] as? [String] && replay["replayed"] as? Bool == true, "unknown-outcome retry changed identities")
        let receipt: [String: Any] = ["operationID": "send-A", "fingerprint": command["fingerprint"]!, "nativeIDs": ["17:0:23"], "disposition": "applied"]
        _ = try call("projected", ["receipt_json": json(receipt)])
        let dispatch = try call("dispatch_check", ["native_id": "17:0:23"])
        try verify(dispatch["owned"] as? Bool == true && dispatch["eligible"] as? Bool == true, "projected member lost eligibility")
        let pending = try call("pending")
        try verify((pending["commands"] as? [Any])?.isEmpty == true, "acknowledged send remained pending")
        let target: [String: Any] = ["operationID": "send-A", "clientID": (command["clientIDs"] as! [String])[0], "nativeID": "17:0:23"]
        let cancel = try call("admit", ["request_json": json(["operationID": "cancel-A", "kind": "cancel", "scope": scope, "draft": NSNull(),
            "consumptionProjectionBase64": NSNull(), "preparationFingerprint": NSNull(), "payload": ["codec": "nexus.native.projection.v1", "bytesBase64": "", "messages": []], "targets": [target], "media": []])])
        let denied = try call("dispatch_check", ["native_id": "17:0:23"])
        try verify(denied["eligible"] as? Bool == false && denied["reason"] as? String == "cancelled", "cancel did not fence dispatch before projection")
        _ = try call("projected", ["receipt_json": json(["operationID": "cancel-A", "fingerprint": cancel["fingerprint"]!, "nativeIDs": [], "disposition": "applied"])])
        var conflicting = admit; conflicting["consumptionProjectionBase64"] = "AQ=="
        try fail({ _ = try call("admit", ["request_json": json(conflicting)]) }, "changed consumed projection reused operation")
        _ = try call("status") // The failed request released its owner and can reopen.

        // Forum/topic scope must retain its non-null identity through the same
        // production DTO path and consume only that topic's editor.
        let topicScope = try nexusObject(NexusProducerScope(peerID: "17", threadID: "42"))
        let topicSaved = try call("draft_save", ["request_json": json(["scope": topicScope, "editorID": "topic-editor", "generation": 0,
            "draftID": "topic-draft", "expectedRevision": 0, "snapshotBase64": a.base64EncodedString()])])
        let topicPreparation = try call("prepare", ["request_json": json(["operationID": "send-topic", "scope": topicScope,
            "draft": topicSaved["witness"]!, "consumptionProjectionBase64": "", "inputFingerprint": String(repeating: "b", count: 64),
            "codec": "nexus.native.enqueue.prepare.v1", "payloadBase64": "AQ==", "media": []])])
        transport.close()
        let topicRecovered = try call("preparation", ["operation_id": "send-topic"])
        let topicWitness = try JSONDecoder().decode(NexusProducerDraftWitness.self,
            from: JSONSerialization.data(withJSONObject: topicRecovered["draft"]!))
        try verify(topicWitness.scope.threadID == "42", "recovered topic lost its thread identity")
        var topicMember = member
        topicMember["destinationThreadID"] = "42"
        topicMember["mediaReferences"] = []
        let topicCommand = try call("admit", ["request_json": json(["operationID": "send-topic", "kind": "send", "scope": topicScope,
            "draft": nexusObject(topicWitness), "consumptionProjectionBase64": "", "preparationFingerprint": topicPreparation["fingerprint"]!,
            "payload": ["codec": "nexus.native.projection.v1", "bytesBase64": "AQ==", "messages": [topicMember]], "targets": [], "media": []])])
        let topicCurrent = try call("draft_current", ["scope": topicScope])
        try verify(topicCurrent["consumed"] as? Bool == true && topicCurrent["consumedBy"] as? String == "send-topic"
            && topicCurrent["snapshotBase64"] as? String == a.base64EncodedString()
            && topicCurrent["consumptionProjectionBase64"] as? String == "",
            "topic command did not consume its own draft")
        let ordinaryCurrent = try call("draft_current", ["scope": scope])
        try verify(ordinaryCurrent["consumed"] as? Bool == false && ordinaryCurrent["snapshotBase64"] as? String == b.base64EncodedString(),
            "topic command changed ordinary-chat draft")
        _ = try call("projected", ["receipt_json": json(["operationID": "send-topic", "fingerprint": topicCommand["fingerprint"]!,
            "nativeIDs": ["17:0:24"], "disposition": "applied"])])
        transport.close()
        try FileManager.default.removeItem(atPath: path)
        try fail({ _ = try call("status") }, "missing initialized producer store silently recreated")
        guard CommandLine.arguments.count == 2 else { throw ProducerParityFailure(message: "Native outbox fixture directory required") }
        try verifyTopicResend(URL(fileURLWithPath: CommandLine.arguments[1]))
        print("PASS actual production Swift/C/Rust producer parity: nullable and topic witnesses survive Codable recovery, missing thread is rejected, preparation/media survive restart, A preserves B, exact replay/ACK, cancel fence and missing-store failure")
    }

    private static func verifyControlGrouping() throws {
        func target(_ id: Int, _ thread: String?, peer: String = "17") -> NexusProducerControlTarget {
            NexusProducerControlTarget(nativeID: "\(peer):-3:\(id)", scope: NexusProducerScope(peerID: peer, threadID: thread))
        }
        let targets = [target(1, "42"), target(2, nil), target(3, "43"), target(4, "42"), target(5, nil)]
        let groups = try nexusProducerControlBatches(operationID: "action:17", peerID: "17", targets: targets)
        try verify(groups.map { $0.indices } == [[0, 3], [1, 4], [2]], "mixed topics changed membership or order")
        try verify(groups.map { $0.operationID } == ["action:17:topic:42", "action:17", "action:17:topic:43"],
            "topic operation identity collision or plain-chat identity changed")
        try verify(groups.map { $0.scope.threadID } == ["42", nil, "43"], "control scope was flattened")
        let reversed = try nexusProducerControlBatches(operationID: "action:17", peerID: "17", targets: Array(targets.reversed()))
        try verify(Set(reversed.map { $0.operationID }) == Set(groups.map { $0.operationID }), "selection order changed per-topic identity")
        try verify(try nexusProducerControlBatches(operationID: "empty", peerID: "17", targets: []).isEmpty, "empty control made a command")
        for bad in [[target(1, "42"), target(1, "43")], [target(1, "042")], [target(1, "42", peer: "18")],
                    [NexusProducerControlTarget(nativeID: "18:-3:1", scope: NexusProducerScope(peerID: "17", threadID: "42"))],
                    [NexusProducerControlTarget(nativeID: "17:-3:01", scope: NexusProducerScope(peerID: "17", threadID: nil))]] {
            var rejected = false
            do { _ = try nexusProducerControlBatches(operationID: "invalid", peerID: "17", targets: bad) } catch { rejected = true }
            try verify(rejected, "invalid or duplicate scoped control target accepted")
        }
    }

    private static func verifyTopicResend(_ fixture: URL) throws {
        struct Info: Decodable { let sourceID: String; let sourceEpoch: String; let tables: [String] }
        let info = try JSONDecoder().decode(Info.self, from: Data(contentsOf: fixture.appendingPathComponent("info.json")))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-topic-control-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = try NexusLiveHistoryTransport(path: directory.appendingPathComponent("history.sqlite").path,
            accountID: "topic-qa", actorID: "actor-qa", sourceID: info.sourceID, sourceEpoch: info.sourceEpoch, tables: info.tables, acknowledged: nil)
        defer { history.close() }
        let baseline = try Data(contentsOf: fixture.appendingPathComponent("baseline.json"))
        let status = try history.apply(chunkJSON: baseline)
        let outbox = NexusLiveOutboxTransport(path: directory.appendingPathComponent("outbox.sqlite").path,
            accountID: "topic-qa", actorID: "actor-qa", sourceID: info.sourceID, sourceEpoch: info.sourceEpoch)
        defer { outbox.close() }
        let snapshot = try JSONSerialization.jsonObject(with: outbox.synchronize(historySession: history.historySession!,
            expectedCursorJSON: JSONEncoder().encode(status.cursor), expectedDraftJSON: JSONEncoder().encode(status.draftCursor), acknowledgedJSON: nil, failBeforeCommit: false)) as! [String: Any]
        let queueKey = Data(base64Encoded: (snapshot["queueKeys"] as! [String])[0])!
        try verify(queueKey.count == 16, "fixture queue key changed")
        func integer(_ range: Range<Int>) -> UInt64 { range.reduce(0) { ($0 << 8) | UInt64(queueKey[$1]) } }
        let namespace = Int32(bitPattern: UInt32(integer(0..<4)))
        let nativeIndex = Int32(bitPattern: UInt32(integer(4..<8)))
        let peer = String(Int64(bitPattern: integer(8..<16)))
        let originalNative = "\(peer):\(namespace):\(nativeIndex)"
        let replacementNative = "\(peer):\(namespace):\(nativeIndex + 1)"
        let transport = NexusLiveProducerTransport(path: directory.appendingPathComponent("commands.sqlite").path,
            accountID: "topic-qa", actorID: "actor-qa", sourceID: info.sourceID, sourceEpoch: info.sourceEpoch)
        defer { transport.close() }
        var anchor: [String: Any] = ["revision": 0, "sequence": 0, "preparationCount": 0]
        var existing = false
        func call(_ operation: String, _ request: [String: Any], resend: Bool = false) throws -> [String: Any] {
            var fields: [String: Any] = ["anchor": anchor, "require_existing": existing]
            if operation == "admit" {
                fields["request_json"] = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
                if resend { fields["outbox_session"] = outbox.producerOutboxSession! }
            } else if operation == "projected" {
                fields["receipt_json"] = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
            } else { for (key, value) in request { fields[key] = value } }
            let response = try transport.request(operation: operation, fieldsJSON: JSONSerialization.data(withJSONObject: fields))
            existing = true
            let rawStatus = try transport.request(operation: "status", fieldsJSON: JSONSerialization.data(withJSONObject: ["anchor": anchor, "require_existing": true]))
            let status = try JSONSerialization.jsonObject(with: rawStatus) as! [String: Any]
            anchor = ["revision": status["revision"]!, "sequence": status["sequence"]!, "preparationCount": status["preparationCount"]!]
            return try JSONSerialization.jsonObject(with: response) as! [String: Any]
        }
        let scope = NexusProducerScope(peerID: peer, threadID: "42")
        let member: [String: Any] = ["kind": "message", "text": "topic retry", "destinationPeerID": peer, "destinationThreadID": "42",
            "forwardSource": NSNull(), "groupKey": NSNull(), "entities": [], "reply": NSNull(), "storyReply": NSNull(),
            "options": ["silent": false, "scheduleTime": NSNull(), "sendAsPeerID": NSNull(), "effectID": NSNull(), "forwardHideNames": false, "forwardHideCaptions": false],
            "mediaReferences": [], "extensions": []]
        var request: [String: Any] = ["operationID": "original-topic", "kind": "send", "scope": try nexusObject(scope),
            "draft": NSNull(), "consumptionProjectionBase64": NSNull(), "preparationFingerprint": NSNull(),
            "payload": ["codec": "nexus.native.projection.v1", "bytesBase64": "AQ==", "messages": [member]], "targets": [], "media": []]
        let original = try call("admit", request)
        _ = try call("projected", ["operationID": "original-topic", "fingerprint": original["fingerprint"]!, "nativeIDs": [originalNative], "disposition": "applied"])
        let group = try nexusProducerControlBatches(operationID: "retry", peerID: peer,
            targets: [NexusProducerControlTarget(nativeID: originalNative, scope: scope)])[0]
        request["operationID"] = group.operationID; request["kind"] = "resend"; request["scope"] = try nexusObject(group.scope)
        request["targets"] = [["operationID": "original-topic", "clientID": (original["clientIDs"] as! [String])[0], "nativeID": originalNative]]
        var wrongScope = request; wrongScope["scope"] = try nexusObject(NexusProducerScope(peerID: peer, threadID: nil))
        var rejected = false
        do { _ = try call("admit", wrongScope, resend: true) } catch { rejected = true }
        try verify(rejected, "topic resend crossed original scope")
        let replacement = try call("admit", request, resend: true)
        _ = try call("projected", ["operationID": group.operationID, "fingerprint": replacement["fingerprint"]!, "nativeIDs": [replacementNative], "disposition": "applied"])
        try verify(try call("dispatch_check", ["native_id": replacementNative])["eligible"] as? Bool == true,
            "never-dispatched topic replacement lost eligibility")
        transport.close()
        let replay = try call("admit", request, resend: true)
        try verify(replay["clientIDs"] as? [String] == replacement["clientIDs"] as? [String]
            && replay["randomIDs"] as? [String] == replacement["randomIDs"] as? [String], "topic resend replay changed identities")
        let cancelGroup = try nexusProducerControlBatches(operationID: "cancel:" + peer, peerID: peer,
            targets: [NexusProducerControlTarget(nativeID: replacementNative, scope: group.scope)])[0]
        let cancellation: [String: Any] = ["operationID": cancelGroup.operationID, "kind": "cancel", "scope": try nexusObject(cancelGroup.scope),
            "draft": NSNull(), "consumptionProjectionBase64": NSNull(), "preparationFingerprint": NSNull(),
            "payload": ["codec": "nexus.native.projection.v1", "bytesBase64": "", "messages": []],
            "targets": [["operationID": group.operationID, "clientID": (replacement["clientIDs"] as! [String])[0], "nativeID": replacementNative]], "media": []]
        let cancelled = try call("admit", cancellation)
        _ = try call("projected", ["operationID": cancelGroup.operationID, "fingerprint": cancelled["fingerprint"]!, "nativeIDs": [], "disposition": "applied"])
        try verify(try call("dispatch_check", ["native_id": replacementNative])["reason"] as? String == "cancelled", "topic cancellation did not fence replacement")
        transport.close()
        try verify(try call("dispatch_check", ["native_id": replacementNative])["eligible"] as? Bool == false, "restart lost topic cancellation")
        print("PASS production scope grouping -> actual Swift/C/Rust topic resend/cancel: mixed-topic selection, stable IDs, strict scope, NXO provenance and restart fences")
    }
}
