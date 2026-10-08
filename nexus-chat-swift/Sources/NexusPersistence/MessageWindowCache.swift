import Foundation
import NexusDomain

public struct CachedMessageWindow: Equatable, Sendable {
    public let messages: [Message]
    public let hasOlder: Bool
    public let hasNewer: Bool

    public init(messages: [Message], hasOlder: Bool, hasNewer: Bool) {
        self.messages = messages
        self.hasOlder = hasOlder
        self.hasNewer = hasNewer
    }
}

public protocol MessageWindowCache: MessageCache {
    /// Exact account/chat/server identity; no latest-page scan or read receipt.
    func cachedMessageWindow(accountID: AccountID, chatID: ChatID, messageID: MessageID, before: Int, after: Int) async throws -> CachedMessageWindow?
}
