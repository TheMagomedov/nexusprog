import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Reviewed batch forwarding")
struct BatchForwardingTests {
    @Test("Partial success retries only remaining messages with stable request IDs")
    func partialSuccessRetainsOrderAndRetryIdentity() async throws {
        let repository = BatchForwardRepository()
        let store = MessagingStore(repository: repository)
        let messages = [message("first"), message("second"), message("third")]
        store.beginForward(messages)
        try #require(await eventually { !store.isLoadingForwardTargets })
        store.forward(to: repository.target)
        try #require(await eventually { await repository.calls.count == 1 })
        await repository.completeNext(succeed: true)
        try #require(await eventually { await repository.calls.count == 2 })
        #expect(store.forwardingMessages.map(\.clientMessageID) == messages.dropFirst().map(\.clientMessageID))
        #expect(store.forwardingMessage == messages[1])
        await repository.completeNext(succeed: false)
        try #require(await eventually { !store.isForwarding })
        #expect(store.errorMessage != nil)

        store.reloadForwardTargets()
        try #require(await eventually { !store.isLoadingForwardTargets })
        store.forward(to: repository.target)
        try #require(await eventually { await repository.calls.count == 3 })
        let attempts = await repository.calls
        #expect(attempts.map(\.source) == [messages[0].clientMessageID, messages[1].clientMessageID, messages[1].clientMessageID])
        #expect(attempts[1].clientID == attempts[2].clientID)
        #expect(attempts[0].clientID != attempts[1].clientID)
        await repository.completeNext(succeed: true)
        try #require(await eventually { await repository.calls.count == 4 })
        #expect((await repository.calls).last?.source == messages[2].clientMessageID)
        await repository.completeNext(succeed: true)
        try #require(await eventually { !store.isForwarding })
        #expect(store.forwardingMessages.isEmpty)
        #expect(store.forwardingMessage == nil)
        #expect(store.operationMessage != nil)
    }

    @Test("Changing the recipient gives a failed message a new destination request identity")
    func changedRecipientDoesNotReuseThePreviousRequestID() async throws {
        let repository = BatchForwardRepository()
        let store = MessagingStore(repository: repository)
        store.beginForward(message("first"))
        try #require(await eventually { !store.isLoadingForwardTargets })
        store.forward(to: repository.target)
        try #require(await eventually { await repository.calls.count == 1 })
        await repository.completeNext(succeed: false)
        try #require(await eventually { !store.isForwarding })
        store.forward(to: repository.otherTarget)
        try #require(await eventually { await repository.calls.count == 2 })
        let attempts = await repository.calls
        #expect(attempts[0].clientID != attempts[1].clientID)
        #expect(attempts[0].target != attempts[1].target)
        await repository.completeNext(succeed: true)
        try #require(await eventually { !store.isForwarding })
    }

    @Test("Cancelling review sends nothing and an in-flight explicit send cannot be silently cancelled")
    func reviewCancellationAndSubmittedBatchHaveDifferentSemantics() async throws {
        let repository = BatchForwardRepository()
        let store = MessagingStore(repository: repository)
        let original = message("first")
        store.beginForward(original)
        try #require(await eventually { !store.isLoadingForwardTargets })
        store.cancelForward()
        #expect(store.forwardingMessages.isEmpty)
        #expect(await repository.calls.isEmpty)
        store.beginForward(original)
        try #require(await eventually { !store.isLoadingForwardTargets })
        store.forward(to: repository.target)
        try #require(await eventually { await repository.calls.count == 1 })
        store.cancelForward()
        #expect(store.isForwarding)
        #expect(store.forwardingMessages == [original])
        await repository.completeNext(succeed: true)
        try #require(await eventually { !store.isForwarding })
        #expect(store.forwardingMessage == nil)
    }

    @Test("Revocation discards remaining batch and rejects a non-cooperative late completion")
    func revocationStopsRemainingMessagesAndClearsPrivateReviewState() async throws {
        let repository = BatchForwardRepository()
        let store = MessagingStore(repository: repository)
        store.beginForward([message("first"), message("second")])
        try #require(await eventually { !store.isLoadingForwardTargets })
        store.forward(to: repository.target)
        try #require(await eventually { await repository.calls.count == 1 })
        let barrier = store.beginRevocationBarrier()
        #expect(store.isRevoked)
        #expect(store.forwardingMessages.isEmpty)
        #expect(store.forwardingMessage == nil)
        await repository.completeNext(succeed: true)
        await barrier.value
        #expect(await repository.calls.count == 1)
        #expect(store.operationMessage == nil)
        #expect(!store.isForwarding)
        store.beginForward(message("third"))
        store.forward(to: repository.target)
        #expect(store.forwardingMessages.isEmpty)
        #expect(await repository.calls.count == 1)
    }

    private func message(_ name: String) -> Message {
        Message(accountID: AccountID("account"), chatID: ChatID("source"),
                messageID: MessageID(name), clientMessageID: ClientMessageID(name), senderID: UserID("author"),
                content: .text(name), createdAt: Date(timeIntervalSince1970: 10), sequence: 1,
                version: 1, deliveryState: .accepted, isOutgoing: false)
    }

    private func eventually(_ predicate: () async -> Bool) async -> Bool {
        for _ in 0..<300 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return await predicate()
    }
}

private actor BatchForwardRepository: MessagingRepositoryProtocol {
    struct Call: Sendable {
        let source: ClientMessageID
        let clientID: ClientMessageID
        let target: ChatID
    }
    nonisolated let messagingContext: MessagingContext? = .init(
        accountID: AccountID("account"), chatID: ChatID("source"), currentUserID: UserID("me"), chatKind: .personal
    )
    nonisolated let target = MessagingForwardTarget(accountID: AccountID("account"), chatID: ChatID("recipient"),
                                                     title: "Recipient", kind: .personal, role: .member)
    nonisolated let otherTarget = MessagingForwardTarget(accountID: AccountID("account"), chatID: ChatID("other"),
                                                          title: "Other", kind: .personal, role: .member)
    private(set) var calls: [Call] = []
    private var pending: [(Message, CheckedContinuation<Bool, Never>)] = []

    func bootstrap(limit: Int) async throws -> MessagingBootstrap { .init(messages: []) }
    func refresh(before: PageCursor?, limit: Int) async throws -> MessagingSnapshot { .init(messages: [], nextCursor: nil) }
    func enqueueText(_ text: String) async throws -> Message { throw NexusError.forbidden }
    func submit(_ message: Message) async -> MessageSubmissionResult { .rejected(message, reason: .forbidden) }
    func saveDraft(_ value: String) async throws {}
    func fetchForwardTargets(for message: Message, metadata: MessageActionMetadata, limit: Int) async throws -> [MessagingForwardTarget] {
        [target, otherTarget]
    }
    func forwardMessage(_ message: Message, metadata: MessageActionMetadata, to target: MessagingForwardTarget,
                        clientMessageID: ClientMessageID) async throws -> Message {
        calls.append(Call(source: message.clientMessageID, clientID: clientMessageID, target: target.chatID))
        let succeed = await withCheckedContinuation { pending.append((message, $0)) }
        if !succeed { throw NexusError.transport }
        return Message(accountID: target.accountID, chatID: target.chatID,
                       messageID: MessageID("accepted-\(clientMessageID.rawValue)"), clientMessageID: clientMessageID,
                       senderID: UserID("me"), content: message.content, createdAt: .now, sequence: 1,
                       version: 1, deliveryState: .accepted, isOutgoing: true)
    }
    func completeNext(succeed: Bool) { pending.removeFirst().1.resume(returning: succeed) }
}
