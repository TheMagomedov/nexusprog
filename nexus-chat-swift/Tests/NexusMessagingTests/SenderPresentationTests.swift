import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Message sender presentation resolution", .serialized)
@MainActor
struct SenderPresentationTests {
    @Test("Current directory data takes precedence over immutable snapshot")
    func currentDirectoryPrecedesSnapshot() async throws {
        let message = fixtureMessage(
            displayName: "Историческое имя",
            avatarURL: URL(string: "https://cdn.nexus.test/historical.jpg")
        )
        let current = MessageSenderPresentation(
            userID: message.senderID,
            displayName: "Текущее имя",
            avatarURL: URL(string: "https://cdn.nexus.test/current.jpg"),
            role: .admin,
            customTitle: "Модератор"
        )
        let directory = ControlledSenderDirectory(result: .success([
            message.senderID: current,
        ]))
        let store = MessagingStore(
            repository: SenderPresentationRepository(message: message),
            senderDirectory: directory,
            draftDebounce: .zero
        )

        store.start()

        #expect(await eventually {
            store.senderPresentations[message.senderID] == current
        })
        #expect(store.senderPresentation(for: message) == current)
        #expect(await directory.loadCount() == 1)
    }

    @Test("Immutable snapshot is used only when current directory data is absent")
    func snapshotFallbackThenNil() {
        let snapshot = fixtureMessage(
            displayName: "Историческое имя",
            avatarURL: URL(string: "https://cdn.nexus.test/historical.jpg")
        )
        let store = MessagingStore(
            repository: SenderPresentationRepository(message: snapshot),
            draftDebounce: .zero
        )

        let resolved = store.senderPresentation(for: snapshot)
        #expect(resolved?.userID == snapshot.senderID)
        #expect(resolved?.displayName == "Историческое имя")
        #expect(
            resolved?.avatarURL?.absoluteString
                == "https://cdn.nexus.test/historical.jpg"
        )
        #expect(resolved?.role == .unknown)
        #expect(resolved?.customTitle == nil)

        let privateMessage = fixtureMessage(
            clientID: "without-snapshot",
            displayName: nil,
            avatarURL: nil
        )
        #expect(store.senderPresentation(for: privateMessage) == nil)
    }

    @Test("Directory failure is additive and never hides the timeline")
    func directoryFailureIsFailSoft() async {
        let message = fixtureMessage(displayName: "Снимок")
        let directory = ControlledSenderDirectory(
            result: .failure(.transport)
        )
        let store = MessagingStore(
            repository: SenderPresentationRepository(message: message),
            senderDirectory: directory,
            draftDebounce: .zero
        )

        store.start()

        #expect(await eventually {
            await directory.loadCount() == 1
                && store.phase == .ready
                && store.connectivity == .online
                && !store.isRefreshing
        })
        #expect(store.messages == [message])
        #expect(store.errorMessage == nil)
        #expect(store.senderPresentations.isEmpty)
        #expect(store.senderPresentation(for: message)?.displayName == "Снимок")
    }

    private func fixtureMessage(
        clientID: String = "sender-message",
        displayName: String?,
        avatarURL: URL? = nil
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("group"),
            messageID: MessageID("server-\(clientID)"),
            clientMessageID: ClientMessageID(clientID),
            senderID: UserID("peer"),
            senderDisplayName: displayName,
            senderAvatarURL: avatarURL,
            content: .text("Сообщение"),
            createdAt: Date(timeIntervalSince1970: 1_784_356_860),
            sequence: 1,
            version: 1,
            deliveryState: .read,
            isOutgoing: false
        )
    }

    private func eventually(
        attempts: Int = 200,
        _ condition: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

private actor ControlledSenderDirectory: MessageSenderDirectory {
    private let result:
        Result<[UserID: MessageSenderPresentation], NexusError>
    private var calls = 0

    init(result: Result<[UserID: MessageSenderPresentation], NexusError>) {
        self.result = result
    }

    func loadPresentations() async throws
        -> [UserID: MessageSenderPresentation]
    {
        calls += 1
        return try result.get()
    }

    func loadCount() -> Int { calls }
}

private actor SenderPresentationRepository: MessagingRepositoryProtocol {
    private let message: Message

    init(message: Message) {
        self.message = message
    }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [message])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(messages: [message], nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("Test repository is read-only")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        var failed = message
        failed.deliveryState = .failed
        return .rejected(failed, reason: .forbidden)
    }

    func saveDraft(_ value: String) async throws { _ = value }
}
