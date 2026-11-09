import Foundation
import Security
import NexusRustC

public enum NexusAuthBridgeError: Error, Sendable {
    case invalidAction
    case payloadTooLarge
    case invalidResponse
    /// A mutation may have executed. Reconcile; never blindly replay it.
    case transportOutcomeUnknown
    /// Only observational reads and close are allowed until a fresh restore.
    case reconciliationRequired
    case closed
    case randomUnavailable
}

public struct NexusAuthTicket: Codable, Sendable, Equatable {
    public let owner: [UInt8]
    public let generation: UInt64
    public let sequence: UInt64
    public let kind: String
}

public struct NexusAuthState: Decodable, Sendable {
    public let stage: String
    public let account_id: String?
    public let revision: UInt64?
    public let needs_authentication: Bool?
    public let recovery_reason: String?
    public let pending_write_failure: String?
}

public struct NexusAuthFailure: Decodable, Sendable {
    public let code: String
    public let retry_at_ms: UInt64?
    public let status: UInt16?
}

public struct NexusAuthEffectHeader: Decodable, Sendable {
    public let kind: String
    public let ticket: NexusAuthTicket?
}

private struct AuthEnvelope: Decodable {
    struct Result: Decodable {
        let session: UInt64?
        let state: NexusAuthState?
        let effect: NexusAuthEffectHeader?
        let failure: NexusAuthFailure?
        let closed: Bool?
    }
    struct Failure: Decodable { let code: String }
    let version: Int
    let ok: Bool
    let result: Result?
    let error: Failure?
}

/// An operation failure can still change the auth state. Preserve the complete
/// response; do not turn a domain failure into a thrown error and lose its state.
/// `raw` may contain credentials: only the HTTP/secure-vault executor may use it.
public struct NexusAuthReply: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let raw: Data
    public let state: NexusAuthState?
    public let effect: NexusAuthEffectHeader?
    public let failure: NexusAuthFailure?
    public let protocolFailure: String?
    fileprivate let openedHandle: UInt64?
    fileprivate let didClose: Bool

    public var description: String { "NexusAuthReply([REDACTED])" }
    public var debugDescription: String { description }

    fileprivate init(_ bytes: Data) throws {
        let envelope: AuthEnvelope
        do { envelope = try JSONDecoder().decode(AuthEnvelope.self, from: bytes) }
        catch { throw NexusAuthBridgeError.invalidResponse }
        guard envelope.version == 1,
              envelope.ok ? envelope.result != nil : envelope.error != nil else {
            throw NexusAuthBridgeError.invalidResponse
        }
        if let ticket = envelope.result?.effect?.ticket, ticket.owner.count != 32 {
            throw NexusAuthBridgeError.invalidResponse
        }
        raw = bytes
        state = envelope.result?.state
        effect = envelope.result?.effect
        failure = envelope.result?.failure
        protocolFailure = envelope.error?.code
        openedHandle = envelope.ok ? envelope.result?.session : nil
        didClose = envelope.result?.closed == true || envelope.error?.code == "session_closed"
    }
}

private enum AuthHandleKind: Sendable {
    case flow, session, durableFlow
    var callOperation: String {
        switch self {
        case .flow: return "server_auth_flow_call"
        case .session: return "server_auth_session_call"
        case .durableFlow: return "server_auth_durable_call"
        }
    }
    var closeOperation: String {
        switch self {
        case .flow: return "server_auth_flow_close"
        case .session: return "server_auth_session_close"
        case .durableFlow: return "server_auth_durable_close"
        }
    }
    var actions: Set<String> {
        switch self {
        case .flow:
            return ["read", "profile_capture", "invalidate", "send_code", "verify_code", "complete_profile",
                    "receive", "transport_unknown", "retry_current_user", "pending_credentials",
                    "prepare_credentials_write", "credentials_write_failed", "credentials_committed"]
        case .session:
            return ["read", "access_token", "begin_refresh", "begin_local_revocation",
                    "pending_vault_write", "vault_write_failed", "vault_committed",
                    "receive_refresh", "transport_unknown", "detach"]
        case .durableFlow:
            return ["read", "profile_capture", "pending_write", "send_code", "verify_code", "complete_profile",
                    "receive", "transport_unknown", "retry_current_user", "pending_readback_committed",
                    "pending_write_failed", "retry_pending_write", "request_cancel", "resume_deferred_request"]
        }
    }
}

private final class AuthCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    func mayStart() -> Bool { lock.withLock { !cancelled } }
}

/// Mutable handle state is accessed exclusively on this dedicated serial queue.
/// Once C starts, cancellation cannot discard a possibly committed response.
private final class AuthWorker: @unchecked Sendable {
    static let maximumBytes = 2 * 1024 * 1024
    private let queue = DispatchQueue(label: "chat.nexus.server-auth", qos: .userInitiated)
    private let kind: AuthHandleKind
    private var handle: UInt64?
    private var outcomeUnknown = false

    init(kind: AuthHandleKind) { self.kind = kind }

    func open(_ command: Data) async throws -> NexusAuthReply {
        try await perform { [self] in
            let reply = try Self.invoke(Self.frame(command))
            handle = reply.openedHandle
            return reply
        }
    }

    func call(_ action: Data) async throws -> NexusAuthReply {
        try await perform { [self] in
            guard let handle else { throw NexusAuthBridgeError.closed }
            guard action.count <= Self.maximumBytes else { throw NexusAuthBridgeError.payloadTooLarge }
            struct ActionHeader: Decodable { let action: String }
            guard let header = try? JSONDecoder().decode(ActionHeader.self, from: action),
                  kind.actions.contains(header.action) else { throw NexusAuthBridgeError.invalidAction }
            let observational = (kind == .durableFlow ? ["read", "profile_capture", "pending_write"] :
                                 ["read", "profile_capture", "access_token", "pending_credentials", "pending_vault_write",
                                  "credentials_write_failed", "vault_write_failed"]).contains(header.action)
            guard !outcomeUnknown || observational else { throw NexusAuthBridgeError.reconciliationRequired }
            // Retain the original JSON bytes, including UInt64 values. Never
            // round-trip action payloads through NSNumber/JSONSerialization.
            var command = Data("{\"op\":\"\(kind.callOperation)\",\"session\":\(handle),\"action\":".utf8)
            command.append(action)
            command.append(contentsOf: [0x7d])
            do { return try Self.invoke(Self.frame(command)) }
            catch {
                if !observational && Self.isUnknown(error) { outcomeUnknown = true }
                throw error
            }
        }
    }

    func close() async throws -> NexusAuthReply? {
        // Cleanup is not cancelled with a UI task. A failed/unknown close keeps
        // the handle so the caller can reconcile with another explicit close.
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard let handle else { continuation.resume(returning: nil); return }
                    let reply = try Self.invoke(Self.closeRequest(kind, handle))
                    if reply.didClose { self.handle = nil }
                    continuation.resume(returning: reply)
                } catch {
                    if Self.isUnknown(error) { outcomeUnknown = true }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func perform(_ operation: @escaping @Sendable () throws -> NexusAuthReply) async throws -> NexusAuthReply {
        let cancellation = AuthCancellation()
        return try await withTaskCancellationHandler {
            if Task.isCancelled { cancellation.cancel() }
            return try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard cancellation.mayStart() else { continuation.resume(throwing: CancellationError()); return }
                    do { continuation.resume(returning: try operation()) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { cancellation.cancel() }
    }

    deinit {
        // Queued operations retain this worker. At final release none can still
        // access handle; cleanup captures only its immutable value and kind.
        if let handle {
            let kind = kind
            queue.async { _ = try? Self.invoke(Self.closeRequest(kind, handle)) }
        }
    }

    private static func closeRequest(_ kind: AuthHandleKind, _ handle: UInt64) -> Data {
        frame(Data("{\"op\":\"\(kind.closeOperation)\",\"session\":\(handle)}".utf8))
    }
    private static func frame(_ command: Data) -> Data {
        var request = Data("{\"version\":1,\"command\":".utf8)
        request.append(command)
        request.append(contentsOf: [0x7d])
        return request
    }
    private static func isUnknown(_ error: Error) -> Bool {
        switch error {
        case NexusAuthBridgeError.transportOutcomeUnknown, NexusAuthBridgeError.invalidResponse: return true
        default: return false
        }
    }
    private static func invoke(_ request: Data) throws -> NexusAuthReply {
        guard !request.isEmpty, request.count <= maximumBytes else { throw NexusAuthBridgeError.payloadTooLarge }
        let response = request.withUnsafeBytes { pointer in
            nexus_bridge_call(pointer.bindMemory(to: UInt8.self).baseAddress, pointer.count)
        }
        guard response != 0 else { throw NexusAuthBridgeError.transportOutcomeUnknown }
        // Every allocated response is released, including size/copy/decode errors.
        defer { _ = nexus_bridge_response_release(response) }
        let count = nexus_bridge_response_size(response)
        guard count > 0, count <= maximumBytes else { throw NexusAuthBridgeError.invalidResponse }
        var bytes = Data(count: count)
        let copied = bytes.withUnsafeMutableBytes { pointer in
            nexus_bridge_response_copy(response, pointer.bindMemory(to: UInt8.self).baseAddress, pointer.count)
        }
        guard copied == 0 else { throw NexusAuthBridgeError.transportOutcomeUnknown }
        return try NexusAuthReply(bytes)
    }
}

public struct NexusAuthOpening: Sendable {
    public let bridge: NexusServerAuth?
    public let reply: NexusAuthReply
}

/// Own isolated auth adapter. It does not perform HTTP or write Keychain. Each
/// opening allocates a CSPRNG nonce; the instance cannot be rebound to an account.
/// Calls retain Rust's exact state/effect/failure response even after cancellation
/// once execution has begun. The platform must fence UI application by owner.
public actor NexusServerAuth {
    public nonisolated let ownerContext: NexusAuthOwnerContext
    private let worker: AuthWorker
    private init(worker: AuthWorker, ownerContext: NexusAuthOwnerContext) {
        self.worker = worker; self.ownerContext = ownerContext
    }

    public static func openFlow(generation: UInt64) async throws -> NexusAuthOpening {
        struct Open: Encodable { let op = "server_auth_flow_open"; let generation: UInt64; let nonce: [UInt8] }
        let worker = AuthWorker(kind: .flow)
        let reply = try await worker.open(JSONEncoder().encode(Open(generation: generation, nonce: freshNonce())))
        return NexusAuthOpening(bridge: reply.openedHandle.map { _ in NexusServerAuth(worker: worker, ownerContext: .flow) }, reply: reply)
    }

    /// Persistent flow identity and trusted boot evidence are distinct from this
    /// instance's freshly generated nonce. Neither API opens an account session.
    public static func openDurableFlow(flowID: Data, generation: UInt64, bootID: Data,
                                       nowMS: UInt64) async throws -> NexusAuthOpening {
        try validateFlowIdentity(flowID: flowID, bootID: bootID)
        struct Open: Encodable {
            let op = "server_auth_durable_open"
            let flow_id: [UInt8]; let nonce: [UInt8]; let generation: UInt64
            let boot_id: [UInt8]; let now_ms: UInt64
        }
        let worker = AuthWorker(kind: .durableFlow)
        let command = Open(flow_id: Array(flowID), nonce: try freshNonce(), generation: generation,
                           boot_id: Array(bootID), now_ms: nowMS)
        let reply = try await worker.open(JSONEncoder().encode(command))
        return NexusAuthOpening(bridge: reply.openedHandle.map { _ in NexusServerAuth(worker: worker, ownerContext: .durableFlow) }, reply: reply)
    }

    public static func restoreDurableFlow(flowID: Data, expectedRevision: UInt64, generation: UInt64,
                                          vaultBytes: Data, bootID: Data, nowMS: UInt64) async throws -> NexusAuthOpening {
        try validateFlowIdentity(flowID: flowID, bootID: bootID)
        guard !vaultBytes.isEmpty, vaultBytes.count <= 128 * 1024 else { throw NexusAuthBridgeError.payloadTooLarge }
        struct Open: Encodable {
            let op = "server_auth_durable_restore"
            let flow_id: [UInt8]; let expected_revision: UInt64; let generation: UInt64
            let nonce: [UInt8]; let vault_bytes: [UInt8]; let boot_id: [UInt8]; let now_ms: UInt64
        }
        let command = Open(flow_id: Array(flowID), expected_revision: expectedRevision, generation: generation,
                           nonce: try freshNonce(), vault_bytes: Array(vaultBytes), boot_id: Array(bootID), now_ms: nowMS)
        let worker = AuthWorker(kind: .durableFlow)
        let reply = try await worker.open(JSONEncoder().encode(command))
        return NexusAuthOpening(bridge: reply.openedHandle.map { _ in NexusServerAuth(worker: worker, ownerContext: .durableFlow) }, reply: reply)
    }

    public static func restoreSession(accountID: String, expectedRevision: UInt64, generation: UInt64,
                                      vaultBytes: Data, nowMS: UInt64) async throws -> NexusAuthOpening {
        guard vaultBytes.count <= 128 * 1024, accountID.utf8.count <= 128 else { throw NexusAuthBridgeError.payloadTooLarge }
        struct Open: Encodable {
            let op = "server_auth_session_restore"
            let account_id: String; let expected_revision: UInt64; let generation: UInt64
            let nonce: [UInt8]; let vault_bytes: [UInt8]; let now_ms: UInt64
        }
        let command = Open(account_id: accountID, expected_revision: expectedRevision, generation: generation,
                           nonce: try freshNonce(), vault_bytes: Array(vaultBytes), now_ms: nowMS)
        let worker = AuthWorker(kind: .session)
        let reply = try await worker.open(JSONEncoder().encode(command))
        return NexusAuthOpening(bridge: reply.openedHandle.map { _ in NexusServerAuth(worker: worker, ownerContext: .session) }, reply: reply)
    }

    public func call(action: Data) async throws -> NexusAuthReply { try await worker.call(action) }
    @discardableResult public func close() async throws -> NexusAuthReply? { try await worker.close() }

    private static func freshNonce() throws -> [UInt8] {
        for _ in 0..<3 {
            var nonce = [UInt8](repeating: 0, count: 16)
            let status = nonce.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            guard status == errSecSuccess else { throw NexusAuthBridgeError.randomUnavailable }
            if nonce.contains(where: { $0 != 0 }) { return nonce }
        }
        throw NexusAuthBridgeError.randomUnavailable
    }

    private static func validateFlowIdentity(flowID: Data, bootID: Data) throws {
        guard flowID.count == 16, flowID.contains(where: { $0 != 0 }),
              bootID.count == 16, bootID.contains(where: { $0 != 0 }) else { throw NexusAuthBridgeError.invalidAction }
    }
}
