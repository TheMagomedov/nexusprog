import Foundation
import NexusNetworking

public typealias CallSignalingInboundHandler =
    @Sendable (CallSignalingInboundEvent) async -> Void
public typealias CallSignalingDisconnectHandler =
    @Sendable (_ shouldReconnect: Bool) async -> Void
public typealias CallSignalingAccessTokenProvider =
    @Sendable (_ sessionID: String) async -> CallSensitiveString?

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
    private let inboundHandler: CallSignalingInboundHandler
    private let disconnectHandler: CallSignalingDisconnectHandler
    private let mandatoryUpdateRelay: MandatoryUpdateRelay
    private var task: (any CallSignalingWebSocket)?
    private var receiveTask: Task<Void, Never>?
    private var sessionID: String?
    private var connectingIdentity: ConnectionIdentity?
    private var activeIdentity: ConnectionIdentity?
    private var lifecycleGeneration: UInt64 = 0

    public init(
        session: URLSession? = nil,
        accessTokenProvider: CallSignalingAccessTokenProvider? = nil,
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
        mandatoryUpdateRelay: MandatoryUpdateRelay = MandatoryUpdateRelay(),
        inboundHandler: @escaping CallSignalingInboundHandler,
        disconnectHandler: @escaping CallSignalingDisconnectHandler = { _ in }
    ) {
        self.webSocketFactory = webSocketFactory
        openObserver = nil
        self.accessTokenProvider = accessTokenProvider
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
            if let accessTokenProvider {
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
            } else {
                subprotocols = configuration.subprotocols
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
            CallWebSocketClosePolicy.latchMandatoryUpdateImmediatelyIfNeeded(
                closeCode: closeCode,
                relay: mandatoryUpdateRelay
            )
            let shouldNotify = !Task.isCancelled
            let shouldReconnect = CallWebSocketClosePolicy.shouldReconnect(
                closeCode: closeCode
            )
            _ = nextGeneration()
            task = nil
            activeIdentity = nil
            receiveTask = nil
            if shouldNotify { await disconnectHandler(shouldReconnect) }
            return
        }
        if isActive(webSocket, identity: identity) {
            _ = nextGeneration()
            task = nil
            activeIdentity = nil
            receiveTask = nil
        }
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
