#if DEBUG
import Foundation
import NexusDomain
import NexusMessaging
import Testing
@testable import NexusAppFeature

@Suite("Chat list local projections", .serialized)
@MainActor
struct ChatListLocalProjectionTests {
    @Test("An exact personal peer can repeat, while contradictory evidence suppresses the cached recipient")
    func contradictoryPersonalPeer() {
        let context = MessagingContext(accountID: AccountID("one"), chatID: ChatID("chat"),
                                       currentUserID: UserID("one"), chatKind: .personal)
        typealias VerifiedPeer = NexusAppCoordinator.VerifiedConversationPeer
        let first = VerifiedPeer(context: context, confirmed: "alice", previous: nil)
        let repeated = VerifiedPeer(context: context, confirmed: "alice", previous: first)
        #expect(repeated.peerID == "alice")
        let collision = VerifiedPeer(context: context, confirmed: "bob", previous: repeated)
        #expect(collision.peerID == nil)
        #expect(VerifiedPeer(context: context, confirmed: "bob", previous: collision).peerID == nil)
        let other = MessagingContext(accountID: AccountID("two"), chatID: context.chatID,
                                     currentUserID: UserID("two"), chatKind: .personal)
        #expect(VerifiedPeer(context: other, confirmed: "bob", previous: collision).peerID == "bob")
    }

    @Test("Cold drafts load locally without activating conversations and newer text wins")
    func coldDraftAndLiveProjection() async throws {
        let harness = try ProjectionHarness()
        defer { harness.close() }
        let coordinator = harness.coordinator
        let list = coordinator.chatListStore(for: harness.user)
        list.start()
        await list.waitForCurrentLoad()
        let chat = try #require(list.chats.first { $0.kind == .personal })
        try await coordinator.database.saveDraft("Saved before relaunch", accountID: chat.accountID, chatID: chat.chatID)
        #expect(coordinator.cachedMessagingPreview(for: harness.user, chat: chat).isEmpty)
        await coordinator.hydrateChatListDraftPreviews(for: harness.user)
        #expect(list.draftPreviews[chat.chatID] == "Saved before relaunch")
        let store = coordinator.messagingStore(for: harness.user, chat: chat)
        #expect(store.phase == .idle)
        #expect(!store.isPresentationActive)
        // Outbox discovery can create an idle store with an unhydrated empty
        // draft. It must not erase a real saved draft from the list.
        await coordinator.hydrateChatListDraftPreviews(for: harness.user)
        #expect(list.draftPreviews[chat.chatID] == "Saved before relaunch")
        store.draft = "Newer text"
        #expect(list.draftPreviews[chat.chatID] == "Newer text")
        await coordinator.hydrateChatListDraftPreviews(for: harness.user)
        #expect(list.draftPreviews[chat.chatID] == "Newer text")
        store.draft = ""
        await coordinator.hydrateChatListDraftPreviews(for: harness.user)
        #expect(list.draftPreviews[chat.chatID] == nil)
        #expect(store.phase == .idle)
        #expect(!store.isPresentationActive)
    }

    @Test("Preview reads only current authorized loaded messages and never activates presentation")
    func cachedPreviewFailsClosedAcrossRoleAndAccountChanges() async throws {
        let harness = try ProjectionHarness()
        defer { harness.close() }
        let coordinator = harness.coordinator
        let chat = ChatSummary(accountID: AccountID(harness.user.rawValue), chatID: ChatID("preview-alexandra"), kind: .personal, title: "Peer")
        let store = coordinator.messagingStore(for: harness.user, chat: chat)
        #expect(coordinator.cachedMessagingPreview(for: harness.user, chat: chat).isEmpty)
        #expect(coordinator.cachedConversationPeerID(for: harness.user, chat: chat) == nil)
        #expect(store.phase == .idle)
        store.start()
        for _ in 0..<200 where store.messages.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!store.messages.isEmpty)
        let before = store.messages
        #expect(!coordinator.cachedMessagingPreview(for: harness.user, chat: chat).isEmpty)
        #expect(coordinator.cachedConversationPeerID(for: harness.user, chat: chat) == "preview-peer")
        #expect(store.messages == before)
        #expect(!store.isPresentationActive)
        var changed = chat
        changed.kind = .secret
        #expect(coordinator.cachedMessagingPreview(for: harness.user, chat: changed).isEmpty)
        changed = chat; changed.role = .unknown
        #expect(coordinator.cachedMessagingPreview(for: harness.user, chat: changed).isEmpty)
        coordinator.authStore.activateDevelopmentPreview(profile: UserProfile(userID: UserID("another-user"), email: "other@example.test", username: "other", displayName: "Other"))
        #expect(coordinator.cachedMessagingPreview(for: harness.user, chat: chat).isEmpty)
        #expect(coordinator.cachedConversationPeerID(for: harness.user, chat: chat) == nil)
    }

    @Test("Revoked or replaced store callbacks cannot restore old draft projections")
    func staleDraftCallbackIsRejected() async throws {
        let harness = try ProjectionHarness()
        defer { harness.close() }
        let coordinator = harness.coordinator
        let list = coordinator.chatListStore(for: harness.user)
        let chat = ChatSummary(accountID: AccountID(harness.user.rawValue), chatID: ChatID("draft"), kind: .personal, title: "Peer")
        let old = coordinator.messagingStore(for: harness.user, chat: chat)
        old.draft = "Old draft"
        #expect(list.draftPreviews[chat.chatID] == "Old draft")
        var updated = chat; updated.kind = .secret
        let current = coordinator.messagingStore(for: harness.user, chat: updated)
        current.draft = "New draft"
        old.onDraftChanged?("Late callback")
        #expect(list.draftPreviews[chat.chatID] == "New draft")
        coordinator.revokeMessagingStore(for: harness.user, chatID: chat.chatID)
        current.onDraftChanged?("After revoke")
        #expect(list.draftPreviews[chat.chatID] == nil)
    }

    @Test("Receipt lookup never creates or starts an unloaded conversation")
    func coldReceiptLookupIsReadOnly() throws {
        let harness = try ProjectionHarness(persistentMessaging: true)
        defer { harness.close() }
        let chat = harness.receiptChat("cold")
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == nil)
        let store = harness.coordinator.messagingStore(for: harness.user, chat: chat)
        #expect(store.phase == .idle)
        #expect(store.messages.isEmpty)
        #expect(!store.isPresentationActive)
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == nil)
        #expect(store.phase == .idle)
    }

    @Test("An exact latest outgoing projection preserves real receipt state and does not activate or read")
    func matchingOutgoingReceiptIsNotPromoted() async throws {
        let harness = try ProjectionHarness(persistentMessaging: true)
        defer { harness.close() }
        for state in [MessageDeliveryState.accepted, .delivered, .read, .failed] {
            let chat = harness.receiptChat(state.rawValue)
            let message = harness.receiptMessage("latest", chat: chat, state: state)
            let store = try await harness.loadReceiptMessages([message], chat: chat)
            let before = store.messages
            #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == state)
            #expect(store.messages == before)
            #expect(!store.isPresentationActive)

            var stale = chat
            stale.lastMessageAt = message.createdAt.addingTimeInterval(1)
            #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: stale) == nil)
            stale.lastMessageAt = message.createdAt.addingTimeInterval(-1)
            #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: stale) == nil)
            stale.lastMessageAt = nil
            #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: stale) == nil)
        }
    }

    @Test("A newer incoming message hides the older outgoing read receipt")
    func incomingLatestAndInconsistentSenderFailClosed() async throws {
        let harness = try ProjectionHarness(persistentMessaging: true)
        defer { harness.close() }
        let chat = harness.receiptChat("incoming")
        var outgoing = harness.receiptMessage("old-outgoing", chat: chat, state: .read)
        outgoing.createdAt = outgoing.createdAt.addingTimeInterval(-1)
        let incoming = harness.receiptMessage("incoming", chat: chat, state: .read, outgoing: false)
        _ = try await harness.loadReceiptMessages([outgoing, incoming], chat: chat)
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == nil)

        let inconsistentChat = harness.receiptChat("sender-mismatch")
        let inconsistent = harness.receiptMessage("wrong-sender", chat: inconsistentChat, state: .read,
                                                 sender: UserID("another-sender"))
        _ = try await harness.loadReceiptMessages([inconsistent], chat: inconsistentChat)
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: inconsistentChat) == nil)
    }

    @Test("Equal timestamps cannot identify which message the summary describes")
    func ambiguousTimestampDoesNotBorrowAnotherMessagesReceipt() async throws {
        let harness = try ProjectionHarness(persistentMessaging: true)
        defer { harness.close() }
        let chat = harness.receiptChat("same-time")
        let first = harness.receiptMessage("first", chat: chat, state: .read)
        let second = harness.receiptMessage("second", chat: chat, state: .accepted)
        _ = try await harness.loadReceiptMessages([first, second], chat: chat)
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == nil,
                "The summary timestamp alone cannot select one of two different receipts")
    }

    @Test("Receipt projections reject changed account, changed context and revoked stores")
    func receiptAuthorizationBoundary() async throws {
        let harness = try ProjectionHarness(persistentMessaging: true)
        defer { harness.close() }
        let coordinator = harness.coordinator
        let chat = harness.receiptChat("authorization")
        let message = harness.receiptMessage("authorized", chat: chat, state: .delivered)
        _ = try await harness.loadReceiptMessages([message], chat: chat)
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == .delivered)

        var changed = chat
        changed.role = .unknown
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: changed) == nil)
        changed = chat
        changed.kind = .secret
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: changed) == nil)
        let foreign = ChatSummary(accountID: AccountID("foreign"), chatID: chat.chatID,
                                  kind: chat.kind, title: chat.title, lastMessageAt: chat.lastMessageAt)
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: foreign) == nil)
        #expect(coordinator.cachedLastMessageDelivery(for: UserID("foreign"), chat: chat) == nil)
        coordinator.revokeMessagingStore(for: harness.user, chatID: chat.chatID)
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == nil)

        let otherChat = harness.receiptChat("account-switch")
        _ = try await harness.loadReceiptMessages([harness.receiptMessage("before-switch", chat: otherChat, state: .read)], chat: otherChat)
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: otherChat) == .read)
        coordinator.authStore.activateDevelopmentPreview(profile: UserProfile(
            userID: UserID("another-user"), email: "other@example.test", username: "other", displayName: "Other"))
        #expect(coordinator.cachedLastMessageDelivery(for: harness.user, chat: otherChat) == nil)
    }

    @Test("Protected media and non-message content never expose a list receipt")
    func protectedAndNonMessageReceiptExclusion() async throws {
        let harness = try ProjectionHarness(persistentMessaging: true)
        defer { harness.close() }
        let ordinaryChat = harness.receiptChat("ordinary-media")
        var ordinary = harness.receiptMessage("ordinary", chat: ordinaryChat, state: .delivered)
        ordinary.content = .media(caption: "Ordinary photo", attachments: [
            MediaAttachment(assetID: AssetID("ordinary"), kind: .photo),
        ])
        _ = try await harness.loadReceiptMessages([ordinary], chat: ordinaryChat)
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: ordinaryChat) == .delivered)
        let cases: [(String, MessageContent)] = [
            ("protected", .media(caption: "Protected caption", attachments: [
                MediaAttachment(assetID: AssetID("protected"), kind: .photo, isProtected: true),
            ])),
            ("once", .media(caption: nil, attachments: [
                MediaAttachment(assetID: AssetID("once"), kind: .photo, isViewOnce: true),
            ])),
            ("system", .system("Joined")),
            ("unsupported", .unsupported(type: "future-content")),
        ]
        for (name, content) in cases {
            let chat = harness.receiptChat(name)
            var message = harness.receiptMessage(name, chat: chat, state: .read)
            message.content = content
            _ = try await harness.loadReceiptMessages([message], chat: chat)
            #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: chat) == nil)
        }

        let deletedChat = harness.receiptChat("deleted")
        var tombstone = harness.receiptMessage("deleted", chat: deletedChat, state: .read)
        tombstone.content = .deleted
        try await harness.coordinator.database.upsert([tombstone])
        var older = harness.receiptMessage("older-visible", chat: deletedChat, state: .read)
        older.createdAt = older.createdAt.addingTimeInterval(-1)
        // The real cache intentionally filters tombstones. Loading an older
        // visible row proves bootstrap finished, without demanding that the
        // removed message reappear or borrowing the older row's read receipt.
        let store = try await harness.loadReceiptMessages([older], chat: deletedChat)
        #expect(!store.messages.contains { $0.clientMessageID == tombstone.clientMessageID })
        #expect(harness.coordinator.cachedLastMessageDelivery(for: harness.user, chat: deletedChat) == nil)
    }

    @Test("Hidden story preference persists in the isolated account suite and stale account cannot write")
    func hiddenStoryPersistenceAndAccountBoundary() async throws {
        let harness = try ProjectionHarness()
        defer { harness.close() }
        let coordinator = harness.coordinator
        let store = coordinator.storiesStore(for: harness.user)
        await store.load()
        let peer = try #require(store.groups.first { $0.owner?.id != harness.user.rawValue })
        store.hideGroup(id: peer.id)
        let defaults = try #require(UserDefaults(suiteName: harness.suite))
        let key = "nexus.stories.hidden.v1." + harness.user.rawValue
        #expect(defaults.stringArray(forKey: key) == [peer.id])
        let restarted = try harness.makeCoordinator()
        defer { restarted.cancel() }
        restarted.activateDevelopmentPreview()
        let restored = restarted.storiesStore(for: harness.user)
        #expect(restored.hiddenGroupIDs == [peer.id])
        let other = UserProfile(userID: UserID("other-user"), email: "other@example.test", username: "other", displayName: "Other")
        coordinator.authStore.activateDevelopmentPreview(profile: other)
        store.showGroup(id: peer.id)
        #expect(defaults.stringArray(forKey: key) == [peer.id])
        #expect(coordinator.storiesStore(for: other.userID).hiddenGroupIDs.isEmpty)
    }
}

@MainActor
private final class ProjectionHarness {
    let root: URL
    let suite: String
    let user = UserID("nexus-preview-user")
    let coordinator: NexusAppCoordinator

    init(persistentMessaging: Bool = false) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("projection-" + UUID().uuidString)
        suite = "nexus.projection.tests." + UUID().uuidString
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        coordinator = try NexusAppComposition.production(databaseURL: root.appendingPathComponent("client.sqlite"), accountDeletionEndpoints: nil, rollout: .bundledProduction, languagePreferenceSuiteName: suite)
        // The read-only visual preview intentionally uses its own memory
        // cache. Receipt tests need the existing persistent local composition
        // so SQLite fixtures follow the same repository bootstrap as the app.
        if persistentMessaging {
            coordinator.activateDevelopmentPreview(localMessagingLab: DevelopmentLocalMessagingLab(
                storageURL: root.appendingPathComponent("local-server.json"), network: .offline))
        } else {
            coordinator.activateDevelopmentPreview()
        }
    }

    func receiptChat(_ suffix: String) -> ChatSummary {
        ChatSummary(accountID: AccountID(user.rawValue), chatID: ChatID("receipt-" + suffix),
                    kind: .personal, title: "Receipt fixture",
                    lastMessageAt: Date(timeIntervalSince1970: 2_000_000_000))
    }

    func receiptMessage(_ suffix: String, chat: ChatSummary, state: MessageDeliveryState,
                        outgoing: Bool = true, sender: UserID? = nil) -> Message {
        Message(accountID: chat.accountID, chatID: chat.chatID,
                messageID: MessageID(chat.chatID.rawValue + "-" + suffix),
                clientMessageID: ClientMessageID(chat.chatID.rawValue + "-" + suffix),
                senderID: sender ?? (outgoing ? user : UserID("receipt-peer")),
                content: .text("Local receipt fixture"),
                createdAt: chat.lastMessageAt!, deliveryState: state, isOutgoing: outgoing)
    }

    func loadReceiptMessages(_ messages: [Message], chat: ChatSummary) async throws -> MessagingStore {
        try await coordinator.database.upsert(messages)
        let store = coordinator.messagingStore(for: user, chat: chat)
        store.start()
        let expectedIDs = Set(messages.map(\.clientMessageID))
        for _ in 0..<200 {
            if expectedIDs.isSubset(of: Set(store.messages.map(\.clientMessageID))) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(expectedIDs.isSubset(of: Set(store.messages.map(\.clientMessageID))),
                     "The real database bootstrap must load every receipt fixture")
        return store
    }

    func makeCoordinator() throws -> NexusAppCoordinator {
        try NexusAppComposition.production(databaseURL: root.appendingPathComponent(UUID().uuidString + ".sqlite"), accountDeletionEndpoints: nil, rollout: .bundledProduction, languagePreferenceSuiteName: suite)
    }

    func close() {
        coordinator.cancel()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}
#endif
