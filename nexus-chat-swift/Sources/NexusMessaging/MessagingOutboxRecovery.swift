import Foundation
import NexusCore
import NexusDomain

/// A bounded batch from the durable queue, independent of the timeline page.
public struct MessagingOutboxRecovery: Sendable {
    public let messages: [Message]
    public let pendingAttachmentDrafts: [ClientMessageID: MessagingAttachmentDraft]
    public let hasMore: Bool

    public init(
        messages: [Message],
        pendingAttachmentDrafts: [ClientMessageID: MessagingAttachmentDraft] = [:],
        hasMore: Bool = false
    ) {
        self.messages = messages
        self.pendingAttachmentDrafts = pendingAttachmentDrafts
        self.hasMore = hasMore
    }
}

/// Retry metadata belongs to one logical message. The sender also pauses the
/// conversation between failures to avoid a burst of offline requests.
/// A server Retry-After is a minimum, even above our normal cap.
public struct MessagingOutboxRetryPolicy: Sendable {
    private let initialDelay: TimeInterval
    private let maximumDelay: TimeInterval
    private let jitter: @Sendable () -> Double

    public init(
        initialDelay: TimeInterval = 2,
        maximumDelay: TimeInterval = 300,
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0.8...1.2) }
    ) {
        self.initialDelay = initialDelay.isFinite ? max(0.01, initialDelay) : 2
        self.maximumDelay = maximumDelay.isFinite
            ? max(self.initialDelay, maximumDelay) : 300
        self.jitter = jitter
    }

    public func nextAttemptAt(
        now: Date,
        attemptCount: Int,
        reason: NexusError
    ) -> Date {
        let exponent = max(1, min(21, attemptCount)) - 1
        let sample = jitter()
        let factor = sample.isFinite ? min(1.2, max(0.8, sample)) : 1
        var delay = min(maximumDelay, initialDelay * pow(2, Double(exponent)) * factor)
        if case let .rateLimited(retryAfter) = reason, let retryAfter {
            let components = retryAfter.components
            let seconds = Double(components.seconds)
                + Double(components.attoseconds) / 1_000_000_000_000_000_000
            if seconds.isFinite { delay = max(delay, seconds) }
        }
        return now.addingTimeInterval(delay)
    }
}
