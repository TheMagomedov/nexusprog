import Foundation

public struct TokenPair: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String

    public init(accessToken: String, refreshToken: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }

    public var isUsable: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
    }
}

public enum AuthMode: String, Codable, Sendable {
    case signIn
    case registration
}

public struct PendingAuthChallenge: Codable, Equatable, Sendable {
    public let email: String
    public let mode: AuthMode
    public let expiresAt: Date

    public init(email: String, mode: AuthMode, expiresAt: Date) {
        self.email = email
        self.mode = mode
        self.expiresAt = expiresAt
    }

    public func isExpired(at date: Date) -> Bool {
        expiresAt <= date
    }
}

/// Registration-only bearer credential. This model belongs in a secret vault;
/// it must never be placed in observable UI state or UserDefaults.
public struct PendingProfileCredential: Codable, Equatable, Sendable {
    public let temporaryToken: String
    public let userID: UserID?
    public let email: String
    public let createdAt: Date

    public init(
        temporaryToken: String,
        userID: UserID?,
        email: String,
        createdAt: Date
    ) {
        self.temporaryToken = temporaryToken
        self.userID = userID
        self.email = email
        self.createdAt = createdAt
    }

    public var isUsable: Bool {
        !temporaryToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !email.isEmpty
    }
}

public struct StoredAccount: Codable, Equatable, Sendable, Identifiable {
    public var id: AccountID { accountID }
    public let accountID: AccountID
    public let userID: UserID
    public let username: String
    public let displayName: String
    public let avatarURL: URL?
    public let email: String
    public let addedAt: Date

    public init(
        accountID: AccountID,
        userID: UserID,
        username: String,
        displayName: String,
        avatarURL: URL?,
        email: String,
        addedAt: Date
    ) {
        self.accountID = accountID
        self.userID = userID
        self.username = username
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.email = email
        self.addedAt = addedAt
    }
}
