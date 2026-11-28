import Foundation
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
    private var uncertain = false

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
    func reload() throws {
        try Task.checkCancellation()
        guard let session else { throw Self.failure("session_closed", false) }
        do {
            let value = try Self.call("{\"op\":\"messaging_reload\",\"session\":\(session)}")
            struct Reload: Decodable { let reloaded: Bool }
            guard let raw = value.result_json,
                  try JSONDecoder().decode(Reload.self, from: Data(raw.utf8)).reloaded else {
                throw Self.failure("invalid_response", true)
            }
            uncertain = false
        } catch { uncertain = true; throw error }
    }
    func close() throws {
        guard let session else { return }
        do {
            let value = try Self.call("{\"op\":\"messaging_close\",\"session\":\(session)}")
            guard value.closed == true else { throw Self.failure("invalid_response", true) }
            self.session = nil
        } catch let error as MessagingStoreBridgeError where error.code == "session_closed" {
            self.session = nil
        } catch { uncertain = true; throw error }
    }
    private func perform(_ op: String, fields: String) throws -> String {
        try Task.checkCancellation()
        guard let session else { throw Self.failure("session_closed", false) }
        guard !uncertain else { throw Self.failure("reload_required", true) }
        do {
            let reply = try Self.call("{\"op\":\"\(op)\",\"session\":\(session),\(fields)}")
            guard let raw = reply.result_json else { throw Self.failure("invalid_response", true) }
            return raw
        } catch {
            uncertain = (error as? MessagingStoreBridgeError)?.reloadRequired ?? true
            throw error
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
