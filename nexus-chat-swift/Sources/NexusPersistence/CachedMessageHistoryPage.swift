import NexusDomain

/// The key of the oldest included SQLite row, scoped to one conversation.
public struct CachedMessageHistoryCursor: Equatable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let sequence: Int64?
    public let createdAt: Double
    public let stableID: String

    public var sequenceSort: Int64 { sequence ?? Int64.max }

    public init(accountID: AccountID, chatID: ChatID, sequence: Int64?, createdAt: Double, stableID: String) {
        self.accountID = accountID
        self.chatID = chatID
        self.sequence = sequence
        self.createdAt = createdAt
        self.stableID = stableID
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.accountID.rawValue.utf8.elementsEqual(rhs.accountID.rawValue.utf8)
            && lhs.chatID.rawValue.utf8.elementsEqual(rhs.chatID.rawValue.utf8)
            && lhs.sequence == rhs.sequence
            && lhs.createdAt.bitPattern == rhs.createdAt.bitPattern
            && lhs.stableID.utf8.elementsEqual(rhs.stableID.utf8)
    }
}

public struct CachedMessageHistoryPage: Sendable {
    public let messages: [Message]
    public let next: CachedMessageHistoryCursor?

    public init(messages: [Message], next: CachedMessageHistoryCursor?) {
        self.messages = messages
        self.next = next
    }
}

public protocol MessageHistoryPageCache: MessageCache {
    func cachedHistoryPage(accountID: AccountID, chatID: ChatID, before: CachedMessageHistoryCursor?, limit: Int) async throws -> CachedMessageHistoryPage
}
