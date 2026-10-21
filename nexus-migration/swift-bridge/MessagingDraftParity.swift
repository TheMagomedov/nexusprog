import Foundation

private struct CheckFailure: Error { let message: String }
private func check(_ value: Bool, _ message: String) throws {
    if !value { throw CheckFailure(message: message) }
}
private func operation(_ op: String, id: String, revision: UInt64, body: String) -> String {
    "{\"op\":\"\(op)\",\"operationID\":\"\(id)\",\"expectedRevision\":\(revision),\"atMilliseconds\":1792550000123,\(body)}"
}
private func save(_ id: String, revision: UInt64, document: String) -> String {
    operation("save", id: id, revision: revision, body: "\"document\":\(document)")
}
private func terminal(_ op: String, id: String, revision: UInt64, draftID: String) -> String {
    operation(op, id: id, revision: revision, body: "\"draftID\":\"\(draftID)\"")
}
private func expectError(_ codes: Set<String>, _ body: @Sendable () async throws -> Void) async throws {
    do {
        try await body()
        throw CheckFailure(message: "Expected rejection \(codes)")
    } catch let error as MessagingDraftBridgeError {
        try check(codes.contains(error.code), "Unexpected error: \(error.code), expected \(codes)")
    }
}

@main
struct MessagingDraftParity {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-rich-draft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("drafts.sqlite").path
        let context = MessagingDraftContext(accountID: "draft-owner-Ж", actorID: "self-😀")
        let scope = MessagingDraftScope(accountID: context.accountID, actorID: context.actorID, chatID: "chat:90000004", threadID: nil)
        let thread = MessagingDraftScope(accountID: context.accountID, actorID: context.actorID, chatID: scope.chatID, threadID: "topic:7")
        let otherChat = MessagingDraftScope(accountID: context.accountID, actorID: context.actorID, chatID: "chat:90000005", threadID: nil)
        let wrongAccount = MessagingDraftScope(accountID: "another-owner", actorID: context.actorID, chatID: scope.chatID, threadID: nil)
        let wrongActor = MessagingDraftScope(accountID: context.accountID, actorID: "another-actor", chatID: scope.chatID, threadID: nil)
        let draftID = "51000000-0000-4000-8000-000000000001"
        let secondID = "51000000-0000-4000-8000-000000000002"
        let huge = String(repeating: "9", count: 400)
        let text = "A😀e\u{301}\nПривет"
        let quotedText = try MessagingDraftBridge.encoded(text)
        let document = #"""
        {"id":"\#(draftID)","text":\#(quotedText),"selection":{"offset":1,"length":2},
         "entities":[{"type":"customEmoji","offset":1,"length":2,"fileID":"9223372036854775807","animation":false}],
         "timestamp":1792550000,
         "composeInputState":{"content":{"schemaVersion":1,"blocks":[
           {"kind":"paragraph","style":"heading2","list":{"marker":"checklist","level":2,"checked":true},"runs":[{"text":\#(quotedText),"attributes":{"bold":true,"italic":true,"monospace":true,"strikethrough":true,"underline":true,"spoiler":true,"formula":"x²","entity":{"kind":"mention","id":"peer:7"}}}]},
           {"kind":"code","language":"rust","runs":[{"text":"let x = 1;"}]},
           {"kind":"media","items":[{"resourceID":"owned-image","kind":"image","naturalSize":{"width":1200,"height":800},"isSpoiler":true}],"displayWidth":321.5,"alignment":"center","displayMode":"album","caption":[{"text":"caption"}]},
           {"kind":"table","columns":[{"width":120.25}],"rows":[{"height":48,"cells":[{"runs":[{"text":"cell"}],"background":{"red":0.1,"green":0.2,"blue":0.3,"alpha":1},"horizontalAlignment":"right","verticalAlignment":"middle","isHeader":true,"colspan":2,"rowspan":3}]}]},
           {"kind":"pullQuote","runs":[{"text":"quoted"}],"author":[{"text":"author"}]},
           {"kind":"blockQuote","collapsed":true,"author":[{"text":"nested-author"}],"content":{"schemaVersion":1,"blocks":[{"kind":"paragraph","runs":[{"text":"nested"}]}]}}
         ]},"selection":{"start":{"path":[{"blockIndex":0,"slot":0}],"offset":1},"end":{"path":[{"blockIndex":0,"slot":0}],"offset":3}}},
         "composeDisableUrlPreviews":["https://example.invalid/one","https://example.invalid/two"],
         "replyMessageSubject":{"messageId":{"peer":"peer:7","namespace":0,"id":"9223372036854775807"},"quote":{"text":"quoted 😀","offset":2,"entities":[{"type":"bold","offset":0,"length":6}],"media":{"resourceID":"quote-image"}},"innerSubject":{"kind":"pollOption","bytes":"AAEC"}},
         "forwardMessageIds":[{"peer":"peer:7","namespace":0,"id":"41"},{"peer":"peer:8","namespace":1,"id":"42"}],
         "forwardOptionsState":{"hideNames":true,"hideCaptions":false,"unhideNamesOnCaptionChange":true},
         "editMessage":{"messageId":{"peer":"peer:7","namespace":0,"id":"40"},"inputState":{"content":{"blocks":[{"kind":"paragraph","runs":[{"text":"edited"}]}]},"selection":{"start":0,"end":3}},"disableUrlPreviews":[],"inputTextMaxLength":4096,"mediaCaptionIsAbove":true},
         "selectionState":{"selectedIds":["peer:7:0:40","peer:7:0:41"]},
         "messageActionsState":{"closedButtonKeyboardMessageId":"m1","dismissedButtonKeyboardMessageId":"m2","processedSetupReplyMessageId":"m3","closedPinnedMessageId":"m4","closedPeerSpecificPackSetup":true,"dismissedAddContactPhoneNumber":"synthetic"},
         "historyScrollState":{"messageIndex":{"id":"peer:7:0:40","timestamp":1792549000},"relativeOffset":-12.75},
         "mediaRecordingMode":"audio","mediaDraftState":{"kind":"audio","resourceID":"owned-audio","fileSize":4096,"duration":1.2500,"waveform":[0.00,0.50,1.00],"trimRange":{"start":0.25,"end":1.1},"resumeData":"AAEC"},
         "silentPosting":true,"inputLanguage":"ru-RU","sendMessageEffect":9223372036854775807,
         "postSuggestionState":{"editingOriginalMessageId":"peer:7:0:40","price":{"currency":"XTR","amount":"9223372036854775807"},"timestamp":1792600000},
         "future":{"huge":\#(huge),"exact":0.123456789012345678901234567890,"markerText":"$serde_json::private::Number","metadata":[null,true,{"keep":"Ж😀"}]}}
        """#
        let firstOperation = save("61000000-0000-4000-8000-000000000001", revision: 0, document: document)
        let bridge = try MessagingDraftBridge.open(path: path, context: context)
        let empty = try await bridge.execute(scope: scope, commandJSON: #"{"op":"read"}"#)
        try check(empty.revision == 0 && empty.json.contains(#""draft":null"#), "Fresh slot is not empty")
        let saved = try await bridge.execute(scope: scope, commandJSON: firstOperation)
        try check(saved.revision == 1, "Save did not advance revision")
        try check(saved.json.contains(huge) && saved.json.contains("0.123456789012345678901234567890"), "Unknown numeric metadata narrowed")
        try check(saved.json.contains("$serde_json::private::Number"), "Ordinary marker text was rejected or changed")
        for field in ["composeInputState", "composeDisableUrlPreviews", "replyMessageSubject", "forwardMessageIds", "forwardOptionsState", "editMessage", "selectionState", "messageActionsState", "historyScrollState", "mediaRecordingMode", "mediaDraftState", "silentPosting", "inputLanguage", "sendMessageEffect", "postSuggestionState", "timestamp", "blockQuote", "colspan", "resumeData"] {
            try check(saved.json.contains("\"\(field)\""), "Lost rich field \(field)")
        }
        let replay = try await bridge.execute(scope: scope, commandJSON: firstOperation)
        try check(replay.json == saved.json, "Identical operation did not replay exactly")
        for isolated in [thread, otherChat] {
            let value = try await bridge.execute(scope: isolated, commandJSON: #"{"op":"read"}"#)
            try check(value.revision == 0, "Scope leaked into another chat/thread")
        }
        for denied in [wrongAccount, wrongActor] {
            try await expectError(["permission_denied"]) { _ = try await bridge.execute(scope: denied, commandJSON: #"{"op":"read"}"#) }
        }
        print("PASS rich fields, structural tree, UTF-16 projection, unknown numbers and scope isolation")

        try await expectError(["idempotency_conflict"]) {
            _ = try await bridge.execute(scope: scope, commandJSON: firstOperation.replacingOccurrences(of: "heading2", with: "heading1"))
        }
        try await expectError(["invalid_input", "invalid_document"]) {
            _ = try await bridge.execute(scope: scope, commandJSON: #"{"op":"read","op":"consume"}"#)
        }
        for reservedKey in [#"$serde_json::private::Number"#, #"\u0024serde_json::private::Number"#] {
            let reservedDocument = #"{"id":"\#(secondID)","future":{"\#(reservedKey)":"1"}}"#
            try await expectError(["invalid_input", "invalid_document"]) {
                _ = try await bridge.execute(scope: scope, commandJSON: save("61000000-0000-4000-8000-000000000008", revision: 1, document: reservedDocument))
            }
        }
        let splitSurrogate = #"{"id":"\#(secondID)","text":"A😀B","selection":{"offset":2,"length":0}}"#
        try await expectError(["invalid_input"]) {
            _ = try await bridge.execute(scope: scope, commandJSON: save("61000000-0000-4000-8000-000000000002", revision: 1, document: splitSurrogate))
        }
        let afterRejected = try await bridge.execute(scope: scope, commandJSON: #"{"op":"read"}"#)
        try check(afterRejected.json == saved.json, "Rejected input changed durable state")
        let snapshot = try await bridge.snapshot(scope: scope)
        try check(snapshot.contains(huge) && snapshot.contains("composeInputState"), "Snapshot lost source metadata")
        try await bridge.close()
        try await expectError(["session_closed"]) { _ = try await bridge.execute(scope: scope, commandJSON: #"{"op":"read"}"#) }
        let reopened = try MessagingDraftBridge.open(path: path, context: context)
        let restored = try await reopened.execute(scope: scope, commandJSON: #"{"op":"read"}"#)
        try check(restored.json == saved.json, "Restart changed rich draft")
        print("PASS invalid input atomicity, idempotency collision, close/reopen and lossless snapshot")

        let consume = terminal("consume", id: "61000000-0000-4000-8000-000000000003", revision: 1, draftID: draftID)
        let delayedGate = AsyncStream<Void>.makeStream()
        let delayedAutosave = Task {
            for await _ in delayedGate.stream { break }
            return try await reopened.execute(scope: scope, commandJSON: save("61000000-0000-4000-8000-000000000004", revision: 1, document: document))
        }
        let consumed = try await reopened.execute(scope: scope, commandJSON: consume)
        try check(consumed.revision == 2 && consumed.json.contains(#""consumed":{"#) && consumed.json.contains(huge), "Consume lost rich payload")
        delayedGate.continuation.yield(())
        delayedGate.continuation.finish()
        try await expectError(["conflict", "stale_draft"]) {
            _ = try await delayedAutosave.value
        }
        let staleReplay = try await reopened.execute(scope: scope, commandJSON: firstOperation)
        try check(staleReplay.json == saved.json, "Original request receipt changed")
        let afterConsume = try await reopened.execute(scope: scope, commandJSON: #"{"op":"read"}"#)
        try check(afterConsume.revision == 2 && afterConsume.json.contains(#""draft":null"#), "Late save resurrected consumed draft")
        let nextDocument = #"{"id":"\#(secondID)","text":"","content":{"blocks":[{"kind":"table","rows":[{"cells":[{"text":"media-only"}]}]}]},"structuralSelection":{"start":{"path":[{"blockIndex":0,"slot":0}],"offset":0},"end":{"path":[{"blockIndex":0,"slot":0}],"offset":0}},"mediaDraftState":{"kind":"video","duration":2.5,"frames":[{"resourceID":"owned-frame"}],"framesUpdateTimestamp":123.25,"trimRange":{"start":0.5,"end":2.0}}}"#
        let next = try await reopened.execute(scope: scope, commandJSON: save("61000000-0000-4000-8000-000000000005", revision: 2, document: nextDocument))
        try check(next.revision == 3 && next.json.contains("owned-frame"), "Media/table-only draft was dropped")
        let cleared = try await reopened.execute(scope: scope, commandJSON: terminal("clear", id: "61000000-0000-4000-8000-000000000006", revision: 3, draftID: secondID))
        try check(cleared.revision == 4 && cleared.json.contains(#""draft":null"#), "Clear did not fence earlier draft")
        let consumedAgain = try await reopened.execute(scope: scope, commandJSON: consume)
        try check(consumedAgain.json == consumed.json, "Consume receipt lost after later edits")
        try await reopened.close()
        let final = try MessagingDraftBridge.open(path: path, context: context)
        let finalRead = try await final.execute(scope: scope, commandJSON: #"{"op":"read"}"#)
        try check(finalRead.revision == 4 && finalRead.json.contains(#""draft":null"#), "Clear was not durable")
        let threadSave = try await final.execute(scope: thread, commandJSON: save("61000000-0000-4000-8000-000000000001", revision: 0, document: nextDocument))
        try check(threadSave.revision == 1, "Operation IDs were incorrectly shared across threads")
        try await final.reload()
        let threadRead = try await final.execute(scope: thread, commandJSON: #"{"op":"read"}"#)
        try check(threadRead.json == threadSave.json, "Thread draft lost across reload")
        let cancellationGate = AsyncStream<Void>.makeStream()
        let cancelled = Task {
            for await _ in cancellationGate.stream { break }
            return try await final.execute(scope: otherChat, commandJSON: save("61000000-0000-4000-8000-000000000007", revision: 0, document: nextDocument))
        }
        cancelled.cancel()
        cancellationGate.continuation.finish()
        do {
            _ = try await cancelled.value
            throw CheckFailure(message: "Cancelled draft task committed")
        } catch is CancellationError {}
        let untouched = try await final.execute(scope: otherChat, commandJSON: #"{"op":"read"}"#)
        try check(untouched.revision == 0, "Cancellation changed another chat")
        try await final.close()
        do {
            _ = try MessagingDraftBridge.open(path: path, context: .init(accountID: "another-owner", actorID: context.actorID))
            throw CheckFailure(message: "Foreign owner opened database")
        } catch let error as MessagingDraftBridgeError {
            try check(error.code == "permission_denied", "Wrong owner did not fail closed")
        }
        print("PASS consume/clear receipt durability, late autosave fences, structural-only draft and thread reload")
        print("MessagingDraftParity: 3 scenario groups passed; native UI remains unchanged")
    }
}
