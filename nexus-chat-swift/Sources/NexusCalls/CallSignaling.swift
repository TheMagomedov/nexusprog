import Foundation

public enum CallSignalingOutboundEvent: Equatable, Sendable, Encodable,
    CustomDebugStringConvertible, CustomReflectable
{
    case offer(
        to: CallUserID,
        callID: CallID,
        sdp: CallSensitiveString,
        video: Bool
    )
    case answer(
        to: CallUserID,
        callID: CallID,
        sdp: CallSensitiveString,
        video: Bool
    )
    case ice(to: CallUserID, callID: CallID, candidate: CallICECandidate)
    case hangup(to: CallUserID, callID: CallID)
    case reject(to: CallUserID, callID: CallID)

    private enum CodingKeys: String, CodingKey {
        case event
        case to
        case callID = "call_id"
        case sdp
        case type
        case video
        case candidate
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .offer(to, callID, sdp, video):
            try CallSessionDescription(type: .offer, sdp: sdp).validateSize()
            try container.encode("offer", forKey: .event)
            try container.encode(to.rawValue, forKey: .to)
            try container.encode(callID.rawValue, forKey: .callID)
            try container.encode(sdp, forKey: .sdp)
            try container.encode("offer", forKey: .type)
            try container.encode(video, forKey: .video)
        case let .answer(to, callID, sdp, video):
            try CallSessionDescription(type: .answer, sdp: sdp).validateSize()
            try container.encode("answer", forKey: .event)
            try container.encode(to.rawValue, forKey: .to)
            try container.encode(callID.rawValue, forKey: .callID)
            try container.encode(sdp, forKey: .sdp)
            try container.encode("answer", forKey: .type)
            try container.encode(video, forKey: .video)
        case let .ice(to, callID, candidate):
            try candidate.validateSize()
            try container.encode("ice", forKey: .event)
            try container.encode(to.rawValue, forKey: .to)
            try container.encode(callID.rawValue, forKey: .callID)
            try container.encode(candidate, forKey: .candidate)
        case let .hangup(to, callID):
            try container.encode("hangup", forKey: .event)
            try container.encode(to.rawValue, forKey: .to)
            try container.encode(callID.rawValue, forKey: .callID)
        case let .reject(to, callID):
            try container.encode("reject", forKey: .event)
            try container.encode(to.rawValue, forKey: .to)
            try container.encode(callID.rawValue, forKey: .callID)
        }
    }

    var coalescingKey: String? {
        switch self {
        case let .offer(_, callID, _, _): "offer|\(callID.rawValue)"
        case let .answer(_, callID, _, _): "answer|\(callID.rawValue)"
        case .ice, .hangup, .reject: nil
        }
    }

    var isTerminal: Bool {
        switch self {
        case .hangup, .reject: true
        case .offer, .answer, .ice: false
        }
    }

    var isICE: Bool {
        if case .ice = self { return true }
        return false
    }

    public var debugDescription: String {
        switch self {
        case let .offer(_, callID, _, _):
            "CallSignalingOutboundEvent.offer(callID: \(callID), sdp: <redacted>)"
        case let .answer(_, callID, _, _):
            "CallSignalingOutboundEvent.answer(callID: \(callID), sdp: <redacted>)"
        case let .ice(_, callID, _):
            "CallSignalingOutboundEvent.ice(callID: \(callID), candidate: <redacted>)"
        case let .hangup(_, callID):
            "CallSignalingOutboundEvent.hangup(callID: \(callID))"
        case let .reject(_, callID):
            "CallSignalingOutboundEvent.reject(callID: \(callID))"
        }
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallSignalingInboundEvent: Decodable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let event: String
    public let callID: CallID
    public let fromUserID: CallUserID?
    public let status: CallServerStatus?
    public let terminal: Bool
    public let handledElsewhereAction: String?
    public let offer: CallSessionDescription?
    public let answer: CallSessionDescription?
    public let candidate: CallICECandidate?
    public let mediaType: CallMediaType?
    public let expiresAt: Date?
    public let deliverySecret: CallSensitiveString?

    private enum CodingKeys: String, CodingKey {
        case event
        case type
        case callID = "call_id"
        case from
        case fromUserID = "from_user_id"
        case callerID = "caller_id"
        case status
        case terminal
        case action
        case sdp
        case offerSDP = "offer_sdp"
        case candidate
        case callType = "call_type"
        case video
        case expiresAt = "expires_at"
        case deliverySecret = "delivery_secret"
        case alternateDeliverySecret = "call_delivery_secret"
    }

    public init(
        event: String,
        callID: CallID,
        fromUserID: CallUserID? = nil,
        status: CallServerStatus? = nil,
        terminal: Bool = false,
        handledElsewhereAction: String? = nil,
        offer: CallSessionDescription? = nil,
        answer: CallSessionDescription? = nil,
        candidate: CallICECandidate? = nil,
        mediaType: CallMediaType? = nil,
        expiresAt: Date? = nil,
        deliverySecret: CallSensitiveString? = nil
    ) {
        self.event = event.lowercased()
        self.callID = callID
        self.fromUserID = fromUserID
        self.status = status
        self.terminal = terminal
        self.handledElsewhereAction = handledElsewhereAction?.lowercased()
        self.offer = offer
        self.answer = answer
        self.candidate = candidate
        self.mediaType = mediaType
        self.expiresAt = expiresAt
        self.deliverySecret = deliverySecret
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawEvent = try container.decodeIfPresent(String.self, forKey: .event)
            ?? container.decode(String.self, forKey: .type)
        event = rawEvent.lowercased()
        callID = try container.decode(CallID.self, forKey: .callID)
        fromUserID = try container.decodeIfPresent(CallUserID.self, forKey: .from)
            ?? container.decodeIfPresent(CallUserID.self, forKey: .fromUserID)
            ?? container.decodeIfPresent(CallUserID.self, forKey: .callerID)
        status = try container.decodeIfPresent(CallServerStatus.self, forKey: .status)
        terminal = try container.decodeIfPresent(Bool.self, forKey: .terminal) ?? false
        handledElsewhereAction = try container.decodeIfPresent(String.self, forKey: .action)

        let normalizedEvent = event.lowercased()
        let wireSDP = try container.decodeIfPresent(CallSensitiveString.self, forKey: .sdp)
            ?? container.decodeIfPresent(CallSensitiveString.self, forKey: .offerSDP)
        if ["offer", "incoming_call"].contains(normalizedEvent), let wireSDP {
            offer = CallSessionDescription(type: .offer, sdp: wireSDP)
        } else {
            offer = nil
        }
        if normalizedEvent == "answer", let wireSDP {
            answer = CallSessionDescription(type: .answer, sdp: wireSDP)
        } else {
            answer = nil
        }
        candidate = try container.decodeIfPresent(CallICECandidate.self, forKey: .candidate)
        let callType = try container.decodeIfPresent(String.self, forKey: .callType)
        let video = try container.decodeIfPresent(Bool.self, forKey: .video)
        if video == true || callType?.lowercased() == CallMediaType.video.rawValue {
            mediaType = .video
        } else if video != nil || callType != nil || normalizedEvent == "incoming_call" {
            mediaType = .audio
        } else {
            mediaType = nil
        }
        if let epoch = try? container.decode(Double.self, forKey: .expiresAt) {
            expiresAt = Date(
                timeIntervalSince1970: abs(epoch) >= 10_000_000_000
                    ? epoch / 1_000 : epoch
            )
        } else if let value = try container.decodeIfPresent(
            String.self,
            forKey: .expiresAt
        ) {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime, .withFractionalSeconds,
            ]
            let standard = ISO8601DateFormatter()
            guard let parsed = fractional.date(from: value)
                ?? standard.date(from: value)
            else {
                throw DecodingError.dataCorruptedError(
                    forKey: .expiresAt,
                    in: container,
                    debugDescription: "Unsupported call expiry"
                )
            }
            expiresAt = parsed
        } else {
            expiresAt = nil
        }
        deliverySecret = try container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .deliverySecret
        ) ?? container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .alternateDeliverySecret
        )
        try offer?.validateSize()
        try answer?.validateSize()
        try candidate?.validateSize()
    }

    public var terminalDisposition: CallTerminalDisposition? {
        if event == "call_handled_elsewhere" {
            switch handledElsewhereAction {
            case "accepted": return .answeredElsewhere
            case "declined": return .declinedElsewhere
            default: return .remoteEnded
            }
        }
        switch event {
        case "hangup": return .remoteEnded
        case "reject": return .declinedElsewhere
        case "call_timeout": return .unanswered
        default: break
        }
        if terminal || status?.isTerminal == true {
            switch status?.rawValue {
            case "missed": return .unanswered
            case "declined", "rejected": return .declinedElsewhere
            default: return .remoteEnded
            }
        }
        return nil
    }

    public var incomingPayload: IncomingCallPayload? {
        guard event == "incoming_call",
              let callerID = fromUserID,
              let mediaType,
              let expiresAt
        else { return nil }
        return IncomingCallPayload(
            callID: callID,
            callerID: callerID,
            offer: offer,
            mediaType: mediaType,
            deliverySecret: deliverySecret,
            expiresAt: expiresAt
        )
    }

    public var debugDescription: String {
        "CallSignalingInboundEvent(event: \(event), callID: \(callID), SDP/ICE: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

struct CallWebSocketEndpointOrigin: Equatable, Sendable {
    let host: String
    let port: Int

    init?(endpointURL: URL) {
        guard let components = URLComponents(
            url: endpointURL,
            resolvingAgainstBaseURL: false
        ), components.scheme?.lowercased() == "wss",
            components.user == nil,
            components.password == nil,
            components.fragment == nil,
            let host = components.host?.lowercased(),
            !host.isEmpty
        else { return nil }
        self.host = host
        port = components.port ?? 443
    }

    func contains(_ candidate: URL) -> Bool {
        guard let components = URLComponents(
            url: candidate,
            resolvingAgainstBaseURL: false
        ), components.scheme?.lowercased() == "wss",
            components.user == nil,
            components.password == nil,
            components.fragment == nil,
            components.host?.lowercased() == host,
            (components.port ?? 443) == port
        else { return false }
        return true
    }
}

public struct CallSignalingConfiguration: Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let url: URL
    public let subprotocols: [String]
    public let sessionID: String

    public init(
        endpointURL: URL,
        build: String,
        version: String,
        sessionID: String,
        accessToken: CallSensitiveString
    ) throws {
        guard let approvedOrigin = CallWebSocketEndpointOrigin(
            endpointURL: endpointURL
        ), var components = URLComponents(
            url: endpointURL,
            resolvingAgainstBaseURL: false
        ) else { throw CallWireError.invalidURL }
        components.queryItems = [
            URLQueryItem(name: "build", value: build),
            URLQueryItem(name: "version", value: version),
            URLQueryItem(name: "platform", value: "ios"),
        ]
        guard let url = components.url,
              approvedOrigin.contains(url)
        else {
            throw CallWireError.invalidURL
        }
        self.url = url
        self.subprotocols = [
            "nexus.auth",
            accessToken.withUnsafeValue { $0 },
        ]
        self.sessionID = sessionID
    }

    public var debugDescription: String {
        "CallSignalingConfiguration(url: \(url), subprotocols: [nexus.auth, <redacted>])"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public protocol CallSignalingTransport: Sendable {
    func connect(configuration: CallSignalingConfiguration) async throws
    func send(_ event: CallSignalingOutboundEvent) async throws
    func sendPong(_ payload: Data?) async throws
    func disconnect() async
}

public protocol CallSignalingSending: Sendable {
    func send(_ event: CallSignalingOutboundEvent) async throws
}

public enum CallSignalingSessionError: Error, Equatable, Sendable {
    case differentSessionAlreadyActive
    case queueFull
    case notStarted
}

public enum CallSignalingConnectionState: Equatable, Sendable {
    case idle
    case connecting
    case connected
    case disconnected
}

enum CallSignalingControlFrameAction: Equatable, Sendable {
    case forward
    case ignore
    case respond(Data)
    case disconnect(CallSignalingDisconnectReason)
}

/// Application-level ping/pong is part of the call signaling contract in
/// addition to RFC 6455 control frames. This parser is deliberately bounded
/// and echoes only a primitive `ts`, never an opaque payload.
enum CallSignalingControlFrame {
    static let maximumControlFrameBytes = 4_096

    static func action(for data: Data) -> CallSignalingControlFrameAction {
        guard !data.isEmpty, data.count <= maximumControlFrameBytes,
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let rawEvent = dictionary["event"] as? String
        else { return .forward }
        let event = rawEvent.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if event == "pong" { return .ignore }
        if event == "session_revoked" || event == "kicked" {
            return .disconnect(.sessionRevoked)
        }
        guard event == "ping" else { return .forward }

        var response: [String: Any] = ["event": "pong"]
        if let number = dictionary["ts"] as? NSNumber {
            response["ts"] = number
        } else if let value = dictionary["ts"] as? String,
                  !value.isEmpty,
                  value.utf8.count <= 128,
                  !value.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0)
                  })
        {
            response["ts"] = value
        }
        guard let encoded = try? JSONSerialization.data(
            withJSONObject: response,
            options: [.sortedKeys]
        ), encoded.count <= maximumControlFrameBytes
        else { return .ignore }
        return .respond(encoded)
    }

    static func defaultPong() -> Data {
        Data(#"{"event":"pong"}"#.utf8)
    }
}

/// Owns exactly one transport for one authenticated user session.
public actor CallSignalingSession: CallSignalingSending {
    public static let maximumQueuedEvents = 256

    private struct SessionIdentity: Equatable, Sendable {
        let generation: UInt64
        let sessionID: String
    }

    private let transport: any CallSignalingTransport
    private var configuration: CallSignalingConfiguration?
    private var state: CallSignalingConnectionState = .idle
    private var queue: [CallSignalingOutboundEvent] = []
    private var lifecycleGeneration: UInt64 = 0
    private var flushingGeneration: UInt64?

    public init(transport: any CallSignalingTransport) {
        self.transport = transport
    }

    public func start(configuration newConfiguration: CallSignalingConfiguration) async throws {
        if let configuration,
           configuration.sessionID != newConfiguration.sessionID
        {
            throw CallSignalingSessionError.differentSessionAlreadyActive
        }
        configuration = newConfiguration
        guard state != .connected, state != .connecting else { return }
        let identity = SessionIdentity(
            generation: nextGeneration(),
            sessionID: newConfiguration.sessionID
        )
        state = .connecting
        do {
            try await transport.connect(configuration: newConfiguration)
            try requireCurrent(identity)
            state = .connected
            try await flushQueue(identity: identity)
            try requireCurrent(identity)
        } catch {
            guard isCurrent(identity) else {
                throw CancellationError()
            }
            state = .disconnected
            throw error
        }
    }

    public func reconnect() async throws {
        guard let configuration else { throw CallSignalingSessionError.notStarted }
        guard state != .connected, state != .connecting else { return }
        try await start(configuration: configuration)
    }

    public func send(_ event: CallSignalingOutboundEvent) async throws {
        guard let identity = currentIdentity() else {
            throw CallSignalingSessionError.notStarted
        }
        guard state == .connected, flushingGeneration == nil else {
            try enqueue(event)
            return
        }
        do {
            try await transport.send(event)
            try requireCurrent(identity)
        } catch {
            guard isCurrent(identity) else {
                throw CancellationError()
            }
            state = .disconnected
            try enqueue(event)
            throw error
        }
    }

    public func receivedPing(_ payload: Data?) async throws {
        guard state == .connected, let identity = currentIdentity() else {
            return
        }
        do {
            try await transport.sendPong(payload)
            try requireCurrent(identity)
        } catch {
            guard isCurrent(identity) else {
                throw CancellationError()
            }
            throw error
        }
    }

    public func markDisconnected() {
        guard state != .idle else { return }
        _ = nextGeneration()
        state = .disconnected
        flushingGeneration = nil
    }

    public func stop() async {
        let identity = SessionIdentity(
            generation: nextGeneration(),
            sessionID: configuration?.sessionID ?? ""
        )
        configuration = nil
        state = .idle
        queue.removeAll(keepingCapacity: false)
        flushingGeneration = nil
        await transport.disconnect()
        guard lifecycleGeneration == identity.generation else { return }
    }

    public func snapshot() -> (CallSignalingConnectionState, Int) {
        (state, queue.count)
    }

    private func enqueue(_ event: CallSignalingOutboundEvent) throws {
        if let key = event.coalescingKey,
           let index = queue.firstIndex(where: { $0.coalescingKey == key })
        {
            queue[index] = event
            return
        }
        if queue.count >= Self.maximumQueuedEvents {
            if event.isTerminal,
               let expendable = queue.firstIndex(where: \.isICE)
            {
                queue.remove(at: expendable)
            } else {
                throw CallSignalingSessionError.queueFull
            }
        }
        queue.append(event)
    }

    private func flushQueue(identity: SessionIdentity) async throws {
        flushingGeneration = identity.generation
        defer {
            if flushingGeneration == identity.generation {
                flushingGeneration = nil
            }
        }
        while isCurrent(identity), state == .connected, !queue.isEmpty {
            let next = queue.removeFirst()
            do {
                try await transport.send(next)
                try requireCurrent(identity)
            } catch {
                guard isCurrent(identity) else {
                    throw CancellationError()
                }
                queue.insert(next, at: 0)
                state = .disconnected
                throw error
            }
        }
    }

    private func nextGeneration() -> UInt64 {
        lifecycleGeneration &+= 1
        return lifecycleGeneration
    }

    private func currentIdentity() -> SessionIdentity? {
        guard let configuration else { return nil }
        return SessionIdentity(
            generation: lifecycleGeneration,
            sessionID: configuration.sessionID
        )
    }

    private func isCurrent(_ identity: SessionIdentity) -> Bool {
        lifecycleGeneration == identity.generation
            && configuration?.sessionID == identity.sessionID
    }

    private func requireCurrent(_ identity: SessionIdentity) throws {
        guard isCurrent(identity) else { throw CancellationError() }
    }
}
