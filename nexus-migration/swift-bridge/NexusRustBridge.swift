import Foundation
import NexusRustC

enum NexusBridgeError: Error, Equatable {
    case transportOutcomeUnknown
    case invalidResponse
    case invalidCommand
    case noSession
    case alreadyOpen
    /// The old account may have committed an operation already in flight. Its
    /// result must not update the newly selected account's UI.
    case sessionChanged
    case operation(String, reloadRequired: Bool)
}

/// Decode only routing fields. Foundation JSONSerialization would eagerly
/// convert opaque future snapshot numbers and can reject valid 400-digit values.
private struct WireEnvelope: Decodable {
    struct ResultHeader: Decodable { let session: UInt64? }
    struct Failure: Decodable { let code: String; let reload_required: Bool }
    let version: Int
    let ok: Bool
    let result: ResultHeader?
    let error: Failure?
}

/// A cancellation ticket is checked atomically immediately before starting C.
/// Cancellation after this boundary does not pretend a committed write vanished.
private final class WorkTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    func begin() -> Bool { lock.withLock { !cancelled } }
}

private final class SessionEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    func current() -> UInt64 { lock.withLock { value } }
    func matches(_ expected: UInt64) -> Bool { lock.withLock { value == expected } }
    func invalidate() { lock.withLock { value += 1 } }
}

/// Only this worker touches the integer Rust session handle. It is never exposed
/// to views. Rust additionally serializes calls and holds the storage owner lock.
private final class RustWorker: @unchecked Sendable {
    private let queue: DispatchQueue
    private var session: UInt64?
    let epoch = SessionEpoch()

    init(target: DispatchQueue? = nil) {
        queue = DispatchQueue(label: "chat.nexus.independent-core", qos: .userInitiated, target: target)
    }

    func execute(_ payload: Data, opening: Bool, generation: UInt64, ticket: WorkTicket) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard epoch.matches(generation) else { throw NexusBridgeError.sessionChanged }
                    guard ticket.begin() else { throw CancellationError() }
                    guard var command = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
                        throw NexusBridgeError.invalidCommand
                    }
                    if opening {
                        guard session == nil else { throw NexusBridgeError.alreadyOpen }
                        guard command["op"] as? String == "open" else { throw NexusBridgeError.invalidCommand }
                    } else {
                        guard let session else { throw NexusBridgeError.noSession }
                        guard command["session"] == nil,
                              command["op"] as? String != "open",
                              command["op"] as? String != "close" else { throw NexusBridgeError.invalidCommand }
                        command["session"] = session
                    }
                    let request = try JSONSerialization.data(withJSONObject: ["version": 1, "command": command], options: [.sortedKeys])
                    let response = try Self.call(request)
                    let envelope = try Self.envelope(response)
                    if opening {
                        guard let handle = envelope.result?.session else { throw NexusBridgeError.invalidResponse }
                        session = handle
                    }
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func close() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    if let session {
                        let request = try JSONSerialization.data(withJSONObject: ["version": 1, "command": ["op": "close", "session": session]])
                        do { _ = try Self.envelope(Self.call(request)) }
                        catch NexusBridgeError.operation("session_closed", reloadRequired: false) {
                            // A prior close may have committed while its response
                            // was lost. A stale handle confirms it is now closed.
                        }
                        self.session = nil
                    }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    deinit {
        // No pending closure can outlive this object's final release because
        // queued closures retain it. A discarded open adapter releases its lock.
        if let session {
            queue.async {
                if let request = try? JSONSerialization.data(withJSONObject: ["version": 1, "command": ["op": "close", "session": session]]) {
                    _ = try? Self.call(request)
                }
            }
        }
    }

    private static func call(_ request: Data) throws -> Data {
        precondition(!Thread.isMainThread, "Rust storage must run outside the UI thread")
        let response = request.withUnsafeBytes { buffer in
            nexus_bridge_call(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard response != 0 else { throw NexusBridgeError.transportOutcomeUnknown }
        defer { _ = nexus_bridge_response_release(response) }
        let count = nexus_bridge_response_size(response)
        guard count > 0, count <= 72 * 1024 * 1024 else { throw NexusBridgeError.invalidResponse }
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in
            nexus_bridge_response_copy(response, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard status == 0 else { throw NexusBridgeError.transportOutcomeUnknown }
        return bytes
    }

    private static func envelope(_ bytes: Data) throws -> WireEnvelope {
        let value: WireEnvelope
        do { value = try JSONDecoder().decode(WireEnvelope.self, from: bytes) }
        catch { throw NexusBridgeError.invalidResponse }
        guard value.version == 1 else { throw NexusBridgeError.invalidResponse }
        if !value.ok {
            guard let error = value.error else { throw NexusBridgeError.invalidResponse }
            throw NexusBridgeError.operation(error.code, reloadRequired: error.reload_required)
        }
        return value
    }
}

/// Results resume on MainActor. Closing invalidates queued work immediately;
/// in-flight results from the former account cannot be applied to the UI.
@MainActor
final class NexusRustBridge {
    private let worker: RustWorker

    init() { worker = RustWorker() }

    #if NEXUS_BRIDGE_TESTING
    /// Deterministic scheduling fixture; production always creates its own queue.
    init(testWorkerTarget: DispatchQueue) { worker = RustWorker(target: testWorkerTarget) }
    #endif

    func open(path: String, account: String, actor: String) async throws -> Data {
        let payload = try JSONSerialization.data(withJSONObject: ["op": "open", "path": path, "account": account, "actor": actor])
        return try await submit(payload, opening: true)
    }

    /// A versioned command body, without session/version. This prototype accepts
    /// only the explicit typed command set documented in README.
    func execute(_ command: [String: Any]) async throws -> Data {
        try await submit(JSONSerialization.data(withJSONObject: command, options: [.sortedKeys]), opening: false)
    }

    func close() async throws {
        worker.epoch.invalidate()
        try await worker.close()
    }

    private func submit(_ command: Data, opening: Bool) async throws -> Data {
        let generation = worker.epoch.current()
        let ticket = WorkTicket()
        do {
            let value = try await withTaskCancellationHandler {
                if Task.isCancelled { ticket.cancel() }
                return try await worker.execute(command, opening: opening, generation: generation, ticket: ticket)
            } onCancel: { ticket.cancel() }
            guard worker.epoch.matches(generation) else { throw NexusBridgeError.sessionChanged }
            return value
        } catch {
            guard worker.epoch.matches(generation) else { throw NexusBridgeError.sessionChanged }
            throw error
        }
    }
}
