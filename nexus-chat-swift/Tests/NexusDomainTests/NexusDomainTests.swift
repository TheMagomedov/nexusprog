import Foundation
import Testing
@testable import NexusDomain

@Suite("Domain model invariants")
struct NexusDomainTests {
    @Test("Chat counters and versions never become negative")
    func chatClampsServerCounters() {
        let chat = ChatSummary(
            accountID: AccountID("a"),
            chatID: ChatID("c"),
            kind: .personal,
            title: "Nexus",
            unreadCount: -4,
            mentionCount: -2,
            version: -1
        )
        #expect(chat.unreadCount == 0)
        #expect(chat.mentionCount == 0)
        #expect(chat.version == 0)
    }

    @Test("Optimistic messages use stable client identity")
    func optimisticMessageIdentity() {
        let message = Message(
            accountID: AccountID("a"),
            chatID: ChatID("c"),
            clientMessageID: ClientMessageID("local-1"),
            senderID: UserID("u"),
            content: .text("Привет"),
            createdAt: Date(timeIntervalSince1970: 1),
            deliveryState: .queued,
            isOutgoing: true
        )
        #expect(message.id == "local-1")
    }
}
