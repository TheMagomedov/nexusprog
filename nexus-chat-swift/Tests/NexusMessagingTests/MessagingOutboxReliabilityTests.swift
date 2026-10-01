import Foundation
import NexusCore
import NexusDomain
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Durable messaging retry and recovery", .serialized)
@MainActor
struct MessagingOutboxReliabilityTests {
    @Test("Closed conversation drains more than two batches without fetching history")
    func recoversOutsideHistoryWindow() async throws {
        let fixture = try OutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let pending = (0..<205).map { number in
            message("pending-\(number)", order: number, state: number == 0 ? .submitting : .queued)
        }
        var foreign = message("foreign", order: 0)
        foreign = Message(
            accountID: AccountID("another-account"), chatID: context.chatID,
            clientMessageID: foreign.clientMessageID, senderID: UserID("another-user"),
            content: foreign.content, createdAt: foreign.createdAt,
            deliveryState: .queued, isOutgoing: true
        )
        try await database.upsert(pending + [foreign, message("terminal", state: .failed)])
        let remote = OutboxRemote()
        let store = MessagingStore(repository: repository(database, remote))
        defer { store.cancelAllTasks() }

        store.resumeOutbox()

        #expect(await eventually {
            await remote.attemptedIDs.count == 205 && !store.isFlushingOutbox
        })
        #expect(await remote.historyRequests == 0)
        #expect(Set(await remote.attemptedIDs) == Set(pending.map(\.clientMessageID)))
        #expect(!store.isPresentationActive)
        #expect(store.phase == .idle)
        #expect(try await database.pendingOutboxMessages(
            accountID: context.accountID, chatID: context.chatID,
            dueAt: .distantFuture, limit: 500
        ).isEmpty)
        #expect(try await database.pendingOutboxChatIDs(
            accountID: AccountID("another-account")
        ) == [context.chatID])
        await store.beginRevocationBarrier().value
    }

    @Test("A transient failure retries automatically with the same identity")
    func automaticRetryAfterTemporaryFailure() async throws {
        let fixture = try OutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let original = message("retry-me")
        try await database.upsert([original])
        let remote = OutboxRemote(firstError: .server(status: 503, code: nil, message: nil))
        let store = MessagingStore(
            repository: repository(database, remote),
            outboxRetryPolicy: fastRetryPolicy
        )
        defer { store.cancelAllTasks() }

        store.resumeOutbox()

        #expect(await eventually {
            store.message(clientMessageID: original.clientMessageID)?.deliveryState == .accepted
                && !store.isFlushingOutbox
        })
        #expect(await remote.attemptedIDs == [original.clientMessageID, original.clientMessageID])
        #expect(try await database.outboxRetryState(
            accountID: context.accountID, chatID: context.chatID,
            clientMessageID: original.clientMessageID
        ) == nil)
        #expect(await remote.historyRequests == 0)
        await store.beginRevocationBarrier().value
    }

    @Test("Backoff survives store recreation and repeated reconnect hints cannot bypass it")
    func durableDeadlineAcrossRecreation() async throws {
        let fixture = try OutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let original = message("persistent-retry")
        try await database.upsert([original])
        let remote = OutboxRemote(firstError: .transport)
        let first = MessagingStore(
            repository: repository(database, remote),
            outboxRetryPolicy: MessagingOutboxRetryPolicy(
                initialDelay: 3_600, maximumDelay: 3_600, jitter: { 1 }
            )
        )
        first.resumeOutbox()
        #expect(await eventually {
            let state = try? await database.outboxRetryState(
                accountID: context.accountID, chatID: context.chatID,
                clientMessageID: original.clientMessageID
            )
            return state?.attemptCount == 1 && !first.isFlushingOutbox
        })
        #expect(!first.canEvictFromPresentationCache)
        await first.beginRevocationBarrier().value

        let later = message("later-queued", order: 1)
        try await database.upsert([later])
        // An older overdue retry must not hide the newer connection cooldown.
        // Taking only MIN(next_attempt_at) would incorrectly send this row now.
        try await database.saveOutboxRetryState(MessageOutboxRetryState(
            accountID: context.accountID, chatID: context.chatID,
            clientMessageID: later.clientMessageID, attemptCount: 1,
            nextAttemptAt: Date().addingTimeInterval(-10)
        ))

        let second = MessagingStore(repository: repository(database, remote))
        second.resumeOutbox()
        #expect(await eventually { !second.isFlushingOutbox })
        second.resumeOutbox()
        second.resumeOutbox()
        #expect(await eventually { !second.isFlushingOutbox })
        #expect(await remote.attemptedIDs == [original.clientMessageID])
        #expect(!second.canEvictFromPresentationCache)
        await second.beginRevocationBarrier().value

        let afterDeadline = MessagingStore(
            repository: repository(database, remote),
            outboxClock: OffsetOutboxClock(offset: 3_700)
        )
        afterDeadline.resumeOutbox()
        #expect(await eventually {
            afterDeadline.message(clientMessageID: original.clientMessageID)?.deliveryState == .accepted
                && afterDeadline.message(clientMessageID: later.clientMessageID)?.deliveryState == .accepted
                && !afterDeadline.isFlushingOutbox
        })
        #expect(await remote.attemptedIDs == [
            original.clientMessageID, original.clientMessageID, later.clientMessageID,
        ])
        await afterDeadline.beginRevocationBarrier().value
    }

    @Test("A transient pause preserves later queued messages and drains them automatically")
    func backoffDoesNotBlockTheQueue() async throws {
        let fixture = try OutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let firstMessage = message("a", order: 0)
        let secondMessage = message("b", order: 1)
        try await database.upsert([firstMessage, secondMessage])
        let remote = OutboxRemote(firstError: .transport)
        let store = MessagingStore(
            repository: repository(database, remote), outboxRetryPolicy: fastRetryPolicy
        )
        defer { store.cancelAllTasks() }
        store.resumeOutbox()

        #expect(await eventually {
            store.message(clientMessageID: secondMessage.clientMessageID)?.deliveryState == .accepted
                && store.message(clientMessageID: firstMessage.clientMessageID)?.deliveryState == .accepted
                && !store.isFlushingOutbox
        })
        #expect(await remote.attemptedIDs == [
            firstMessage.clientMessageID, secondMessage.clientMessageID, firstMessage.clientMessageID,
        ])
        #expect(try await database.outboxRetryState(
            accountID: context.accountID, chatID: context.chatID,
            clientMessageID: firstMessage.clientMessageID
        ) == nil)
        await store.beginRevocationBarrier().value
    }

    @Test("Terminal failure remains manual and retry still reuses its message")
    func terminalFailureIsNotAutomaticallyRetried() async throws {
        let fixture = try OutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let original = message("rejected")
        try await database.upsert([original])
        let remote = OutboxRemote(firstError: .server(status: 422, code: nil, message: nil))
        let store = MessagingStore(
            repository: repository(database, remote), outboxRetryPolicy: fastRetryPolicy
        )
        defer { store.cancelAllTasks() }
        store.resumeOutbox()
        #expect(await eventually {
            store.message(clientMessageID: original.clientMessageID)?.deliveryState == .failed
                && !store.isFlushingOutbox
        })
        try await Task.sleep(for: .milliseconds(150))
        store.resumeOutbox()
        #expect(await eventually { !store.isFlushingOutbox })
        #expect(await remote.attemptedIDs == [original.clientMessageID])

        store.retry(try #require(store.message(clientMessageID: original.clientMessageID)))
        #expect(await eventually {
            store.message(clientMessageID: original.clientMessageID)?.deliveryState == .accepted
                && !store.isFlushingOutbox
        })
        #expect(await remote.attemptedIDs == [original.clientMessageID, original.clientMessageID])
        #expect(store.messages.count == 1)
        await store.beginRevocationBarrier().value
    }

    @Test("Revoking a context while recovery is suspended prevents a late network send")
    func revokedRecoveryCannotSend() async throws {
        let repository = SuspendedOutboxRepository(message: message("late"))
        let store = MessagingStore(repository: repository)
        store.resumeOutbox()
        #expect(await eventually { await repository.isRecovering })
        let barrier = store.beginRevocationBarrier()
        await repository.releaseRecovery()
        await barrier.value
        store.resumeOutbox()
        #expect(await repository.submissionCount == 0)
        #expect(store.isRevoked)
        #expect(!store.isFlushingOutbox)
    }

    @Test("Server Retry-After is preserved above the client cap and exponential delay is bounded")
    func retryPolicyBounds() {
        let policy = MessagingOutboxRetryPolicy(initialDelay: 2, maximumDelay: 30, jitter: { 1 })
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(policy.nextAttemptAt(now: now, attemptCount: 1, reason: .transport) == now.addingTimeInterval(2))
        #expect(policy.nextAttemptAt(now: now, attemptCount: 4, reason: .transport) == now.addingTimeInterval(16))
        #expect(policy.nextAttemptAt(now: now, attemptCount: 1_000, reason: .transport) == now.addingTimeInterval(30))
        #expect(policy.nextAttemptAt(now: now, attemptCount: .min, reason: .transport) == now.addingTimeInterval(2))
        #expect(policy.nextAttemptAt(
            now: now, attemptCount: 2, reason: .rateLimited(retryAfter: .seconds(600))
        ) == now.addingTimeInterval(600))
    }

    @Test("Repeated reconnects during a failure pause cannot flush the remaining batch")
    func reconnectCannotCauseAnOfflineBurst() async throws {
        let fixture = try OutboxFixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.path)
        let pending = (0..<5).map { message("burst-\($0)", order: $0) }
        try await database.upsert(pending)
        let remote = OutboxRemote(firstError: .transport)
        let store = MessagingStore(
            repository: repository(database, remote),
            outboxRetryPolicy: MessagingOutboxRetryPolicy(
                initialDelay: 2, maximumDelay: 2, jitter: { 1 }
            )
        )
        defer { store.cancelAllTasks() }
        store.resumeOutbox()
        #expect(await eventually { await remote.attemptedIDs.count == 1 && !store.isFlushingOutbox })
        for _ in 0..<20 { store.resumeOutbox() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await remote.attemptedIDs.count == 1)
        #expect(!store.canEvictFromPresentationCache)
        #expect(await eventually {
            store.messages.count == pending.count
                && store.messages.allSatisfy { $0.deliveryState == .accepted }
                && !store.isFlushingOutbox
        })
        #expect(await remote.attemptedIDs.count == 6)
        await store.beginRevocationBarrier().value
    }

    @Test("Fail-closed chat permissions also block background outbox recovery")
    func deniedContextCannotRecover() async {
        let repository = SuspendedOutboxRepository(message: message("denied"))
        let store = MessagingStore(repository: repository, sendPolicy: .secretRequiresE2EE)
        store.resumeOutbox()
        #expect(await repository.isRecovering == false)
        #expect(await repository.submissionCount == 0)
        #expect(!store.isFlushingOutbox)
        await store.beginRevocationBarrier().value
    }

    private var context: MessagingContext {
        MessagingContext(
            accountID: AccountID("outbox-account"), chatID: ChatID("outbox-chat"),
            currentUserID: UserID("sender"), chatKind: .personal
        )
    }

    private var fastRetryPolicy: MessagingOutboxRetryPolicy {
        MessagingOutboxRetryPolicy(initialDelay: 0.04, maximumDelay: 0.08, jitter: { 1 })
    }

    private func message(
        _ id: String, order: Int = 0, state: MessageDeliveryState = .queued
    ) -> Message {
        Message(
            accountID: context.accountID, chatID: context.chatID,
            clientMessageID: ClientMessageID(id), senderID: context.currentUserID,
            content: .text(id), createdAt: Date(timeIntervalSince1970: Double(order)),
            deliveryState: state, isOutgoing: true
        )
    }

    private func repository(_ database: NexusDatabase, _ remote: OutboxRemote) -> MessagingRepository {
        MessagingRepository(context: context, remote: remote, cache: database, drafts: database)
    }

    private func eventually(_ condition: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

private struct OutboxFixture {
    let directory: URL
    var path: String { directory.appendingPathComponent("queue.sqlite").path }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "NexusOutboxReliability-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

private struct OffsetOutboxClock: NexusClock {
    let offset: TimeInterval
    var now: Date { Date().addingTimeInterval(offset) }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

private actor OutboxRemote: MessagingRemoteAPIProtocol {
    private var firstError: NexusError?
    private(set) var attemptedIDs: [ClientMessageID] = []
    private(set) var historyRequests = 0

    init(firstError: NexusError? = nil) { self.firstError = firstError }

    func fetchMessages(context: MessagingContext, before: PageCursor?, limit: Int) async throws -> Page<Message> {
        historyRequests += 1
        throw NexusError.transport
    }

    func sendText(context: MessagingContext, text: String, clientMessageID: ClientMessageID) async throws -> Message {
        attemptedIDs.append(clientMessageID)
        if let error = firstError {
            firstError = nil
            throw error
        }
        return Message(
            accountID: context.accountID, chatID: context.chatID,
            messageID: MessageID("accepted-\(clientMessageID.rawValue)"),
            clientMessageID: clientMessageID, senderID: context.currentUserID,
            content: .text(text), createdAt: Date(), sequence: Int64(attemptedIDs.count),
            version: 1, deliveryState: .accepted, isOutgoing: true
        )
    }
}

private actor SuspendedOutboxRepository: MessagingRepositoryProtocol {
    let message: Message
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var isRecovering = false
    private(set) var submissionCount = 0

    init(message: Message) { self.message = message }
    func recoverOutbox(dueAt: Date, limit: Int) async throws -> MessagingOutboxRecovery {
        isRecovering = true
        await withCheckedContinuation { continuation = $0 }
        return MessagingOutboxRecovery(messages: [message])
    }
    func releaseRecovery() { continuation?.resume(); continuation = nil }
    func bootstrap(limit: Int) async throws -> MessagingBootstrap { MessagingBootstrap(messages: []) }
    func refresh(before: PageCursor?, limit: Int) async throws -> MessagingSnapshot {
        MessagingSnapshot(messages: [], nextCursor: nil)
    }
    func enqueueText(_ text: String) async throws -> Message { message }
    func submit(_ message: Message) async -> MessageSubmissionResult {
        submissionCount += 1
        return .accepted(message)
    }
    func saveDraft(_ value: String) async throws {}
}
