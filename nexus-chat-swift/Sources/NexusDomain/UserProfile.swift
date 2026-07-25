import Foundation

public struct UserProfile: Codable, Equatable, Sendable, Identifiable {
    public var id: UserID { userID }
    public let userID: UserID
    public var email: String
    public var username: String
    public var displayName: String
    public var localName: String?
    public var avatarURL: URL?
    public var isOnline: Bool
    public var lastSeenAt: Date?
    public var bio: String?
    public var status: String?
    public var isBlocked: Bool
    public var blockedMe: Bool

    public init(
        userID: UserID,
        email: String,
        username: String,
        displayName: String,
        localName: String? = nil,
        avatarURL: URL? = nil,
        isOnline: Bool = false,
        lastSeenAt: Date? = nil,
        bio: String? = nil,
        status: String? = nil,
        isBlocked: Bool = false,
        blockedMe: Bool = false
    ) {
        self.userID = userID
        self.email = email
        self.username = username
        self.displayName = displayName
        self.localName = localName
        self.avatarURL = avatarURL
        self.isOnline = isOnline
        self.lastSeenAt = lastSeenAt
        self.bio = bio
        self.status = status
        self.isBlocked = isBlocked
        self.blockedMe = blockedMe
    }
}

