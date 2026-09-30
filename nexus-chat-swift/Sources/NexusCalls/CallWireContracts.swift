import Foundation

public enum CallHTTPMethod: String, Equatable, Sendable {
    case get = "GET"
    case post = "POST"
}

public enum CallOperationIDError: Error, Equatable, Sendable {
    case invalid
}

/// Caller-owned identity for exactly one `/calls/start` payload. It is not
/// normalized: whitespace aliases and control characters are rejected exactly
/// as required by handoff 0061.
public struct CallOperationID: RawRepresentable, Hashable, Sendable,
    Codable, CustomStringConvertible
{
    public let rawValue: String

    public init?(rawValue: String) {
        guard (1...128).contains(rawValue.utf8.count),
              rawValue == rawValue.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ),
              !rawValue.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        self.rawValue = rawValue
    }

    public static func generate() -> Self {
        guard let value = Self(
            rawValue: UUID().uuidString.lowercased()
        ) else { preconditionFailure("UUID must be a valid call operation ID") }
        return value
    }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: rawValue) else {
            throw CallOperationIDError.invalid
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { "<call-operation-id>" }
}

/// A redacted, transport-neutral request. The app networking adapter supplies
/// the bearer token; no token is ever embedded in this value.
public struct CallHTTPRequest: Sendable, CustomDebugStringConvertible,
    CustomReflectable
{
    public let method: CallHTTPMethod
    public let path: String
    public let headers: [String: String]
    public let body: Data?
    public let requiresAccessToken: Bool

    public init(
        method: CallHTTPMethod,
        path: String,
        headers: [String: String],
        body: Data?,
        requiresAccessToken: Bool
    ) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
        self.requiresAccessToken = requiresAccessToken
    }

    public var debugDescription: String {
        "CallHTTPRequest(method: \(method.rawValue), path: \(path), body: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallDeliveredBody: Codable, Equatable, Sendable {
    public let source: String
    public let displayed: Bool
    public let surface: String

    public init(
        source: String = "ios_callkit",
        displayed: Bool = true,
        surface: String = "callkit"
    ) {
        self.source = source
        self.displayed = displayed
        self.surface = surface
    }
}

public struct CallNativeDeliveredBody: Codable, Equatable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let deliverySecret: CallSensitiveString
    public let source: String
    public let displayed: Bool
    public let surface: String

    public init(
        deliverySecret: CallSensitiveString,
        source: String = "ios_pushkit",
        displayed: Bool = true,
        surface: String = "callkit"
    ) {
        self.deliverySecret = deliverySecret
        self.source = source
        self.displayed = displayed
        self.surface = surface
    }

    private enum CodingKeys: String, CodingKey {
        case deliverySecret = "delivery_secret"
        case source
        case displayed
        case surface
    }

    public var debugDescription: String {
        "CallNativeDeliveredBody(deliverySecret: <redacted>, source: ios_pushkit)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallAnswerBody: Codable, Equatable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let sdp: CallSensitiveString
    public let type: String
    public let video: Bool

    public init(sdp: CallSensitiveString, video: Bool) {
        self.sdp = sdp
        type = "answer"
        self.video = video
    }

    public var debugDescription: String {
        "CallAnswerBody(sdp: <redacted>, type: answer, video: \(video))"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

/// Verified legacy `/calls/start` payload. The offer is created locally and
/// persisted by the backend in the same request that allocates `call_id`, so
/// the callee never receives an SDP-less ringing notification.
public struct CallStartBody: Encodable, Equatable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let peerID: CallUserID
    public let mediaType: CallMediaType
    public let chatID: String?
    public let offer: CallSessionDescription
    public let clientOperationID: CallOperationID

    public init(
        peerID: CallUserID,
        mediaType: CallMediaType,
        chatID: String? = nil,
        offer: CallSessionDescription,
        clientOperationID: CallOperationID = .generate()
    ) {
        self.peerID = peerID
        self.mediaType = mediaType
        let cleanChatID = chatID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.chatID = cleanChatID?.isEmpty == false ? cleanChatID : nil
        self.offer = offer
        self.clientOperationID = clientOperationID
    }

    private enum CodingKeys: String, CodingKey {
        case peerID = "to_user_id"
        case mediaType = "call_type"
        case chatID = "chat_id"
        case offerSDP = "offer_sdp"
        case offerType = "offer_type"
        case clientOperationID = "idempotency_key"
    }

    public func encode(to encoder: Encoder) throws {
        try offer.validateSize()
        guard offer.type == .offer else { throw CallWireError.invalidOfferType }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(peerID.rawValue, forKey: .peerID)
        try container.encode(mediaType.rawValue, forKey: .mediaType)
        try container.encodeIfPresent(chatID, forKey: .chatID)
        try container.encode(offer.sdp, forKey: .offerSDP)
        try container.encode(CallSDPType.offer.rawValue, forKey: .offerType)
        try container.encode(clientOperationID, forKey: .clientOperationID)
    }

    public var debugDescription: String {
        "CallStartBody(peerID: \(peerID), media: \(mediaType.rawValue), offer: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallICEBody: Codable, Equatable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let candidate: CallICECandidate

    public init(candidate: CallICECandidate) {
        self.candidate = candidate
    }

    public var debugDescription: String {
        "CallICEBody(candidate: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallNativeRejectBody: Codable, Equatable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let deliverySecret: CallSensitiveString

    public init(deliverySecret: CallSensitiveString) {
        self.deliverySecret = deliverySecret
    }

    private enum CodingKeys: String, CodingKey {
        case deliverySecret = "delivery_secret"
    }

    public var debugDescription: String {
        "CallNativeRejectBody(deliverySecret: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public enum CallRESTContract {
    public static func start(
        build: String,
        body: CallStartBody
    ) throws -> CallHTTPRequest {
        try json(
            method: .post,
            path: "/api/calls/start",
            build: build,
            body: body,
            requiresAccessToken: true,
            additionalHeaders: [
                "Idempotency-Key": body.clientOperationID.rawValue,
            ]
        )
    }

    public static func startOperation(
        build: String,
        clientOperationID: CallOperationID
    ) -> CallHTTPRequest {
        CallHTTPRequest(
            method: .get,
            path: "/api/calls/operations/\(pathSegment(clientOperationID.rawValue))",
            headers: ["X-Nexus-App-Build": build],
            body: nil,
            requiresAccessToken: true
        )
    }

    public static func iceServers(build: String) -> CallHTTPRequest {
        CallHTTPRequest(
            method: .get,
            path: "/api/calls/ice-servers",
            headers: ["X-Nexus-App-Build": build],
            body: nil,
            requiresAccessToken: true
        )
    }

    public static func delivered(
        callID: CallID,
        build: String
    ) throws -> CallHTTPRequest {
        try json(
            method: .post,
            path: "/api/calls/\(pathSegment(callID))/delivered",
            build: build,
            body: CallDeliveredBody(),
            requiresAccessToken: true
        )
    }

    public static func nativeDelivered(
        callID: CallID,
        build: String,
        deliverySecret: CallSensitiveString
    ) throws -> CallHTTPRequest {
        try json(
            method: .post,
            path: "/api/calls/\(pathSegment(callID))/native-delivered",
            build: build,
            body: CallNativeDeliveredBody(deliverySecret: deliverySecret),
            requiresAccessToken: false
        )
    }

    public static func answer(
        callID: CallID,
        build: String,
        body: CallAnswerBody
    ) throws -> CallHTTPRequest {
        try CallSessionDescription(type: .answer, sdp: body.sdp).validateSize()
        return try json(
            method: .post,
            path: "/api/calls/\(pathSegment(callID))/answer",
            build: build,
            body: body,
            requiresAccessToken: true
        )
    }

    public static func ice(
        callID: CallID,
        build: String,
        candidate: CallICECandidate
    ) throws -> CallHTTPRequest {
        try candidate.validateSize()
        return try json(
            method: .post,
            path: "/api/calls/\(pathSegment(callID))/ice",
            build: build,
            body: CallICEBody(candidate: candidate),
            requiresAccessToken: true
        )
    }

    public static func hangup(
        callID: CallID,
        build: String
    ) -> CallHTTPRequest {
        emptyPost(
            path: "/api/calls/\(pathSegment(callID))/hangup",
            build: build,
            requiresAccessToken: true
        )
    }

    public static func reject(
        callID: CallID,
        build: String
    ) -> CallHTTPRequest {
        emptyPost(
            path: "/api/calls/\(pathSegment(callID))/reject",
            build: build,
            requiresAccessToken: true
        )
    }

    public static func nativeReject(
        callID: CallID,
        build: String,
        deliverySecret: CallSensitiveString
    ) throws -> CallHTTPRequest {
        try json(
            method: .post,
            path: "/api/calls/\(pathSegment(callID))/native-reject",
            build: build,
            body: CallNativeRejectBody(deliverySecret: deliverySecret),
            requiresAccessToken: false
        )
    }

    public static func setup(
        callID: CallID,
        build: String
    ) -> CallHTTPRequest {
        CallHTTPRequest(
            method: .get,
            path: "/api/calls/\(pathSegment(callID))/setup",
            headers: ["X-Nexus-App-Build": build],
            body: nil,
            requiresAccessToken: true
        )
    }

    private static func emptyPost(
        path: String,
        build: String,
        requiresAccessToken: Bool
    ) -> CallHTTPRequest {
        CallHTTPRequest(
            method: .post,
            path: path,
            headers: [
                "Content-Type": "application/json",
                "X-Nexus-App-Build": build,
            ],
            body: Data("{}".utf8),
            requiresAccessToken: requiresAccessToken
        )
    }

    private static func json<Body: Encodable>(
        method: CallHTTPMethod,
        path: String,
        build: String,
        body: Body,
        requiresAccessToken: Bool,
        additionalHeaders: [String: String] = [:]
    ) throws -> CallHTTPRequest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var headers = additionalHeaders
        headers["Content-Type"] = "application/json"
        headers["X-Nexus-App-Build"] = build
        return CallHTTPRequest(
            method: method,
            path: path,
            headers: headers,
            body: try encoder.encode(body),
            requiresAccessToken: requiresAccessToken
        )
    }

    private static func pathSegment(_ callID: CallID) -> String {
        pathSegment(callID.rawValue)
    }

    private static func pathSegment(_ rawValue: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return rawValue.addingPercentEncoding(withAllowedCharacters: allowed)
            ?? rawValue
    }
}

public struct CallStartResponse: Decodable, Equatable, Sendable {
    public let callID: CallID
    public let status: CallServerStatus?
    public let peerID: CallUserID?
    public let mediaType: CallMediaType?
    public let startedAt: Date?
    public let expiresAt: Date?
    public let revision: Int?
    public let idempotent: Bool?
    public let traceID: String?

    public init(
        callID: CallID,
        status: CallServerStatus? = nil,
        peerID: CallUserID? = nil,
        mediaType: CallMediaType? = nil,
        startedAt: Date? = nil,
        expiresAt: Date? = nil,
        revision: Int? = nil,
        idempotent: Bool? = nil,
        traceID: String? = nil
    ) {
        self.callID = callID
        self.status = status
        self.peerID = peerID
        self.mediaType = mediaType
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.revision = revision
        self.idempotent = idempotent
        self.traceID = traceID
    }

    private enum CodingKeys: String, CodingKey {
        case callID = "call_id"
        case status
        case peerID = "to_user_id"
        case mediaType = "call_type"
        case startedAt = "started_at"
        case expiresAt = "expires_at"
        case revision
        case idempotent
        case traceID = "trace_id"
    }
}

public struct CallICEServerResponse: Decodable, Equatable, Sendable {
    public let iceServers: [RTCICEServerConfiguration]
    public let ttl: Int?

    private enum CodingKeys: String, CodingKey {
        case iceServers = "ice_servers"
        case camelCaseICEServers = "iceServers"
        case ttl
        case data
    }

    private struct Nested: Decodable {
        let iceServers: [RTCICEServerConfiguration]

        private enum CodingKeys: String, CodingKey {
            case iceServers = "ice_servers"
            case camelCaseICEServers = "iceServers"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            iceServers = try container.decodeIfPresent(
                [RTCICEServerConfiguration].self,
                forKey: .iceServers
            ) ?? container.decodeIfPresent(
                [RTCICEServerConfiguration].self,
                forKey: .camelCaseICEServers
            ) ?? []
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ttl = try container.decodeIfPresent(Int.self, forKey: .ttl)
        let direct = try container.decodeIfPresent(
            [RTCICEServerConfiguration].self,
            forKey: .iceServers
        ) ?? container.decodeIfPresent(
            [RTCICEServerConfiguration].self,
            forKey: .camelCaseICEServers
        )
        let nested = try container.decodeIfPresent(Nested.self, forKey: .data)
        iceServers = direct ?? nested?.iceServers ?? []
    }
}

public struct CallAnswerResponse: Decodable, Equatable, Sendable {
    public let status: CallServerStatus
    public let acceptedAt: Date?
    public let answerFromUserID: CallUserID?
    public let answerSDPPresent: Bool?

    public init(
        status: CallServerStatus,
        acceptedAt: Date? = nil,
        answerFromUserID: CallUserID? = nil,
        answerSDPPresent: Bool? = nil
    ) {
        self.status = status
        self.acceptedAt = acceptedAt
        self.answerFromUserID = answerFromUserID
        self.answerSDPPresent = answerSDPPresent
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case acceptedAt = "accepted_at"
        case answerFromUserID = "answer_from_user_id"
        case answerSDP = "answer_sdp"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(CallServerStatus.self, forKey: .status)
        acceptedAt = try? container.decodeIfPresent(Date.self, forKey: .acceptedAt)
        answerFromUserID = try container.decodeIfPresent(CallUserID.self, forKey: .answerFromUserID)
        if container.contains(.answerSDP) {
            answerSDPPresent = !(try container.decodeIfPresent(String.self, forKey: .answerSDP) ?? "").isEmpty
        } else {
            answerSDPPresent = nil
        }
    }
}

public struct CallSetupSnapshot: Decodable, Equatable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let status: CallServerStatus
    public let terminal: Bool
    public let offer: CallSessionDescription?
    public let answer: CallSessionDescription?
    public let remoteICECandidates: [CallICECandidate]
    public let iceServers: [RTCICEServerConfiguration]

    public init(
        status: CallServerStatus,
        terminal: Bool = false,
        offer: CallSessionDescription? = nil,
        answer: CallSessionDescription? = nil,
        remoteICECandidates: [CallICECandidate] = [],
        iceServers: [RTCICEServerConfiguration] = []
    ) {
        self.status = status
        self.terminal = terminal
        self.offer = offer
        self.answer = answer
        self.remoteICECandidates = remoteICECandidates
        self.iceServers = iceServers
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case terminal
        case offer
        case offerSDP = "offer_sdp"
        case offerType = "offer_type"
        case answer
        case answerSDP = "answer_sdp"
        case ice
        case candidates
        case iceCandidates = "ice_candidates"
        case remoteICECandidates = "remote_ice_candidates"
        case iceServers = "ice_servers"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(CallServerStatus.self, forKey: .status)
        terminal = try container.decodeIfPresent(Bool.self, forKey: .terminal)
            ?? status.isTerminal
        if let value = try container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .offerSDP
        ) {
            let decoded = CallSessionDescription(type: .offer, sdp: value)
            try decoded.validateSize()
            offer = decoded
        } else if let value = try container.decodeIfPresent(
            CallSetupSDPValue.self,
            forKey: .offer
        ) {
            guard value.type == nil || value.type == .offer else {
                throw CallWireError.invalidOfferType
            }
            let decoded = CallSessionDescription(type: .offer, sdp: value.sdp)
            try decoded.validateSize()
            offer = decoded
        } else {
            offer = nil
        }
        if let value = try container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .answerSDP
        ) {
            let decoded = CallSessionDescription(type: .answer, sdp: value)
            try decoded.validateSize()
            answer = decoded
        } else if let value = try container.decodeIfPresent(
            CallSetupSDPValue.self,
            forKey: .answer
        ) {
            guard value.type == nil || value.type == .answer else {
                throw CallWireError.invalidOfferType
            }
            let decoded = CallSessionDescription(type: .answer, sdp: value.sdp)
            try decoded.validateSize()
            answer = decoded
        } else {
            answer = nil
        }
        let wireICE = try container.decodeIfPresent(
            [CallSetupICEValue].self,
            forKey: .remoteICECandidates
        ) ?? container.decodeIfPresent(
            [CallSetupICEValue].self,
            forKey: .iceCandidates
        ) ?? container.decodeIfPresent(
            [CallSetupICEValue].self,
            forKey: .ice
        ) ?? container.decodeIfPresent(
            [CallSetupICEValue].self,
            forKey: .candidates
        ) ?? []
        guard wireICE.count <= 256 else { throw CallServerError.invalidResponse }
        remoteICECandidates = wireICE.map(\.candidate)
        iceServers = try container.decodeIfPresent(
            [RTCICEServerConfiguration].self,
            forKey: .iceServers
        ) ?? []
        guard iceServers.count <= 32 else { throw CallServerError.invalidResponse }
    }

    public var debugDescription: String {
        "CallSetupSnapshot(status: \(status.rawValue), terminal: \(terminal), SDP/ICE: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

/// `/setup` uses nested `{sdp,type}` descriptions, while older deployments
/// returned flattened `offer_sdp`/`answer_sdp` fields. Both are explicit
/// backend representations, so recovery accepts both without guessing aliases.
private struct CallSetupSDPValue: Decodable {
    let sdp: CallSensitiveString
    let type: CallSDPType?

    private enum CodingKeys: String, CodingKey {
        case sdp
        case offerSDP = "offer_sdp"
        case answerSDP = "answer_sdp"
        case type
        case offerType = "offer_type"
    }

    init(from decoder: Decoder) throws {
        if let direct = try? decoder.singleValueContainer().decode(
            CallSensitiveString.self
        ) {
            sdp = direct
            type = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .sdp
        ) ?? container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .offerSDP
        ) ?? container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .answerSDP
        ) {
            sdp = value
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.sdp,
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Missing setup SDP"
                )
            )
        }
        let rawType = try container.decodeIfPresent(String.self, forKey: .type)
            ?? container.decodeIfPresent(String.self, forKey: .offerType)
        type = rawType.flatMap { CallSDPType(rawValue: $0.lowercased()) }
        if rawType != nil, type == nil { throw CallWireError.invalidOfferType }
    }
}

/// Setup ICE entries are currently envelopes (`from`, `candidate:{...}`),
/// while legacy snapshots used the candidate object directly.
private struct CallSetupICEValue: Decodable {
    let candidate: CallICECandidate

    private enum CodingKeys: String, CodingKey { case candidate }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.candidate),
           (try? container.decode(String.self, forKey: .candidate)) == nil
        {
            candidate = try container.decode(
                CallICECandidate.self,
                forKey: .candidate
            )
        } else {
            candidate = try CallICECandidate(from: decoder)
        }
        try candidate.validateSize()
    }
}

public enum CallServerError: Error, Equatable, Sendable {
    case unauthenticated
    case forbidden
    case conflict(code: String?)
    case rateLimited
    case transport
    case invalidResponse

    public var isCallNotRingingRace: Bool {
        guard case let .conflict(code) = self else { return false }
        return code?.lowercased() == "call_not_ringing"
    }

    public var isTerminalStateRace: Bool {
        guard case let .conflict(code) = self else { return false }
        return switch code?.lowercased() {
        case "call_not_ringing", "call_state_changed": true
        default: false
        }
    }
}

public protocol CallRESTServing: Sendable {
    func start(body: CallStartBody) async throws -> CallStartResponse
    func recoverStart(
        clientOperationID: CallOperationID
    ) async throws -> CallStartResponse?
    func iceServers() async throws -> [RTCICEServerConfiguration]
    func delivered(callID: CallID, body: CallDeliveredBody) async throws
    func nativeDelivered(callID: CallID, body: CallNativeDeliveredBody) async throws
    func answer(callID: CallID, body: CallAnswerBody) async throws -> CallAnswerResponse
    func sendICE(callID: CallID, body: CallICEBody) async throws
    func hangup(callID: CallID) async throws
    func reject(callID: CallID) async throws
    func nativeReject(callID: CallID, body: CallNativeRejectBody) async throws
    func setup(callID: CallID) async throws -> CallSetupSnapshot
}

public extension CallRESTServing {
    func start(body: CallStartBody) async throws -> CallStartResponse {
        _ = body
        throw CallServerError.invalidResponse
    }

    func recoverStart(
        clientOperationID: CallOperationID
    ) async throws -> CallStartResponse? {
        _ = clientOperationID
        throw CallServerError.invalidResponse
    }

    func iceServers() async throws -> [RTCICEServerConfiguration] {
        throw CallServerError.invalidResponse
    }
}
