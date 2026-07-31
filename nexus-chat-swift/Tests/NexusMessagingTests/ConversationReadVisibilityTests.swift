import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Conversation read visibility", .serialized)
struct ConversationReadVisibilityTests {
    @Test("mounted geometry cannot mark read outside an active presented scene")
    func presentationAndForegroundAreBothRequired() {
        #expect(!ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: false,
            isSceneActive: false,
            isObscured: false
        ))
        #expect(!ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: true,
            isSceneActive: false,
            isObscured: false
        ))
        #expect(!ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: false,
            isSceneActive: true,
            isObscured: false
        ))
        #expect(!ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: true,
            isSceneActive: true,
            isObscured: true
        ))
        #expect(ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: true,
            isSceneActive: true,
            isObscured: false
        ))
    }

    @Test("Loading and refreshing never mark an off-screen timeline tail read")
    @MainActor
    func readRequiresAnExplicitVisibleTarget() async throws {
        let first = incoming(id: "server-1", clientID: "client-1", sequence: 1)
        let second = incoming(id: "server-2", clientID: "client-2", sequence: 2)
        let repository = ReadVisibilityRepository(messages: [first, second])
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )

        store.start()
        #expect(await readEventually { store.phase == .ready })
        #expect(await repository.markedIDs().isEmpty)

        store.refresh()
        #expect(await readEventually { !store.isRefreshing })
        #expect(await repository.markedIDs().isEmpty)

        store.markIncomingRead(through: first)
        #expect(await readEventually {
            await repository.markedIDs() == [MessageID("server-1")]
        })
        store.markIncomingRead(through: first)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await repository.markedIDs() == [MessageID("server-1")])

        store.markIncomingRead(through: second)
        #expect(await readEventually {
            await repository.markedIDs() == [
                MessageID("server-1"), MessageID("server-2"),
            ]
        })
        store.cancelAllTasks()
    }

    @Test("A transient offline read failure retries the newest visible target")
    @MainActor
    func readReceiptRetriesAfterReconnect() async {
        let first = incoming(id: "server-1", clientID: "client-1", sequence: 1)
        let second = incoming(id: "server-2", clientID: "client-2", sequence: 2)
        let repository = ReadVisibilityRepository(
            messages: [first, second],
            readFailures: 1
        )
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )

        store.activatePresentation()
        #expect(await readEventually {
            store.phase == .ready && store.connectivity == .online
        })

        store.markIncomingRead(through: first)
        #expect(await readEventually {
            let attempts = await repository.attemptedIDs()
            return store.connectivity == .offline
                && attempts == [MessageID("server-1")]
        })

        // Visibility can advance while offline. Only the newest target should
        // be retried once a successful refresh proves connectivity is back.
        store.markIncomingRead(through: second)
        store.refresh()

        #expect(await readEventually {
            await repository.markedIDs() == [MessageID("server-2")]
        })
        #expect(await repository.attemptedIDs() == [
            MessageID("server-1"), MessageID("server-2"),
        ])
        #expect(store.errorMessage == nil)
        store.cancelAllTasks()
    }

    private func incoming(
        id: String,
        clientID: String,
        sequence: Int64
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: MessageID(id),
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("peer"),
            content: .text(id),
            createdAt: Date(timeIntervalSince1970: TimeInterval(sequence)),
            sequence: sequence,
            deliveryState: .delivered,
            isOutgoing: false
        )
    }
}

private actor ReadVisibilityRepository: MessagingRepositoryProtocol {
    let messagingContext: MessagingContext? = nil
    private let values: [Message]
    private var remainingReadFailures: Int
    private var attempted: [MessageID] = []
    private var marked: [MessageID] = []

    init(messages: [Message], readFailures: Int = 0) {
        values = messages
        remainingReadFailures = max(0, readFailures)
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: values, draft: "")
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(messages: values, nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("unused")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("unused"))
    }

    func editMessage(_ message: Message, text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("unused")
    }

    func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) async throws {
        _ = message
        _ = scope
        throw NexusError.invariantViolation("unused")
    }

    func setReaction(
        on message: Message,
        emoji: String,
        remove: Bool
    ) async throws {
        _ = message
        _ = emoji
        _ = remove
        throw NexusError.invariantViolation("unused")
    }

    func markRead(through message: Message) async throws {
        guard let id = message.messageID else { return }
        attempted.append(id)
        if remainingReadFailures > 0 {
            remainingReadFailures -= 1
            throw NexusError.transport
        }
        marked.append(id)
    }

    func searchMessages(_ query: String, limit: Int) async throws -> [Message] {
        _ = query
        _ = limit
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
        throw NexusError.invariantViolation("unused")
    }

    func fetchForwardTargets(
        for message: Message,
        metadata: MessageActionMetadata,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        _ = message
        _ = metadata
        _ = limit
        return []
    }

    func forwardMessage(
        _ message: Message,
        metadata: MessageActionMetadata,
        to target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = metadata
        _ = target
        _ = clientMessageID
        throw NexusError.invariantViolation("unused")
    }

    func saveDraft(_ value: String) async throws { _ = value }

    func markedIDs() -> [MessageID] { marked }
    func attemptedIDs() -> [MessageID] { attempted }
}

@MainActor
private func readEventually(
    attempts: Int = 100,
    _ predicate: @escaping @MainActor () async -> Bool
) async -> Bool {
    for _ in 0..<attempts {
        if await predicate() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await predicate()
}
