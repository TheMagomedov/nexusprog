import Foundation
import NexusRustC

/// P5 qualification adapter only. No native composer or application imports it.
struct MessagingDraftContext: Codable, Sendable {
    let accountID: String
    let actorID: String
}

struct MessagingDraftScope: Codable, Sendable {
    let accountID: String
    let actorID: String
    let chatID: String
    let threadID: String?
}

struct MessagingDraftBridgeError: Error, Sendable {
    let code: String
    let reloadRequired: Bool
}

struct MessagingDraftReply: Sendable {
    /// Kept as JSON bytes. Never roundtrip a document through Foundation Any,
    /// NSNumber or a narrowed model that drops future fields.
    let json: String
    let revision: UInt64
}

actor MessagingDraftBridge {
    private struct Envelope: Decodable {
        struct Result: Decodable {
            let session: UInt64?
            let result_json: String?
            let snapshot_json: String?
            let reloaded: Bool?
            let closed: Bool?
        }
        struct Failure: Decodable {
            let code: String
            let reload_required: Bool
        }
        let version: Int
        let ok: Bool
        let result: Result?
        let error: Failure?
    }
    private struct Revision: Decodable { let revision: UInt64 }
    private var session: UInt64?
    private var uncertain = false

    static func open(path: String, context: MessagingDraftContext) throws -> MessagingDraftBridge {
        try Task.checkCancellation()
        let json = "{\"op\":\"messaging_draft_open\",\"path\":\(try encoded(path)),\"context\":\(try encoded(context))}"
        let result = try call(json)
        guard let session = result.session else { throw failure("invalid_response", true) }
        return MessagingDraftBridge(session: session)
    }

    private init(session: UInt64) { self.session = session }

    deinit {
        if let session {
            _ = try? Self.call("{\"op\":\"messaging_draft_close\",\"session\":\(session)}")
        }
    }

    func execute(scope: MessagingDraftScope, commandJSON: String) throws -> MessagingDraftReply {
        try Task.checkCancellation()
        guard let session else { throw Self.failure("session_closed", false) }
        guard !uncertain else { throw Self.failure("reload_required", true) }
        // Encode the raw command as a string, so its nested contents cannot
        // inject envelope keys. Rust rejects duplicate keys before parsing it.
        let request = "{\"op\":\"messaging_draft_execute\",\"session\":\(session),\"scope\":\(try Self.encoded(scope)),\"command_json\":\(try Self.encoded(commandJSON))}"
        do {
            let value = try Self.call(request)
            guard let json = value.result_json else { throw Self.failure("invalid_response", true) }
            let revision = try JSONDecoder().decode(Revision.self, from: Data(json.utf8)).revision
            return MessagingDraftReply(json: json, revision: revision)
        } catch {
            if let error = error as? MessagingDraftBridgeError {
                uncertain = error.reloadRequired
            } else {
                uncertain = true
            }
            throw error
        }
    }

    func snapshot(scope: MessagingDraftScope) throws -> String {
        try Task.checkCancellation()
        guard let session else { throw Self.failure("session_closed", false) }
        guard !uncertain else { throw Self.failure("reload_required", true) }
        do {
            let result = try Self.call("{\"op\":\"messaging_draft_snapshot\",\"session\":\(session),\"scope\":\(try Self.encoded(scope))}")
            guard let value = result.snapshot_json else { throw Self.failure("invalid_response", true) }
            return value
        } catch {
            uncertain = (error as? MessagingDraftBridgeError)?.reloadRequired ?? true
            throw error
        }
    }

    func reload() throws {
        try Task.checkCancellation()
        guard let session else { throw Self.failure("session_closed", false) }
        do {
            let result = try Self.call("{\"op\":\"messaging_draft_reload\",\"session\":\(session)}")
            guard result.reloaded == true else { throw Self.failure("invalid_response", true) }
            uncertain = false
        } catch {
            uncertain = true
            throw error
        }
    }

    func close() throws {
        guard let session else { return }
        do {
            let result = try Self.call("{\"op\":\"messaging_draft_close\",\"session\":\(session)}")
            guard result.closed == true else { throw Self.failure("invalid_response", true) }
            self.session = nil
        } catch let error as MessagingDraftBridgeError where error.code == "session_closed" {
            // A prior close may have succeeded before its reply was lost.
            self.session = nil
        } catch {
            uncertain = true
            throw error
        }
    }

    static func encoded<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    private static func failure(_ code: String, _ reload: Bool) -> MessagingDraftBridgeError {
        MessagingDraftBridgeError(code: code, reloadRequired: reload)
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
        var result = Data(count: count)
        let status = result.withUnsafeMutableBytes { buffer in
            nexus_bridge_response_copy(handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard status == 0 else { throw failure("invalid_response", true) }
        let envelope: Envelope
        do { envelope = try JSONDecoder().decode(Envelope.self, from: result) }
        catch { throw failure("invalid_response", true) }
        guard envelope.version == 1 else { throw failure("invalid_response", true) }
        if let error = envelope.error { throw failure(error.code, error.reload_required) }
        guard envelope.ok, let value = envelope.result else { throw failure("invalid_response", true) }
        return value
    }
}
