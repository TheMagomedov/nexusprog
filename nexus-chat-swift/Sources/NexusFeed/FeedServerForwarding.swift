import Foundation

public struct FeedForwardRecipient: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case personal, group, channel, saved }
    public let id, title: String
    public let kind: Kind

    public init(id: String, title: String, kind: Kind) {
        self.id = id; self.title = title; self.kind = kind
    }
}

public struct FeedForwardDelivery: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case ready, awaitingReceipt, acceptedUnlocated, awaitingMessage
        case sourceOrRecipientChanged, messageAccessDenied, messageNotFound
        case created(String), rejected, cancelled
    }
    public let id: String
    public let status: Status
    public init(chat: String, status: Status) { id = chat; self.status = status }
    public var isTerminal: Bool {
        switch status { case .created, .rejected, .cancelled: true; default: false }
    }
}

public struct FeedForwardBatch: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let deliveries: [FeedForwardDelivery]
    public init(id: UUID, deliveries: [FeedForwardDelivery]) { self.id = id; self.deliveries = deliveries }
    public var isComplete: Bool { !deliveries.isEmpty && deliveries.allSatisfy(\.isTerminal) }
}

public struct FeedForwardReview: Sendable {
    public let author, title, text: String
    public let attachmentCount: Int
    public let recipients: [FeedForwardRecipient]
    public init(author: String, title: String, text: String, attachmentCount: Int, recipients: [FeedForwardRecipient]) {
        self.author = author; self.title = title; self.text = text; self.attachmentCount = attachmentCount; self.recipients = recipients
    }
}

/// A definitive denial or version change from the exact source endpoint.
public enum FeedForwardSourceFailure: Error, Sendable {
    case post(FeedError)
    case comment(FeedError)
    public var reason: FeedError {
        switch self { case .post(let error), .comment(let error): error }
    }
}

public protocol FeedServerForwarding: FeedRepository {
    func reviewForward(_ source: FeedForwardPayload.Source) async throws -> FeedForwardReview
    func existingForward(_ source: FeedForwardPayload.Source) async throws -> FeedForwardBatch?
    func sendForward(_ source: FeedForwardPayload.Source, to recipients: [FeedForwardRecipient],
                     commentary: String?, batch: UUID) async throws -> FeedForwardBatch
    func refreshForward(_ batch: UUID) async throws -> FeedForwardBatch
    func retryForward(_ batch: UUID, source: FeedForwardPayload.Source, to recipients: [FeedForwardRecipient]) async throws -> FeedForwardBatch
    func cancelUnsentForward(_ batch: UUID) async throws -> FeedForwardBatch
    func finishForward(_ batch: UUID) async throws
    func forwardHistory(after: UUID?) async throws -> [FeedForwardBatch]
}
