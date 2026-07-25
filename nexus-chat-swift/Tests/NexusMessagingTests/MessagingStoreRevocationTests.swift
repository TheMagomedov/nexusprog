import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Messaging store authorization generation")
@MainActor
struct MessagingStoreRevocationTests {
    @Test("one-scalar search stays local and never reaches the remote endpoint")
    func oneScalarSearchStaysLocal() async {
        let repository = RevocationRecordingMessagingRepository(
            bootstrapMessages: [Self.message()]
        )
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .allowed,
            draftDebounce: .zero
        )

        store.start()
        for _ in 0..<100 {
            if store.messages.count == 1 { break }
            await Task.yield()
        }

        store.scheduleSearch("h")
        await Task.yield()

        #expect(store.searchResults.map(\.clientMessageID)
            == [ClientMessageID("client-message")])
        #expect(!store.isSearching)
        #expect(store.errorMessage == nil)
        #expect(await repository.counts().mutation == 0)
    }

    @Test("revoked stale reference cannot enqueue, mutate, or restart outbox")
    func revokedStoreIsPermanentlyInert() async {
        let repository = RevocationRecordingMessagingRepository()
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .allowed,
            draftDebounce: .zero
        )
        let message = Self.message()
        var failedOutgoing = message
        failedOutgoing.deliveryState = .failed

        store.revoke()
        #expect(store.isRevoked)
        #expect(!store.canSend)

        store.start()
        store.refresh()
        store.draft = "must not be persisted or enqueued"
        store.persistDraftNow()
        store.send()
        store.togglePin(message)
        store.edit(message, text: "edited")
        store.delete(message, scope: .onlyForMe)
        store.toggleReaction("👍", on: message)
        store.markIncomingRead(through: message)
        store.scheduleSearch("remote")
        store.retry(failedOutgoing)
        store.retryOutbox()

        // Let any accidentally-created unstructured task reach the repository.
        await Task.yield()
        await Task.yield()

        #expect(await repository.counts() == .zero)
        #expect(store.phase == .idle)
        #expect(store.messages.isEmpty)
        #expect(store.outbox == MessagingOutboxState(
            queued: 0,
            submitting: 0,
            failed: 0
        ))
    }

    @Test("unverified chat kind never flushes a durable queued row")
    func unverifiedKindBlocksOutboxRecovery() async {
        var queued = Self.message(
            messageID: "queued-server",
            clientMessageID: "queued-client",
            isOutgoing: true
        )
        queued.deliveryState = .queued
        let incoming = Self.message(
            messageID: "incoming-server",
            clientMessageID: "incoming-client"
        )
        let repository = RevocationRecordingMessagingRepository(
            bootstrapMessages: [queued, incoming]
        )
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .unverifiedChatKind,
            draftDebounce: .zero
        )

        store.start()
        for _ in 0..<100 {
            if store.messages.count == 2 { break }
            await Task.yield()
        }

        #expect(store.messages.count == 2)
        #expect(!store.canDeleteForEveryone(queued))
        #expect(!store.canForward(incoming))
        #expect(store.exportPayload(for: incoming) == nil)
        store.delete(queued, scope: .onlyForMe)
        store.toggleReaction("👍", on: incoming)
        store.markIncomingRead(through: incoming)
        store.scheduleSearch("remote")

        await Task.yield()
        await Task.yield()

        let counts = await repository.counts()
        #expect(counts.bootstrap == 1)
        #expect(counts.submit == 0)
        #expect(counts.enqueue == 0)
        #expect(counts.mutation == 0)
        #expect(!store.canSend)
    }

    private static func message(
        messageID: String = "server-message",
        clientMessageID: String = "client-message",
        isOutgoing: Bool = false
    ) -> Message {
        Message(
            accountID: AccountID("revoked-account"),
            chatID: ChatID("revoked-chat"),
            messageID: MessageID(messageID),
            clientMessageID: ClientMessageID(clientMessageID),
            senderID: UserID("peer"),
            content: .text("hello"),
            createdAt: Date(timeIntervalSince1970: 1),
            sequence: 1,
            version: 1,
            deliveryState: .accepted,
            isOutgoing: isOutgoing
        )
    }
}

private actor RevocationRecordingMessagingRepository:
    MessagingRepositoryProtocol
{
    struct Counts: Equatable, Sendable {
        var bootstrap = 0
        var refresh = 0
        var enqueue = 0
        var submit = 0
        var draft = 0
        var mutation = 0

        static let zero = Counts()
    }

    private var value = Counts()
    private let bootstrapMessages: [Message]

    init(bootstrapMessages: [Message] = []) {
        self.bootstrapMessages = bootstrapMessages
    }

    func counts() -> Counts { value }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        value.bootstrap += 1
        return MessagingBootstrap(messages: bootstrapMessages)
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        value.refresh += 1
        return MessagingSnapshot(
            messages: bootstrapMessages,
            nextCursor: nil
        )
    }

    func enqueueText(_ text: String) async throws -> Message {
        value.enqueue += 1
        return Message(
            accountID: AccountID("revoked-account"),
            chatID: ChatID("revoked-chat"),
            clientMessageID: ClientMessageID("unexpected-enqueue"),
            senderID: UserID("me"),
            content: .text(text),
            createdAt: .now,
            deliveryState: .queued,
            isOutgoing: true
        )
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        value.submit += 1
        return .accepted(message)
    }

    func saveDraft(_ draft: String) async throws {
        _ = draft
        value.draft += 1
    }

    func editMessage(_ message: Message, text: String) async throws -> Message {
        _ = text
        value.mutation += 1
        return message
    }

    func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) async throws {
        _ = message
        _ = scope
        value.mutation += 1
    }

    func setReaction(
        on message: Message,
        emoji: String,
        remove: Bool
    ) async throws {
        _ = message
        _ = emoji
        _ = remove
        value.mutation += 1
    }

    func markRead(through message: Message) async throws {
        _ = message
        value.mutation += 1
    }

    func searchMessages(_ query: String, limit: Int) async throws -> [Message] {
        _ = query
        _ = limit
        value.mutation += 1
        return []
    }

    func setPinned(
        _ message: Message,
        pinned: Bool,
        metadata: MessageActionMetadata
    ) async throws {
        _ = message
        _ = pinned
        _ = metadata
        value.mutation += 1
    }
}
