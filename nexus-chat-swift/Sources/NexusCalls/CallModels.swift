import Foundation

public enum CallIdentifierError: Error, Equatable, Sendable {
    case empty
    case tooLong
    case containsControlCharacter
}

/// A server-side call identifier. CallKit UUIDs must never replace this value.
public struct CallID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) throws {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw CallIdentifierError.empty }
        guard value.utf8.count <= 256 else { throw CallIdentifierError.tooLong }
        guard !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw CallIdentifierError.containsControlCharacter }
        self.rawValue = value
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        do {
            try self.init(value)
        } catch {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid call_id")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public struct CallUserID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) throws {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw CallIdentifierError.empty }
        guard value.utf8.count <= 256 else { throw CallIdentifierError.tooLong }
        guard !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw CallIdentifierError.containsControlCharacter }
        self.rawValue = value
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        do {
            try self.init(value)
        } catch {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid user id")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

/// Secret-bearing strings deliberately redact description, debug output, and reflection.
public struct CallSensitiveString: Hashable, Sendable, Codable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    private let storage: String

    public init(_ value: String) throws {
        guard !value.isEmpty else { throw CallWireError.emptySensitiveValue }
        self.storage = value
    }

    public func withUnsafeValue<Result>(
        _ body: (String) throws -> Result
    ) rethrows -> Result {
        try body(storage)
    }

    public var utf8Count: Int { storage.utf8.count }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        try self.init(value)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storage)
    }

    public var description: String { "<redacted>" }
    public var debugDescription: String { "<redacted>" }
    public var customMirror: Mirror { Mirror(reflecting: "<redacted>") }
}

public enum CallWireError: Error, Equatable, Sendable {
    case emptySensitiveValue
    case invalidOfferType
    case missingCallerID
    case missingOfferSDP
    case invalidExpiry
    case invalidURL
    case sdpTooLarge
    case iceCandidateTooLarge
}

public enum CallPayloadLimits {
    public static let maximumSDPBytes = 256 * 1_024
    public static let maximumICECandidateBytes = 16 * 1_024
}

public enum VoIPPushTokenContract {
    public static let minimumBytes = 10
    public static let maximumBytes = 4_096

    public static func accepts(_ token: String) -> Bool {
        let count = token.utf8.count
        return count >= minimumBytes && count <= maximumBytes
            && !token.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }
}

public enum CallMediaType: String, Codable, Equatable, Sendable {
    case audio
    case video
}

public enum CallSDPType: String, Codable, Equatable, Sendable {
    case offer
    case answer
}

public struct CallSessionDescription: Equatable, Sendable, Codable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let type: CallSDPType
    public let sdp: CallSensitiveString

    public init(type: CallSDPType, sdp: CallSensitiveString) {
        self.type = type
        self.sdp = sdp
    }

    public func validateSize() throws {
        guard sdp.utf8Count <= CallPayloadLimits.maximumSDPBytes else {
            throw CallWireError.sdpTooLarge
        }
    }

    public var debugDescription: String {
        "CallSessionDescription(type: \(type.rawValue), sdp: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallICECandidate: Hashable, Sendable, Codable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let candidate: CallSensitiveString
    public let sdpMid: String?
    public let sdpMLineIndex: Int32

    public init(
        candidate: CallSensitiveString,
        sdpMid: String?,
        sdpMLineIndex: Int32
    ) {
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }

    public func validateSize() throws {
        guard candidate.utf8Count <= CallPayloadLimits.maximumICECandidateBytes else {
            throw CallWireError.iceCandidateTooLarge
        }
    }

    private enum CodingKeys: String, CodingKey {
        case candidate
        case sdpMid
        case sdpMLineIndex
    }

    public var debugDescription: String {
        "CallICECandidate(candidate: <redacted>, mid: \(sdpMid ?? "nil"), index: \(sdpMLineIndex))"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct RTCICEServerConfiguration: Hashable, Sendable, Codable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let urls: [String]
    public let username: String?
    public let credential: CallSensitiveString?

    public init(
        urls: [String],
        username: String? = nil,
        credential: CallSensitiveString? = nil
    ) {
        self.urls = urls
        self.username = username
        self.credential = credential
    }

    private enum CodingKeys: String, CodingKey {
        case urls
        case url
        case uri
        case username
        case user
        case credential
        case password
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let array = (try? container.decodeIfPresent([String].self, forKey: .urls))
            ?? nil
        let single = (try? container.decodeIfPresent(String.self, forKey: .urls))
            ?? (try? container.decodeIfPresent(String.self, forKey: .url))
            ?? (try? container.decodeIfPresent(String.self, forKey: .uri))
        urls = (array ?? single.map { [$0] } ?? []).compactMap { value in
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        username = (try? container.decodeIfPresent(String.self, forKey: .username))
            ?? (try? container.decodeIfPresent(String.self, forKey: .user))
        let rawCredential =
            (try? container.decodeIfPresent(String.self, forKey: .credential))
            ?? (try? container.decodeIfPresent(String.self, forKey: .password))
        if let rawCredential, !rawCredential.isEmpty {
            credential = try CallSensitiveString(rawCredential)
        } else {
            credential = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(urls, forKey: .urls)
        try container.encodeIfPresent(username, forKey: .username)
        try container.encodeIfPresent(credential, forKey: .credential)
    }

    public var debugDescription: String {
        "RTCICEServerConfiguration(urls: \(urls.count), credential: <redacted>)"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct IncomingCallPayload: Decodable, Sendable,
    CustomDebugStringConvertible, CustomReflectable
{
    public let callID: CallID
    public let callerID: CallUserID
    /// PushKit intentionally carries only `offer_available` on the current
    /// backend. The authoritative SDP is fetched from `/calls/{id}/setup`
    /// before answering, while signaling/main-WS deliveries may still include
    /// the offer inline.
    public let offer: CallSessionDescription?
    public let mediaType: CallMediaType
    public let deliverySecret: CallSensitiveString?
    public let expiresAt: Date

    public init(
        callID: CallID,
        callerID: CallUserID,
        offer: CallSessionDescription? = nil,
        mediaType: CallMediaType,
        deliverySecret: CallSensitiveString?,
        expiresAt: Date
    ) {
        self.callID = callID
        self.callerID = callerID
        self.offer = offer
        self.mediaType = mediaType
        self.deliverySecret = deliverySecret
        self.expiresAt = expiresAt
    }

    private enum CodingKeys: String, CodingKey {
        case callID = "call_id"
        case fromUserID = "from_user_id"
        case callerID = "caller_id"
        case offerSDP = "offer_sdp"
        case offerType = "offer_type"
        case callType = "call_type"
        case video
        case deliverySecret = "delivery_secret"
        case alternateDeliverySecret = "call_delivery_secret"
        case expiresAt = "expires_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        callID = try container.decode(CallID.self, forKey: .callID)
        if let value = try container.decodeIfPresent(CallUserID.self, forKey: .fromUserID)
            ?? container.decodeIfPresent(CallUserID.self, forKey: .callerID)
        {
            callerID = value
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.fromUserID,
                .init(codingPath: decoder.codingPath, debugDescription: "Missing caller id")
            )
        }

        if let sdp = try container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .offerSDP
        ) {
            let offerType = try container.decodeIfPresent(
                String.self,
                forKey: .offerType
            ) ?? CallSDPType.offer.rawValue
            guard offerType.lowercased() == CallSDPType.offer.rawValue else {
                throw DecodingError.dataCorruptedError(
                    forKey: .offerType,
                    in: container,
                    debugDescription: "offer_type must be offer"
                )
            }
            let decoded = CallSessionDescription(type: .offer, sdp: sdp)
            try decoded.validateSize()
            offer = decoded
        } else {
            offer = nil
        }

        let video = try container.decodeFlexibleBoolIfPresent(forKey: .video) ?? false
        let callType = try container.decodeIfPresent(String.self, forKey: .callType)
        mediaType = video || callType?.lowercased() == "video" ? .video : .audio
        deliverySecret = try container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .deliverySecret
        ) ?? container.decodeIfPresent(
            CallSensitiveString.self,
            forKey: .alternateDeliverySecret
        )
        expiresAt = try container.decodeFlexibleDate(forKey: .expiresAt)
    }

    public var debugDescription: String {
        "IncomingCallPayload(callID: \(callID), callerID: \(callerID), media: \(mediaType.rawValue), offer: <redacted>, deliverySecret: <redacted>, expiresAt: \(expiresAt))"
    }

    public var customMirror: Mirror { Mirror(reflecting: debugDescription) }
}

public struct CallServerStatus: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue.lowercased()
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self.init(rawValue: value)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let initiated = Self(rawValue: "initiated")
    public static let ringing = Self(rawValue: "ringing")
    public static let active = Self(rawValue: "active")
    public static let missed = Self(rawValue: "missed")
    public static let canceled = Self(rawValue: "canceled")
    public static let declined = Self(rawValue: "declined")
    public static let rejected = Self(rawValue: "rejected")
    public static let completed = Self(rawValue: "completed")

    public var isTerminal: Bool {
        switch rawValue {
        case "missed", "canceled", "cancelled", "declined", "rejected", "completed", "ended", "failed":
            return true
        default:
            return false
        }
    }
}

public enum CallPeerConnectionState: Equatable, Sendable {
    case new
    case connecting
    case connected
    case disconnected
    case failed
    case closed
}

public enum ManagedCallPhase: Equatable, Sendable {
    case ringing
    case answering
    case connecting
    case connected
}

public struct ManagedCallSnapshot: Equatable, Sendable {
    public let callID: CallID
    public let callUUID: UUID
    public let phase: ManagedCallPhase
    public let mediaType: CallMediaType
    public let connectedAt: Date?
    public let bufferedRemoteICECount: Int

    public init(
        callID: CallID,
        callUUID: UUID,
        phase: ManagedCallPhase,
        mediaType: CallMediaType,
        connectedAt: Date?,
        bufferedRemoteICECount: Int
    ) {
        self.callID = callID
        self.callUUID = callUUID
        self.phase = phase
        self.mediaType = mediaType
        self.connectedAt = connectedAt
        self.bufferedRemoteICECount = bufferedRemoteICECount
    }
}

private extension KeyedDecodingContainer {
    func decodeFlexibleBoolIfPresent(forKey key: Key) throws -> Bool? {
        guard contains(key) else { return nil }
        if try decodeNil(forKey: key) { return nil }
        if let value = try? decode(Bool.self, forKey: key) { return value }
        if let number = try? decode(Int.self, forKey: key) { return number != 0 }
        if let text = try? decode(String.self, forKey: key) {
            switch text.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: break
            }
        }
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: self,
            debugDescription: "Expected boolean"
        )
    }

    func decodeFlexibleDate(forKey key: Key) throws -> Date {
        if let timestamp = try? decode(Double.self, forKey: key) {
            // Millisecond timestamps are accepted without weakening ISO-8601 validation.
            return Date(timeIntervalSince1970: timestamp > 10_000_000_000 ? timestamp / 1_000 : timestamp)
        }
        let value = try decode(String.self, forKey: key)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        guard let date = fractional.date(from: value) ?? standard.date(from: value) else {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: self,
                debugDescription: "Unsupported expires_at"
            )
        }
        return date
    }
}
