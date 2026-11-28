import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusSecurity

private struct CheckFailure: Error { let reason: String }
private func check(_ value: Bool, _ reason: String) throws {
    if !value { throw CheckFailure(reason: reason) }
}

private let owner = "10000000-0000-4000-8000-000000000001"
private let chat = "10000000-0000-4000-8000-000000000002"
private let message = "10000000-0000-4000-8000-000000000003"
private let other = "10000000-0000-4000-8000-000000000004"
private let clientID = "client/e\u{301}"
private let operation = " raw/+%2B&Ж "

private struct Reply: Sendable {
    let status: Int
    let body: Data
    let beforeReply: (@Sendable () async throws -> Void)?
    init(_ status: Int, _ body: Data = Data(), beforeReply: (@Sendable () async throws -> Void)? = nil) {
        self.status = status
        self.body = body
        self.beforeReply = beforeReply
    }
}

private actor Script {
    static let shared = Script()
    private var replies: [Reply] = []
    private var paths: [String] = []
    private var expectedOperation = operation
    func start(_ steps: [Reply], operationID: String = operation) throws {
        try check(replies.isEmpty, "unconsumed requests")
        expectedOperation = operationID
        replies = steps
        paths = []
    }
    func finish(_ expected: [String]) throws {
        try check(replies.isEmpty && paths == expected, "unexpected HTTP calls: \(paths)")
    }
    func next(_ request: URLRequest) async throws -> Reply {
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw CheckFailure(reason: "missing URL")
        }
        paths.append(url.path)
        try check(url.host == "recovery.invalid" && request.httpMethod == "GET" && request.httpBody == nil,
                  "unexpected method or destination")
        try check(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-owner", "wrong bearer")
        if url.path == "/api/operations/status" {
            let query = parts.percentEncodedQuery ?? ""
            // The backend applies form-style query decoding exactly once.
            let decoded = String(query.dropFirst("operation_id=".count))
                .replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            try check(query.hasPrefix("operation_id=") && !query.contains("&")
                && decoded?.utf8.elementsEqual(expectedOperation.utf8) == true, "operation ID changed on the wire")
        } else {
            try check(url.path == "/api/messages/window/\(message)"
                && parts.queryItems == [URLQueryItem(name: "before_limit", value: "0"),
                                         URLQueryItem(name: "after_limit", value: "0")], "wrong canonical GET")
        }
        guard !replies.isEmpty else { throw CheckFailure(reason: "unscripted request") }
        let result = replies.removeFirst()
        try await result.beforeReply?()
        return result
    }
}

private final class ScriptedURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task {
            do {
                let reply = try await Script.shared.next(request)
                guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: reply.status,
                        httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else {
                    throw CheckFailure(reason: "invalid synthetic response")
                }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: reply.body)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }
    override func stopLoading() {}
}

private func receipt(_ status: String, operationID: String = operation) throws -> Data {
    let terminal = ["accepted", "rejected"].contains(status)
    let body: [String: Any] = [
        "schema_version": 2, "operation_id": operationID, "status": status,
        "reason": terminal ? "retained_receipt" : "receipt_unavailable", "terminal_receipt_found": terminal,
        "refetch_required": status != "rejected", "references": status == "accepted" ? ["message_id": message] : [:]
    ]
    return try JSONSerialization.data(withJSONObject: body)
}

private func window(_ edit: (inout [String: Any], inout [String: Any]) -> Void = { _,_ in }) throws -> Data {
    var row: [String: Any] = ["id": message, "chat_id": chat, "sender_id": owner, "client_temp_id": clientID,
                              "created_at": "2026-08-12T12:00:00Z", "status": "sent", "text": "Canonical"]
    var data: [String: Any] = ["target_message_id": message, "chat_id": chat, "has_older": false, "has_newer": false]
    edit(&data, &row)
    data["messages"] = [row]
    return try JSONSerialization.data(withJSONObject: data)
}

@main private struct MessagingOperationRecoveryChecks {
    static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-ws-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("outbox.sqlite").path
        let context = MessagingStoreContext(accountID: owner, actorID: owner)
        let scope = MessagingStoreScope(accountID: owner, actorID: owner, chatID: chat, threadID: nil, lane: "regular")
        let first = try MessagingStoreBridge.open(path: path, context: context)
        let draftID = "71000000-0000-4000-8000-000000000001"
        _ = try await first.draft(scope: scope.draft, commandJSON: """
            {"op":"save","operationID":"draft","expectedRevision":0,"atMilliseconds":1,"document":{"id":"\(draftID)","text":"local"}}
            """)
        let outgoing = """
            [{"accountID":"\(owner)","actorID":"\(owner)","chatID":"\(chat)","lane":"regular","messageKey":"local","clientID":"\(clientID)","order":{"timestamp":2,"namespace":-1,"id":1},"content":{"text":"local"},"future":{"retain":true}}]
            """
        _ = try await first.enqueue(scope: scope, operationID: "enqueue", expectedDraftRevision: 1,
            draftID: draftID, atMilliseconds: 2, messagesJSON: outgoing.dropLast() + "," + outgoing.dropFirst()
                .replacingOccurrences(of: "\"local\"", with: "\"stale\"")
                .replacingOccurrences(of: clientID, with: "client-stale")
                .replacingOccurrences(of: "\"id\":1", with: "\"id\":2"))
        _ = try await first.beginLedgerAttempt(scope: scope, messageKey: "local", operationID: operation,
            expectedRevision: 0, token: "first", atMilliseconds: 3)
        let originalOperation = "stale-original"
        _ = try await first.beginLedgerAttempt(scope: scope, messageKey: "stale", operationID: originalOperation,
            expectedRevision: 0, token: "old", atMilliseconds: 3)
        try await first.close() // No ACK was observed before process shutdown.
        let store = try MessagingStoreBridge.open(path: path, context: context)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let environment = try AppEnvironment(restBaseURL: URL(string: "https://recovery.invalid/api")!,
            realtimeURL: URL(string: "wss://recovery.invalid/ws")!, callSignalingURL: URL(string: "wss://recovery.invalid/calls")!,
            isProduction: false)
        let tokens = TokenPair(accessToken: "synthetic-owner", refreshToken: "synthetic-refresh")
        let vault = InMemoryCredentialVault(tokens: [AccountID(owner): tokens], activeAccountID: AccountID(owner))
        let recovery = MessagingOperationRecovery(store: store, vault: vault, environment: environment, session: session)
        let lookup = "/api/operations/status", canonical = "/api/messages/window/\(message)"
        let accepted = try Reply(200, receipt("accepted"))
        let prior = try await store.outboxPage()
        let fileBefore = try Data(contentsOf: URL(fileURLWithPath: path))
        for (replies, expected) in try [
            ([Reply(404)], MessagingOperationResult.awaitingReconciliation),
            ([Reply(200, receipt("unknown"))], .awaitingReconciliation),
            ([Reply(200, receipt("pending"))], .awaitingReconciliation),
            ([Reply(200, receipt("rejected"))], .rejectedForOperation),
            ([accepted, Reply(404)], .awaitingReconciliation),
            ([accepted, Reply(200, window { header,_ in header["target_message_id"] = other })], .awaitingReconciliation),
            ([accepted, Reply(200, window { header,_ in header["chat_id"] = other })], .awaitingReconciliation),
            ([accepted, Reply(200, window { _,row in row["chat_id"] = other })], .awaitingReconciliation),
            ([accepted, Reply(200, window { _,row in row["id"] = other })], .awaitingReconciliation),
            ([accepted, Reply(200, window { _,row in row["sender_id"] = other })], .awaitingReconciliation),
            ([accepted, Reply(200, window { _,row in row["client_temp_id"] = "client/é" })], .awaitingReconciliation),
            ([accepted, Reply(200, window { _,row in row["is_deleted"] = true })], .awaitingReconciliation),
            ([accepted, Reply(200, window { _,row in row["is_e2ee"] = true })], .awaitingReconciliation),
        ] {
            try await Script.shared.start(replies)
            try check(try await recovery.reconcile(scope: scope, messageKey: "local") == expected, "wrong disposition")
            try await Script.shared.finish(replies.count == 1 ? [lookup] : [lookup, canonical])
        }
        for changeAtWindow in [false, true] {
            let switchOwner: @Sendable () async -> Void = { await vault.setActiveAccountID(AccountID(other)) }
            let steps = changeAtWindow ? [accepted, try Reply(200, window(), beforeReply: switchOwner)]
                                       : [try Reply(200, receipt("accepted"), beforeReply: switchOwner)]
            try await Script.shared.start(steps)
            do {
                _ = try await recovery.reconcile(scope: scope, messageKey: "local")
                throw CheckFailure(reason: "account switch accepted")
            } catch NexusError.cancelled {}
            try await Script.shared.finish(changeAtWindow ? [lookup, canonical] : [lookup])
            await vault.setActiveAccountID(AccountID(owner))
        }
        try check(try await store.outboxPage() == prior && Data(contentsOf: URL(fileURLWithPath: path)) == fileBefore,
                  "inconclusive reads changed durable storage")
        // A previous read can finish while this owner's explicit reconciliation
        // and a new attempt have already superseded the original generation.
        let supersede: @Sendable () async throws -> Void = {
            _ = try await store.outboxExecute(scope: scope, messageKey: "stale", operationID: "explicit-proof",
                commandJSON: """
                {"op":"reconcile","outcome":"not_accepted","expectedRevision":2,"generation":1,"token":"old","atMilliseconds":4,"evidence":{"synthetic":"separate definitive proof"}}
                """)
            _ = try await store.beginLedgerAttempt(scope: scope, messageKey: "stale", operationID: "stale-new",
                expectedRevision: 3, token: "new", atMilliseconds: 5)
        }
        let staleWindow = try window { _, row in row["client_temp_id"] = "client-stale" }
        try await Script.shared.start([try Reply(200, receipt("accepted", operationID: originalOperation)),
            Reply(200, staleWindow, beforeReply: supersede)], operationID: originalOperation)
        try check(try await recovery.reconcile(scope: scope, messageKey: "stale") == .awaitingReconciliation,
                  "old reply accepted a superseding attempt")
        try await Script.shared.finish([lookup, canonical])
        try await Script.shared.start([accepted, try Reply(200, window())])
        let firstPage = try await recovery.resumePage(limit: 1)
        try check(firstPage.results.count == 1 && firstPage.results.first?.messageKey == "local"
            && firstPage.results.first?.result == .accepted && firstPage.nextKey == "local",
                  "queue discovery did not recover the canonical message")
        let secondPage = try await recovery.resumePage(afterKey: firstPage.nextKey, limit: 1)
        try check(secondPage.results.isEmpty && secondPage.nextKey == nil, "recovery cursor broke when confirmation advanced the revision")
        try await Script.shared.finish([lookup, canonical])
        try await store.close()
        let final = try MessagingStoreBridge.open(path: path, context: context)
        let finalHistory = try await final.history(scope: scope)
        let durable = try JSONSerialization.jsonObject(with: Data(finalHistory.utf8)) as? [String: Any]
        let records = durable?["messages"] as? [[String: Any]]
        let saved = records?.first { $0["messageKey"] as? String == "local" }
        let stale = records?.first { $0["messageKey"] as? String == "stale" }
        try check(stale != nil && stale?["serverID"] == nil, "superseding attempt inherited server identity")
        try check(saved?["serverID"] as? String == message && saved?["clientID"] as? String == clientID
            && saved?["messageKey"] as? String == "local" && saved?["delivered"] == nil && saved?["read"] == nil
            && (saved?["future"] as? [String: Bool])?["retain"] == true, "history identity or content changed")
        try await Script.shared.start([])
        let restarted = MessagingOperationRecovery(store: final, vault: vault, environment: environment, session: session)
        try check(try await restarted.reconcile(scope: scope, messageKey: "local") == .noEligibleAttempt,
                  "accepted row re-entered recovery")
        try await Script.shared.finish([])
        try await final.close()
        print("PASS real account-scoped HTTP pipeline → v2 receipt → authorized canonical GET → durable Rust outbox/history; lost ACK, restart, opaque IDs, mismatch and account-switch coverage")
    }
}
