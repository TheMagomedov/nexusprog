#if DEBUG
import Foundation
import NexusDomain
import NexusMessaging
import Testing
@testable import NexusAppFeature

@Suite("Account outbox discovery", .serialized)
@MainActor
struct AccountOutboxRecoveryTests {
    @Test("relaunch discovers and sends two unopened chats while preserving another account")
    func recoversUnopenedChats() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("client.sqlite"),
            accountDeletionEndpoints: nil, rollout: .bundledProduction
        )
        defer { coordinator.cancel() }
        coordinator.activateDevelopmentPreview(localMessagingLab: DevelopmentLocalMessagingLab(
            storageURL: root.appendingPathComponent("server.json")
        ))
        let account = AccountID("nexus-preview-user")
        let chatIDs = [ChatID("preview-alexandra"), ChatID("preview-product-team")]
        var messages = chatIDs.map { chatID in
            Message(accountID: account, chatID: chatID,
                    clientMessageID: ClientMessageID("pending-\(chatID.rawValue)"),
                    senderID: UserID(account.rawValue), content: .text("Survived relaunch"),
                    createdAt: Date(), deliveryState: .queued, isOutgoing: true)
        }
        messages.append(Message(
            accountID: AccountID("another-account"), chatID: chatIDs[0],
            clientMessageID: ClientMessageID("foreign"), senderID: UserID("another-account"),
            content: .text("Keep queued"), createdAt: Date(), deliveryState: .queued, isOutgoing: true
        ))
        try await coordinator.database.upsert(messages)

        // No conversation store, presentation or history request starts here.
        // The coordinator must discover pending chats from SQLite on its own.
        coordinator.resumePendingOutbox()
        var didDrain = false
        for _ in 0..<200 {
            if try await coordinator.database.pendingOutboxChatIDs(accountID: account).isEmpty {
                didDrain = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(didDrain)
        for chatID in chatIDs {
            let restored = try await coordinator.database.messages(
                accountID: account, chatID: chatID, beforeSequence: nil, limit: 100
            )
            #expect(restored.count == 1, "Recovery must not fetch fixture history")
            #expect(restored.first?.deliveryState == .accepted)
            #expect(restored.first?.clientMessageID == ClientMessageID("pending-\(chatID.rawValue)"))
            let chat = try #require(try await coordinator.database.chat(accountID: account, chatID: chatID))
            let store = coordinator.messagingStore(for: UserID(account.rawValue), chat: chat)
            #expect(!store.isPresentationActive)
            #expect(store.phase == .idle)
        }
        #expect(try await coordinator.database.pendingOutboxChatIDs(
            accountID: AccountID("another-account")
        ) == [chatIDs[0]])
    }
}
#endif
