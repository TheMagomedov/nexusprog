import Foundation
import os
import NexusRustC

struct MessagingStoreContext: Codable, Sendable {
    let accountID: String
    let actorID: String
}
struct MessagingStoreScope: Codable, Sendable {
    let accountID: String
    let actorID: String
    let chatID: String
    let threadID: String?
    let lane: String
    var draft: MessagingStoreDraftScope {
        .init(accountID: accountID, actorID: actorID, chatID: chatID, threadID: threadID)
    }
}
struct MessagingStoreDraftScope: Codable, Sendable {
    let accountID: String
    let actorID: String
    let chatID: String
    let threadID: String?
}
struct MessagingStoreBridgeError: Error, Sendable {
    let code: String
    let reloadRequired: Bool
}

/// Read-only advice for the exact account and attempted WS operation.
enum MessagingReceiptDecision: Equatable, Sendable, Decodable {
    case awaitReconciliation
    case refetchMessage(id: String, expectedChatID: String)
    case rejectedForOperation

    private enum CodingKeys: String, CodingKey { case action, messageID = "message_id", expectedChatID = "expected_chat_id" }
    init(from decoder: Decoder) throws {
        let record = try decoder.container(keyedBy: CodingKeys.self)
        switch try record.decode(String.self, forKey: .action) {
        case "await_reconciliation": self = .awaitReconciliation
        case "refetch_message": self = .refetchMessage(id: try record.decode(String.self, forKey: .messageID),
                                        expectedChatID: try record.decode(String.self, forKey: .expectedChatID))
        case "rejected_for_operation": self = .rejectedForOperation
        default: throw MessagingStoreBridgeError(code: "invalid_response", reloadRequired: false)
        }
    }
}

/// P6 qualification only. The application does not instantiate this adapter.
/// The actor serializes synchronous transactions; cancellation is checked before
/// entering Rust, never used to pretend an already committed write was undone.
actor MessagingStoreBridge {
    private struct Envelope: Decodable {
        struct Result: Decodable {
            let session: UInt64?
            let result_json: String?
            let closed: Bool?
            let qualification_only: Bool?
            let network_authorized: Bool?
        }
        struct Failure: Decodable { let code: String; let reload_required: Bool }
        let version: Int
        let ok: Bool
        let result: Result?
        let error: Failure?
    }
    private var session: UInt64?
    private let reloadRequired = OSAllocatedUnfairLock(initialState: false)

    static func open(path: String, context: MessagingStoreContext) throws -> MessagingStoreBridge {
        try Task.checkCancellation()
        let result = try call("{\"op\":\"messaging_open\",\"path\":\(try encoded(path)),\"context\":\(try encoded(context))}")
        guard let session = result.session, result.qualification_only == true, result.network_authorized == false else {
            throw failure("invalid_response", true)
        }
        return MessagingStoreBridge(session: session)
    }
    private init(session: UInt64) { self.session = session }
    deinit {
        if let session { _ = try? Self.call("{\"op\":\"messaging_close\",\"session\":\(session)}") }
    }

    func importPackage(path: String) throws -> String {
        try perform("messaging_import_package", fields: "\"source_path\":\(try Self.encoded(path))")
    }
    func draft(scope: MessagingStoreDraftScope, commandJSON: String) throws -> String {
        try perform("messaging_draft_call", fields: "\"scope\":\(try Self.encoded(scope)),\"command_json\":\(try Self.encoded(commandJSON))")
    }
    func enqueue(scope: MessagingStoreScope, operationID: String, expectedDraftRevision: UInt64,
                 draftID: String, atMilliseconds: Int64, messagesJSON: String) throws -> String {
        try perform("messaging_enqueue_from_draft", fields:
            "\"scope\":\(try Self.encoded(scope)),\"operation_id\":\(try Self.encoded(operationID)),\"expected_draft_revision\":\(expectedDraftRevision),\"draft_id\":\(try Self.encoded(draftID)),\"at_milliseconds\":\(atMilliseconds),\"documents_json\":\(try Self.encoded(messagesJSON))")
    }
    func history(scope: MessagingStoreScope, afterJSON: String? = nil, limit: Int = 50) throws -> String {
        try perform("messaging_history", fields: "\"scope\":\(try Self.encoded(scope)),\"after_json\":\(try Self.encoded(afterJSON)),\"limit\":\(limit)")
    }
    func outboxPage(afterJSON: String? = nil, limit: Int = 50) throws -> String {
        try perform("messaging_outbox_page", fields: "\"after_json\":\(try Self.encoded(afterJSON)),\"limit\":\(limit)")
    }
    func outboxExecute(scope: MessagingStoreScope, messageKey: String, operationID: String, commandJSON: String) throws -> String {
        try perform("messaging_outbox_execute", fields: "\"scope\":\(try Self.encoded(scope)),\"message_key\":\(try Self.encoded(messageKey)),\"operation_id\":\(try Self.encoded(operationID)),\"command_json\":\(try Self.encoded(commandJSON))")
    }
    /// Records the exact operation ID that the transport will put on the wire.
    /// The operations table reserves that ID across this account's messages.
    func beginLedgerAttempt(scope: MessagingStoreScope, messageKey: String, operationID: String,
                            expectedRevision: UInt64, token: String, atMilliseconds: Int64) throws -> String {
        struct Begin: Encodable {
            let op = "begin_attempt"
            let serverOperationID: String
            let expectedRevision: UInt64
            let token: String
            let atMilliseconds: Int64
        }
        let command = Begin(serverOperationID: operationID, expectedRevision: expectedRevision,
                            token: token, atMilliseconds: atMilliseconds)
        return try outboxExecute(scope: scope, messageKey: messageKey, operationID: operationID,
                                 commandJSON: Self.encoded(command))
    }

    /// requestAccountID is the account bound to the authenticated HTTP request.
    /// The v2 body contains no account ID and is never used as proof of ownership.
    func readOperationStatus(scope: MessagingStoreScope, messageKey: String, operationID: String,
                             requestAccountID: String, statusCode: UInt16, body: Data) throws -> MessagingReceiptDecision {
        struct Response: Decodable { let networkAuthorized: Bool; let decision: MessagingReceiptDecision }
        let content = body.count <= 16 * 1024 ? (String(data: body, encoding: .utf8) ?? "") : ""
        let result = try perform("messaging_read_operation_status", fields:
            "\"scope\":\(try Self.encoded(scope)),\"message_key\":\(try Self.encoded(messageKey))," +
            "\"operation_id\":\(try Self.encoded(operationID)),\"request_account_id\":\(try Self.encoded(requestAccountID))," +
            "\"http_status\":\(statusCode),\"body\":\(try Self.encoded(content))")
        let reply = try JSONDecoder().decode(Response.self, from: Data(result.utf8))
        guard !reply.networkAuthorized else { throw Self.failure("invalid_response", false) }
        return reply.decision
    }
    struct RecoveryPage: Decodable, Sendable {
        struct Candidate: Decodable, Sendable { let scope: MessagingStoreScope; let messageKey: String }
        let candidates: [Candidate]
        let nextKey: String?
        let networkAuthorized: Bool
    }
    func recoveryPage(afterKey: String?, limit: Int) throws -> RecoveryPage {
        let raw = try perform("messaging_recovery_page", fields: "\"after_key\":\(try Self.encoded(afterKey)),\"limit\":\(limit)")
        let page = try JSONDecoder().decode(RecoveryPage.self, from: Data(raw.utf8))
        guard !page.networkAuthorized else { throw Self.failure("invalid_response", false) }
        return page
    }

    func recoveryOperation(scope: MessagingStoreScope, messageKey: String) throws -> String? {
        struct Response: Decodable { let operationID: String?; let networkAuthorized: Bool }
        let fields = "\"scope\":\(try Self.encoded(scope)),\"message_key\":\(try Self.encoded(messageKey))"
        let raw = try perform("messaging_recovery_operation", fields: fields)
        let response = try JSONDecoder().decode(Response.self, from: Data(raw.utf8))
        guard !response.networkAuthorized else { throw Self.failure("invalid_response", false) }
        return response.operationID
    }

    /// This single command can execute synchronously inside the credential actor.
    /// Rust checks the same open session, committed attempt and both server reads
    /// again while holding its store lock. A close, superseding attempt or
    /// another confirmation therefore cannot apply this result to a newer row.
    func prepareWindowConfirmation(scope: MessagingStoreScope, messageKey: String, operationID: String,
                                   accountID: String, receipt: String, window: String) throws -> @Sendable () throws -> Bool {
        struct Evidence: Encodable {
            let operation_id: String
            let request_account_id: String
            let local_commit_id: String
            let at_milliseconds: Int64
            let receipt: String
            let window: String
        }
        struct Reply: Decodable { let accepted: Bool; let networkAuthorized: Bool }
        let evidence = Evidence(operation_id: operationID, request_account_id: accountID,
                                local_commit_id: UUID().uuidString, at_milliseconds: Int64(Date().timeIntervalSince1970 * 1000),
                                receipt: receipt, window: window)
        let fields = "\"scope\":\(try Self.encoded(scope)),\"message_key\":\(try Self.encoded(messageKey))," +
            "\"evidence\":\(try Self.encoded(evidence))"
        return try prepareCall("messaging_confirm_operation_window", fields: fields) { raw in
            let reply = try JSONDecoder().decode(Reply.self, from: Data(raw.utf8))
            guard !reply.networkAuthorized else { throw Self.failure("invalid_response", true) }
            return reply.accepted
        }
    }

    func reload() throws {
        try Task.checkCancellation()
        guard let session else { throw Self.failure("session_closed", false) }
        try reloadRequired.withLock { uncertain in
            uncertain = true
            let value = try Self.call("{\"op\":\"messaging_reload\",\"session\":\(session)}")
            struct Reload: Decodable { let reloaded: Bool }
            guard let raw = value.result_json,
                  try JSONDecoder().decode(Reload.self, from: Data(raw.utf8)).reloaded else {
                throw Self.failure("invalid_response", true)
            }
            uncertain = false
        }
    }
    func close() throws {
        guard let session else { return }
        try reloadRequired.withLock { uncertain in
            do {
                let value = try Self.call("{\"op\":\"messaging_close\",\"session\":\(session)}")
                guard value.closed == true else { throw Self.failure("invalid_response", true) }
            } catch let error as MessagingStoreBridgeError where error.code == "session_closed" {
                // The Rust session has already been retired.
            } catch {
                uncertain = true
                throw error
            }
        }
        self.session = nil
    }
    private func perform(_ op: String, fields: String) throws -> String {
        try prepareCall(op, fields: fields) { $0 }()
    }
    private func prepareCall<T: Sendable>(_ op: String, fields: String,
                                         decode: @escaping @Sendable (String) throws -> T) throws -> @Sendable () throws -> T {
        guard let session else { throw Self.failure("session_closed", false) }
        let command = "{\"op\":\"\(op)\",\"session\":\(session),\(fields)}"
        return { [self, reloadRequired] in
            defer { withExtendedLifetime(self) {} }
            try Task.checkCancellation()
            return try reloadRequired.withLock { uncertain in
                guard !uncertain else { throw Self.failure("reload_required", true) }
                do {
                    guard let raw = try Self.call(command).result_json else { throw Self.failure("invalid_response", true) }
                    return try decode(raw)
                } catch {
                    uncertain = (error as? MessagingStoreBridgeError)?.reloadRequired ?? true
                    throw error
                }
            }
        }
    }
    static func encoded<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
    private static func failure(_ code: String, _ reload: Bool) -> MessagingStoreBridgeError {
        .init(code: code, reloadRequired: reload)
    }
    private static func call(_ command: String) throws -> Envelope.Result {
        let bytes = Data("{\"version\":1,\"command\":\(command)}".utf8)
        let handle = bytes.withUnsafeBytes { buffer in
            nexus_bridge_call(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard handle != 0 else { throw failure("unknown_outcome", true) }
        defer { _ = nexus_bridge_response_release(handle) }
        let count = nexus_bridge_response_size(handle)
        guard count > 0, count <= 128 * 1024 * 1024 else { throw failure("invalid_response", true) }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            nexus_bridge_response_copy(handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard status == 0 else { throw failure("invalid_response", true) }
        let envelope: Envelope
        do { envelope = try JSONDecoder().decode(Envelope.self, from: data) }
        catch { throw failure("invalid_response", true) }
        guard envelope.version == 1 else { throw failure("invalid_response", true) }
        if let error = envelope.error { throw failure(error.code, error.reload_required) }
        guard envelope.ok, let result = envelope.result else { throw failure("invalid_response", true) }
        return result
    }
}
