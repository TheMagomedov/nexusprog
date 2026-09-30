import Foundation
import NexusDomain
import NexusNetworking

/// A deliberately small, normalized allowlist of ordinary realtime events.
/// These values are invalidation reasons only: consumers must reload the
/// authoritative projection over REST and must not apply the WebSocket body.
public enum MainRealtimeContentEvent:
    String, Sendable, Equatable, Hashable, CaseIterable
{
    case message
    case messageSent = "message_sent"
    case read
    case messageEdited = "message_edited"
    case messageDeleted = "message_deleted"
    case messageDelivered = "message_delivered"
    case reaction
    case chatMutation = "chat_mutation"
    case syncRequired = "sync_required"
    case sessionRevoked = "session_revoked"
    case userMutation = "user_mutation"
    case storyMutation = "story_mutation"
}

/// REST projections explicitly named by the verified `sync_required.scope`
/// envelope. Unknown bounded scope values remain in `rawSyncScopes`, while a
/// malformed scope container rejects the entire hint.
public enum MainRealtimeSyncScope:
    String, Sendable, Equatable, Hashable, CaseIterable
{
    case profile
    case chats
    case messages
    case unread
    case sessions
    case settings
    case stickers
    case gifs
}

/// Account-scoped signal that a REST-backed content projection may be stale.
/// `chatID == nil` means that the event was valid but did not carry a safe,
/// bounded chat identifier, so consumers may choose a broader refresh.
public struct MainRealtimeContentHint: Sendable, Equatable {
    public let sessionID: String
    public let event: MainRealtimeContentEvent
    public let sourceEvent: String
    public let chatID: String?
    public let syncScopes: Set<MainRealtimeSyncScope>
    /// Includes bounded future scope values that this build does not yet map to
    /// a typed projection. This keeps reset/sync parsing forward-compatible.
    public let rawSyncScopes: Set<String>

    init(
        sessionID: String,
        event: MainRealtimeContentEvent,
        sourceEvent: String? = nil,
        chatID: String?,
        syncScopes: Set<MainRealtimeSyncScope> = [],
        rawSyncScopes: Set<String> = []
    ) {
        self.sessionID = sessionID
        self.event = event
        self.sourceEvent = sourceEvent ?? event.rawValue
        self.chatID = chatID
        self.syncScopes = syncScopes
        self.rawSyncScopes = rawSyncScopes
    }
}

public typealias MainRealtimeContentHintHandler = @Sendable (
    MainRealtimeContentHint
) async -> Void

/// Connection readiness exposed to the authenticated-session owner. This
/// carries no payload, token, URL, or server error details. `connected` is
/// emitted only after the socket has completed the required protocol-v2
/// handshake and replay barrier, so it is safe to clear a transient
/// degraded-state notice and transmit application operations.
public enum MainRealtimeConnectionState: Sendable, Equatable {
    case connected
    case recovering
    /// The backend closed the access-token session with authoritative code
    /// 4001, even if the optional `session_revoked` JSON frame was lost.
    case sessionRevoked
}

public typealias MainRealtimeConnectionStateHandler = @Sendable (
    MainRealtimeConnectionState
) async -> Void

public typealias MainRealtimeControlHandler = @Sendable (
    RealtimeServerControl
) async -> Void

public typealias MainRealtimeOperationAcknowledgementHandler = @Sendable (
    RealtimeOperationAcknowledgement
) async -> Void

typealias MainRealtimeAcknowledgement = RealtimeEventAcknowledgement

extension RealtimeEventAcknowledgement {
    static func parse(object: [String: Any]) -> Self? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let event = RealtimeDurableEvent.parse(frame: data).first
        else { return nil }
        return try? Self(
            eventID: event.metadata.eventID,
            cursor: event.metadata.cursor
        )
    }

    var object: [String: Any] {
        [
            "event": "event_ack",
            "event_id": eventID,
            "cursor": cursor,
        ]
    }
}

enum CallReconnectBackoff {
    private static let schedule = [3.0, 6.0, 12.0, 24.0, 48.0, 60.0]

    static func seconds(attempt: Int, jitterUnit: Double) -> Double {
        let index = max(0, min(attempt, schedule.count - 1))
        let base = schedule[index]
        let unit = max(0, min(jitterUnit, 1))
        let factor = 0.85 + (unit * 0.30)
        return min(60, max(1, base * factor))
    }

    static func duration(attempt: Int) -> Duration {
        let delay = seconds(
            attempt: attempt,
            jitterUnit: Double.random(in: 0...1)
        )
        return .milliseconds(Int64((delay * 1_000).rounded()))
    }
}

enum CallWebSocketClosePolicy {
    static func disconnectReason(
        closeCode: Int
    ) -> CallSignalingDisconnectReason {
        .resolve(closeCode: closeCode)
    }

    static func shouldReconnect(closeCode: Int) -> Bool {
        // 4001 requires the owning auth/session layer to refresh or terminate
        // the session; retrying the same token is an authentication loop.
        // 4006 is server-authoritative update_required and must stop retries.
        // 4002 means a newer socket owns this same server session. Retrying it
        // would create a connection-eviction loop between the two sockets.
        disconnectReason(closeCode: closeCode).shouldReconnect
    }

    static func latchMandatoryUpdateIfNeeded(
        closeCode: Int,
        relay: MandatoryUpdateRelay
    ) async {
        guard closeCode == 4_006 else { return }
        await relay.latchWebSocketClose4006()
    }

    static func latchMandatoryUpdateImmediatelyIfNeeded(
        closeCode: Int,
        relay: MandatoryUpdateRelay
    ) {
        guard closeCode == 4_006 else { return }
        relay.latchWebSocketClose4006Immediately()
    }
}

/// Fail-closed protocol-v2 handshake policy. Transport readiness remains
/// independent: this gate authorizes application frames only after the server
/// has proved that the current socket supports the durable v2 contract.
struct MainRealtimeHandshakeGate {
    enum Decision: Equatable {
        case acceptConnected
        case forward
        case terminate
    }

    static let requiredCapabilities: Set<String> = [
        "operation_ack",
        "event_cursor",
        "replay",
    ]
    static let timeout: Duration = .seconds(10)

    private(set) var isEstablished = false
    private(set) var isTerminal = false

    mutating func evaluate(
        control: RealtimeServerControl?,
        claimsConnectedEvent: Bool = false
    ) -> Decision {
        guard !isTerminal else { return .terminate }

        if case let .connected(connected)? = control {
            guard !isEstablished,
                  connected.protocolVersion
                    == NexusBackendContract.webSocketProtocolVersion,
                  connected.capabilities.isSuperset(
                      of: Self.requiredCapabilities
                  ),
                  connected.eventCatalogVersion
                    == NexusBackendContract.webSocketEventCatalogVersion,
                  connected.contractIDs.contains(
                      NexusBackendContract.identifier
                  )
            else {
                isTerminal = true
                return .terminate
            }
            isEstablished = true
            return .acceptConnected
        }

        // A malformed connected frame is not an ordinary unknown frame, and
        // no application/control frame may precede the required handshake.
        guard isEstablished, !claimsConnectedEvent else {
            isTerminal = true
            return .terminate
        }
        return .forward
    }

    mutating func reset() {
        self = Self()
    }
}

/// Application operations are durable, but they are not valid transport
/// frames until both the protocol-v2 handshake and replay barrier complete.
/// Keeping this policy explicit prevents an actor-reentrancy window while the
/// URLSession open gate is suspended.
enum MainRealtimeOperationTransmissionPolicy {
    static func mayTransmit(
        socketAvailable: Bool,
        handshakeEstablished: Bool,
        awaitingReplayCompletion: Bool
    ) -> Bool {
        socketAvailable
            && handshakeEstablished
            && !awaitingReplayCompletion
    }
}

enum MainRealtimeReplayCompletionGate {
    /// A validated socket that never completes replay is not application-ready.
    /// This interval is long enough for a replay page while remaining below
    /// the ordinary operation timeout used by the UI.
    static let timeout: Duration = .seconds(15)

    static func shouldTerminate(
        socketMatches: Bool,
        handshakeEstablished: Bool,
        awaitingReplayCompletion: Bool,
        timerIsCurrent: Bool = true
    ) -> Bool {
        socketMatches
            && handshakeEstablished
            && awaitingReplayCompletion
            && timerIsCurrent
    }
}

/// Chooses the only safe transport action after an authoritative REST rebuild
/// has durably installed a replay-reset cursor. A direct application frame is
/// valid only on the exact socket phase that observed the reset; every other
/// configured phase must reconnect so the cursor is carried by the WebSocket
/// URL instead.
enum MainRealtimeReconciledCursorHandoffPolicy {
    enum Action: Equatable {
        case resumeCurrentSocket
        case reconnectTransport
        case transportUnavailable
        case sessionMismatch
    }

    static func action(
        transportConfigured: Bool,
        sessionMatches: Bool,
        socketAvailable: Bool,
        handshakeEstablished: Bool,
        awaitingReplayCompletion: Bool,
        resetObserved: Bool
    ) -> Action {
        guard transportConfigured else { return .transportUnavailable }
        guard sessionMatches else { return .sessionMismatch }
        guard socketAvailable,
              handshakeEstablished,
              awaitingReplayCompletion,
              resetObserved
        else { return .reconnectTransport }
        return .resumeCurrentSocket
    }
}

enum MainRealtimeURLBuilder {
    static func startURL(
        baseURL: URL,
        build: String,
        version: String,
        cursor: Int64?
    ) -> URL? {
        guard cursor.map({ $0 >= 0 }) ?? true,
              let approvedOrigin = CallWebSocketEndpointOrigin(
                  endpointURL: baseURL
              ),
              var components = URLComponents(
                  url: baseURL,
                  resolvingAgainstBaseURL: false
              )
        else { return nil }
        var items = [
            URLQueryItem(name: "build", value: build),
            URLQueryItem(name: "version", value: version),
            URLQueryItem(name: "platform", value: "ios"),
        ]
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: String(cursor)))
        }
        // Discard caller query items, especially query-token authentication;
        // the live monitor uses the WebSocket subprotocol instead.
        components.queryItems = items
        guard let url = components.url, approvedOrigin.contains(url)
        else { return nil }
        return url
    }

    static func replacingCursor(in url: URL, with cursor: Int64?) -> URL {
        guard var components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ) else { return url }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "cursor" }
        if let cursor {
            items.append(URLQueryItem(name: "cursor", value: String(cursor)))
        }
        components.queryItems = items
        return components.url ?? url
    }
}

/// Bounded, fail-closed decoder for content invalidation hints. It never
/// exposes a message payload, event receipt, sender, or other unverified state.
public enum MainRealtimeContentHintParser {
    public static let maximumFrameBytes = 64 * 1_024
    public static let maximumBatchItems = 64
    public static let maximumEventBytes = 64
    public static let maximumIdentifierBytes = 256
    public static let maximumScopeItems = 32
    public static let maximumScopeBytes = 32

    /// Distinguishes a forward-compatible unknown event from a malformed
    /// envelope that claimed a name already understood by this build.
    public static func recognizesEventName(_ rawValue: String) -> Bool {
        normalizedEvent(rawValue) != nil
    }

    public static func parse(
        frame data: Data,
        sessionID: String
    ) -> [MainRealtimeContentHint] {
        guard !data.isEmpty, data.count <= maximumFrameBytes,
              isValidIdentifier(sessionID),
              let value = try? JSONSerialization.jsonObject(with: data)
        else { return [] }

        if let object = value as? [String: Any] {
            return parse(object: object, sessionID: sessionID).map { [$0] } ?? []
        }
        guard let objects = value as? [[String: Any]],
              objects.count <= maximumBatchItems
        else { return [] }
        return objects.compactMap { parse(object: $0, sessionID: sessionID) }
    }

    static func parse(
        object: [String: Any],
        sessionID: String
    ) -> MainRealtimeContentHint? {
        guard isValidIdentifier(sessionID),
              JSONSerialization.isValidJSONObject(object),
              let encoded = try? JSONSerialization.data(withJSONObject: object),
              encoded.count <= maximumFrameBytes,
              let rawEvent = firstString(
                  in: object,
                  keys: ["event", "type", "action"]
              ), var scopes = syncScopes(in: object)
        else { return nil }

        let sourceEvent = rawEvent.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).lowercased().replacingOccurrences(of: "-", with: "_")
        guard rawEvent == rawEvent.trimmingCharacters(
            in: .whitespacesAndNewlines
        ), rawEvent.utf8.count <= maximumEventBytes,
        !containsControlCharacter(rawEvent) else { return nil }
        if sourceEvent == "gif_library_changed" {
            scopes = ParsedScopes(
                known: scopes.known.union([.gifs]),
                raw: scopes.raw.union(["gifs"])
            )
        } else if sourceEvent == "sticker_library_changed" {
            scopes = ParsedScopes(
                known: scopes.known.union([.stickers]),
                raw: scopes.raw.union(["stickers"])
            )
        }
        let normalized = normalizedEvent(rawEvent)
        let event = normalized ?? (scopes.raw.isEmpty ? nil : .syncRequired)
        guard let event else { return nil }
        // A sync envelope without at least one bounded scope does not authorize
        // a broad refresh invented by the client.
        guard event != .syncRequired || !scopes.raw.isEmpty else { return nil }

        return MainRealtimeContentHint(
            sessionID: sessionID,
            event: event,
            sourceEvent: sourceEvent,
            chatID: chatID(in: object),
            syncScopes: scopes.known,
            rawSyncScopes: scopes.raw
        )
    }

    private static func normalizedEvent(
        _ raw: String
    ) -> MainRealtimeContentEvent? {
        guard raw.utf8.count <= maximumEventBytes,
              !containsControlCharacter(raw)
        else { return nil }
        let event = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        switch event {
        case "message", "new_message", "message_created":
            return .message
        case "message_sent":
            return .messageSent
        case "read", "message_read", "messages_read", "chat_read",
             "read_receipt", "read_receipt_updated":
            return .read
        case "message_edited", "message_edit", "message_updated":
            return .messageEdited
        case "message_deleted", "message_delete", "message_removed":
            return .messageDeleted
        case "message_delivered", "delivered":
            return .messageDelivered
        case "reaction", "reaction_update", "message_reaction", "reaction_added",
             "reaction_removed", "reaction_updated",
             "message_reaction_added", "message_reaction_removed":
            return .reaction
        case "chat_mutation", "chat_created", "new_chat", "chat_updated",
             "chat_changed", "chat_deleted", "chat_removed", "chat_unread",
             "chat_archived", "chat_unarchived", "chat_member_added",
             "chat_member_removed", "chat_membership_updated", "chat_pinned",
             "chat_hidden", "chat_locked", "chat_settings_updated",
             "member_added", "member_updated", "member_removed",
             "message_pinned", "message_unpinned":
            return .chatMutation
        case "sync_required":
            return .syncRequired
        case "session_revoked", "kicked":
            return .sessionRevoked
        case "user_updated", "online_status":
            return .userMutation
        case "story_created", "story_deleted", "story_reacted",
             "story_reaction_deleted", "story_replied":
            return .storyMutation
        case "gif_library_changed", "sticker_library_changed":
            return .syncRequired
        default:
            return nil
        }
    }

    private struct ParsedScopes {
        let known: Set<MainRealtimeSyncScope>
        let raw: Set<String>
    }

    private static func syncScopes(
        in object: [String: Any]
    ) -> ParsedScopes? {
        guard let raw = object["scope"] else {
            return ParsedScopes(known: [], raw: [])
        }
        let values: [String]
        if let value = raw as? String {
            values = [value]
        } else if let value = raw as? [String] {
            guard value.count <= maximumScopeItems else { return nil }
            values = value
        } else {
            return nil
        }

        var result = Set<MainRealtimeSyncScope>()
        var rawResult = Set<String>()
        for value in values {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean == value, !clean.isEmpty,
                  clean.utf8.count <= maximumScopeBytes,
                  !containsControlCharacter(clean)
            else { return nil }
            rawResult.insert(clean.lowercased())
            if let scope = MainRealtimeSyncScope(rawValue: clean.lowercased()) {
                result.insert(scope)
            }
        }
        return ParsedScopes(known: result, raw: rawResult)
    }

    private static func chatID(in object: [String: Any]) -> String? {
        var containers = [object]
        let data = object["data"] as? [String: Any]
        if let data { containers.append(data) }
        if let message = object["message"] as? [String: Any] {
            containers.append(message)
        }
        if let nestedMessage = data?["message"] as? [String: Any] {
            containers.append(nestedMessage)
        }

        for container in containers {
            guard let candidate = firstString(
                in: container,
                keys: ["chat_id", "chatId"]
            ) else { continue }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidIdentifier(trimmed) { return trimmed }
        }
        return nil
    }

    private static func firstString(
        in object: [String: Any],
        keys: [String]
    ) -> String? {
        for key in keys {
            if let value = object[key] as? String { return value }
        }
        return nil
    }

    private static func isValidIdentifier(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= maximumIdentifierBytes
            && !containsControlCharacter(value)
    }

    private static func containsControlCharacter(_ value: String) -> Bool {
        value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
    }
}

#if os(iOS)
/// Single owner of the verified ordinary application WebSocket. Call events
/// continue through the call reducer; allowlisted content events emit only a
/// REST invalidation hint until the backend supplies a durable replay/ACK
/// contract.
public actor MainCallRealtimeMonitor: RealtimeDurableOperationSending {
    private struct Configuration: Sendable {
        let url: URL
        let sessionID: String
        let accessToken: CallSensitiveString
    }

    private struct PendingOperation {
        let id: UUID
        let operation: RealtimeDurableOperation
        let lifecycleGeneration: UInt64
        let continuation: CheckedContinuation<
            RealtimeOperationAcknowledgement,
            any Error
        >
        let timeout: Duration
        var timeoutTask: Task<Void, Never>?
        var needsTransmission: Bool
    }

    private static let maximumFrameBytes =
        CallPayloadLimits.maximumSDPBytes
        + CallPayloadLimits.maximumICECandidateBytes
        + 64 * 1_024

    private let session: URLSession
    private let openObserver: WebSocketOpenObserver?
    private let accessTokenProvider: CallSignalingAccessTokenProvider?
    private let operationStatusResolver:
        (any RealtimeOperationStatusResolving)?
    private let mandatoryUpdateRelay: MandatoryUpdateRelay
    private var inboundHandler: CallSignalingInboundHandler
    private var contentHintHandler: MainRealtimeContentHintHandler = { _ in }
    private var connectionStateHandler: MainRealtimeConnectionStateHandler = {
        _ in
    }
    private var durableEventCommitHandler: RealtimeDurableEventCommitHandler?
    private var controlHandler: MainRealtimeControlHandler = { _ in }
    private var operationAcknowledgementHandler:
        MainRealtimeOperationAcknowledgementHandler = { _ in }
    private var configuration: Configuration?
    private var appliedCursor: Int64?
    private var replayPageBlocked = false
    private var replayResetObserved = false
    private var awaitingReplayCompletion = false
    private var operationBindings: [String: RealtimeDurableOperation] = [:]
    private var pendingOperations: [String: PendingOperation] = [:]
    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var handshakeTimeoutTask: Task<Void, Never>?
    private var replayTimeoutTask: Task<Void, Never>?
    private var replayTimeoutGeneration: UInt64 = 0
    private var reconnectTask: Task<Void, Never>?
    private var reconnectTaskID: UUID?
    private var reconnectRequestedWhileRunning = false
    private var handshakeGate = MainRealtimeHandshakeGate()
    /// Invalidates every continuation that belongs to a stopped or replaced
    /// authenticated session, including work still suspended in a token
    /// provider or application callback.
    private var lifecycleGeneration: UInt64 = 0
    private var connectionAttemptID: UUID?

    public init(
        session: URLSession? = nil,
        accessTokenProvider: CallSignalingAccessTokenProvider? = nil,
        operationStatusResolver:
            (any RealtimeOperationStatusResolving)? = nil,
        inboundHandler: @escaping CallSignalingInboundHandler = { _ in },
        mandatoryUpdateRelay: MandatoryUpdateRelay = .processWide,
        durableEventCommitHandler: RealtimeDurableEventCommitHandler? = nil
    ) {
        if let session {
            self.session = session
            openObserver = nil
        } else {
            let observer = WebSocketOpenObserver()
            self.session = URLSession(
                configuration:
                    NexusURLSessionFactory.liveWebSocketConfiguration(),
                delegate: observer,
                delegateQueue: nil
            )
            openObserver = observer
        }
        self.accessTokenProvider = accessTokenProvider
        self.operationStatusResolver = operationStatusResolver
        self.mandatoryUpdateRelay = mandatoryUpdateRelay
        self.inboundHandler = inboundHandler
        self.durableEventCommitHandler = durableEventCommitHandler
    }

    public func setContentHintHandler(
        _ handler: @escaping MainRealtimeContentHintHandler
    ) async {
        contentHintHandler = handler
    }

    public func setConnectionStateHandler(
        _ handler: @escaping MainRealtimeConnectionStateHandler
    ) async {
        connectionStateHandler = handler
    }

    /// Installs the only callback that can authorize a protocol-v2 event ACK.
    /// It must return only after event deduplication, projection mutation and
    /// cursor persistence have committed atomically.
    public func setDurableEventCommitHandler(
        _ handler: RealtimeDurableEventCommitHandler?
    ) async {
        durableEventCommitHandler = handler
    }

    public func setControlHandler(
        _ handler: @escaping MainRealtimeControlHandler
    ) async {
        controlHandler = handler
    }

    public func setOperationAcknowledgementHandler(
        _ handler: @escaping MainRealtimeOperationAcknowledgementHandler
    ) async {
        operationAcknowledgementHandler = handler
    }

    /// Attaches the optional call reducer without changing ownership of the
    /// ordinary application socket. A failed or unavailable WebRTC runtime can
    /// therefore leave this as a no-op while chat invalidation hints continue.
    public func setCallInboundHandler(
        _ handler: @escaping CallSignalingInboundHandler
    ) async {
        inboundHandler = handler
    }

    public func start(
        baseURL: URL,
        build: String,
        version: String,
        sessionID: String,
        accessToken: CallSensitiveString,
        cursor: Int64? = nil
    ) async throws {
        try requireCompatibleBuildForConnection()
        guard cursor.map({ $0 >= 0 }) ?? true else {
            throw RealtimeProtocolError.invalidCursor
        }
        let priorCursor: Int64?
        if let configuration {
            guard configuration.sessionID == sessionID else {
                throw CallSignalingSessionError.differentSessionAlreadyActive
            }
            if socket != nil { return }
            priorCursor = appliedCursor
        } else {
            priorCursor = nil
        }
        guard let url = MainRealtimeURLBuilder.startURL(
            baseURL: baseURL,
            build: build,
            version: version,
            cursor: cursor
        ) else { throw CallWireError.invalidURL }
        configuration = Configuration(
            url: url,
            sessionID: sessionID,
            accessToken: accessToken
        )
        lifecycleGeneration &+= 1
        // `start` replaces the lifecycle even for the same session. Pending
        // continuations from the previous generation cannot be acknowledged
        // safely by the replacement socket.
        failAllPendingOperations(with: CancellationError())
        let startGeneration = lifecycleGeneration
        connectionAttemptID = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectTaskID = nil
        reconnectRequestedWhileRunning = false
        if let priorCursor, let cursor {
            appliedCursor = max(priorCursor, cursor)
        } else {
            appliedCursor = priorCursor ?? cursor
        }
        replayPageBlocked = false
        replayResetObserved = false
        awaitingReplayCompletion = false
        do {
            try await connectIfNeeded(
                expectedLifecycleGeneration: startGeneration
            )
        } catch {
            let connectionError = error
            if mandatoryUpdateRelay.isLatched {
                // A mandatory-update latch is terminal for this binary, even
                // when it won a race with an otherwise transient open error.
                // Never publish `recovering` or leave a reconnect source alive.
                stop()
                try mandatoryUpdateRelay.requireCompatibleBuild()
            }
            guard lifecycleGeneration == startGeneration,
                  configuration?.sessionID == sessionID
            else { throw CancellationError() }
            await connectionStateHandler(.recovering)
            if mandatoryUpdateRelay.isLatched {
                stop()
                try mandatoryUpdateRelay.requireCompatibleBuild()
            }
            guard lifecycleGeneration == startGeneration,
                  configuration?.sessionID == sessionID
            else { throw CancellationError() }
            scheduleReconnectIfNeeded(
                expectedLifecycleGeneration: startGeneration
            )
            throw connectionError
        }
    }

    public func stop() {
        lifecycleGeneration &+= 1
        connectionAttemptID = nil
        configuration = nil
        appliedCursor = nil
        replayPageBlocked = false
        replayResetObserved = false
        awaitingReplayCompletion = false
        handshakeGate.reset()
        operationBindings.removeAll(keepingCapacity: false)
        failAllPendingOperations(with: CancellationError())
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectTaskID = nil
        reconnectRequestedWhileRunning = false
        heartbeatTask?.cancel()
        heartbeatTask = nil
        handshakeTimeoutTask?.cancel()
        handshakeTimeoutTask = nil
        invalidateReplayCompletionTimeout()
        receiveTask?.cancel()
        receiveTask = nil
        if let socket {
            openObserver?.fail(socket)
            openObserver?.unregister(socket)
            socket.cancel(with: .goingAway, reason: nil)
        }
        socket = nil
    }

    /// Atomically hands a cursor committed by the authoritative REST rebuild
    /// back to the transport. Returning means either the resume frame was sent
    /// on the exact reset-blocked socket, or a preserving reconnect was arranged
    /// and will carry the cursor in its URL. Transient send failures are consumed
    /// only after entering that reconnect path; stopped lifecycles still throw.
    public func handoffReconciledCursor(
        _ cursor: Int64,
        expectedSessionID: String
    ) async throws {
        guard cursor >= 0 else { throw RealtimeProtocolError.invalidCursor }

        let configuredSessionID = configuration?.sessionID
        let action = MainRealtimeReconciledCursorHandoffPolicy.action(
            transportConfigured: configuredSessionID != nil,
            sessionMatches: configuredSessionID == expectedSessionID,
            socketAvailable: socket != nil,
            handshakeEstablished: handshakeGate.isEstablished,
            awaitingReplayCompletion: awaitingReplayCompletion,
            resetObserved: replayResetObserved
        )
        switch action {
        case .transportUnavailable:
            throw RealtimeOperationTransportError.notConnected
        case .sessionMismatch:
            throw CallSignalingSessionError.differentSessionAlreadyActive
        case .resumeCurrentSocket, .reconnectTransport:
            break
        }

        appliedCursor = cursor
        replayPageBlocked = false
        replayResetObserved = false
        let generation = lifecycleGeneration

        switch action {
        case .transportUnavailable, .sessionMismatch:
            preconditionFailure("Handoff rejection must return before mutation")
        case .reconnectTransport:
            try await transitionToReconciledCursorReconnect(
                expectedLifecycleGeneration: generation,
                expectedSessionID: expectedSessionID
            )
        case .resumeCurrentSocket:
            guard let webSocket = socket else {
                try await transitionToReconciledCursorReconnect(
                    expectedLifecycleGeneration: generation,
                    expectedSessionID: expectedSessionID
                )
                return
            }
            do {
                try await sendJSONObjectThrowing(
                    ["event": "resume", "cursor": cursor],
                    on: webSocket
                )
            } catch {
                try await transitionToReconciledCursorReconnect(
                    expectedLifecycleGeneration: generation,
                    expectedSessionID: expectedSessionID
                )
                return
            }
            guard lifecycleGeneration == generation,
                  configuration?.sessionID == expectedSessionID
            else { throw CancellationError() }
            guard socket === webSocket else {
                try await transitionToReconciledCursorReconnect(
                    expectedLifecycleGeneration: generation,
                    expectedSessionID: expectedSessionID
                )
                return
            }
            armReplayCompletionTimeout(on: webSocket)
        }
    }

    public func sendDurableOperation(
        _ operation: RealtimeDurableOperation,
        timeout: Duration = .seconds(20)
    ) async throws -> RealtimeOperationAcknowledgement {
        try requireCompatibleBuildForConnection()
        guard timeout > .zero else {
            throw RealtimeOperationTransportError.timeout
        }
        guard socket != nil, configuration != nil else {
            throw RealtimeOperationTransportError.notConnected
        }
        if let bound = operationBindings[operation.operationID],
           bound.operation != operation.operation || bound.payload != operation.payload
        {
            throw RealtimeOperationTransportError.operationIDConflict
        }
        if operationBindings[operation.operationID] == nil,
           operationBindings.count
            >= RealtimeProtocolLimits.maximumRememberedOperationBindings
        {
            throw RealtimeOperationTransportError
                .operationBindingCapacityExceeded
        }
        guard pendingOperations[operation.operationID] == nil else {
            throw RealtimeOperationTransportError.operationAlreadyPending
        }
        operationBindings[operation.operationID] = operation
        let pendingID = UUID()
        let pendingGeneration = lifecycleGeneration

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let operationID = operation.operationID
                let timeoutTask = Task { [weak self] in
                    do {
                        try await Task.sleep(for: timeout)
                    } catch {
                        return
                    }
                    await self?.expireOperation(
                        operationID,
                        pendingID: pendingID,
                        generation: pendingGeneration
                    )
                }
                pendingOperations[operation.operationID] = PendingOperation(
                    id: pendingID,
                    operation: operation,
                    lifecycleGeneration: pendingGeneration,
                    continuation: continuation,
                    timeout: timeout,
                    timeoutTask: timeoutTask,
                    needsTransmission: true
                )
                Task { [weak self] in
                    await self?.transmitPendingOperation(operation.operationID)
                }
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelPendingOperation(
                    operation.operationID,
                    pendingID: pendingID,
                    generation: pendingGeneration
                )
            }
        }
    }

    private func connectIfNeeded(
        expectedLifecycleGeneration: UInt64? = nil
    ) async throws {
        try requireCompatibleBuildForConnection()
        let generation = lifecycleGeneration
        if let expectedLifecycleGeneration {
            guard expectedLifecycleGeneration == generation else {
                throw CancellationError()
            }
        }
        guard socket == nil,
              connectionAttemptID == nil,
              let configuration
        else { return }
        let attemptID = UUID()
        connectionAttemptID = attemptID
        defer {
            if connectionAttemptID == attemptID {
                connectionAttemptID = nil
            }
        }
        let accessToken: CallSensitiveString?
        if let accessTokenProvider {
            accessToken = await accessTokenProvider(
                configuration.sessionID
            )
        } else {
            accessToken = configuration.accessToken
        }
        // This check must run even when a provider returns nil as part of a
        // concurrent mandatory-update/logout transition.
        try requireCompatibleBuildForConnection()
        guard let accessToken else {
            throw CallSignalingSessionError.notStarted
        }
        guard lifecycleGeneration == generation,
              connectionAttemptID == attemptID,
              socket == nil,
              self.configuration?.sessionID == configuration.sessionID
        else { throw CancellationError() }
        let protocols = [
            "nexus.auth",
            accessToken.withUnsafeValue { $0 },
        ]
        let webSocket = session.webSocketTask(
            with: MainRealtimeURLBuilder.replacingCursor(
                in: configuration.url,
                with: appliedCursor
            ),
            protocols: protocols
        )
        let openGate = openObserver?.register(webSocket)

        // Establish every application-frame barrier before exposing/resuming
        // the socket. `await openGate.wait` is actor-reentrant, so doing this
        // afterwards would allow a concurrently queued durable operation to
        // escape before `connected` and replay completion.
        replayPageBlocked = false
        replayResetObserved = false
        awaitingReplayCompletion = true
        handshakeGate.reset()
        socket = webSocket
        webSocket.resume()

        do {
            if let openGate {
                try await openGate.wait(timeout: .seconds(10))
                openObserver?.unregister(webSocket)
            } else {
                let gate = WebSocketOpenGate()
                webSocket.sendPing { error in
                    if error == nil { gate.succeed() } else { gate.fail() }
                }
                try await gate.wait(timeout: .seconds(10))
            }
            try requireCompatibleBuildForConnection()
            guard lifecycleGeneration == generation,
                  connectionAttemptID == attemptID,
                  socket === webSocket,
                  self.configuration?.sessionID == configuration.sessionID
            else { throw CancellationError() }
        } catch {
            openObserver?.unregister(webSocket)
            webSocket.cancel(with: .goingAway, reason: nil)
            if socket === webSocket { socket = nil }
            throw error
        }

        handshakeTimeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: MainRealtimeHandshakeGate.timeout)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.handshakeTimedOut(on: webSocket)
        }
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(webSocket)
        }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard !Task.isCancelled else { return }
                await self?.sendHeartbeat(on: webSocket)
            }
        }
    }

    private func receiveLoop(_ webSocket: URLSessionWebSocketTask) async {
        do {
            while !Task.isCancelled {
                let message = try await webSocket.receive()
                guard socket === webSocket else { return }
                let data: Data
                switch message {
                case let .data(value): data = value
                case let .string(value): data = Data(value.utf8)
                @unknown default: continue
                }
                guard data.count <= Self.maximumFrameBytes else { continue }
                await processFrame(data, on: webSocket)
            }
        } catch {
            guard socket === webSocket else { return }
            let closeCode = webSocket.closeCode.rawValue
            CallWebSocketClosePolicy.latchMandatoryUpdateImmediatelyIfNeeded(
                closeCode: closeCode,
                relay: mandatoryUpdateRelay
            )
            let shouldReconnect = !Task.isCancelled
                && CallWebSocketClosePolicy.shouldReconnect(
                    closeCode: closeCode
                )
            if !shouldReconnect {
                lifecycleGeneration &+= 1
                connectionAttemptID = nil
                configuration = nil
                reconnectTask?.cancel()
                reconnectTask = nil
                reconnectTaskID = nil
                reconnectRequestedWhileRunning = false
            }
            await connectionEnded(
                webSocket,
                shouldReconnect: shouldReconnect
            )
            if closeCode == 4_001 {
                await connectionStateHandler(.sessionRevoked)
            }
        }
    }

    private func processFrame(
        _ data: Data,
        on webSocket: URLSessionWebSocketTask
    ) async {
        guard socket === webSocket else { return }
        guard let object = try? JSONSerialization.jsonObject(with: data)
        else { return }
        if let value = object as? String {
            // Protocol v2 server heartbeat is informational and does not ask
            // clients to emit an unsolicited JSON pong.
            _ = value
            return
        }
        if let values = object as? [[String: Any]] {
            guard values.count <= MainRealtimeContentHintParser.maximumBatchItems
            else { return }
            for value in values {
                guard socket === webSocket else { return }
                await processObject(value, on: webSocket)
            }
            return
        }
        if let value = object as? [String: Any] {
            await processObject(value, on: webSocket)
        }
    }

    private func processObject(
        _ object: [String: Any],
        on webSocket: URLSessionWebSocketTask
    ) async {
        guard socket === webSocket else { return }
        let rawEvent = Self.string(object["event"])
            ?? Self.string(object["type"])
            ?? Self.string(object["action"])
            ?? ""
        let normalizedEvent = Self.normalizedEvent(rawEvent)
        guard normalizedEvent != "ping", normalizedEvent != "pong" else {
            return
        }

        let encodedObject = Self.encodedObject(object)
        let control = encodedObject.flatMap {
            RealtimeServerControl.parse(frame: $0)
        }
        switch handshakeGate.evaluate(
            control: control,
            claimsConnectedEvent: normalizedEvent == "connected"
        ) {
        case .terminate:
            // This is terminal for the current socket. In particular, do not
            // enter the automatic reconnect loop with the same incompatible
            // protocol peer.
            await connectionStateHandler(.recovering)
            guard socket === webSocket else { return }
            webSocket.cancel(with: .protocolError, reason: nil)
            await connectionEnded(webSocket, shouldReconnect: false)
            return
        case .acceptConnected:
            handshakeTimeoutTask?.cancel()
            handshakeTimeoutTask = nil
            guard socket === webSocket else { return }
            armReplayCompletionTimeout(on: webSocket)
            // Protocol compatibility is proven, but application readiness is
            // not. Do not clear an existing degraded state (or flash a new
            // warning on a healthy initial replay) until replay_complete.
        case .forward:
            break
        }

        if let encodedObject,
           let acknowledgement = RealtimeOperationAcknowledgement.parse(
               frame: encodedObject
           )
        {
            await processOperationAcknowledgement(
                acknowledgement,
                on: webSocket
            )
            return
        }

        if let control {
            await processControl(control, on: webSocket)
            return
        }

        let durableEvent = encodedObject.flatMap {
            RealtimeDurableEvent.parse(frame: $0).first
        }
        if let durableEvent {
            guard await processDurableEvent(
                durableEvent,
                on: webSocket
            ) else { return }
            guard socket === webSocket else { return }
        } else if object.keys.contains("event_id"),
                  object.keys.contains("cursor")
                    || object.keys.contains("sequence")
        {
            replayPageBlocked = true
            webSocket.cancel(with: .protocolError, reason: nil)
            await connectionEnded(webSocket, shouldReconnect: true)
            return
        }

        if let sessionID = configuration?.sessionID,
           let hint = MainRealtimeContentHintParser.parse(
               object: object,
               sessionID: sessionID
           )
        {
            await contentHintHandler(hint)
            guard socket === webSocket else { return }
        }

        if normalizedEvent == "session_revoked" || normalizedEvent == "kicked" {
            lifecycleGeneration &+= 1
            connectionAttemptID = nil
            configuration = nil
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectTaskID = nil
            reconnectRequestedWhileRunning = false
            webSocket.cancel(with: .policyViolation, reason: nil)
            await connectionEnded(webSocket, shouldReconnect: false)
            await connectionStateHandler(.sessionRevoked)
            return
        }

        guard object["call_id"] != nil else {
            return
        }

        var normalized = object
        normalized["event"] = normalizedEvent.isEmpty
            ? "call_status" : normalizedEvent
        guard JSONSerialization.isValidJSONObject(normalized),
              let data = try? JSONSerialization.data(withJSONObject: normalized),
              data.count <= Self.maximumFrameBytes,
              let event = try? JSONDecoder.mainCallRealtime.decode(
                  CallSignalingInboundEvent.self,
                  from: data
              )
        else { return }

        await inboundHandler(event)
    }

    private func processDurableEvent(
        _ event: RealtimeDurableEvent,
        on webSocket: URLSessionWebSocketTask
    ) async -> Bool {
        guard !replayPageBlocked else {
            // Never ACK across an earlier received event that did not commit.
            // Legacy invalidation delivery remains available below.
            return true
        }
        guard let durableEventCommitHandler else {
            // Receiving remains source-compatible, but an owner that has not
            // installed a durable transaction boundary cannot authorize ACK or
            // request the next replay page.
            replayPageBlocked = true
            return true
        }
        do {
            _ = try await durableEventCommitHandler(event)
            guard socket === webSocket else { return false }
            appliedCursor = max(
                appliedCursor ?? event.metadata.cursor,
                event.metadata.cursor
            )
            let acknowledgement = try RealtimeEventAcknowledgement(
                committedEvent: event
            )
            await sendJSONObject(acknowledgement.object, on: webSocket)
            armReplayCompletionTimeout(on: webSocket)
            return true
        } catch {
            guard socket === webSocket else { return false }
            replayPageBlocked = true
            // Stop at the first uncommitted event. This prevents a later frame
            // from receiving a cumulative ACK across the failed cursor.
            webSocket.cancel(with: .internalServerError, reason: nil)
            await connectionEnded(webSocket, shouldReconnect: true)
            return false
        }
    }

    private func processControl(
        _ control: RealtimeServerControl,
        on webSocket: URLSessionWebSocketTask
    ) async {
        guard socket === webSocket else { return }
        // Claim completion before invoking the application callback. The
        // callback is async and actor-reentrant, so a previous timer must not
        // be allowed to terminate this socket after a valid page completed.
        if case .replayComplete = control {
            invalidateReplayCompletionTimeout()
        }
        switch control {
        case .connected:
            // connected.cursor is a server head, never an applied cursor.
            break
        case .replayResetRequired:
            replayResetObserved = true
        case let .replayComplete(page):
            if page.resetRequired { replayResetObserved = true }
        }

        await controlHandler(control)
        guard socket === webSocket else { return }

        guard case let .replayComplete(page) = control else { return }
        switch RealtimeReplayPlanner.action(
            after: page,
            pageBlocked: replayPageBlocked,
            resetObserved: replayResetObserved
        ) {
        case .waitForDurableRecovery:
            invalidateReplayCompletionTimeout()
            await connectionStateHandler(.recovering)
            return
        case let .resume(cursor):
            await sendJSONObject(
                ["event": "resume", "cursor": cursor],
                on: webSocket
            )
            armReplayCompletionTimeout(on: webSocket)
        case .readyForOperations:
            awaitingReplayCompletion = false
            invalidateReplayCompletionTimeout()
            await connectionStateHandler(.connected)
            guard socket === webSocket else { return }
            await retransmitPendingOperations()
        }
    }

    private func processOperationAcknowledgement(
        _ acknowledgement: RealtimeOperationAcknowledgement,
        on webSocket: URLSessionWebSocketTask
    ) async {
        guard socket === webSocket else { return }
        let generation = lifecycleGeneration
        // server_event_cursor is intentionally ignored here: operation ACKs do
        // not authorize skipping unapplied server events.
        guard let binding = operationBindings[acknowledgement.operationID],
              binding.operation == acknowledgement.operation
        else {
            if let pending = pendingOperations.removeValue(
                forKey: acknowledgement.operationID
            ) {
                pending.timeoutTask?.cancel()
                pending.continuation.resume(
                    throwing: RealtimeOperationTransportError
                        .acknowledgementMismatch
                )
            }
            return
        }
        await operationAcknowledgementHandler(acknowledgement)
        guard socket === webSocket,
              lifecycleGeneration == generation
        else { return }
        guard let pending = pendingOperations[acknowledgement.operationID]
        else { return }
        guard pending.lifecycleGeneration == generation else { return }
        pendingOperations.removeValue(forKey: acknowledgement.operationID)
        pending.timeoutTask?.cancel()
        pending.continuation.resume(returning: acknowledgement)
    }

    private func sendHeartbeat(on webSocket: URLSessionWebSocketTask) async {
        guard socket === webSocket else { return }
        let milliseconds = Int64(Date().timeIntervalSince1970 * 1_000)
        await sendJSONObject(
            ["event": "ping", "ts": milliseconds],
            on: webSocket
        )
    }

    private func handshakeTimedOut(
        on webSocket: URLSessionWebSocketTask
    ) async {
        guard socket === webSocket, !handshakeGate.isEstablished else { return }
        webSocket.cancel(with: .protocolError, reason: nil)
        // Unlike an explicit incompatible-v2 handshake, absence of a
        // handshake can be a transient transport/server failure.
        await connectionEnded(webSocket, shouldReconnect: true)
    }

    private func armReplayCompletionTimeout(
        on webSocket: URLSessionWebSocketTask
    ) {
        // A late continuation from a replaced socket must never invalidate
        // the current connection's watchdog.
        guard socket === webSocket else { return }
        invalidateReplayCompletionTimeout()
        guard handshakeGate.isEstablished,
              awaitingReplayCompletion
        else {
            return
        }
        let generation = replayTimeoutGeneration
        replayTimeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(
                    for: MainRealtimeReplayCompletionGate.timeout
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.replayCompletionTimedOut(
                on: webSocket,
                generation: generation
            )
        }
    }

    private func replayCompletionTimedOut(
        on webSocket: URLSessionWebSocketTask,
        generation: UInt64
    ) async {
        guard MainRealtimeReplayCompletionGate.shouldTerminate(
            socketMatches: socket === webSocket,
            handshakeEstablished: handshakeGate.isEstablished,
            awaitingReplayCompletion: awaitingReplayCompletion,
            timerIsCurrent: replayTimeoutGeneration == generation
        )
        else { return }
        // Invalidate before any suspension and synchronously cancel the
        // transport. connectionEnded clears `socket` before awaiting the
        // state callback, preventing a late frame from rearming this timeout.
        invalidateReplayCompletionTimeout()
        webSocket.cancel(with: .protocolError, reason: nil)
        await connectionEnded(webSocket, shouldReconnect: true)
    }

    private func invalidateReplayCompletionTimeout() {
        replayTimeoutGeneration &+= 1
        replayTimeoutTask?.cancel()
        replayTimeoutTask = nil
    }

    private func sendJSONObject(
        _ object: [String: Any],
        on webSocket: URLSessionWebSocketTask
    ) async {
        do {
            try await sendJSONObjectThrowing(object, on: webSocket)
        } catch {
            await connectionEnded(webSocket, shouldReconnect: true)
        }
    }

    private func sendJSONObjectThrowing(
        _ object: [String: Any],
        on webSocket: URLSessionWebSocketTask
    ) async throws {
        guard socket === webSocket else {
            throw RealtimeOperationTransportError.notConnected
        }
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              data.count <= 4_096
        else { throw RealtimeProtocolError.invalidPayload }
        try await webSocket.send(.data(data))
    }

    private func transmitPendingOperation(_ operationID: String) async {
        guard var pending = pendingOperations[operationID],
              pending.needsTransmission,
              pending.lifecycleGeneration == lifecycleGeneration,
              let webSocket = socket,
              MainRealtimeOperationTransmissionPolicy.mayTransmit(
                  socketAvailable: true,
                  handshakeEstablished: handshakeGate.isEstablished,
                  awaitingReplayCompletion: awaitingReplayCompletion
              )
        else { return }
        pending.needsTransmission = false
        pendingOperations[operationID] = pending
        do {
            try await webSocket.send(.data(pending.operation.frame))
        } catch {
            guard socket === webSocket,
                  lifecycleGeneration == pending.lifecycleGeneration
            else { return }
            if var current = pendingOperations[operationID],
               current.id == pending.id,
               current.lifecycleGeneration == pending.lifecycleGeneration
            {
                current.needsTransmission = true
                pendingOperations[operationID] = current
            }
            await connectionEnded(webSocket, shouldReconnect: true)
        }
    }

    private func retransmitPendingOperations() async {
        let generation = lifecycleGeneration
        let operationIDs = pendingOperations.keys.sorted()
        for operationID in operationIDs {
            guard lifecycleGeneration == generation else { return }
            // `connectionEnded` marks surviving operations for transmission.
            // Do not force this bit after a suspension: a newly queued send
            // may already be in flight and would otherwise be duplicated.
            await transmitPendingOperation(operationID)
        }
    }

    private func expireOperation(
        _ operationID: String,
        pendingID: UUID,
        generation: UInt64
    ) async {
        guard let pending = pendingOperations[operationID],
              pending.id == pendingID,
              pending.lifecycleGeneration == generation
        else { return }

        if let operationStatusResolver,
           let sessionID = configuration?.sessionID,
           NexusAccountIdentifierPolicy.isValid(sessionID)
        {
            let lookup = try? await operationStatusResolver.resolve(
                operationID: operationID,
                expectedAccountID: AccountID(sessionID)
            )
            guard let current = pendingOperations[operationID],
                  current.id == pendingID,
                  current.lifecycleGeneration == generation,
                  lifecycleGeneration == generation,
                  configuration?.sessionID == sessionID
            else { return }
            if case let .some(.resolved(acknowledgement)) = lookup {
                guard acknowledgement.operationID == operationID,
                      acknowledgement.operation
                        == current.operation.operation
                else {
                    pendingOperations.removeValue(forKey: operationID)
                    current.continuation.resume(
                        throwing: RealtimeOperationTransportError
                            .acknowledgementMismatch
                    )
                    return
                }
                await operationAcknowledgementHandler(acknowledgement)
                guard let latest = pendingOperations[operationID],
                      latest.id == pendingID,
                      latest.lifecycleGeneration == generation
                else { return }
                pendingOperations.removeValue(forKey: operationID)
                latest.continuation.resume(returning: acknowledgement)
                return
            }
        }

        pendingOperations.removeValue(forKey: operationID)
        pending.continuation.resume(
            throwing: RealtimeOperationTransportError.timeout
        )
    }

    private func cancelPendingOperation(
        _ operationID: String,
        pendingID: UUID,
        generation: UInt64
    ) {
        guard let pending = pendingOperations[operationID],
              pending.id == pendingID,
              pending.lifecycleGeneration == generation
        else { return }
        pendingOperations.removeValue(forKey: operationID)
        pending.timeoutTask?.cancel()
        pending.continuation.resume(throwing: CancellationError())
    }

    private func failAllPendingOperations(with error: any Error) {
        let pending = Array(pendingOperations.values)
        pendingOperations.removeAll(keepingCapacity: false)
        for value in pending {
            value.timeoutTask?.cancel()
            value.continuation.resume(throwing: error)
        }
    }

    private func connectionEnded(
        _ webSocket: URLSessionWebSocketTask,
        shouldReconnect: Bool
    ) async {
        guard socket === webSocket else { return }
        let generation = lifecycleGeneration
        heartbeatTask?.cancel()
        heartbeatTask = nil
        handshakeTimeoutTask?.cancel()
        handshakeTimeoutTask = nil
        invalidateReplayCompletionTimeout()
        receiveTask?.cancel()
        receiveTask = nil
        socket = nil
        handshakeGate.reset()
        if shouldReconnect {
            for operationID in Array(pendingOperations.keys) {
                pendingOperations[operationID]?.needsTransmission = true
            }
        }
        guard shouldReconnect, configuration != nil else {
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectTaskID = nil
            reconnectRequestedWhileRunning = false
            awaitingReplayCompletion = false
            if configuration == nil {
                // A terminal server close ended the authenticated session.
                // Never carry operation-ID/payload bindings into a later
                // account that happens to reuse the same identifier.
                operationBindings.removeAll(keepingCapacity: false)
            }
            failAllPendingOperations(
                with: RealtimeOperationTransportError.notConnected
            )
            return
        }
        await connectionStateHandler(.recovering)
        if mandatoryUpdateRelay.isLatched {
            stop()
            return
        }
        guard lifecycleGeneration == generation,
              configuration != nil,
              socket == nil
        else { return }
        if reconnectTask != nil {
            reconnectRequestedWhileRunning = true
            return
        }
        scheduleReconnectIfNeeded(
            expectedLifecycleGeneration: generation
        )
    }

    /// Ends only the current transport attempt. The authenticated lifecycle,
    /// operation bindings and pending continuations remain owned by this actor,
    /// matching the ordinary reconnect path rather than `stop()`.
    private func transitionToReconciledCursorReconnect(
        expectedLifecycleGeneration generation: UInt64,
        expectedSessionID: String
    ) async throws {
        guard lifecycleGeneration == generation,
              configuration?.sessionID == expectedSessionID
        else { throw CancellationError() }

        if let webSocket = socket {
            openObserver?.fail(webSocket)
            openObserver?.unregister(webSocket)
            webSocket.cancel(with: .goingAway, reason: nil)
            await connectionEnded(webSocket, shouldReconnect: true)
        }

        guard lifecycleGeneration == generation,
              configuration?.sessionID == expectedSessionID
        else { throw CancellationError() }
        if socket == nil,
           reconnectTask == nil,
           connectionAttemptID == nil
        {
            scheduleReconnectIfNeeded(
                expectedLifecycleGeneration: generation
            )
        }
    }

    private func scheduleReconnectIfNeeded(
        expectedLifecycleGeneration: UInt64? = nil
    ) {
        let generation = lifecycleGeneration
        guard expectedLifecycleGeneration.map({ $0 == generation }) ?? true,
              configuration != nil,
              socket == nil,
              reconnectTask == nil
        else { return }
        guard !mandatoryUpdateRelay.isLatched else {
            stop()
            return
        }
        let taskID = UUID()
        reconnectTaskID = taskID
        reconnectTask = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(
                    for: CallReconnectBackoff.duration(attempt: attempt)
                )
                guard !Task.isCancelled, let self,
                      await self.hasReconnectConfiguration(
                          generation: generation,
                          taskID: taskID
                      )
                else { return }
                do {
                    try await self.connectIfNeeded(
                        expectedLifecycleGeneration: generation
                    )
                    if await self.finishReconnectAttempt(
                        generation: generation,
                        taskID: taskID
                    ) { return }
                    attempt = 0
                } catch {
                    guard await self.hasReconnectConfiguration(
                        generation: generation,
                        taskID: taskID
                    ) else { return }
                    attempt = min(attempt + 1, 5)
                }
            }
        }
    }

    /// Returns true only when the newly opened socket is still current. A
    /// close racing the successful open is consumed by the same retry loop.
    private func finishReconnectAttempt(
        generation: UInt64,
        taskID: UUID
    ) -> Bool {
        guard lifecycleGeneration == generation,
              reconnectTaskID == taskID
        else { return true }
        if mandatoryUpdateRelay.isLatched {
            stop()
            return true
        }
        if reconnectRequestedWhileRunning || socket == nil {
            reconnectRequestedWhileRunning = false
            return false
        }
        reconnectTask = nil
        reconnectTaskID = nil
        return true
    }

    private func hasReconnectConfiguration(
        generation: UInt64,
        taskID: UUID
    ) -> Bool {
        guard lifecycleGeneration == generation,
              reconnectTaskID == taskID
        else { return false }
        if mandatoryUpdateRelay.isLatched {
            stop()
            return false
        }
        return configuration != nil
    }

    /// A build rejection is a terminal lifecycle transition, not a transport
    /// outage. Stopping synchronously prevents a token-provider/open-gate
    /// continuation from exposing a socket after the process-wide latch won.
    private func requireCompatibleBuildForConnection() throws {
        do {
            try mandatoryUpdateRelay.requireCompatibleBuild()
        } catch {
            stop()
            throw error
        }
    }

    private static func string(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static func encodedObject(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              data.count <= RealtimeProtocolLimits.maximumFrameBytes
        else { return nil }
        return data
    }

    private static func normalizedEvent(_ raw: String) -> String {
        let event = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch event {
        case "call_reject", "call_declined", "call_rejected", "rejected",
             "decline", "declined":
            return "reject"
        case "call_hangup", "call_end", "call_ended", "ended", "leave":
            return "hangup"
        case "heartbeat", "keep_alive", "ping_ack":
            return "pong"
        default:
            return event
        }
    }
}

private extension JSONDecoder {
    static var mainCallRealtime: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
#endif
