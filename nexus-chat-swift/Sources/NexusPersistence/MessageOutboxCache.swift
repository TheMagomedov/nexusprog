import Foundation
import NexusDomain

/// Retry metadata belongs to the immutable client identity, independently of
/// the visible history window. The original message payload is never replaced.
public struct MessageOutboxRetryState: Equatable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID
    public let clientMessageID: ClientMessageID
    public let attemptCount: Int
    public let nextAttemptAt: Date

    public init(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID,
        attemptCount: Int,
        nextAttemptAt: Date
    ) {
        self.accountID = accountID
        self.chatID = chatID
        self.clientMessageID = clientMessageID
        self.attemptCount = attemptCount
        self.nextAttemptAt = nextAttemptAt
    }
}

public protocol MessageOutboxCache: MessageCache {
    /// Outgoing queued/submitting rows, including rows outside cached history.
    /// Deferred retries are excluded; results use created-at/client-ID order.
    func pendingOutboxMessages(
        accountID: AccountID,
        chatID: ChatID,
        dueAt: Date,
        limit: Int
    ) async throws -> [Message]

    func pendingOutboxChatIDs(accountID: AccountID) async throws -> [ChatID]

    /// Earliest persisted retry for a still-pending row, including overdue work.
    func nextOutboxRetryAt(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> Date?

    /// Latest persisted retry deadline among still-pending rows. A chat-wide
    /// sender uses this to preserve a later server cooldown across relaunch.
    func outboxCooldownUntil(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> Date?

    func outboxRetryState(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID
    ) async throws -> MessageOutboxRetryState?

    /// A no-op if the message is no longer pending or the account was purged.
    func saveOutboxRetryState(_ state: MessageOutboxRetryState) async throws

    func clearOutboxRetryState(
        accountID: AccountID,
        chatID: ChatID,
        clientMessageID: ClientMessageID
    ) async throws
}
