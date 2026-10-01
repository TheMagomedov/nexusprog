import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Messaging store authorization generation")
@MainActor
struct MessagingStoreRevocationTests {
    @Test("Feed share stages a draft, preserves existing text and never enqueues")
    func feedShareIsOnlyAnEditableDraft() async {
        let repository = RevocationRecordingMessagingRepository()
        let store = MessagingStore(repository: repository, sendPolicy: .allowed)
        #expect(await store.prepareSharedDraft("Первый пост"))
        store.draft = "Мой прежний черновик"
        #expect(await store.prepareSharedDraft("Публикация из ленты"))
        #expect(store.draft == "Мой прежний черновик\n\nПубликация из ленты")
        #expect(await repository.counts().enqueue == 0)
        #expect(await repository.counts().submit == 0)
        store.revoke()
    }

    @Test("Revocation while hydrating a shared draft cancels staging")
    func feedShareHonorsRevocationDuringBootstrap() async {
        let repository = RevocationRecordingMessagingRepository(controlledBootstrap: true)
        let store = MessagingStore(repository: repository, sendPolicy: .allowed)
        let share = Task { await store.prepareSharedDraft("Публикация") }
        await repository.waitForBootstrapCount(1)
        store.revoke()
        await repository.resumeBootstrap(messages: [])
        #expect(await share.value == false)
        #expect(store.draft.isEmpty)
        #expect(await repository.counts().enqueue == 0)
    }

    @Test("Feed sharing rejects read-only destinations and preserves oversized drafts")
    func feedShareChecksPermissionAndLength() async {
        let repository = RevocationRecordingMessagingRepository()
        let denied = MessagingStore(repository: repository, sendPolicy: .unverifiedChatKind)
        #expect(await denied.prepareSharedDraft("Публикация") == false)
        #expect(await repository.counts().bootstrap == 0)
        let store = MessagingStore(repository: repository, sendPolicy: .allowed)
        #expect(await store.prepareSharedDraft("Начало"))
        let existing = String(repeating: "я", count: MessagingLimits.maximumTextUnicodeScalars)
        store.draft = existing
        #expect(await store.prepareSharedDraft("Ещё") == false)
        #expect(store.draft == existing)
        store.revoke()
    }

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

    @Test("deactivate and reactivate cannot let a stale refresh win")
    func presentationRefreshGenerationRace() async {
        let repository = RevocationRecordingMessagingRepository(
            controlledRefreshes: true
        )
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .allowed,
            draftDebounce: .zero
        )

        store.activatePresentation()
        await repository.waitForRefreshCount(1)
        await repository.resumeRefresh(at: 1, messages: [])
        for _ in 0..<100 where store.isRefreshing {
            await Task.yield()
        }

        let staleResult = Task { @MainActor in
            await store.reconcileAuthoritatively()
        }
        await repository.waitForRefreshCount(2)

        store.deactivatePresentation()
        store.activatePresentation()
        await repository.waitForRefreshCount(3)
        let newest = Self.message(
            messageID: "new-server",
            clientMessageID: "new-client"
        )
        await repository.resumeRefresh(at: 3, messages: [newest])
        for _ in 0..<100 {
            if store.messages.map(\.clientMessageID)
                == [ClientMessageID("new-client")]
            {
                break
            }
            await Task.yield()
        }

        let stale = Self.message(
            messageID: "old-server",
            clientMessageID: "old-client"
        )
        await repository.resumeRefresh(at: 2, messages: [stale])

        #expect(!(await staleResult.value))
        #expect(store.messages.map(\.clientMessageID)
            == [ClientMessageID("new-client")])
        #expect(!store.isRefreshing)
    }

    @Test("presentation activation reliably resumes durable owner work")
    func presentationActivationCallbackFollowsVisibleLifetime() async {
        let repository = RevocationRecordingMessagingRepository()
        var activationCount = 0
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .allowed,
            draftDebounce: .zero,
            presentationActivationHandler: {
                activationCount += 1
            }
        )

        store.activatePresentation()
        store.activatePresentation()
        #expect(activationCount == 1)

        store.deactivatePresentation()
        store.activatePresentation()
        #expect(activationCount == 2)

        store.revoke()
        store.activatePresentation()
        #expect(activationCount == 2)
        await Task.yield()
    }

    @Test("authoritative reconciliation cannot race the cache bootstrap")
    func authoritativeRefreshWaitsForBootstrap() async {
        let repository = RevocationRecordingMessagingRepository(
            controlledBootstrap: true,
            controlledRefreshes: true
        )
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .allowed,
            draftDebounce: .zero
        )

        store.activatePresentation()
        await repository.waitForBootstrapCount(1)
        let reconciliation = Task { @MainActor in
            await store.reconcileAuthoritatively()
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(await repository.counts().refresh == 0)

        let cached = Self.message(
            messageID: "cached-server",
            clientMessageID: "cached-client"
        )
        await repository.resumeBootstrap(messages: [cached])
        // Bootstrap schedules its ordinary refresh first. Reconciliation must
        // then replace that request with its own exact authoritative generation.
        await repository.waitForRefreshCount(2)

        let authoritative = Self.message(
            messageID: "remote-server",
            clientMessageID: "remote-client"
        )
        await repository.resumeRefresh(at: 2, messages: [authoritative])
        #expect(await reconciliation.value)
        await repository.resumeRefresh(at: 1, messages: [cached])
        await Task.yield()

        #expect(store.messages.map(\.clientMessageID)
            == [ClientMessageID("remote-client")])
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
    private let controlledBootstrap: Bool
    private let controlledRefreshes: Bool
    private var bootstrapContinuation:
        CheckedContinuation<MessagingBootstrap, Never>?
    private var refreshContinuations:
        [Int: CheckedContinuation<MessagingSnapshot, Never>] = [:]

    init(
        bootstrapMessages: [Message] = [],
        controlledBootstrap: Bool = false,
        controlledRefreshes: Bool = false
    ) {
        self.bootstrapMessages = bootstrapMessages
        self.controlledBootstrap = controlledBootstrap
        self.controlledRefreshes = controlledRefreshes
    }

    func counts() -> Counts { value }

    func waitForRefreshCount(_ expected: Int) async {
        while value.refresh < expected { await Task.yield() }
    }

    func waitForBootstrapCount(_ expected: Int) async {
        while value.bootstrap < expected { await Task.yield() }
    }

    func resumeBootstrap(messages: [Message]) {
        bootstrapContinuation?.resume(
            returning: MessagingBootstrap(messages: messages)
        )
        bootstrapContinuation = nil
    }

    func resumeRefresh(at index: Int, messages: [Message]) {
        refreshContinuations.removeValue(forKey: index)?.resume(
            returning: MessagingSnapshot(messages: messages, nextCursor: nil)
        )
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        value.bootstrap += 1
        if controlledBootstrap {
            return await withCheckedContinuation { continuation in
                bootstrapContinuation = continuation
            }
        }
        return MessagingBootstrap(messages: bootstrapMessages)
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        value.refresh += 1
        let index = value.refresh
        if controlledRefreshes {
            return await withCheckedContinuation { continuation in
                refreshContinuations[index] = continuation
            }
        }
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
