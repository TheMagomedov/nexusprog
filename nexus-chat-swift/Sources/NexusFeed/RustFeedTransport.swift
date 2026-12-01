import Foundation
#if canImport(NexusRustC)
import NexusRustC
#elseif NEXUS_RUST_FEED
#error("Nexus Feed requires the independent Rust C bridge")
#endif

/// Routing fields only: opaque future document fields never pass through
/// Foundation's eager JSON number conversion on their way back to storage.
struct RustFeedEnvelope<Value: Decodable>: Decodable {
    struct Payload: Decodable { let revision: UInt64; let value: Value }
    let result: Payload
}

private struct RustFeedHeader: Decodable {
    struct Result: Decodable { let session: UInt64? }
    struct Failure: Decodable { let code: String; let reload_required: Bool; let message: String? }
    let version: Int
    let ok: Bool
    let result: Result?
    let error: Failure?
}

private enum RustFeedTransportError: Error {
    case operation(String, reload: Bool, message: String?), unknownOutcome, invalidResponse, revoked
}

private final class RustFeedTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    func begin() -> Bool { lock.withLock { !cancelled } }
}

/// This queue is the sole owner of the native handle. Requests cannot overtake
/// one another while Swift actors suspend, and storage never blocks the UI.
final class RustFeedTransport: @unchecked Sendable {
    private let queue = DispatchQueue(label: "chat.nexus.feed.rust", qos: .userInitiated)
    private let lock = NSLock()
    private var revoked = false
    private let opening: Data
    private var session: UInt64?
    private var uncertain = false

    init(opening: Data) { self.opening = opening }

    func execute(_ command: Data) async throws -> Data {
        let ticket = RustFeedTicket()
        return try await withTaskCancellationHandler {
            if Task.isCancelled { ticket.cancel() }
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    do {
                        guard !lock.withLock({ revoked }) else { throw RustFeedTransportError.revoked }
                        guard ticket.begin() else { throw CancellationError() }
                        guard var body = try JSONSerialization.jsonObject(with: command) as? [String: Any] else { throw RustFeedTransportError.invalidResponse }
                        if uncertain, body["op"] as? String == "document_call",
                           let command = body["command"] as? [String: Any], command["op"] as? String == "snapshot" {
                            // A user refresh reconciles durable state after a
                            // failed/unknown write. The failed mutation itself
                            // is never replayed, so publication stays idempotent.
                            body = ["op": "document_reload"]
                        }
                        let isReload = body["op"] as? String == "document_reload"
                        guard !uncertain || isReload else { throw RustFeedTransportError.unknownOutcome }
                        if session == nil {
                            let response: Data
                            do { response = try Self.call(opening) }
                            catch { uncertain = true; throw error }
                            guard let handle = try Self.header(response).result?.session else {
                                uncertain = true
                                throw RustFeedTransportError.invalidResponse
                            }
                            session = handle
                        }
                        body["session"] = session
                        let response: Data
                        do {
                            try enrichLocale(&body)
                            let request = try JSONSerialization.data(withJSONObject: ["version": 1, "command": body], options: [.sortedKeys])
                            response = try Self.call(request)
                            _ = try Self.header(response)
                        } catch RustFeedTransportError.operation(let code, let reload, let message) {
                            uncertain = reload
                            throw RustFeedTransportError.operation(code, reload: reload, message: message)
                        } catch {
                            // The write could have committed. Never retry it or
                            // allow another write until explicit reconciliation.
                            uncertain = true
                            throw error
                        }
                        if isReload { uncertain = false }
                        guard !lock.withLock({ revoked }) else { throw RustFeedTransportError.revoked }
                        continuation.resume(returning: response)
                    } catch { continuation.resume(throwing: Self.map(error)) }
                }
            }
        } onCancel: { ticket.cancel() }
    }

    private struct Candidate: Decodable {
        let id: String; let title: String; let body: String; let tags: [String]; let author: FeedAuthor
    }
    private struct Candidates: Decodable { let revision: UInt64; let posts: [Candidate] }
    private struct History: Decodable {
        struct Preferences: Decodable { let recentSearches: [String]? }
        let preferences: Preferences
    }

    /// Foundation supplies locale matching inside the same serial work item as
    /// the query/mutation. No autosave or other action can slip between the
    /// candidate revision and its use by the authoritative Rust engine.
    private func enrichLocale(_ body: inout [String: Any]) throws {
        guard body["op"] as? String == "document_call", var command = body["command"] as? [String: Any], let session else { return }
        func read<T: Decodable>(_ op: String, as type: T.Type) throws -> RustFeedEnvelope<T>.Payload {
            let request = try JSONSerialization.data(withJSONObject: ["version": 1, "command": ["op": "document_call", "session": session, "command": ["op": op]]])
            let bytes = try Self.call(request)
            _ = try Self.header(bytes)
            return try JSONDecoder().decode(RustFeedEnvelope<T>.self, from: bytes).result
        }
        if command["op"] as? String == "page", let query = command["query"] as? [String: Any] {
            let search = (query["search"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = query["tag"] as? String
            if !search.isEmpty || tag != nil {
                let candidates = try read("search_candidates", as: Candidates.self)
                command["localeMatchPostIDs"] = candidates.value.posts.filter { post in
                    (tag == nil || post.tags.contains { $0.caseInsensitiveCompare(tag ?? "") == .orderedSame })
                        && (search.isEmpty || ([post.title, post.body, post.author.name] + post.tags).contains { $0.localizedCaseInsensitiveContains(search) })
                }.map(\.id)
                command["matchRevision"] = candidates.revision
            }
        } else if command["op"] as? String == "perform", let action = command["action"] as? [String: Any],
                  action["kind"] as? String == "remember_search", let text = action["text"] as? String {
            let history = try read("snapshot", as: History.self)
            let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            command["equalSearches"] = (history.value.preferences.recentSearches ?? []).filter { $0.caseInsensitiveCompare(normalized) == .orderedSame }
            command["matchRevision"] = history.revision
        }
        body["command"] = command
    }

    func close() async throws {
        lock.withLock { revoked = true }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    if let session {
                        let request = try JSONSerialization.data(withJSONObject: ["version": 1, "command": ["op": "document_close", "session": session]])
                        _ = try Self.header(Self.call(request))
                        self.session = nil
                    }
                    continuation.resume()
                } catch { continuation.resume(throwing: Self.map(error)) }
            }
        }
    }

    deinit {
        if let session {
            queue.async {
                if let request = try? JSONSerialization.data(withJSONObject: ["version": 1, "command": ["op": "document_close", "session": session]]) {
                    _ = try? Self.call(request)
                }
            }
        }
    }

    private static func header(_ bytes: Data) throws -> RustFeedHeader {
        let result: RustFeedHeader
        do { result = try JSONDecoder().decode(RustFeedHeader.self, from: bytes) }
        catch { throw RustFeedTransportError.invalidResponse }
        guard result.version == 1 else { throw RustFeedTransportError.invalidResponse }
        if !result.ok {
            guard let error = result.error else { throw RustFeedTransportError.invalidResponse }
            throw RustFeedTransportError.operation(error.code, reload: error.reload_required, message: error.message)
        }
        return result
    }

    static func validateServerResponse(account: String, read: Data, body: Data) throws -> Data {
        guard read.count <= 32_768, !body.isEmpty, body.count <= 8 * 1024 * 1024 else { throw FeedError.unavailable }
        let input: [String: Any] = ["version": 1, "command": [
            "op": "feed_server_read", "account": account, "read": try JSONSerialization.jsonObject(with: read),
            "body": try JSONSerialization.jsonObject(with: body)
        ]]
        return try call(JSONSerialization.data(withJSONObject: input))
    }

    static func transitionServerInteraction(intent: Data, previous: String?, activity: Data) throws -> Data {
        guard intent.count <= 4096, (previous?.utf8.count ?? 0) <= 2048, activity.count <= 4 * 1024 * 1024 else {
            throw FeedError.unavailable
        }
        let command: [String: Any] = [
            "op": "feed_server_interaction", "intent": try JSONSerialization.jsonObject(with: intent),
            "previous": previous as Any? ?? NSNull(), "activity": try JSONSerialization.jsonObject(with: activity)
        ]
        return try call(JSONSerialization.data(withJSONObject: ["version": 1, "command": command]))
    }

    private static func call(_ request: Data) throws -> Data {
        #if canImport(NexusRustC)
        precondition(!Thread.isMainThread)
        let handle = request.withUnsafeBytes { nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard handle != 0 else { throw RustFeedTransportError.unknownOutcome }
        defer { _ = nexus_bridge_response_release(handle) }
        let count = nexus_bridge_response_size(handle)
        guard count > 0, count <= 128 * 1024 * 1024 else { throw RustFeedTransportError.invalidResponse }
        var result = Data(count: count)
        let status = result.withUnsafeMutableBytes { nexus_bridge_response_copy(handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard status == 0 else { throw RustFeedTransportError.unknownOutcome }
        return result
        #else
        throw FeedError.unavailable
        #endif
    }

    private static func map(_ error: Error) -> Error {
        guard let transport = error as? RustFeedTransportError else { return error }
        switch transport {
        case .operation(let code, _, let message):
            switch code {
            case "permission_denied": return FeedError.permissionDenied
            case "not_found": return FeedError.notFound
            case "stale_cursor", "conflict", "stale_locale_matches": return FeedError.staleCursor
            case "invalid_document", "invalid_database", "unsupported_schema", "corrupt_storage", "invalid_feed_state": return FeedError.corruptStorage
            case "invalid_input", "invalid_feed_operation", "invalid_identifier": return FeedError.invalidInput(message ?? "Проверьте текст, вложения и выбранные параметры.")
            case "session_closed": return FeedError.unavailable
            default: return FeedError.storage
            }
        case .revoked: return CancellationError()
        case .unknownOutcome: return FeedError.storage
        case .invalidResponse: return FeedError.corruptStorage
        }
    }
}


/// Validates authenticated server responses using the independent Rust Feed contract.
public enum FeedServerReadValidation {
    public static func validate(account: String, read: Data, response: Data) throws -> Data {
        try RustFeedTransport.validateServerResponse(account: account, read: read, body: response)
    }
}


public enum FeedServerInteractionValidation {
    public static func transition(intent: Data, previous: String?, activity: Data) throws -> Data {
        try RustFeedTransport.transitionServerInteraction(intent: intent, previous: previous, activity: activity)
    }
}
