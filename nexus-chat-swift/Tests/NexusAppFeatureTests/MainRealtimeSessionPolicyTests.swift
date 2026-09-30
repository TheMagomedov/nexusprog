import Foundation
import Testing
import NexusCore
import NexusCalls
import NexusDomain
import NexusNetworking
import NexusPersistence
@testable import NexusAppFeature

@Suite("Bundled rollout manifest")
struct BundledRolloutManifestTests {
    @Test("Production manifest is explicit about missing remote kill switch")
    func productionManifestDoesNotClaimRemoteControl() {
        let rollout = NexusNativeRollout.bundledProduction

        #expect(
            rollout.manifest.identifier
                == "ios.production.backend-contract-20260718.v1"
        )
        #expect(
            rollout.manifest.remoteKillSwitch
                == .unavailable(reason: .signedBackendContractNotPublished)
        )
        #expect(!rollout.manifest.remoteKillSwitch.isAvailable)
    }

    @Test("Confirmed bundled surfaces are local routes, diagnostics stay closed")
    func bundledRoutesAreAuditable() {
        let rollout = NexusNativeRollout.bundledProduction

        #expect(rollout.route(for: .nativeAuthV1) == .native)
        #expect(rollout.route(for: .nativeChatListV1) == .native)
        #expect(rollout.route(for: .nativeTextMessagingV1) == .native)
        #expect(rollout.route(for: .nativeMediaV1) == .native)
        #expect(rollout.route(for: .nativeStoriesV1) == .native)
        #expect(rollout.route(for: .nativeCallsV1) == .native)
        #expect(rollout.route(for: .nativeSettingsV1) == .native)
        #expect(rollout.route(for: .diagnosticsOverlay) == .disabled)
    }

    @Test("Ad-hoc manifests fail closed for unspecified features")
    func adHocManifestDefaultsUnknownRoutesClosed() {
        let rollout = NexusNativeRollout(
            nativeAuth: true,
            nativeChatList: true,
            nativeTextMessaging: true,
            nativeCalls: false,
            nativeSettings: true
        )

        #expect(rollout.route(for: .nativeMediaV1) == .disabled)
        #expect(rollout.route(for: .nativeStoriesV1) == .disabled)
        #expect(
            rollout.manifest.remoteKillSwitch
                == .unavailable(reason: .localManifest)
        )
    }
}

@Suite("Native credential startup preparation")
struct NativeCredentialStartupPreparationTests {
    @Test("Repair completes before legacy migration in the same launch")
    func repairPrecedesMigration() async throws {
        let recorder = StartupPreparationRecorder()

        try await NativeCredentialStartupPreparation.run(
            repair: {
                await recorder.record("repair")
            },
            migration: {
                await recorder.record("migration")
            }
        )

        #expect(await recorder.events == ["repair", "migration"])
    }

    @Test("A transient repair fault retries before migration in the same launch")
    func transientRepairFailureRetriesBeforeMigration() async throws {
        let recorder = StartupPreparationRecorder()

        try await NativeCredentialStartupPreparation.run(
            repair: {
                try await recorder.repair(failingFirstAttempts: 1)
            },
            migration: {
                await recorder.record("migration")
            }
        )

        #expect(await recorder.events == ["repair", "repair", "migration"])
    }

    @Test("Two repair faults exhaust the bound and never run migration")
    func repairFailureExhaustionSkipsMigration() async {
        let recorder = StartupPreparationRecorder()

        await #expect(throws: StartupPreparationTestError.unavailable) {
            try await NativeCredentialStartupPreparation.run(
                repair: {
                    try await recorder.repair(failingFirstAttempts: 2)
                },
                migration: {
                    await recorder.record("migration")
                }
            )
        }

        #expect(await recorder.events == ["repair", "repair"])
    }

    @Test("A transient migration fault retries repair then migration")
    func transientMigrationFailureRetriesWholePreparation() async throws {
        let recorder = StartupPreparationRecorder()

        try await NativeCredentialStartupPreparation.run(
            repair: {
                await recorder.record("repair")
            },
            migration: {
                try await recorder.migration(failingFirstAttempts: 1)
            }
        )

        #expect(await recorder.events == [
            "repair", "migration", "repair", "migration",
        ])
    }

    @Test("Two migration faults exhaust the bound after ordered repairs")
    func migrationFailureExhaustionStopsAfterSecondAttempt() async {
        let recorder = StartupPreparationRecorder()

        await #expect(throws: StartupPreparationTestError.unavailable) {
            try await NativeCredentialStartupPreparation.run(
                repair: {
                    await recorder.record("repair")
                },
                migration: {
                    try await recorder.migration(failingFirstAttempts: 2)
                }
            )
        }

        #expect(await recorder.events == [
            "repair", "migration", "repair", "migration",
        ])
    }
}

@Suite("Main realtime session ownership")
struct MainRealtimeSessionPolicyTests {
    @Test("Chat realtime remains enabled when native calls are disabled")
    func chatDoesNotDependOnCalls() {
        let rollout = NexusNativeRollout(
            nativeAuth: true,
            nativeChatList: true,
            nativeTextMessaging: true,
            nativeCalls: false,
            nativeSettings: true
        )

        #expect(MainRealtimeSessionPolicy.isEnabled(for: rollout))
    }

    @Test("Call terminal processing can independently require main realtime")
    func callsCanEnableRealtimeWithoutChatSurfaces() {
        let rollout = NexusNativeRollout(
            nativeAuth: true,
            nativeChatList: false,
            nativeTextMessaging: false,
            nativeCalls: true,
            nativeSettings: false
        )

        #expect(MainRealtimeSessionPolicy.isEnabled(for: rollout))
    }

    @Test("An entirely closed content and call rollout does not open a socket")
    func closedFeaturesDoNotEnableRealtime() {
        let rollout = NexusNativeRollout(
            nativeAuth: true,
            nativeChatList: false,
            nativeTextMessaging: false,
            nativeCalls: false,
            nativeSettings: true
        )

        #expect(!MainRealtimeSessionPolicy.isEnabled(for: rollout))
    }
}

private enum StartupPreparationTestError: Error {
    case unavailable
}

private actor StartupPreparationRecorder {
    private(set) var events: [String] = []
    private var repairAttempts = 0
    private var migrationAttempts = 0

    func record(_ event: String) {
        events.append(event)
    }

    func repair(failingFirstAttempts: Int) throws {
        repairAttempts += 1
        events.append("repair")
        if repairAttempts <= failingFirstAttempts {
            throw StartupPreparationTestError.unavailable
        }
    }

    func migration(failingFirstAttempts: Int) throws {
        migrationAttempts += 1
        events.append("migration")
        if migrationAttempts <= failingFirstAttempts {
            throw StartupPreparationTestError.unavailable
        }
    }
}

@Suite("Outgoing call account-exit admission")
struct NexusOutgoingCallAdmissionPolicyTests {
    @Test("Every account and update boundary fails closed")
    func accountExitAndMandatoryUpdateDenyCalls() {
        #expect(NexusOutgoingCallAdmissionPolicy.isAllowed(
            hasMandatoryUpdate: false,
            isTerminatingSession: false,
            isPrivacyCleanupBlocked: false
        ))
        #expect(!NexusOutgoingCallAdmissionPolicy.isAllowed(
            hasMandatoryUpdate: true,
            isTerminatingSession: false,
            isPrivacyCleanupBlocked: false
        ))
        #expect(!NexusOutgoingCallAdmissionPolicy.isAllowed(
            hasMandatoryUpdate: false,
            isTerminatingSession: true,
            isPrivacyCleanupBlocked: false
        ))
        #expect(!NexusOutgoingCallAdmissionPolicy.isAllowed(
            hasMandatoryUpdate: false,
            isTerminatingSession: false,
            isPrivacyCleanupBlocked: true
        ))
        #expect(!NexusOutgoingCallAdmissionPolicy.isAllowed(
            hasMandatoryUpdate: true,
            isTerminatingSession: true,
            isPrivacyCleanupBlocked: true
        ))
    }
}

@Suite("Mandatory update presentation")
struct MandatoryUpdatePresentationTests {
    @Test("Update UI uses server minimum build without inventing a store link")
    func presentationFailsClosedWithoutAuthoritativeStoreURL() async throws {
        let relay = MandatoryUpdateRelay(
            authoritativeAppStoreURL: URL(
                string: "https://attacker.example/app"
            )
        )
        await relay.latchHTTP426(
            HTTPResponse(
                statusCode: 426,
                headers: [
                    "X-Nexus-Trace-Id": "server.update_123456",
                ],
                body: Data(
                    #"{"detail":{"code":"update_required","min_build":730}}"#
                        .utf8
                )
            )
        )
        let requirement = try #require(relay.requirement)
        let presentation = NexusMandatoryUpdatePresentation(
            requirement: requirement
        )

        #expect(presentation.title == "Требуется обновление")
        #expect(presentation.message.contains("730"))
        #expect(presentation.appStoreURL == nil)
        #expect(!presentation.canOpenAppStore)
    }

    @Test("Only an authoritative HTTPS App Store URL enables the system action")
    func authoritativeAppStoreActionIsAvailable() async throws {
        let expectedURL = try #require(
            URL(string: "https://apps.apple.com/app/id123456")
        )
        let relay = MandatoryUpdateRelay(
            authoritativeAppStoreURL: expectedURL
        )
        await relay.latchWebSocketClose4006()
        let requirement = try #require(relay.requirement)
        let presentation = NexusMandatoryUpdatePresentation(
            requirement: requirement
        )

        #expect(presentation.appStoreURL == expectedURL)
        #expect(presentation.canOpenAppStore)
        #expect(
            presentation.message
                == "Эта версия больше не поддерживается. Установите актуальную версию приложения, чтобы продолжить."
        )
    }
}

@Suite("Main realtime REST reconciliation")
struct MainRealtimeReconciliationPlanTests {
    @Test("sync scopes refresh only their authoritative projections")
    func syncScopePlan() throws {
        let frame = try JSONSerialization.data(withJSONObject: [
            "event": "sync_required",
            "scope": [
                "profile", "sessions", "settings", "unread", "gifs",
                "stickers",
            ],
        ])
        let hint = try #require(MainRealtimeContentHintParser.parse(
            frame: frame,
            sessionID: "account-1"
        ).first)
        let plan = MainRealtimeReconciliationPlan(hint: hint)

        #expect(plan.refreshesChats)
        #expect(!plan.refreshesMessages)
        #expect(!plan.refreshesCommunities)
        #expect(plan.refreshesProfile)
        #expect(plan.refreshesSessions)
        #expect(plan.refreshesSettings)
        #expect(!plan.refreshesStories)
        #expect(plan.refreshesGifs)
        #expect(plan.refreshesStickers)
        #expect(plan.pendingScopeNames == [
            "profile", "sessions", "settings", "unread", "gifs", "stickers",
        ])
        #expect(!plan.invalidatesSession)
    }

    @Test("Pending scope identity survives derived projection refreshes")
    func exactPendingScopeIdentity() throws {
        let frame = try JSONSerialization.data(withJSONObject: [
            "event": "sync_required",
            "scope": ["unread", "future_projection"],
        ])
        let hint = try #require(MainRealtimeContentHintParser.parse(
            frame: frame,
            sessionID: "account-1"
        ).first)
        let hintPlan = MainRealtimeReconciliationPlan(hint: hint)
        #expect(hintPlan.refreshesChats)
        #expect(hintPlan.pendingScopeNames == [
            "unread", "future_projection",
        ])

        let resetPlan = MainRealtimeReconciliationPlan(
            pendingScopeNames: [
                "messages", "replay_reset", "future_projection",
            ]
        )
        #expect(resetPlan.refreshesMessages)
        #expect(!resetPlan.refreshesChats)
        #expect(!resetPlan.refreshesProfile)
        #expect(resetPlan.requiresReplayResetCompletion)
        #expect(resetPlan.pendingScopeNames == [
            "messages", "replay_reset", "future_projection",
        ])
    }

    @Test("canonical user, story, and revocation events stay scoped")
    func canonicalPlans() throws {
        func plan(_ event: String) throws -> MainRealtimeReconciliationPlan {
            let frame = try JSONSerialization.data(withJSONObject: [
                "event": event,
            ])
            let hint = try #require(MainRealtimeContentHintParser.parse(
                frame: frame,
                sessionID: "account-1"
            ).first)
            return MainRealtimeReconciliationPlan(hint: hint)
        }

        let user = try plan("user_updated")
        #expect(user.refreshesChats)
        #expect(user.refreshesCommunities)
        #expect(user.refreshesProfile)
        #expect(user.refreshesStories)
        #expect(!user.refreshesMessages)

        let story = try plan("story_created")
        #expect(story.refreshesStories)
        #expect(!story.refreshesChats)
        #expect(!story.invalidatesSession)

        let revoked = try plan("session_revoked")
        #expect(revoked.invalidatesSession)
        #expect(!revoked.hasRefreshWork)
    }
}

@Suite("Entity-scoped durable realtime planning")
struct MainRealtimeDurablePlanningTests {
    @Test("Message scope keeps exact chat identity through startup planning")
    func exactMessageScopePlanning() throws {
        let first = DurableRealtimeReconciliationScope.messages(
            chatID: ChatID("chat-a")
        )
        let second = DurableRealtimeReconciliationScope.messages(
            chatID: ChatID("chat-b")
        )
        let pending: Set<DurableRealtimeReconciliationScope> = [
            "chats", first, second,
        ]

        let requests = MainRealtimeReconciliationScopePlanner.pendingRequests(
            scopes: pending
        )
        #expect(requests.count == 3)
        #expect(requests.map(\.chatID) == [nil, ChatID("chat-a"), ChatID("chat-b")])

        let requestedForSecond = MainRealtimeReconciliationScopePlanner
            .requestedScopes(
                from: pending,
                names: ["chats", "messages"],
                chatID: ChatID("chat-b")
            )
        #expect(requestedForSecond == ["chats", second])
        #expect(!requestedForSecond.contains(first))
    }

    @Test("Known message is exact while missing chat remains broad")
    func durableMessageClassification() throws {
        let exact = try MainRealtimeDurableCommitPlan(
            event: durableRealtimeEvent([
                "event": "message_created",
                "event_id": "event-a",
                "cursor": 1,
                "chat_id": "chat-a",
            ]),
            accountID: AccountID("account")
        )
        #expect(exact.quarantineEvidence == nil)
        #expect(exact.scopes == [
            "chats",
            .messages(chatID: ChatID("chat-a")),
        ])

        let broad = try MainRealtimeDurableCommitPlan(
            event: durableRealtimeEvent([
                "event": "message_created",
                "event_id": "event-b",
                "cursor": 2,
            ]),
            accountID: AccountID("account")
        )
        #expect(broad.scopes == ["chats", "messages"])
    }

    @Test("Bounded unknown event quarantines without retaining its payload")
    func unknownEventClassification() throws {
        let event = try durableRealtimeEvent([
            "event": "future_projection_changed",
            "event_id": "future-1",
            "cursor": 10,
            "account_id": "account",
            "body": ["private": "must-not-be-persisted"],
        ])

        let plan = try MainRealtimeDurableCommitPlan(
            event: event,
            accountID: AccountID("account")
        )

        #expect(
            plan.scopes
                == MainRealtimeDurableCommitPlan.conservativeUnknownScopes
        )
        #expect(
            plan.quarantineEvidence
                == RealtimeQuarantineEvidence(
                    eventName: "future_projection_changed"
                )
        )
    }

    @Test("Malformed known, account mismatch and unsafe names fail closed")
    func malformedDurableEventsFailClosed() throws {
        let malformedKnown = try durableRealtimeEvent([
            "event": "sync_required",
            "event_id": "known-malformed",
            "cursor": 20,
            "scope": ["messages", 7] as [Any],
        ])
        #expect(throws: RealtimeProtocolError.invalidEvent) {
            try MainRealtimeDurableCommitPlan(
                event: malformedKnown,
                accountID: AccountID("account")
            )
        }

        let wrongAccount = try durableRealtimeEvent([
            "event": "future_event",
            "event_id": "wrong-account",
            "cursor": 21,
            "account_id": "another-account",
        ])
        #expect(throws: RealtimeProtocolError.invalidEvent) {
            try MainRealtimeDurableCommitPlan(
                event: wrongAccount,
                accountID: AccountID("account")
            )
        }

        let oversizedChat = try durableRealtimeEvent([
            "event": "message_created",
            "event_id": "oversized-chat",
            "cursor": 22,
            "chat_id": String(repeating: "x", count: 257),
        ])
        #expect(throws: RealtimeProtocolError.invalidEvent) {
            try MainRealtimeDurableCommitPlan(
                event: oversizedChat,
                accountID: AccountID("account")
            )
        }

        let unsafeUnknown = try durableRealtimeEvent([
            "event": "customer alice@example.com",
            "event_id": "unsafe-name",
            "cursor": 23,
        ])
        #expect(throws: RealtimeProtocolError.invalidEvent) {
            try MainRealtimeDurableCommitPlan(
                event: unsafeUnknown,
                accountID: AccountID("account")
            )
        }
    }
}

@Suite("Startup warning recovery provenance")
struct StartupWarningRecoveryTests {
    @Test("Realtime readiness clears its own degraded-state warning")
    func realtimeReadinessClearsRealtimeWarning() {
        var state = NexusStartupWarningState()
        state.present(
            "realtime recovering",
            source: .mainRealtime
        )

        state.recover(.mainRealtime)

        #expect(state.message == nil)
        #expect(state.source == nil)
    }

    @Test("Realtime readiness cannot clear a genuine migration warning")
    func realtimeReadinessPreservesOtherWarnings() {
        var state = NexusStartupWarningState()
        state.present(
            "credential migration failed",
            source: .credentialMigration
        )

        state.recover(.mainRealtime)

        #expect(state.message == "credential migration failed")
        #expect(state.source == .credentialMigration)
    }

    @Test("A transient realtime warning cannot replace an existing warning")
    func realtimeDegradationDoesNotReplaceExistingWarning() {
        var state = NexusStartupWarningState()
        state.present(
            "privacy cleanup blocked",
            source: .privacyCleanup
        )
        state.present(
            "realtime recovering",
            source: .mainRealtime,
            onlyWhenEmpty: true
        )

        #expect(state.message == "privacy cleanup blocked")
        #expect(state.source == .privacyCleanup)
    }

    @Test("Recovery is exact even when a later warning replaced the source")
    func staleRecoveryCannotClearLaterWarning() {
        var state = NexusStartupWarningState()
        state.present("realtime recovering", source: .mainRealtime)
        state.present("call channel failed", source: .callSession)

        state.recover(.mainRealtime)

        #expect(state.message == "call channel failed")
        #expect(state.source == .callSession)
    }

    @Test("Explicit dismissal clears message and provenance")
    func dismissalClearsState() {
        var state = NexusStartupWarningState()
        state.present("realtime recovering", source: .mainRealtime)

        state.dismiss()

        #expect(state.message == nil)
        #expect(state.source == nil)
    }
}

private func durableRealtimeEvent(
    _ object: [String: Any]
) throws -> RealtimeDurableEvent {
    let data = try JSONSerialization.data(
        withJSONObject: object,
        options: [.sortedKeys]
    )
    return try #require(RealtimeDurableEvent.parse(frame: data).first)
}
