import Foundation
import NexusChatList
import NexusDomain
@testable import NexusMessaging
import NexusPersistence
import Testing

struct RetainedProjectionWireTests {
    @Test func chatAndHistoryPagesFromTheServerCodecsResolveAcrossSeparateSessions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("connected.sqlite")
        let chat = "30000000-0000-4000-8000-000000000003"
        let sender = "40000000-0000-4000-8000-000000000004"
        let message = "50000000-0000-4000-8000-000000000005"
        let chatData = try JSONSerialization.data(withJSONObject: [
            "chats": [["id": chat, "type": "group", "title": "Design", "unread_count": 3]]
        ])
        let historyData = try JSONSerialization.data(withJSONObject: [
            "messages": [["id": message, "chat_id": chat, "text": "Test message", "sender_id": sender,
                          "created_at": "2026-07-15T10:00:00Z"]]
        ])
        var seenPeers = Set<Int64>()
        var seenMessages = Set<Int32>()
        for account in [AccountID(UUID().uuidString), AccountID(UUID().uuidString)] {
            let store = try NexusRetainedProjectionStore(databaseURL: url, owner: account)
            let chats = try ChatListWireDecoder().decode(chatData, accountID: account)
            let room = try #require(try await store.importChats(chats).first)
            #expect(seenPeers.insert(room.peerID).inserted)
            #expect(room.source.unreadCount == 3)
            let context = MessagingContext(accountID: account, chatID: room.source.chatID, currentUserID: UserID(account.rawValue))
            let history = try LegacyMessageCodec.decodeRemotePage(historyData, context: context, limit: 50)
            let item = try #require(try await store.importHistory(history.page.items, chatID: room.source.chatID).first)
            #expect(seenMessages.insert(item.id).inserted)
            #expect(item.source.content == .text("Test message"))
            let reopened = try NexusRetainedProjectionStore(databaseURL: url, owner: account)
            #expect(try await reopened.messageID(for: item.id, in: room.peerID)?.rawValue == message)
        }
    }
}
