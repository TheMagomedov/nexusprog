import Foundation
import NexusDomain
import NexusNetworking
import NexusSecurity
import Testing
@testable import NexusAppFeature

@Suite("Nexus notification contracts")
struct NexusNotificationsTests {
    @Test("Nested JSON wrappers preserve the exact Flutter aliases")
    func nestedPayload() {
        let payload = NexusPushPayloadParser.parse([
            "event": "message",
            "data": """
            {
              "accountId": "account-1",
              "eventId": "event-1",
              "notificationReason": "replyMention",
              "target": {
                "chatId": "chat-1",
                "replyMessageId": "reply-9",
                "threadRootMessageId": "root-2",
                "replyToMessageId": "parent-7"
              }
            }
            """,
        ])

        #expect(payload.event == "message")
        #expect(payload.accountID == "account-1")
        #expect(payload.eventID == "event-1")
        #expect(payload.notificationReason == "reply_mention")
        #expect(payload.isMessageNotification)
        #expect(payload.chatID == "chat-1")
        #expect(payload.messageID == "reply-9")
        #expect(payload.threadRootMessageID == "root-2")
        #expect(payload.replyToMessageID == "parent-7")
        #expect(payload.stableMessageRouteKey == "chat-1:root-2:reply-9")
    }

    @Test("Malformed and over-nested payloads fail closed")
    func malformedPayloads() {
        let malformed = NexusPushPayloadParser.parse([
            "data": "{not-json",
        ])
        #expect(!malformed.isMessageNotification)
        #expect(malformed.chatID == nil)

        var nested: [AnyHashable: Any] = [
            "chat_id": "too-deep",
            "message_id": "message",
        ]
        for _ in 0..<8 { nested = ["data": nested] }
        let deep = NexusPushPayloadParser.parse(nested)
        #expect(deep.chatID == nil)
        #expect(deep.messageID == nil)
    }

    @Test("Only a system tap can produce a chat route")
    func systemTapAuthority() {
        let payload = NexusPushPayloadParser.parse([
            "event": "message_created",
            "chat_id": "chat",
            "message_id": "message",
            "notification_tap": true,
        ])
        #expect(NexusNotificationRouteParser.route(
            for: payload,
            openedBySystemTap: false
        ) == nil)
        #expect(NexusNotificationRouteParser.route(
            for: payload,
            openedBySystemTap: true
        ) == .chat(NexusChatRoute(
            chatID: "chat",
            messageID: "message"
        )))
    }

    @Test("Call routing requires a verified event name and call_id")
    func callRoute() {
        let incoming = NexusPushPayloadParser.parse([
            "event": "incoming_call", "call_id": "call-1",
        ])
        #expect(NexusNotificationRouteParser.route(
            for: incoming,
            openedBySystemTap: true
        ) == .callHistory(callID: "call-1"))

        let guessed = NexusPushPayloadParser.parse([
            "event": "accepted", "call_id": "call-1",
        ])
        #expect(NexusNotificationRouteParser.route(
            for: guessed,
            openedBySystemTap: true
        ) == nil)
    }

    @Test("Foreground presentation fails closed for a missing or stale owner")
    func foregroundAccountIsolation() {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let missingOwner = NexusPushPayloadParser.parse([
            "event": "message_created",
            "chat_id": "chat-a",
        ])
        let staleOwner = NexusPushPayloadParser.parse([
            "account_id": accountA.rawValue,
            "event": "message_created",
            "chat_id": "chat-a",
        ])

        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: missingOwner,
            authenticatedAccountID: accountA,
            credentialAccountID: accountA,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .none)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: staleOwner,
            authenticatedAccountID: accountB,
            credentialAccountID: accountB,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .none)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: staleOwner,
            authenticatedAccountID: accountA,
            credentialAccountID: accountB,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .none)
    }

    @Test("Only the exact visible message chat becomes badge-only")
    func foregroundExactVisibleChat() {
        let account = AccountID("account-a")
        let chatA = NexusPushPayloadParser.parse([
            "account_id": account.rawValue,
            "event": "message_created",
            "chat_id": "chat-a",
        ])
        let chatB = NexusPushPayloadParser.parse([
            "account_id": account.rawValue,
            "event": "message_created",
            "chat_id": "chat-b",
        ])

        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: chatA,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: "chat-a",
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .badgeOnly)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: chatB,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: "chat-a",
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .alert)
    }

    @Test("Only authoritative mute and settings snapshots suppress alerts")
    func foregroundAuthoritativePreferences() {
        let account = AccountID("account-a")
        let payload = NexusPushPayloadParser.parse([
            "account_id": account.rawValue,
            "event": "message_created",
            "chat_id": "chat-a",
        ])

        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: payload,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .alert)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: payload,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: nil,
            authoritativeChatIsMuted: true,
            authoritativeCategoryIsEnabled: nil
        ) == .badgeOnly)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: payload,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: false
        ) == .badgeOnly)
    }

    @Test("Calls and unknown events keep existing alerts without a verified opt-out")
    func foregroundCallsAndUnknownEvents() {
        let account = AccountID("account-a")
        let call = NexusPushPayloadParser.parse([
            "account_id": account.rawValue,
            "event": "incoming_call",
            "call_id": "call-a",
        ])
        let unknown = NexusPushPayloadParser.parse([
            "account_id": account.rawValue,
            "event": "security_policy_changed",
        ])

        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: call,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .alert)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: call,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: false
        ) == .badgeOnly)
        #expect(NexusForegroundNotificationPolicy.presentation(
            payload: unknown,
            authenticatedAccountID: account,
            credentialAccountID: account,
            visibleChatID: nil,
            authoritativeChatIsMuted: nil,
            authoritativeCategoryIsEnabled: nil
        ) == .alert)
    }

    @Test("Foreground deadline resolves once and ignores a late result")
    @MainActor
    func foregroundDeadline() async {
        var invocations = 0
        let timedOut = await NexusForegroundNotificationDeadline.resolve(
            timeout: .milliseconds(5)
        ) {
            invocations += 1
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                // Return after timeout cancellation to exercise the late path.
            }
            return .alert
        }
        await Task.yield()

        #expect(timedOut == .none)
        #expect(invocations == 1)

        let immediate = await NexusForegroundNotificationDeadline.resolve(
            timeout: .seconds(1)
        ) { .badgeOnly }
        #expect(immediate == .badgeOnly)
    }

    @Test("Foreground reconciliation serializes distinct pushes and coalesces a stable duplicate")
    @MainActor
    func foregroundReconciliationQueue() async throws {
        let accountID = "account-a"
        let requestA = try #require(NexusBackgroundNotificationRequest(
            payload: NexusPushPayloadParser.parse([
                "account_id": accountID,
                "event_id": "event-a",
                "event": "message_created",
                "chat_id": "chat-a",
                "message_id": "message-a",
            ])
        ))
        let requestB = try #require(NexusBackgroundNotificationRequest(
            payload: NexusPushPayloadParser.parse([
                "account_id": accountID,
                "event_id": "event-b",
                "event": "message_created",
                "chat_id": "chat-b",
                "message_id": "message-b",
            ])
        ))
        let queue = NexusForegroundNotificationReconciliationQueue(
            maximumPendingCount: 8
        )
        var reconciled: [String] = []

        func enqueue(_ request: NexusBackgroundNotificationRequest) {
            queue.enqueue(
                stableKey: request.retainsCompletedReplay
                    ? request.replayKey : nil,
                operation: {
                    reconciled.append(request.chatID ?? "broad")
                    await Task.yield()
                },
                overflowOperation: {
                    reconciled.append("overflow")
                }
            )
        }

        enqueue(requestA)
        enqueue(requestB)
        enqueue(requestA)
        await queue.waitUntilIdle()

        #expect(reconciled == ["chat-a", "chat-b"])

        let withoutStableID = try #require(
            NexusBackgroundNotificationRequest(
                payload: NexusPushPayloadParser.parse([
                    "account_id": accountID,
                    "event": "message_created",
                    "chat_id": "chat-without-id",
                ])
            )
        )
        #expect(!withoutStableID.retainsCompletedReplay)
        enqueue(withoutStableID)
        enqueue(withoutStableID)
        await queue.waitUntilIdle()
        #expect(Array(reconciled.suffix(2)) == [
            "chat-without-id", "chat-without-id",
        ])
    }

    @Test("Foreground cancellation barrier joins a non-cooperative operation")
    @MainActor
    func foregroundCancellationBarrier() async {
        let operationGate = NotificationCancellationGate()
        let completion = NotificationCompletionProbe()
        let queue = NexusForegroundNotificationReconciliationQueue()
        queue.enqueue(
            stableKey: "in-flight",
            operation: {
                await operationGate.suspend()
            },
            overflowOperation: {}
        )
        await operationGate.waitUntilSuspended()

        let barrier = queue.beginCancellationBarrier()
        let observer = Task { @MainActor in
            await barrier.value
            await completion.finish()
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(!(await completion.isFinished))

        await operationGate.resume()
        await observer.value
        #expect(await completion.isFinished)
        await queue.waitUntilIdle()
    }

    @Test("Profile and invite links use the legacy allowlist")
    func deepLinks() throws {
        #expect(NexusDeepLinkParser.parse(try #require(URL(
            string: "nexus://user/user-42"
        ))) == .profile(userID: "user-42"))
        #expect(NexusDeepLinkParser.parse(try #require(URL(
            string: "https://app.nexus-corp.ru/profile/user-42"
        ))) == .profile(userID: "user-42"))
        #expect(NexusDeepLinkParser.parse(try #require(URL(
            string: "https://www.nexus-corp.ru/invite/code-1"
        ))) == .invite(code: "code-1"))
        #expect(NexusDeepLinkParser.parse(try #require(URL(
            string: "https://example.com/user/user-42"
        ))) == nil)
        #expect(NexusDeepLinkParser.parse(try #require(URL(
            string: "nexuschat://user/user-42"
        ))) == nil)
    }

    @Test("Duplicate delivery is rejected for five seconds")
    func routeReplayWindow() {
        var guardValue = NexusRouteReplayGuard(window: 5)
        let route = NexusAppRoute.chat(NexusChatRoute(chatID: "chat"))
        let start = Date(timeIntervalSince1970: 100)
        let first = guardValue.claim(route, at: start)
        let duplicate = guardValue.claim(
            route,
            at: start.addingTimeInterval(4.9)
        )
        let afterWindow = guardValue.claim(
            route,
            at: start.addingTimeInterval(5)
        )
        #expect(first)
        #expect(!duplicate)
        #expect(afterWindow)
    }

    @Test("Registration uses the exact FCM endpoint and JSON body")
    func registrationWireContract() async throws {
        let accountID = AccountID("account-a")
        let vault = InMemoryCredentialVault(activeAccountID: accountID)
        let client = RecordingPushHTTPClient()
        let api = LivePushTokenRemoteAPI(client: client, vault: vault)

        try await api.registerAfterReleaseAuthorization(
            token: "fcm-registration-token",
            deviceName: "ios-00112233445566778899aabb",
            accountID: accountID
        )

        let request = try #require(await client.requests.first)
        #expect(request.method == .post)
        #expect(request.path == "/users/me/push-token")
        #expect(request.headers["Content-Type"] == "application/json")
        let body = try #require(request.body)
        let decoded = try JSONSerialization.jsonObject(with: body)
        let object = try #require(decoded as? [String: Any])
        #expect(object["token"] as? String == "fcm-registration-token")
        #expect(
            object["device_name"] as? String
                == "ios-00112233445566778899aabb"
        )
        #expect(object["device_type"] as? String == "ios")
        let capabilities = try #require(object["capabilities"] as? [String])
        #expect(capabilities.isEmpty)
        #expect(!capabilities.contains("e2ee_notification_target_v1"))
    }

    @Test("Production push enrollment remains source-gated closed")
    func productionPushEnrollmentGatesRemainClosed() async {
        #expect(
            NexusApplicationReleasePolicy
                .productionMessagePushEnrollmentEnabled == false
        )
        #expect(
            NexusBackendReleasePolicy
                .productionMessagePushEnrollmentEnabled == false
        )
        #expect(
            NexusBackendReleasePolicy
                .productionVoIPPushEnrollmentEnabled == false
        )

        let accountID = AccountID("release-gated-account")
        let client = RecordingPushHTTPClient()
        let api = LivePushTokenRemoteAPI(
            client: client,
            vault: InMemoryCredentialVault(activeAccountID: accountID)
        )
        await #expect(throws: PushTokenContractError.releaseDisabled) {
            try await api.register(
                token: "must-not-leave-device",
                deviceName: "ios-release-gated",
                accountID: accountID
            )
        }
        #expect(await client.requests.isEmpty)
    }

    @Test("A stale account can never register its token on the new account")
    func registrationAccountIsolation() async {
        let vault = InMemoryCredentialVault(
            activeAccountID: AccountID("account-b")
        )
        let client = RecordingPushHTTPClient()
        let api = LivePushTokenRemoteAPI(client: client, vault: vault)

        await #expect(throws: PushTokenContractError.accountChanged) {
            try await api.registerAfterReleaseAuthorization(
                token: "fcm-registration-token",
                deviceName: "ios-install",
                accountID: AccountID("account-a")
            )
        }
        #expect(await client.requests.isEmpty)
    }

    @Test("Retry remains indefinite and caps at three minutes")
    func retryCap() {
        let policy = PushRegistrationRetryPolicy()
        #expect(policy.delay(afterFailedAttempt: 0) == .seconds(2))
        #expect(policy.delay(afterFailedAttempt: 7) == .seconds(180))
        #expect(policy.delay(afterFailedAttempt: 10_000) == .seconds(180))
    }

    @Test("Privacy cancellation awaits an already-issued push mutation")
    func pushPrivacyCancellationBarrier() async {
        let accountID = AccountID("account-privacy")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )
        let completion = NotificationCompletionProbe()
        await coordinator.updateActiveAccount(accountID)
        await coordinator.updateFCMRegistrationToken("token-privacy")
        await remote.waitForInvocationCount(1)

        let cancellation = Task {
            await coordinator.cancelAndWait(synchronizationSequence: 2)
            await completion.finish()
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(!(await completion.isFinished))

        await remote.resume(at: 0, outcome: .success)
        await cancellation.value
        #expect(await completion.isFinished)
        #expect(!(await coordinator.ownsActiveRegistration(for: accountID)))
    }

    @Test(
        "Suspended unregister A cannot erase account B or its registration retry"
    )
    func staleUnregisterPreservesReplacementAccount() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let remote = ControlledPushTokenRemote()
        let sleeper = ControlledPushRegistrationSleeper()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test",
            sleeper: sleeper
        )

        await coordinator.updateActiveAccount(accountA)
        await coordinator.updateFCMRegistrationToken("token-1")
        await remote.waitForInvocationCount(1)
        #expect(
            await remote.invocation(at: 0)
                == .register(accountID: accountA, token: "token-1")
        )
        await remote.resume(at: 0, outcome: .success)

        let staleUnregister = Task {
            await coordinator.unregister(accountID: accountA)
        }
        await remote.waitForInvocationCount(2)
        #expect(
            await remote.invocation(at: 1)
                == .unregister(accountID: accountA)
        )

        await coordinator.updateActiveAccount(accountB)
        await remote.waitForInvocationCount(3)
        #expect(
            await remote.invocation(at: 2)
                == .register(accountID: accountB, token: "token-1")
        )
        await remote.resume(at: 2, outcome: .failure)
        await sleeper.waitForSleepCount(1)
        #expect(await coordinator.ownsActiveRegistration(for: accountB))

        // The old DELETE completes after B has already become desired.
        await remote.resume(at: 1, outcome: .success)
        await staleUnregister.value
        #expect(await coordinator.ownsActiveRegistration(for: accountB))

        await sleeper.resume(at: 0)
        await remote.waitForInvocationCount(4)
        #expect(
            await remote.invocation(at: 3)
                == .register(accountID: accountB, token: "token-1")
        )
        await remote.resume(at: 3, outcome: .success)

        // A fresh token still targets B, proving stale unregister did not
        // clear the coordinator's desired account.
        await coordinator.updateFCMRegistrationToken("token-2")
        await remote.waitForInvocationCount(5)
        #expect(
            await remote.invocation(at: 4)
                == .register(accountID: accountB, token: "token-2")
        )
        await remote.resume(at: 4, outcome: .success)
        await coordinator.cancel()
    }

    @Test(
        "Stale register A accountChanged cannot nil account B retry handle"
    )
    func staleRegistrationFailurePreservesReplacementHandle() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let remote = ControlledPushTokenRemote()
        let sleeper = ControlledPushRegistrationSleeper()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test",
            sleeper: sleeper
        )

        await coordinator.updateActiveAccount(accountA)
        await coordinator.updateFCMRegistrationToken("token-1")
        await remote.waitForInvocationCount(1)

        await coordinator.updateActiveAccount(accountB)
        await remote.waitForInvocationCount(2)
        #expect(
            await remote.invocation(at: 1)
                == .register(accountID: accountB, token: "token-1")
        )
        await remote.resume(at: 1, outcome: .failure)
        await sleeper.waitForSleepCount(1)
        #expect(await coordinator.ownsActiveRegistration(for: accountB))

        await remote.resume(at: 0, outcome: .accountChanged)
        await Task.yield()
        #expect(await coordinator.ownsActiveRegistration(for: accountB))

        // Replacing the token must cancel the still-owned B retry. Resuming
        // that uncooperative sleep then observes cancellation instead of
        // producing a second stale registration.
        await coordinator.updateFCMRegistrationToken("token-2")
        await remote.waitForInvocationCount(3)
        #expect(
            await remote.invocation(at: 2)
                == .register(accountID: accountB, token: "token-2")
        )
        await sleeper.resume(at: 0)
        await sleeper.waitForResumeCount(1)
        #expect(await sleeper.wasCancelled(at: 0))
        #expect(await remote.invocationCount == 3)

        await remote.resume(at: 2, outcome: .success)
        await coordinator.cancel()
    }

    @Test("Unregister is ordered after an already-issued registration")
    func unregisterWaitsForIssuedRegistration() async {
        let account = AccountID("account-a")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )

        await coordinator.updateActiveAccount(account)
        await coordinator.updateFCMRegistrationToken("token")
        await remote.waitForInvocationCount(1)
        #expect(
            await remote.invocation(at: 0)
                == .register(accountID: account, token: "token")
        )

        let teardown = Task {
            await coordinator.unregister(accountID: account)
        }
        // The controlled transport deliberately ignores Task cancellation.
        // DELETE must not overtake the already-issued POST.
        for _ in 0..<100 { await Task.yield() }
        #expect(await remote.invocationCount == 1)

        await remote.resume(at: 0, outcome: .success)
        await remote.waitForInvocationCount(2)
        #expect(
            await remote.invocation(at: 1)
                == .unregister(accountID: account)
        )
        await remote.resume(at: 1, outcome: .success)
        await teardown.value
        #expect(
            await coordinator.ownsActiveRegistration(for: account) == false
        )
    }

    @Test("Old unregister yields ownership to a replacement same-account session")
    func unregisterDoesNotDeleteReplacementSameAccountSession() async {
        let account = AccountID("account-a")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )

        await coordinator.updateActiveAccount(account)
        await coordinator.updateFCMRegistrationToken("token")
        await remote.waitForInvocationCount(1)

        let teardown = Task {
            await coordinator.unregister(accountID: account)
        }
        var teardownClaimedAccount = false
        for _ in 0..<100 {
            if !(await coordinator.ownsActiveRegistration(for: account)) {
                teardownClaimedAccount = true
                break
            }
            await Task.yield()
        }
        #expect(teardownClaimedAccount)

        // Re-authentication claims a newer generation while the cancelled,
        // deliberately non-cooperative old POST is still settling.
        await coordinator.updateActiveAccount(account)
        for _ in 0..<100 { await Task.yield() }
        // Same-account mutations are serialized even across cancellation.
        #expect(await remote.invocationCount == 1)

        await remote.resume(at: 0, outcome: .success)
        await remote.waitForInvocationCount(2)
        #expect(
            await remote.invocation(at: 1)
                == .register(accountID: account, token: "token")
        )

        await teardown.value
        for _ in 0..<100 { await Task.yield() }
        #expect(await remote.invocationCount == 2)

        await remote.resume(at: 1, outcome: .success)
        await coordinator.cancel()
    }

    @Test("Replacement registration waits behind an issued unregister")
    func replacementRegistrationWaitsForUnregisterBarrier() async {
        let account = AccountID("account-a")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )

        await coordinator.updateActiveAccount(account)
        await coordinator.updateFCMRegistrationToken("token")
        await remote.waitForInvocationCount(1)

        let teardown = Task {
            await coordinator.unregister(accountID: account)
        }
        await remote.resume(at: 0, outcome: .success)
        await remote.waitForInvocationCount(2)
        #expect(
            await remote.invocation(at: 1)
                == .unregister(accountID: account)
        )

        await coordinator.updateActiveAccount(account)
        for _ in 0..<100 { await Task.yield() }
        // The new POST cannot overtake the already-issued DELETE.
        #expect(await remote.invocationCount == 2)

        await remote.resume(at: 1, outcome: .success)
        await remote.waitForInvocationCount(3)
        #expect(
            await remote.invocation(at: 2)
                == .register(accountID: account, token: "token")
        )
        await remote.resume(at: 2, outcome: .success)
        await teardown.value
        await coordinator.cancel()
    }

    @Test("Logout waits every issued same-account registration mutation")
    func logoutWaitsLostRegistrationHandle() async {
        let account = AccountID("account-a")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )

        await coordinator.updateActiveAccount(account)
        await coordinator.updateFCMRegistrationToken("token-1")
        await remote.waitForInvocationCount(1)
        #expect(
            await remote.invocation(at: 0)
                == .register(accountID: account, token: "token-1")
        )

        // Replacing the token cancels the owner task, but the old POST is
        // deliberately non-cooperative and has already crossed the boundary.
        await coordinator.updateFCMRegistrationToken("token-2")
        let teardown = Task {
            await coordinator.unregister(accountID: account)
        }
        for _ in 0..<100 { await Task.yield() }
        #expect(await remote.invocationCount == 1)

        await remote.resume(at: 0, outcome: .success)
        await remote.waitForInvocationCount(2)
        // The stale queued token-2 POST fails its generation check; DELETE is
        // the next and final network mutation for this logged-out account.
        #expect(
            await remote.invocation(at: 1)
                == .unregister(accountID: account)
        )
        await remote.resume(at: 1, outcome: .success)
        await teardown.value
        #expect(await remote.invocationCount == 2)
    }

    @Test("Versioned desired-account updates reject late route A delivery")
    func desiredAccountSequenceRejectsOutOfOrderActorHop() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )

        await coordinator.updateFCMRegistrationToken("token")
        await coordinator.updateActiveAccount(
            accountB,
            synchronizationSequence: 2
        )
        await coordinator.updateActiveAccount(
            accountA,
            synchronizationSequence: 1
        )

        await remote.waitForInvocationCount(1)
        #expect(
            await remote.invocation(at: 0)
                == .register(accountID: accountB, token: "token")
        )
        await remote.resume(at: 0, outcome: .success)
        await coordinator.cancel()
    }

    @Test("Late unregister A cannot cancel an already-running B registration")
    func lateUnregisterCannotCancelReplacementRetry() async throws {
        let accountA = AccountID("account-a")
        let accountB = AccountID("account-b")
        let remote = ControlledPushTokenRemote()
        let coordinator = PushTokenRegistrationCoordinator(
            remote: remote,
            deviceName: "ios-test"
        )

        await coordinator.updateActiveAccount(accountB)
        await coordinator.updateFCMRegistrationToken("token")
        await remote.waitForInvocationCount(1)
        #expect(await coordinator.ownsActiveRegistration(for: accountB))

        await coordinator.unregister(accountID: accountA)

        #expect(await coordinator.ownsActiveRegistration(for: accountB))
        #expect(await remote.invocationCount == 1)
        await remote.resume(at: 0, outcome: .success)
        await coordinator.cancel()
    }

    @Test("Teardown sequence rejects an older queued desired-account update")
    func teardownSequenceRejectsQueuedStaleAccount() async {
        let accountA = AccountID("account-a")

        do {
            let remote = ControlledPushTokenRemote()
            let coordinator = PushTokenRegistrationCoordinator(
                remote: remote,
                deviceName: "ios-test"
            )
            await coordinator.updateFCMRegistrationToken("token")

            // Logout can legitimately reach the actor while no account has
            // been applied yet. It must still consume sequence 2.
            await coordinator.unregister(
                accountID: accountA,
                synchronizationSequence: 2
            )
            await coordinator.updateActiveAccount(
                accountA,
                synchronizationSequence: 1
            )

            #expect(await remote.invocationCount == 0)
            #expect(
                await coordinator.ownsActiveRegistration(for: accountA)
                    == false
            )
        }

        do {
            let remote = ControlledPushTokenRemote()
            let coordinator = PushTokenRegistrationCoordinator(
                remote: remote,
                deviceName: "ios-test"
            )
            await coordinator.updateFCMRegistrationToken("token")

            await coordinator.cancel(synchronizationSequence: 2)
            await coordinator.updateActiveAccount(
                accountA,
                synchronizationSequence: 1
            )

            #expect(await remote.invocationCount == 0)
            #expect(
                await coordinator.ownsActiveRegistration(for: accountA)
                    == false
            )
        }

        do {
            let remote = ControlledPushTokenRemote()
            let coordinator = PushTokenRegistrationCoordinator(
                remote: remote,
                deviceName: "ios-test"
            )
            await coordinator.updateFCMRegistrationToken("token")

            await coordinator.preserveActiveAccount(
                synchronizationSequence: 2
            )
            await coordinator.updateActiveAccount(
                accountA,
                synchronizationSequence: 1
            )

            #expect(await remote.invocationCount == 0)
            #expect(
                await coordinator.ownsActiveRegistration(for: accountA)
                    == false
            )
        }
    }

    @MainActor
    @Test("Legacy install id is reused without exposing a device name")
    func installIdentity() throws {
        let suite = "NexusPushIdentityTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(
            "00112233445566778899aabb",
            forKey: NexusPushInstallIdentity.legacyInstallIDKey
        )
        #expect(
            NexusPushInstallIdentity.deviceName(defaults: defaults)
                == "ios-00112233445566778899aabb"
        )
    }
}

private actor NotificationCancellationGate {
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

private actor NotificationCompletionProbe {
    private(set) var isFinished = false
    func finish() { isFinished = true }
}

private actor RecordingPushHTTPClient: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        return HTTPResponse(statusCode: 204, headers: [:], body: Data())
    }
}

private enum ControlledPushInvocation: Equatable, Sendable {
    case register(accountID: AccountID, token: String)
    case unregister(accountID: AccountID)
}

private enum ControlledPushOutcome: Sendable {
    case success
    case accountChanged
    case failure
}

private enum ControlledPushFailure: Error {
    case unavailable
}

private actor ControlledPushTokenRemote: PushTokenRemoteAPI {
    private(set) var invocations: [ControlledPushInvocation] = []
    private var continuations:
        [Int: CheckedContinuation<Void, any Error>] = [:]
    private var invocationWaiters:
        [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    var invocationCount: Int { invocations.count }

    func register(
        token: String,
        deviceName _: String,
        accountID: AccountID
    ) async throws {
        try await perform(.register(accountID: accountID, token: token))
    }

    func unregister(accountID: AccountID) async throws {
        try await perform(.unregister(accountID: accountID))
    }

    func invocation(at index: Int) -> ControlledPushInvocation? {
        guard invocations.indices.contains(index) else { return nil }
        return invocations[index]
    }

    func waitForInvocationCount(_ count: Int) async {
        if invocations.count >= count { return }
        await withCheckedContinuation { continuation in
            invocationWaiters.append((count, continuation))
        }
    }

    func resume(at index: Int, outcome: ControlledPushOutcome) {
        guard let continuation = continuations.removeValue(forKey: index)
        else { return }
        switch outcome {
        case .success:
            continuation.resume()
        case .accountChanged:
            continuation.resume(
                throwing: PushTokenContractError.accountChanged
            )
        case .failure:
            continuation.resume(throwing: ControlledPushFailure.unavailable)
        }
    }

    private func perform(
        _ invocation: ControlledPushInvocation
    ) async throws {
        let index = invocations.count
        invocations.append(invocation)
        let ready = invocationWaiters.filter { invocations.count >= $0.count }
        invocationWaiters.removeAll { invocations.count >= $0.count }
        for waiter in ready { waiter.continuation.resume() }
        try await withCheckedThrowingContinuation { continuation in
            continuations[index] = continuation
        }
    }
}

private actor ControlledPushRegistrationSleeper:
    PushRegistrationSleeping
{
    private struct Sleep {
        let continuation: CheckedContinuation<Void, Never>
        var wasCancelled = false
        var didResume = false
    }

    private var sleeps: [Sleep] = []
    private var sleepWaiters:
        [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var resumeWaiters:
        [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func sleep(for _: Duration) async throws {
        let index = sleeps.count
        await withCheckedContinuation { continuation in
            sleeps.append(Sleep(continuation: continuation))
            let ready = sleepWaiters.filter { sleeps.count >= $0.count }
            sleepWaiters.removeAll { sleeps.count >= $0.count }
            for waiter in ready { waiter.continuation.resume() }
        }
        sleeps[index].wasCancelled = Task.isCancelled
        sleeps[index].didResume = true
        let ready = resumeWaiters.filter {
            sleeps.filter(\.didResume).count >= $0.count
        }
        resumeWaiters.removeAll {
            sleeps.filter(\.didResume).count >= $0.count
        }
        for waiter in ready { waiter.continuation.resume() }
        try Task.checkCancellation()
    }

    func waitForSleepCount(_ count: Int) async {
        if sleeps.count >= count { return }
        await withCheckedContinuation { continuation in
            sleepWaiters.append((count, continuation))
        }
    }

    func resume(at index: Int) {
        guard sleeps.indices.contains(index), !sleeps[index].didResume else {
            return
        }
        sleeps[index].continuation.resume()
    }

    func waitForResumeCount(_ count: Int) async {
        if sleeps.filter(\.didResume).count >= count { return }
        await withCheckedContinuation { continuation in
            resumeWaiters.append((count, continuation))
        }
    }

    func wasCancelled(at index: Int) -> Bool {
        sleeps.indices.contains(index) && sleeps[index].wasCancelled
    }
}
