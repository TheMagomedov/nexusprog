import Foundation
import NexusDomain
import Testing
@testable import NexusAppFeature

@Suite("Background notification reconciliation")
@MainActor
struct NexusBackgroundNotificationsTests {
    @Test("Canonical tap owner is accepted and a stale account is rejected")
    func tapAccountGate() throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let payload = NexusPushPayloadParser.parse([
            "event_type": "message_created",
            "accountId": accountA.rawValue,
            "chat_id": "chat-1",
            "message_id": "message-1",
        ])

        #expect(payload.event == "message_created")
        #expect(NexusNotificationRouteParser.route(
            for: payload,
            openedBySystemTap: true
        ) == .chat(NexusChatRoute(
            chatID: "chat-1",
            messageID: "message-1"
        )))
        #expect(NexusNotificationAccountPolicy.authorizedAccountID(
            payload: payload,
            authenticatedAccountID: accountA,
            credentialAccountID: accountA
        ) == accountA)
        #expect(NexusNotificationAccountPolicy.authorizedAccountID(
            payload: payload,
            authenticatedAccountID: accountB,
            credentialAccountID: accountB
        ) == nil)

        let missingOwner = NexusPushPayloadParser.parse([
            "event": "message_created",
            "chat_id": "chat-1",
        ])
        #expect(NexusNotificationAccountPolicy.authorizedAccountID(
            payload: missingOwner,
            authenticatedAccountID: accountA,
            credentialAccountID: accountA
        ) == nil)
    }

    @Test("Authoritative work returns newData and a duplicate returns noData")
    func usefulWorkAndDuplicate() async throws {
        let account = AccountID("account-a")
        let request = try #require(backgroundRequest(
            accountID: account,
            eventID: "event-1"
        ))
        let processor = NexusBackgroundNotificationProcessor()
        var reconciliationCount = 0
        let session = notificationSession(accountID: account)
        let credential = notificationCredential(accountID: account)

        let first = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { credential },
            reconcile: {
                reconciliationCount += 1
                return true
            }
        )
        let duplicate = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { credential },
            reconcile: {
                reconciliationCount += 1
                return true
            }
        )

        #expect(first == .newData)
        #expect(duplicate == .noData)
        #expect(reconciliationCount == 1)
    }

    @Test("Background idle barrier joins an in-flight reconciliation")
    func idleBarrierWaitsForNonCooperativeWork() async throws {
        let account = AccountID("account-barrier")
        let request = try #require(backgroundRequest(
            accountID: account,
            eventID: "event-barrier"
        ))
        let processor = NexusBackgroundNotificationProcessor()
        let operationGate = BackgroundOperationGate()
        let completion = BackgroundCompletionProbe()
        let session = notificationSession(accountID: account)
        let credential = notificationCredential(accountID: account)
        let processing = Task { @MainActor in
            await processor.process(
                request: request,
                authenticatedSession: { session },
                credentialContext: { credential },
                reconcile: {
                    await operationGate.suspend()
                    return true
                }
            )
        }
        await operationGate.waitUntilSuspended()
        let waiter = Task { @MainActor in
            await processor.waitUntilIdle()
            await completion.finish()
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(!(await completion.isFinished))

        await operationGate.resume()
        #expect(await processing.value == .newData)
        await waiter.value
        #expect(await completion.isFinished)
    }

    @Test("Messages without a stable event or message ID are never suppressed")
    func noStableIDDoesNotPersistDedupe() async throws {
        let account = AccountID("account-a")
        let request = try #require(NexusBackgroundNotificationRequest(
            payload: NexusPushPayloadParser.parse([
                "account_id": account.rawValue,
                "event": "message_created",
                "chat_id": "chat-1",
            ])
        ))
        let processor = NexusBackgroundNotificationProcessor()
        let session = notificationSession(accountID: account)
        let credential = notificationCredential(accountID: account)
        var reconciliationCount = 0

        let first = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { credential },
            reconcile: {
                reconciliationCount += 1
                return true
            }
        )
        let second = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { credential },
            reconcile: {
                reconciliationCount += 1
                return true
            }
        )

        #expect(first == .newData)
        #expect(second == .newData)
        #expect(reconciliationCount == 2)
    }

    @Test("Malformed and irrelevant payloads authorize no background work")
    func malformedAndIrrelevant() {
        let missingOwner = NexusPushPayloadParser.parse([
            "event": "message_created",
            "chat_id": "chat-1",
        ])
        #expect(NexusBackgroundNotificationRequest(
            payload: missingOwner
        ) == nil)

        let unknown = NexusPushPayloadParser.parse([
            "account_id": "account-a",
            "event": "future_unverified_mutation",
            "chat_id": "chat-1",
        ])
        #expect(NexusBackgroundNotificationRequest(payload: unknown) == nil)

        let call = NexusPushPayloadParser.parse([
            "account_id": "account-a",
            "event": "incoming_call",
            "call_id": "call-1",
        ])
        #expect(NexusBackgroundNotificationRequest(payload: call) == nil)

        let oversizedOwner = NexusPushPayloadParser.parse([
            "account_id": String(repeating: "a", count: 257),
            "event": "message",
        ])
        #expect(NexusBackgroundNotificationRequest(
            payload: oversizedOwner
        ) == nil)
    }

    @Test("Credential and attempted reconciliation failures report failed")
    func failures() async throws {
        let account = AccountID("account-a")
        let request = try #require(backgroundRequest(
            accountID: account,
            eventID: "retryable-event"
        ))
        let processor = NexusBackgroundNotificationProcessor()
        let session = notificationSession(accountID: account)
        let credential = notificationCredential(accountID: account)

        let credentialFailure = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { throw BackgroundTestError.unavailable },
            reconcile: { true }
        )
        let reconciliationFailure = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { credential },
            reconcile: { false }
        )
        let retry = await processor.process(
            request: request,
            authenticatedSession: { session },
            credentialContext: { credential },
            reconcile: { true }
        )

        #expect(credentialFailure == .failed)
        #expect(reconciliationFailure == .failed)
        #expect(retry == .newData)
    }

    @Test("An account switch during work cannot claim success or poison B")
    func accountSwitchDuringWork() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let requestA = try #require(backgroundRequest(
            accountID: accountA,
            eventID: "shared-event"
        ))
        let requestB = try #require(backgroundRequest(
            accountID: accountB,
            eventID: "shared-event"
        ))
        let processor = NexusBackgroundNotificationProcessor()
        let sessionA = notificationSession(accountID: accountA, generation: 1)
        let sessionB = notificationSession(accountID: accountB, generation: 2)
        let credentialA = notificationCredential(accountID: accountA)
        let credentialB = notificationCredential(accountID: accountB)
        var authenticated: NexusSessionSynchronizationAttempt? = sessionA
        var credential: NexusBackgroundNotificationCredentialContext? =
            credentialA

        let staleResult = await processor.process(
            request: requestA,
            authenticatedSession: { authenticated },
            credentialContext: { credential },
            reconcile: {
                authenticated = sessionB
                credential = credentialB
                return true
            }
        )
        let currentResult = await processor.process(
            request: requestB,
            authenticatedSession: { authenticated },
            credentialContext: { credential },
            reconcile: { true }
        )

        #expect(staleResult == .noData)
        #expect(currentResult == .newData)
    }

    @Test("An A to B to A session ABA is rejected by generation")
    func sessionABA() async throws {
        let account = AccountID("account-a")
        let request = try #require(backgroundRequest(
            accountID: account,
            eventID: "aba-event"
        ))
        let firstSession = notificationSession(
            accountID: account,
            generation: 10
        )
        let replacementSession = notificationSession(
            accountID: account,
            generation: 12
        )
        let credential = notificationCredential(accountID: account)
        let processor = NexusBackgroundNotificationProcessor()
        var currentSession: NexusSessionSynchronizationAttempt? = firstSession

        let stale = await processor.process(
            request: request,
            authenticatedSession: { currentSession },
            credentialContext: { credential },
            reconcile: {
                // Generations 10 -> 11(B) -> 12(A) may end on the same account
                // and credential strings, but it is no longer the same owner.
                currentSession = replacementSession
                return true
            }
        )
        let current = await processor.process(
            request: request,
            authenticatedSession: { currentSession },
            credentialContext: { credential },
            reconcile: { true }
        )

        #expect(stale == .noData)
        #expect(current == .newData)
    }

    @Test("Deadline returns once and fails before late work completes")
    func deadline() async {
        var invocations = 0
        let result = await NexusBackgroundNotificationDeadline.resolve(
            timeout: .milliseconds(5)
        ) {
            invocations += 1
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                // Deliberately return after cancellation. The timeout has
                // already won and must ignore this late result.
            }
            return .newData
        }
        await Task.yield()

        #expect(result == .failed)
        #expect(invocations == 1)
    }

    private func backgroundRequest(
        accountID: AccountID,
        eventID: String
    ) -> NexusBackgroundNotificationRequest? {
        NexusBackgroundNotificationRequest(
            payload: NexusPushPayloadParser.parse([
                "account_id": accountID.rawValue,
                "event_id": eventID,
                "event": "message_created",
                "chat_id": "chat-1",
                "message_id": "message-1",
            ])
        )
    }

    private func notificationSession(
        accountID: AccountID,
        generation: UInt64 = 1
    ) -> NexusSessionSynchronizationAttempt {
        NexusSessionSynchronizationAttempt(
            channel: .notification,
            generation: generation,
            route: .authenticated(UserProfile(
                userID: UserID(accountID.rawValue),
                email: "push@nexus.test",
                username: "push",
                displayName: "Push",
                avatarURL: nil
            ))
        )
    }

    private func notificationCredential(
        accountID: AccountID,
        generation: String = "refresh-1"
    ) -> NexusBackgroundNotificationCredentialContext {
        NexusBackgroundNotificationCredentialContext(
            accountID: accountID,
            refreshToken: generation
        )
    }
}

private enum BackgroundTestError: Error {
    case unavailable
}

private actor BackgroundOperationGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []

    func suspend() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let observers = observers
            self.observers.removeAll()
            for observer in observers { observer.resume() }
        }
    }

    func waitUntilSuspended() async {
        guard continuation == nil else { return }
        await withCheckedContinuation { continuation in
            observers.append(continuation)
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private actor BackgroundCompletionProbe {
    private(set) var isFinished = false
    func finish() { isFinished = true }
}
