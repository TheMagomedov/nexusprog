import Foundation
import NexusDomain
import Testing
@testable import NexusPersistence

@Suite("Indexed cached history windows")
struct MessageWindowCacheTests {
    @Test func OldTargetsOutsideLatestFiveHundredRemainAddressableWithNilSequence() async throws {
        let db = try NexusDatabase(path: ":memory:")
        let account = AccountID("account")
        let chat = ChatID("chat")
        let messages = (0..<1_200).map { index in
            Message(accountID: account, chatID: chat, messageID: MessageID("server-\(index)"),
                    clientMessageID: ClientMessageID(String(format: "client-%04d", index)), senderID: UserID("peer"), content: .text("\(index)"), createdAt: Date(timeIntervalSince1970: Double(index)), sequence: nil, deliveryState: .accepted, isOutgoing: false)
        }
        try await db.upsert(messages)
        let window = try #require(try await db.cachedMessageWindow(accountID: account, chatID: chat, messageID: MessageID("server-40"), before: 2, after: 3))
        #expect(window.messages.map(\.messageID) == (38...43).map { MessageID("server-\($0)") })
        #expect(window.hasOlder && window.hasNewer)
        #expect(try await db.cachedMessageWindow(accountID: AccountID("foreign"), chatID: chat, messageID: MessageID("server-40"), before: 2, after: 3) == nil)
        #expect(try await db.cachedMessageWindow(accountID: account, chatID: ChatID("foreign"), messageID: MessageID("server-40"), before: 2, after: 3) == nil)
        try await db.tombstone(accountID: account, chatID: chat, messageID: MessageID("server-40"), version: 1)
        #expect(try await db.cachedMessageWindow(accountID: account, chatID: chat, messageID: MessageID("server-40"), before: 2, after: 3) == nil)
        #expect(db.quarantineAccountWritesForLogout(account))
        #expect(try await db.cachedMessageWindow(accountID: account, chatID: chat, messageID: MessageID("server-41"), before: 2, after: 3) == nil)
    }
}
