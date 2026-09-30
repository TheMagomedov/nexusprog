import Foundation
import NexusDomain
import NexusNetworking
import NexusSecurity

public typealias CallSignalingInboundHandler =
    @Sendable (CallSignalingInboundEvent) async -> Void
public typealias CallSignalingDisconnectHandler =
    @Sendable (_ reason: CallSignalingDisconnectReason) async -> Void
public typealias CallSignalingAccessTokenProvider =
    @Sendable (_ sessionID: String) async -> CallSensitiveString?
public typealias CallSignalingCredentialProvider =
    @Sendable (_ sessionID: String) async -> CallSignalingConnectionCredential?

/// A typed terminal/transient outcome for the dedicated call-signaling socket.
/// Only a transport failure may reconnect automatically. Canonical server
/// close codes are deliberately terminal for this socket generation.
public enum CallSignalingDisconnectReason: Equatable, Sendable {
    case transient
    case sessionRevoked
    case superseded
    case updateRequired

    public var shouldReconnect: Bool { self == .transient }

    static func resolve(closeCode: Int) -> Self {
        switch closeCode {
        case 4_001: .sessionRevoked
        case 4_002: .superseded
        case 4_006: .updateRequired
        default: .transient
        }
    }
}

/// Secret-safe credential snapshot used to bind a call WebSocket to the exact
/// credential generation which opened it. The access token is used only for
/// the WebSocket subprotocol; the refresh token is retained only for an atomic
/// `invalidateActiveCredentialIfCurrent` comparison after close 4001.
public struct CallSignalingConnectionCredential: Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let accountID: AccountID
    let accessToken: CallSensitiveString
    let expectedRefreshToken: CallSensitiveString

    public init(activeCredential: ActiveCredential) throws {
        accountID = activeCredential.accountID
        accessToken = try CallSensitiveString(
            activeCredential.tokenPair.accessToken
        )
        expectedRefreshToken = try CallSensitiveString(
            activeCredential.tokenPair.refreshToken
        )
    }

    public var debugDescription: String {
        "CallSignalingConnectionCredential(accountID: \(accountID.rawValue), tokens: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

struct CallSignalingCredentialGeneration: Sendable {
    let accountID: AccountID
    let expectedRefreshToken: CallSensitiveString
}

/// Atomically translates a close-4001 signal into the same application-level
/// invalidation channel used by REST authentication failures. A token rotation
/// or account switch makes the old socket's comparison a no-op.
public actor CallSignalingSessionRevocationCoordinator {
    private let vault: any CredentialVault
    private let relay: AuthSessionInvalidationRelay

    public init(
        vault: any CredentialVault,
        relay: AuthSessionInvalidationRelay
    ) {
        self.vault = vault
        self.relay = relay
    }

    func invalidateIfCurrent(
        _ generation: CallSignalingCredentialGeneration
    ) async {
        let invalidated: Bool
        do {
            invalidated = try await vault.invalidateActiveCredentialIfCurrent(
                accountID: generation.accountID,
                expectedRefreshToken: generation.expectedRefreshToken
                    .withUnsafeValue { $0 }
            )
        } catch {
            // The vault contract permits throwing only after proving this
            // exact generation current. Keep presentation fail-closed.
            await emit(generation)
            return
        }
        guard invalidated else { return }
        await emit(generation)
    }

    private func emit(
        _ generation: CallSignalingCredentialGeneration
    ) async {
        await relay.emit(
            AuthSessionInvalidation(
                accountID: generation.accountID,
                reason: .callSignalingSessionRevoked
            )
        )
    }
}

protocol CallSignalingWebSocket: AnyObject, Sendable {
    var platformTask: URLSessionWebSocketTask? { get }
    var closeCodeValue: Int { get }

    func resume()
    func cancel(
        with closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    )
    func send(_ message: URLSessionWebSocketTask.Message) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
    func probeOpen(timeout: Duration) async throws
}

private final class LiveCallSignalingWebSocket: CallSignalingWebSocket,
    @unchecked Sendable
{
    let platformTask: URLSessionWebSocketTask?

    init(_ task: URLSessionWebSocketTask) {
        platformTask = task
    }

    var closeCodeValue: Int {
        platformTask?.closeCode.rawValue
            ?? URLSessionWebSocketTask.CloseCode.invalid.rawValue
    }

    func resume() {
        platformTask?.resume()
    }

    func cancel(
        with closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        platformTask?.cancel(with: closeCode, reason: reason)
    }

    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        guard let platformTask else {
            throw CallSignalingSessionError.notStarted
        }
        try await platformTask.send(message)
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        guard let platformTask else {
            throw CallSignalingSessionError.notStarted
        }
        return try await platformTask.receive()
    }

    func probeOpen(timeout: Duration) async throws {
        guard let platformTask else {
            throw CallSignalingSessionError.notStarted
        }
        let gate = WebSocketOpenGate()
        platformTask.sendPing { error in
            if error == nil {
                gate.succeed()
            } else {
                gate.fail()
            }
        }
        try await gate.wait(timeout: timeout)
    }
}

/// URLSession WebSocket transport with exactly one task per authenticated
/// session. URLSession handles RFC 6455 control-frame ping/pong automatically;
/// the backend's JSON ping/pong is handled explicitly before call decoding.
public actor URLSessionCallSignalingTransport: CallSignalingTransport {
    private typealias WebSocketFactory = @Sendable (
        _ url: URL,
        _ protocols: [String]
    ) -> any CallSignalingWebSocket

    private struct ConnectionIdentity: Equatable, Sendable {
        let generation: UInt64
        let sessionID: String
    }

    private let webSocketFactory: WebSocketFactory
    private let openObserver: WebSocketOpenObserver?
    private let accessTokenProvider: CallSignalingAccessTokenProvider?
    private let credentialProvider: CallSignalingCredentialProvider?
    private let sessionRevocationCoordinator:
        CallSignalingSessionRevocationCoordinator?
    private let inboundHandler: CallSignalingInboundHandler
    private let disconnectHandler: CallSignalingDisconnectHandler
    private let mandatoryUpdateRelay: MandatoryUpdateRelay
    private var task: (any CallSignalingWebSocket)?
    private var receiveTask: Task<Void, Never>?
    private var sessionID: String?
    private var connectingIdentity: ConnectionIdentity?
    private var activeIdentity: ConnectionIdentity?
    private var activeCredentialGeneration:
        CallSignalingCredentialGeneration?
    private var lifecycleGeneration: UInt64 = 0

    public init(
        session: URLSession? = nil,
        accessTokenProvider: CallSignalingAccessTokenProvider? = nil,
        credentialProvider: CallSignalingCredentialProvider? = nil,
        sessionRevocationCoordinator:
            CallSignalingSessionRevocationCoordinator? = nil,
        mandatoryUpdateRelay: MandatoryUpdateRelay = .processWide,
        inboundHandler: @escaping CallSignalingInboundHandler,
        disconnectHandler: @escaping CallSignalingDisconnectHandler = { _ in }
    ) {
        let resolvedSession: URLSession
        if let session {
            resolvedSession = session
            openObserver = nil
        } else {
            let observer = WebSocketOpenObserver()
            resolvedSession = URLSession(
                configuration:
                    NexusURLSessionFactory.liveWebSocketConfiguration(),
                delegate: observer,
                delegateQueue: nil
            )
            openObserver = observer
        }
        webSocketFactory = { url, protocols in
            LiveCallSignalingWebSocket(
                resolvedSession.webSocketTask(
                    with: url,
                    protocols: protocols
                )
            )
        }
        self.accessTokenProvider = accessTokenProvider
        self.credentialProvider = credentialProvider
        self.sessionRevocationCoordinator = sessionRevocationCoordinator
        self.mandatoryUpdateRelay = mandatoryUpdateRelay
        self.inboundHandler = inboundHandler
        self.disconnectHandler = disconnectHandler
    }

    init(
        webSocketFactory: @escaping @Sendable (
            _ url: URL,
            _ protocols: [String]
        ) -> any CallSignalingWebSocket,
        accessTokenProvider: CallSignalingAccessTokenProvider? = nil,
        credentialProvider: CallSignalingCredentialProvider? = nil,
        sessionRevocationCoordinator:
            CallSignalingSessionRevocationCoordinator? = nil,
        mandatoryUpdateRelay: MandatoryUpdateRelay = MandatoryUpdateRelay(),
        inboundHandler: @escaping CallSignalingInboundHandler,
        disconnectHandler: @escaping CallSignalingDisconnectHandler = { _ in }
    ) {
        self.webSocketFactory = webSocketFactory
        openObserver = nil
        self.accessTokenProvider = accessTokenProvider
        self.credentialProvider = credentialProvider
        self.sessionRevocationCoordinator = sessionRevocationCoordinator
        self.mandatoryUpdateRelay = mandatoryUpdateRelay
        self.inboundHandler = inboundHandler
        self.disconnectHandler = disconnectHandler
    }

    public func connect(configuration: CallSignalingConfiguration) async throws {
        try mandatoryUpdateRelay.requireCompatibleBuild()
        if let sessionID, sessionID != configuration.sessionID {
            throw CallSignalingSessionError.differentSessionAlreadyActive
        }
        if task != nil || connectingIdentity != nil { return }

        let identity = ConnectionIdentity(
            generation: nextGeneration(),
            sessionID: configuration.sessionID
        )
        sessionID = configuration.sessionID
        connectingIdentity = identity

        do {
            let subprotocols: [String]
            let credentialGeneration:
                CallSignalingCredentialGeneration?
            if let credentialProvider {
                guard let credential = await credentialProvider(
                    configuration.sessionID
                ), credential.accountID.rawValue == configuration.sessionID
                else {
                    throw CallSignalingSessionError.notStarted
                }
                try requireConnecting(identity)
                try mandatoryUpdateRelay.requireCompatibleBuild()
                subprotocols = [
                    "nexus.auth",
                    credential.accessToken.withUnsafeValue { $0 },
                ]
                credentialGeneration = CallSignalingCredentialGeneration(
                    accountID: credential.accountID,
                    expectedRefreshToken: credential.expectedRefreshToken
                )
            } else if let accessTokenProvider {
                guard let token = await accessTokenProvider(
                    configuration.sessionID
                ) else {
                    throw CallSignalingSessionError.notStarted
                }
                try requireConnecting(identity)
                try mandatoryUpdateRelay.requireCompatibleBuild()
                subprotocols = [
                    "nexus.auth",
                    token.withUnsafeValue { $0 },
                ]
                credentialGeneration = nil
            } else {
                subprotocols = configuration.subprotocols
                credentialGeneration = nil
            }

            try requireConnecting(identity)
            try mandatoryUpdateRelay.requireCompatibleBuild()
            let webSocket = webSocketFactory(
                configuration.url,
                subprotocols
            )
            let platformTask = webSocket.platformTask
            let openGate = platformTask.flatMap {
                openObserver?.register($0)
            }
            connectingIdentity = nil
            activeIdentity = identity
            activeCredentialGeneration = credentialGeneration
            task = webSocket
            webSocket.resume()

            do {
                if let openGate, let platformTask {
                    try await openGate.wait(timeout: .seconds(10))
                    openObserver?.unregister(platformTask)
                } else {
                    // An injected URLSession cannot be retrofitted with a
                    // delegate. A control-frame round trip still prevents
                    // `connect` from succeeding merely because `resume()` was
                    // called.
                    try await webSocket.probeOpen(timeout: .seconds(10))
                }
                try requireActive(webSocket, identity: identity)
                try mandatoryUpdateRelay.requireCompatibleBuild()
            } catch {
                if let platformTask {
                    openObserver?.unregister(platformTask)
                }
                webSocket.cancel(with: .goingAway, reason: nil)
                if isActive(webSocket, identity: identity) {
                    task = nil
                    activeIdentity = nil
                    activeCredentialGeneration = nil
                    sessionID = nil
                }
                throw error
            }

            receiveTask = Task { [weak self] in
                await self?.receiveLoop(webSocket, identity: identity)
            }
        } catch {
            if connectingIdentity == identity {
                connectingIdentity = nil
                sessionID = nil
            }
            if lifecycleGeneration != identity.generation {
                throw CancellationError()
            }
            throw error
        }
    }

    public func send(_ event: CallSignalingOutboundEvent) async throws {
        guard let task, let identity = activeIdentity else {
            throw CallSignalingSessionError.notStarted
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(event)
        do {
            try await task.send(.data(data))
            try requireActive(task, identity: identity)
        } catch {
            guard isActive(task, identity: identity) else {
                throw CancellationError()
            }
            throw error
        }
    }

    public func sendPong(_ payload: Data?) async throws {
        guard let task, let identity = activeIdentity else {
            throw CallSignalingSessionError.notStarted
        }
        let response: Data
        if let payload,
           case let .respond(value) = CallSignalingControlFrame.action(for: payload)
        {
            response = value
        } else {
            response = CallSignalingControlFrame.defaultPong()
        }
        do {
            try await task.send(.data(response))
            try requireActive(task, identity: identity)
        } catch {
            guard isActive(task, identity: identity) else {
                throw CancellationError()
            }
            throw error
        }
    }

    public func disconnect() async {
        _ = nextGeneration()
        connectingIdentity = nil
        activeIdentity = nil
        activeCredentialGeneration = nil
        receiveTask?.cancel()
        receiveTask = nil
        if let task {
            if let platformTask = task.platformTask {
                openObserver?.fail(platformTask)
                openObserver?.unregister(platformTask)
            }
            task.cancel(with: .goingAway, reason: nil)
        }
        task = nil
        sessionID = nil
    }

    private func receiveLoop(
        _ webSocket: any CallSignalingWebSocket,
        identity: ConnectionIdentity
    ) async {
        do {
            while !Task.isCancelled {
                let message = try await webSocket.receive()
                guard isActive(webSocket, identity: identity),
                      !Task.isCancelled
                else { return }
                let data: Data
                switch message {
                case let .data(value): data = value
                case let .string(value): data = Data(value.utf8)
                @unknown default: continue
                }
                guard data.count <= CallPayloadLimits.maximumSDPBytes
                    + CallPayloadLimits.maximumICECandidateBytes
                    + 64 * 1_024
                else { continue }
                switch CallSignalingControlFrame.action(for: data) {
                case let .respond(response):
                    try await webSocket.send(.data(response))
                    guard isActive(webSocket, identity: identity) else {
                        return
                    }
                    continue
                case .ignore:
                    continue
                case let .disconnect(reason):
                    webSocket.cancel(with: .goingAway, reason: nil)
                    await finishUnexpectedDisconnect(
                        webSocket,
                        identity: identity,
                        reason: reason,
                        shouldNotify: !Task.isCancelled
                    )
                    return
                case .forward:
                    break
                }
                guard let event = try? JSONDecoder.callWire.decode(
                    CallSignalingInboundEvent.self,
                    from: data
                ), isActive(webSocket, identity: identity)
                else { continue }
                await inboundHandler(event)
                guard isActive(webSocket, identity: identity) else {
                    return
                }
            }
        } catch {
            guard isActive(webSocket, identity: identity) else { return }
            let closeCode = webSocket.closeCodeValue
            await finishUnexpectedDisconnect(
                webSocket,
                identity: identity,
                reason: .resolve(closeCode: closeCode),
                shouldNotify: !Task.isCancelled
            )
            return
        }
        if isActive(webSocket, identity: identity) {
            _ = nextGeneration()
            task = nil
            activeIdentity = nil
            activeCredentialGeneration = nil
            receiveTask = nil
        }
    }

    private func finishUnexpectedDisconnect(
        _ webSocket: any CallSignalingWebSocket,
        identity: ConnectionIdentity,
        reason: CallSignalingDisconnectReason,
        shouldNotify: Bool
    ) async {
        guard isActive(webSocket, identity: identity) else { return }
        if reason == .updateRequired {
            mandatoryUpdateRelay.latchWebSocketClose4006Immediately()
        }
        let credentialGeneration = activeCredentialGeneration
        _ = nextGeneration()
        task = nil
        activeIdentity = nil
        activeCredentialGeneration = nil
        receiveTask = nil

        if reason == .sessionRevoked,
           let credentialGeneration,
           let sessionRevocationCoordinator
        {
            await sessionRevocationCoordinator.invalidateIfCurrent(
                credentialGeneration
            )
        }
        if shouldNotify { await disconnectHandler(reason) }
    }

    private func nextGeneration() -> UInt64 {
        lifecycleGeneration &+= 1
        return lifecycleGeneration
    }

    private func isCurrent(_ identity: ConnectionIdentity) -> Bool {
        lifecycleGeneration == identity.generation
            && sessionID == identity.sessionID
    }

    private func isActive(
        _ webSocket: any CallSignalingWebSocket,
        identity: ConnectionIdentity
    ) -> Bool {
        isCurrent(identity)
            && activeIdentity == identity
            && task === webSocket
    }

    private func requireConnecting(
        _ identity: ConnectionIdentity
    ) throws {
        guard isCurrent(identity), connectingIdentity == identity else {
            throw CancellationError()
        }
    }

    private func requireActive(
        _ webSocket: any CallSignalingWebSocket,
        identity: ConnectionIdentity
    ) throws {
        guard isActive(webSocket, identity: identity) else {
            throw CancellationError()
        }
    }
}

private enum WebSocketOpenError: Error, Sendable {
    case closed
    case timedOut
    case cancelled
}

/// A delegate callback may win the race before the actor begins awaiting it.
/// This one-shot gate preserves that result and resumes exactly once.
final class WebSocketOpenGate: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Void, WebSocketOpenError>?
    private var continuation: CheckedContinuation<Void, any Error>?
    private var timeoutTask: Task<Void, Never>?

    func wait(timeout: Duration) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let result {
                    lock.unlock()
                    continuation.resume(with: result.mapError { $0 as any Error })
                    return
                }
                self.continuation = continuation
                timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.finish(.failure(.timedOut))
                }
                lock.unlock()
            }
        } onCancel: { [weak self] in
            self?.finish(.failure(.cancelled))
        }
    }

    func succeed() { finish(.success(())) }
    func fail() { finish(.failure(.closed)) }

    private func finish(_ next: Result<Void, WebSocketOpenError>) {
        let pending: CheckedContinuation<Void, any Error>?
        let timeout: Task<Void, Never>?
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = next
        pending = continuation
        continuation = nil
        timeout = timeoutTask
        timeoutTask = nil
        lock.unlock()

        timeout?.cancel()
        pending?.resume(with: next.mapError { $0 as any Error })
    }
}

final class WebSocketOpenObserver: NSObject,
    URLSessionWebSocketDelegate, URLSessionTaskDelegate, @unchecked Sendable
{
    private let lock = NSLock()
    private var gates: [Int: WebSocketOpenGate] = [:]

    func register(_ task: URLSessionWebSocketTask) -> WebSocketOpenGate {
        let gate = WebSocketOpenGate()
        lock.lock()
        gates[task.taskIdentifier] = gate
        lock.unlock()
        return gate
    }

    func unregister(_ task: URLSessionWebSocketTask) {
        lock.lock()
        gates.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
    }

    func fail(_ task: URLSessionWebSocketTask) {
        gate(for: task.taskIdentifier)?.fail()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        _ = session
        _ = task
        _ = response
        _ = request
        // Access tokens are carried as a WebSocket subprotocol. Never let
        // Foundation replay that handshake to either a same-origin or a
        // cross-origin redirect target.
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        gate(for: webSocketTask.taskIdentifier)?.succeed()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        gate(for: webSocketTask.taskIdentifier)?.fail()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        guard error != nil else { return }
        gate(for: task.taskIdentifier)?.fail()
    }

    private func gate(for identifier: Int) -> WebSocketOpenGate? {
        lock.lock()
        let gate = gates[identifier]
        lock.unlock()
        return gate
    }
}

private extension JSONDecoder {
    static var callWire: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let standard = ISO8601DateFormatter()
            guard let date = fractional.date(from: value) ?? standard.date(from: value)
            else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unsupported ISO-8601 date"
                )
            }
            return date
        }
        return decoder
    }
}
