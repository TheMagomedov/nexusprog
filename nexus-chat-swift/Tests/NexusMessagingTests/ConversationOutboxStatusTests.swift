import Testing
@testable import NexusMessaging

@Suite("Conversation outbox feedback")
struct ConversationOutboxStatusTests {
    @Test("offline feedback reports the local queue without claiming delivery")
    func offlineQueue() {
        #expect(ConversationOutboxNotice.resolve(
            connectivity: .offline,
            outbox: .init(queued: 2, submitting: 0, failed: 0)
        ) == .offline(queued: 2))
        #expect(ConversationOutboxNotice.resolve(
            connectivity: .offline,
            outbox: .init(queued: 0, submitting: 0, failed: 0)
        ) == .offline(queued: 0))
    }

    @Test("connection checking cannot turn queued work into a sent state")
    func checkingKeepsQueuedFeedback() {
        #expect(ConversationOutboxNotice.resolve(
            connectivity: .checking,
            outbox: .init(queued: 1, submitting: 0, failed: 0)
        ) == .queued(1))
    }

    @Test("active submission and terminal failure have distinct feedback")
    func transportStatesStayDistinct() {
        #expect(ConversationOutboxNotice.resolve(
            connectivity: .online,
            outbox: .init(queued: 3, submitting: 1, failed: 0)
        ) == .submitting(1))
        #expect(ConversationOutboxNotice.resolve(
            connectivity: .online,
            outbox: .init(queued: 0, submitting: 0, failed: 2)
        ) == .failed(2))
    }

    @Test("an online empty queue needs no success banner or additional composer height")
    func quietAfterQueueDrains() {
        #expect(ConversationOutboxNotice.resolve(
            connectivity: .online,
            outbox: .init(queued: 0, submitting: 0, failed: 0)
        ) == .hidden)
    }
}
