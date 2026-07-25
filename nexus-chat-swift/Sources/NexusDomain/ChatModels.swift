import Foundation

public enum ChatKind: String, Codable, CaseIterable, Sendable {
    case personal
    case secret
    case group
    case channel
    case saved
    case unknown
}

public enum ChatRole: String, Codable, Sendable {
    case owner
    case admin
    case member
    case subscriber
    case unknown
}

public struct ChatSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: ChatID { chatID }
    public let accountID: AccountID
    public let chatID: ChatID
    public var kind: ChatKind
    public var title: String
    public var avatarURL: URL?
    public var subtitle: String?
    public var lastMessageAt: Date?
    public var unreadCount: Int
    public var mentionCount: Int
    public var isMuted: Bool
    public var isArchived: Bool
    public var isPinned: Bool
    public var isOnline: Bool
    public var role: ChatRole
    public var version: Int64

    public init(
        accountID: AccountID,
        chatID: ChatID,
        kind: ChatKind,
        title: String,
        avatarURL: URL? = nil,
        subtitle: String? = nil,
        lastMessageAt: Date? = nil,
        unreadCount: Int = 0,
        mentionCount: Int = 0,
        isMuted: Bool = false,
        isArchived: Bool = false,
        isPinned: Bool = false,
        isOnline: Bool = false,
        role: ChatRole = .member,
        version: Int64 = 0
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.kind = kind
        self.title = title
        self.avatarURL = avatarURL
        self.subtitle = subtitle
        self.lastMessageAt = lastMessageAt
        self.unreadCount = max(0, unreadCount)
        self.mentionCount = max(0, mentionCount)
        self.isMuted = isMuted
        self.isArchived = isArchived
        self.isPinned = isPinned
        self.isOnline = isOnline
        self.role = role
        self.version = max(0, version)
    }
}
