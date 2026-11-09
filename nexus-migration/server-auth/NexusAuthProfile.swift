import Foundation

public enum NexusAuthProfileError: Error, Sendable {
    case invalidReply, payloadTooLarge, bindingMismatch
}

/// No implicit defaults or Optional collapse: missing and explicit null differ.
public enum NexusProfileField<Value: Sendable & Equatable>: Sendable, Equatable,
    CustomStringConvertible, CustomDebugStringConvertible {
    case missing, null, value(Value)
    public var description: String {
        switch self {
        case .missing: return "NexusProfileField.missing"
        case .null: return "NexusProfileField.null"
        case .value: return "NexusProfileField.value([REDACTED])"
        }
    }
    public var debugDescription: String { description }
}

extension NexusProfileField: Decodable where Value: Decodable {
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ProfileKey.self)
        let presence = try fields.decode(String.self, forKey: .key("presence"))
        switch presence {
        case "missing", "null":
            try exact(fields, ["presence"])
            self = presence == "missing" ? .missing : .null
        case "value":
            try exact(fields, ["presence", "value"])
            self = .value(try fields.decode(Value.self, forKey: .key("value")))
        default: throw NexusAuthProfileError.invalidReply
        }
    }
}

public struct NexusAuthCompatibilityProfile: Sendable, Equatable, Decodable,
    CustomStringConvertible, CustomDebugStringConvertible {
    public let localName: NexusProfileField<String>
    /// Compatibility text, not a declared backend date-time contract.
    public let lastSeen: NexusProfileField<String>
    public let isBlocked: NexusProfileField<Bool>
    public let blockedMe: NexusProfileField<Bool>
    public var description: String { "NexusAuthCompatibilityProfile([REDACTED])" }
    public var debugDescription: String { description }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ProfileKey.self)
        try exact(fields, ["local_name", "last_seen", "is_blocked", "blocked_me"])
        localName = try fields.decode(NexusProfileField<String>.self, forKey: .key("local_name"))
        lastSeen = try fields.decode(NexusProfileField<String>.self, forKey: .key("last_seen"))
        isBlocked = try fields.decode(NexusProfileField<Bool>.self, forKey: .key("is_blocked"))
        blockedMe = try fields.decode(NexusProfileField<Bool>.self, forKey: .key("blocked_me"))
    }
}

/// This is the sanitized own Rust wire model, not the legacy UI UserProfile.
/// Date and URL strings stay exact; no formatter, URL fetch or cache merge runs.
public struct NexusAuthProfileSnapshot: Sendable, Equatable, Decodable,
    CustomStringConvertible, CustomDebugStringConvertible {
    public let accountID: String
    public let displayName: String
    public let email: NexusProfileField<String>
    public let username: NexusProfileField<String>
    public let avatarURL: NexusProfileField<String>
    public let bio: NexusProfileField<String>
    /// Rust validated RFC3339 representation, without conversion into Date.
    public let createdAt: NexusProfileField<String>
    public let isOnline: NexusProfileField<Bool>
    public let status: NexusProfileField<String>
    public let compatibility: NexusAuthCompatibilityProfile
    public var description: String { "NexusAuthProfileSnapshot([REDACTED])" }
    public var debugDescription: String { description }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ProfileKey.self)
        try exact(fields, ["id", "display_name", "email", "username", "avatar_url", "bio",
                           "created_at", "is_online", "status", "compatibility"])
        accountID = try fields.decode(String.self, forKey: .key("id"))
        displayName = try fields.decode(String.self, forKey: .key("display_name"))
        email = try fields.decode(NexusProfileField<String>.self, forKey: .key("email"))
        username = try fields.decode(NexusProfileField<String>.self, forKey: .key("username"))
        avatarURL = try fields.decode(NexusProfileField<String>.self, forKey: .key("avatar_url"))
        bio = try fields.decode(NexusProfileField<String>.self, forKey: .key("bio"))
        createdAt = try fields.decode(NexusProfileField<String>.self, forKey: .key("created_at"))
        isOnline = try fields.decode(NexusProfileField<Bool>.self, forKey: .key("is_online"))
        status = try fields.decode(NexusProfileField<String>.self, forKey: .key("status"))
        compatibility = try fields.decode(NexusAuthCompatibilityProfile.self, forKey: .key("compatibility"))
        guard canonicalAccount(accountID) == accountID, status != .null else { throw NexusAuthProfileError.invalidReply }
        if case let .value(value) = avatarURL, value.unicodeScalars.count > 2048 { throw NexusAuthProfileError.invalidReply }
    }
}

public struct NexusAuthProfileIssue: Sendable, Equatable, Decodable {
    public enum Field: String, Sendable, Decodable {
        case response, id, email, username, bio, status
        case displayName = "display_name", avatarURL = "avatar_url", createdAt = "created_at", isOnline = "is_online"
        case localName = "local_name", lastSeen = "last_seen", isBlocked = "is_blocked", blockedMe = "blocked_me"
    }
    public enum Reason: String, Sendable, Decodable {
        case missingRequired = "missing_required", nullNotAllowed = "null_not_allowed", wrongType = "wrong_type"
        case duplicateField = "duplicate_field", invalidUUID = "invalid_uuid", accountMismatch = "account_mismatch"
        case invalidDateTime = "invalid_date_time", tooLong = "too_long", invalidJSON = "invalid_json", responseTooLarge = "response_too_large"
    }
    public let field: Field
    public let reason: Reason
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ProfileKey.self)
        try exact(fields, ["field", "reason"])
        field = try fields.decode(Field.self, forKey: .key("field"))
        reason = try fields.decode(Reason.self, forKey: .key("reason"))
    }
}

public enum NexusAuthProfileResult: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    case available(NexusAuthProfileSnapshot), unavailable(NexusAuthProfileIssue)
    public var description: String { "NexusAuthProfileResult([REDACTED])" }
    public var debugDescription: String { description }
}

/// Accepted only against the caller's existing owner/account/candidate context.
/// Awaiting-vault-commit captures are staging data, never authenticated UI proof.
public struct NexusAuthBoundProfile: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public enum Stage: String, Sendable, Decodable {
        case awaitingVaultCommit = "awaiting_vault_commit", authenticated
    }
    public static let maximumReplyBytes = 256 * 1024
    public let accountID: String
    public let credentialsTicket: NexusAuthTicket
    public let currentUserTicket: NexusAuthTicket
    public let stage: Stage
    public let result: NexusAuthProfileResult
    public var description: String { "NexusAuthBoundProfile([REDACTED])" }
    public var debugDescription: String { description }

    public init(replyJSON: Data, expectedAccountID: String, expectedCredentialsTicket: NexusAuthTicket,
                ownerContext: NexusAuthOwnerContext) throws {
        guard replyJSON.count <= Self.maximumReplyBytes else { throw NexusAuthProfileError.payloadTooLarge }
        guard ownerContext == .flow, let expectedAccount = canonicalAccount(expectedAccountID),
              expectedCredentialsTicket.owner.count == 32, expectedCredentialsTicket.sequence > 0,
              expectedCredentialsTicket.kind == "persist_login" else { throw NexusAuthProfileError.bindingMismatch }
        let reply: ProfileEnvelope
        do {
            var scanner = ProfileJSONScanner(bytes: Array(replyJSON))
            try scanner.validate()
            reply = try JSONDecoder().decode(ProfileEnvelope.self, from: replyJSON)
        } catch { throw NexusAuthProfileError.invalidReply }
        let effect = reply.effect
        let credentials = effect.credentialsTicket
        let current = effect.currentUserTicket
        guard effect.accountID == expectedAccount, credentials == expectedCredentialsTicket,
              current.kind == "current_user", current.owner == credentials.owner,
              current.generation == credentials.generation, current.sequence == credentials.sequence else {
            throw NexusAuthProfileError.bindingMismatch
        }
        switch reply.stage {
        case .awaitingVaultCommit:
            guard reply.accountID == nil else { throw NexusAuthProfileError.bindingMismatch }
        case .authenticated:
            guard reply.accountID == expectedAccount else { throw NexusAuthProfileError.bindingMismatch }
        }
        if case let .available(profile) = effect.result, profile.accountID != expectedAccount {
            throw NexusAuthProfileError.bindingMismatch
        }
        accountID = expectedAccount; credentialsTicket = credentials; currentUserTicket = current
        stage = reply.stage; result = effect.result
    }
}

private struct ProfileKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    static func key(_ value: String) -> Self { Self(stringValue: value)! }
}

private func exact(_ fields: KeyedDecodingContainer<ProfileKey>, _ keys: Set<String>) throws {
    guard Set(fields.allKeys.map(\.stringValue)) == keys else { throw NexusAuthProfileError.invalidReply }
}

private func canonicalAccount(_ value: String) -> String? {
    let bytes = Array(value.utf8)
    guard bytes.count == 36, bytes.enumerated().allSatisfy({ index, byte in
        [8,13,18,23].contains(index) ? byte == 45 : (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }) else { return nil }
    return value.lowercased()
}

private func profileTicket(_ decoder: Decoder) throws -> NexusAuthTicket {
    let fields = try decoder.container(keyedBy: ProfileKey.self)
    try exact(fields, ["owner", "generation", "sequence", "kind"])
    let ticket = NexusAuthTicket(owner: try fields.decode([UInt8].self, forKey: .key("owner")),
                                generation: try fields.decode(UInt64.self, forKey: .key("generation")),
                                sequence: try fields.decode(UInt64.self, forKey: .key("sequence")),
                                kind: try fields.decode(String.self, forKey: .key("kind")))
    guard ticket.owner.count == 32, ticket.sequence > 0 else { throw NexusAuthProfileError.invalidReply }
    return ticket
}

private struct ProfileEffect: Decodable {
    let accountID: String
    let credentialsTicket: NexusAuthTicket
    let currentUserTicket: NexusAuthTicket
    let result: NexusAuthProfileResult
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ProfileKey.self)
        try exact(fields, ["kind", "account_id", "current_user_ticket", "credentials_ticket", "availability", "profile", "issue"])
        guard try fields.decode(String.self, forKey: .key("kind")) == "profile_capture" else { throw NexusAuthProfileError.invalidReply }
        accountID = try fields.decode(String.self, forKey: .key("account_id"))
        guard canonicalAccount(accountID) == accountID else { throw NexusAuthProfileError.invalidReply }
        credentialsTicket = try profileTicket(fields.superDecoder(forKey: .key("credentials_ticket")))
        currentUserTicket = try profileTicket(fields.superDecoder(forKey: .key("current_user_ticket")))
        switch try fields.decode(String.self, forKey: .key("availability")) {
        case "available":
            guard try fields.decodeNil(forKey: .key("issue")) else { throw NexusAuthProfileError.invalidReply }
            result = .available(try fields.decode(NexusAuthProfileSnapshot.self, forKey: .key("profile")))
        case "unavailable":
            guard try fields.decodeNil(forKey: .key("profile")) else { throw NexusAuthProfileError.invalidReply }
            result = .unavailable(try fields.decode(NexusAuthProfileIssue.self, forKey: .key("issue")))
        default: throw NexusAuthProfileError.invalidReply
        }
    }
}

private struct ProfileEnvelope: Decodable {
    let stage: NexusAuthBoundProfile.Stage
    let accountID: String?
    let effect: ProfileEffect
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ProfileKey.self)
        try exact(fields, ["version", "ok", "result"])
        guard try fields.decode(UInt8.self, forKey: .key("version")) == 1,
              try fields.decode(Bool.self, forKey: .key("ok")) else { throw NexusAuthProfileError.invalidReply }
        let result = try fields.nestedContainer(keyedBy: ProfileKey.self, forKey: .key("result"))
        try exact(result, ["state", "effect", "failure"])
        guard try result.decodeNil(forKey: .key("failure")) else { throw NexusAuthProfileError.invalidReply }
        let state = try result.nestedContainer(keyedBy: ProfileKey.self, forKey: .key("state"))
        try exact(state, ["stage", "account_id", "recovery"])
        guard try state.decodeNil(forKey: .key("recovery")) else { throw NexusAuthProfileError.invalidReply }
        stage = try state.decode(NexusAuthBoundProfile.Stage.self, forKey: .key("stage"))
        accountID = try state.decodeIfPresent(String.self, forKey: .key("account_id"))
        effect = try result.decode(ProfileEffect.self, forKey: .key("effect"))
    }
}

/// Reject duplicates before JSONDecoder can coalesce them. Typed decoding then
/// checks scalar grammar without a lossy NSNumber/Double conversion of UInt64.
private struct ProfileJSONScanner {
    let bytes: [UInt8]
    var offset = 0
    mutating func space() { while offset < bytes.count && [9,10,13,32].contains(bytes[offset]) { offset += 1 } }
    mutating func take(_ byte: UInt8) -> Bool {
        space()
        guard offset < bytes.count, bytes[offset] == byte else { return false }
        offset += 1; return true
    }
    mutating func string() throws -> Data {
        space(); let start = offset
        guard take(34) else { throw NexusAuthProfileError.invalidReply }
        while offset < bytes.count {
            let byte = bytes[offset]; offset += 1
            if byte == 34 { return Data(bytes[start..<offset]) }
            if byte == 92 {
                guard offset < bytes.count else { throw NexusAuthProfileError.invalidReply }
                offset += 1
            } else if byte < 32 { throw NexusAuthProfileError.invalidReply }
        }
        throw NexusAuthProfileError.invalidReply
    }
    mutating func value(depth: Int) throws {
        space()
        guard depth <= 16, offset < bytes.count else { throw NexusAuthProfileError.invalidReply }
        switch bytes[offset] {
        case 123:
            offset += 1; var keys = Set<String>()
            if take(125) { return }
            repeat {
                let token = try string()
                guard let key = try? JSONDecoder().decode(String.self, from: token), keys.insert(key).inserted,
                      keys.count <= 64, take(58) else { throw NexusAuthProfileError.invalidReply }
                try value(depth: depth + 1)
                if take(125) { return }
            } while take(44)
            throw NexusAuthProfileError.invalidReply
        case 91:
            offset += 1; var count = 0
            if take(93) { return }
            repeat {
                count += 1
                guard count <= 32 else { throw NexusAuthProfileError.invalidReply }
                try value(depth: depth + 1)
                if take(93) { return }
            } while take(44)
            throw NexusAuthProfileError.invalidReply
        case 34: _ = try string()
        default:
            let start = offset
            while offset < bytes.count && ![9,10,13,32,44,93,125].contains(bytes[offset]) { offset += 1 }
            guard offset > start else { throw NexusAuthProfileError.invalidReply }
        }
    }
    mutating func validate() throws {
        try value(depth: 0); space()
        guard offset == bytes.count else { throw NexusAuthProfileError.invalidReply }
    }
}
