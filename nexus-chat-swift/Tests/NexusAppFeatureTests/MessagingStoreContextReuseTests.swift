import Foundation
import NexusCalls
import NexusChatList
import NexusDomain
import NexusMessaging
import NexusPersistence
import Observation
import Testing
@testable import NexusAppFeature

@Suite("Messaging store context reuse", .serialized)
@MainActor
struct MessagingStoreContextReuseTests {
    @Test("kind and role changes replace an already-open conversation store")
    func mutableChatPolicyIsPartOfTheReuseIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-context-reuse-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        let userID = UserID("context-user")
        let accountID = AccountID(userID.rawValue)
        let chatID = ChatID("mutable-chat")

        let personal = ChatSummary(
            accountID: accountID,
            chatID: chatID,
            kind: .personal,
            title: "Peer",
            role: .member,
            version: 1
        )
        let eligible = coordinator.messagingStore(for: userID, chat: personal)
        #expect(eligible.sendPolicy == .allowed)
        #expect(eligible.specialMedia?.isPlainSpecialMediaAllowed == true)
        #expect(
            coordinator.messagingStore(for: userID, chat: personal)
                === eligible
        )

        var secret = personal
        secret.kind = .secret
        secret.version = 2
        let protected = coordinator.messagingStore(for: userID, chat: secret)
        #expect(protected !== eligible)
        #expect(protected.sendPolicy == .secretRequiresE2EE)
        #expect(protected.specialMedia?.isPlainSpecialMediaAllowed == false)
        #expect(eligible.isRevoked)
        #expect(eligible.specialMedia?.isRevoked == true)

        // A navigation destination can retain `eligible` after the coordinator
        // has installed `protected`. The stale reference must remain inert.
        eligible.draft = "must never enqueue"
        #expect(!eligible.canSend)
        eligible.send()
        eligible.retryOutbox()
        eligible.start()
        #expect(eligible.messages.isEmpty)
        #expect(eligible.phase == .idle)

        var readOnlyChannel = secret
        readOnlyChannel.kind = .channel
        readOnlyChannel.role = .subscriber
        readOnlyChannel.version = 3
        let readOnly = coordinator.messagingStore(
            for: userID,
            chat: readOnlyChannel
        )
        #expect(readOnly !== protected)
        #expect(readOnly.sendPolicy == .channelRoleRequired)
        #expect(readOnly.specialMedia?.isPlainSpecialMediaAllowed == false)
        #expect(protected.isRevoked)

        let adminChannel = ChatSummary(
            accountID: accountID,
            chatID: ChatID("mutable-channel"),
            kind: .channel,
            title: "Channel",
            role: .admin,
            version: 1
        )
        let admin = coordinator.messagingStore(
            for: userID,
            chat: adminChannel
        )
        #expect(admin.sendPolicy == .allowed)
        var subscriberChannel = adminChannel
        subscriberChannel.role = .subscriber
        subscriberChannel.version = 2
        let subscriber = coordinator.messagingStore(
            for: userID,
            chat: subscriberChannel
        )
        #expect(subscriber !== admin)
        #expect(subscriber.sendPolicy == .channelRoleRequired)
        #expect(admin.isRevoked)
        admin.draft = "must never publish"
        admin.send()
        admin.retryOutbox()
        #expect(admin.messages.isEmpty)
        #expect(!admin.canSend)
    }

    @Test("open route follows newer restrictive kind and role generations")
    func selectedRouteRefreshesAuthorizationGeneration() throws {
        let accountID = AccountID("route-user")
        let personal = ChatSummary(
            accountID: accountID,
            chatID: ChatID("route-chat"),
            kind: .personal,
            title: "Peer",
            role: .member,
            version: 1
        )
        let routeID = UUID()
        let transitionID = ChatNavigationTransitionID(chat: personal)
        let route = SelectedChatRoute(
            id: routeID,
            chat: personal,
            messageID: "message-1",
            threadRootMessageID: "thread-1",
            navigationTransitionID: transitionID
        )

        var secret = personal
        secret.kind = .secret
        secret.version = 2
        let protected = try #require(
            SelectedChatRouteRefreshPolicy.refreshed(route, from: [secret])
        )
        #expect(protected.chat == secret)
        #expect(protected.id != routeID)
        #expect(protected.messageID == route.messageID)
        #expect(protected.threadRootMessageID == route.threadRootMessageID)
        #expect(protected.navigationTransitionID == transitionID)
    }

    @Test("route policy blocks stale role escalation and applies demotion")
    func selectedRouteFailsClosedAcrossChannelRoleChanges() throws {
        let accountID = AccountID("route-channel-user")
        let admin = ChatSummary(
            accountID: accountID,
            chatID: ChatID("route-channel"),
            kind: .channel,
            title: "Channel",
            role: .admin,
            version: 5
        )
        let route = SelectedChatRoute(chat: admin)

        var subscriber = admin
        subscriber.role = .subscriber
        subscriber.version = 6
        let demoted = try #require(
            SelectedChatRouteRefreshPolicy.refreshed(
                route,
                from: [subscriber]
            )
        )
        #expect(demoted.chat.role == .subscriber)
        #expect(demoted.id != route.id)

        var staleAdmin = subscriber
        staleAdmin.role = .admin
        staleAdmin.version = 5
        let stillDemoted = try #require(
            SelectedChatRouteRefreshPolicy.refreshed(
                demoted,
                from: [staleAdmin]
            )
        )
        #expect(stillDemoted.chat.role == .subscriber)
        #expect(stillDemoted.id == demoted.id)
    }

    @Test("authoritative chat absence dismisses and revokes its store")
    func authoritativeAbsenceFailsClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-context-absence-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        let userID = UserID("absence-user")
        let chat = ChatSummary(
            accountID: AccountID(userID.rawValue),
            chatID: ChatID("removed-chat"),
            kind: .personal,
            title: "Removed",
            version: 1
        )
        let route = SelectedChatRoute(chat: chat)
        #expect(
            SelectedChatRouteRefreshPolicy.refreshed(
                route,
                from: [],
                absenceIsAuthoritative: false
            )?.id == route.id
        )
        #expect(
            SelectedChatRouteRefreshPolicy.refreshed(
                route,
                from: [],
                absenceIsAuthoritative: true
            ) == nil
        )

        let retained = coordinator.messagingStore(for: userID, chat: chat)
        coordinator.revokeMessagingStore(
            for: userID,
            chatID: chat.chatID
        )
        #expect(retained.isRevoked)
        let replacement = coordinator.messagingStore(for: userID, chat: chat)
        #expect(replacement !== retained)
        #expect(!replacement.isRevoked)
    }

    @Test("decoder unknown chat kind cannot create a send-capable store")
    func decodedUnknownKindFailsClosed() throws {
        let accountID = AccountID("unknown-kind-user")
        let chat = try #require(
            ChatListWireDecoder().decode(
                Data(#"[{"id":"future-chat","title":"Future"}]"#.utf8),
                accountID: accountID
            ).first
        )
        #expect(chat.kind == .unknown)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-unknown-kind-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        let store = coordinator.messagingStore(
            for: UserID(accountID.rawValue),
            chat: chat
        )
        #expect(store.sendPolicy == .unverifiedChatKind)
        #expect(!store.canSend)
        #expect(store.specialMedia?.isPlainSpecialMediaAllowed == false)
        store.draft = "must not enqueue"
        store.send()
        store.retryOutbox()
        #expect(store.messages.isEmpty)
    }

    @Test("future group membership roles cannot authorize sending")
    func decodedUnknownGroupRoleFailsClosed() throws {
        let accountID = AccountID("unknown-group-role-user")
        let chat = try #require(
            ChatListWireDecoder().decode(
                Data(
                    #"[{"id":"future-group","title":"Future","type":"group","role":"banned"}]"#
                        .utf8
                ),
                accountID: accountID
            ).first
        )
        #expect(chat.kind == .group)
        #expect(chat.role == .unknown)

        let context = MessagingContext(
            accountID: accountID,
            chatID: chat.chatID,
            currentUserID: UserID(accountID.rawValue),
            chatKind: chat.kind,
            role: chat.role
        )
        #expect(context.sendPolicy == .groupMembershipRequired)
        #expect(!context.sendPolicy.allowsPlaintext)
        #expect(!context.sendPolicy.hasVerifiedConversationContext)
    }

    @Test("inactive conversation stores use a bounded LRU cache")
    func inactiveConversationStoresAreEvicted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-messaging-lru-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        let userID = UserID("lru-user")
        let accountID = AccountID(userID.rawValue)
        let chats = (0..<14).map { index in
            ChatSummary(
                accountID: accountID,
                chatID: ChatID("lru-chat-\(index)"),
                kind: .personal,
                title: "Chat \(index)",
                version: 1
            )
        }
        let stores = chats.map {
            coordinator.messagingStore(for: userID, chat: $0)
        }

        let firstAgain = coordinator.messagingStore(
            for: userID,
            chat: chats[0]
        )
        let newestAgain = coordinator.messagingStore(
            for: userID,
            chat: chats[13]
        )
        #expect(firstAgain !== stores[0])
        #expect(newestAgain === stores[13])
    }

    @Test("LRU touches do not invalidate an observing conversation view")
    func cacheHitDoesNotPublishPresentationState() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-messaging-observation-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        let userID = UserID("observation-user")
        let chat = ChatSummary(
            accountID: AccountID(userID.rawValue),
            chatID: ChatID("observation-chat"),
            kind: .personal,
            title: "Observed",
            version: 1
        )
        let expected = coordinator.messagingStore(for: userID, chat: chat)
        let invalidation = ObservationInvalidationRecorder()

        withObservationTracking {
            #expect(
                coordinator.messagingStore(for: userID, chat: chat)
                    === expected
            )
        } onChange: {
            invalidation.record()
        }
        _ = coordinator.messagingStore(for: userID, chat: chat)

        #expect(!invalidation.didInvalidate)
    }

    #if DEBUG
    @Test("logout synchronously gates UI and revokes retained stores")
    func logoutRevokesBeforeAsyncCleanup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-logout-revoke-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        coordinator.activateDevelopmentPreview()
        let userID = UserID("nexus-preview-user")
        let chat = ChatSummary(
            accountID: AccountID(userID.rawValue),
            chatID: ChatID("logout-chat"),
            kind: .personal,
            title: "Logout",
            version: 1
        )
        let retained = coordinator.messagingStore(for: userID, chat: chat)

        coordinator.logout()

        #expect(coordinator.isTerminatingSession)
        try await expectAllOutgoingCallEntrypointsDenied(coordinator)
        #expect(retained.isRevoked)
        retained.draft = "must not enqueue during logout"
        retained.send()
        retained.retryOutbox()
        #expect(retained.messages.isEmpty)
    }

    @Test(
        "logout purges durable account state before releasing same-ID writes"
    )
    func logoutCleanupIsAwaitedAndReusable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-logout-cleanup-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        coordinator.activateDevelopmentPreview()
        let userID = UserID("nexus-preview-user")
        let accountID = AccountID(userID.rawValue)
        let chatID = ChatID("logout-durable-chat")
        try await coordinator.database.saveDraft(
            "durable before logout",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await coordinator.database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("logout-event"),
            cursor: 9,
            pendingReconciliationScopes: ["messages"]
        ))
        let appLockKey = "nexus.app-lock.enabled.\(userID.rawValue)"
        UserDefaults.standard.set(true, forKey: appLockKey)
        defer { UserDefaults.standard.removeObject(forKey: appLockKey) }

        coordinator.logout()
        #expect(coordinator.isTerminatingSession)
        await coordinator.waitUntilSessionTerminationCompletes()

        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == nil)
        #expect(try await coordinator.database.realtimeCheckpoint(
            accountID: accountID
        ) == RealtimeCheckpoint(appliedCursor: nil))
        #expect(UserDefaults.standard.object(forKey: appLockKey) == nil)

        // Reuse is enabled only after the old session barrier and credential
        // transition complete; a future authenticated generation may persist.
        try await coordinator.database.saveDraft(
            "fresh generation",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == "fresh generation")
    }

    @Test("definitive session invalidation uses the durable logout boundary")
    func invalidatedSessionPurgesAccountState() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-session-invalidation-cleanup-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        coordinator.activateDevelopmentPreview()
        let accountID = AccountID("nexus-preview-user")
        let chatID = ChatID("invalidated-chat")
        try await coordinator.database.saveDraft(
            "must be purged",
            accountID: accountID,
            chatID: chatID
        )
        _ = try await coordinator.database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("invalidated-event"),
            cursor: 4,
            pendingReconciliationScopes: ["messages"]
        )

        await coordinator.finishSessionInvalidation(accountID: accountID)

        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == nil)
        #expect(try await coordinator.database.realtimeCheckpoint(
            accountID: accountID
        ) == RealtimeCheckpoint(appliedCursor: nil))
        #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
            == nil)
        try await coordinator.database.saveDraft(
            "future re-auth",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == "future re-auth")
    }

    @Test("logout abort clears its marker if quarantine cannot start")
    func logoutQuarantineFailureIsAReversibleAbort() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-logout-quarantine-failure-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        coordinator.activateDevelopmentPreview()
        coordinator.setAccountLogoutCleanupTestFaults([.quarantineInstall])
        let accountID = AccountID("nexus-preview-user")
        let chatID = ChatID("quarantine-abort")
        try await coordinator.database.saveDraft(
            "preserved",
            accountID: accountID,
            chatID: chatID
        )

        coordinator.logout()
        await coordinator.waitUntilSessionTerminationCompletes()

        #expect(!coordinator.isPrivacyCleanupBlocked)
        #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
            == nil)
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == "preserved")
        try await coordinator.database.saveDraft(
            "still writable",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == "still writable")
    }

    @Test("post-database purge failure retains marker and write quarantine")
    func logoutPartialPurgeFailsClosed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-logout-partial-purge-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        coordinator.activateDevelopmentPreview()
        coordinator.setAccountLogoutCleanupTestFaults([.afterDatabasePurge])
        let accountID = AccountID("nexus-preview-user")
        let chatID = ChatID("partial-purge")
        try await coordinator.database.saveDraft(
            "old generation",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await coordinator.database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("partial-purge-event"),
            cursor: 12,
            pendingReconciliationScopes: ["messages"]
        ))

        coordinator.logout()
        await coordinator.waitUntilSessionTerminationCompletes()

        #expect(coordinator.isPrivacyCleanupBlocked)
        #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
            != nil)
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == nil)
        #expect(try await coordinator.database.realtimeCheckpoint(
            accountID: accountID
        ) == RealtimeCheckpoint(appliedCursor: nil))
        try await coordinator.database.saveDraft(
            "late resurrection",
            accountID: accountID,
            chatID: chatID
        )
        #expect(!(try await coordinator.database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID("late-partial-purge-event"),
            cursor: 13,
            pendingReconciliationScopes: ["messages"]
        )))
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == nil)
        try await expectBlockedAccountSessionCannotRestart(coordinator)
    }

    @Test("failed or cancelled credential transition stays fail closed")
    func logoutCredentialAmbiguityRetainsIntentAndQuarantine() async throws {
        for fault in [
            AccountLogoutCleanupTestFault.credentialFailed,
            .credentialCancelled,
        ] {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "nexus-logout-credential-\(UUID().uuidString)",
                    isDirectory: true
                )
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true
            )
            defer { try? FileManager.default.removeItem(at: root) }
            let coordinator = try NexusAppComposition.production(
                databaseURL: root.appendingPathComponent("nexus.sqlite"),
                accountDeletionEndpoints: nil,
                rollout: .bundledProduction
            )
            coordinator.activateDevelopmentPreview()
            coordinator.setAccountLogoutCleanupTestFaults([fault])
            let accountID = AccountID("nexus-preview-user")
            let chatID = ChatID("credential-ambiguity")
            try await coordinator.database.saveDraft(
                "old generation",
                accountID: accountID,
                chatID: chatID
            )

            coordinator.logout()
            await coordinator.waitUntilSessionTerminationCompletes()

            #expect(coordinator.isPrivacyCleanupBlocked)
            #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
                != nil)
            try await coordinator.database.saveDraft(
                "late resurrection",
                accountID: accountID,
                chatID: chatID
            )
            #expect(try await coordinator.database.draft(
                accountID: accountID,
                chatID: chatID
            ) == nil)
            try await expectBlockedAccountSessionCannotRestart(coordinator)
        }
    }

    @Test("journal clear failure never releases same-ID writes")
    func logoutJournalFinalizationFailureStaysFailClosed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-logout-journal-clear-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        coordinator.activateDevelopmentPreview()
        coordinator.setAccountLogoutCleanupTestFaults([.journalClear])
        let accountID = AccountID("nexus-preview-user")
        let chatID = ChatID("journal-clear")
        try await coordinator.database.saveDraft(
            "old generation",
            accountID: accountID,
            chatID: chatID
        )

        coordinator.logout()
        await coordinator.waitUntilSessionTerminationCompletes()

        #expect(coordinator.isPrivacyCleanupBlocked)
        #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
            != nil)
        try await coordinator.database.saveDraft(
            "late resurrection",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await coordinator.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == nil)
        try await expectBlockedAccountSessionCannotRestart(coordinator)
    }

    @Test("relaunch replays a retained partial logout transaction")
    func retainedLogoutMarkerReplaysAcrossCoordinatorRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-logout-relaunch-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appendingPathComponent("nexus.sqlite")
        let accountID = AccountID("relaunch-user")
        let chatID = ChatID("relaunch-chat")
        try AccountLogoutCleanupJournal(root: root).record(
            try AccountLogoutCleanupMarker(
                userID: accountID.rawValue,
                requestedAt: Date()
            )
        )

        do {
            let interrupted = try NexusAppComposition.production(
                databaseURL: databaseURL,
                accountDeletionEndpoints: nil,
                rollout: .bundledProduction
            )
            try await interrupted.database.saveDraft(
                "old generation",
                accountID: accountID,
                chatID: chatID
            )
            interrupted.setAccountLogoutCleanupTestFaults([
                .afterDatabasePurge,
            ])
            interrupted.start()
            await interrupted.waitUntilStartupCompletesForTesting()

            #expect(interrupted.isPrivacyCleanupBlocked)
            #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
                != nil)
            try await interrupted.database.saveDraft(
                "blocked after interrupted replay",
                accountID: accountID,
                chatID: chatID
            )
            #expect(try await interrupted.database.draft(
                accountID: accountID,
                chatID: chatID
            ) == nil)
            try await expectBlockedAccountSessionCannotRestart(interrupted)
            interrupted.retryPrivacyCleanup()
            // Retry must not create a pre-replay ingress window while legacy
            // credential migration or journal IO is suspended.
            #expect(interrupted.isPrivacyCleanupBlocked)
            interrupted.cancel()
        }

        let relaunched = try NexusAppComposition.production(
            databaseURL: databaseURL,
            accountDeletionEndpoints: nil,
            rollout: .bundledProduction
        )
        relaunched.start()
        await relaunched.waitUntilStartupCompletesForTesting()

        #expect(!relaunched.isPrivacyCleanupBlocked)
        #expect(relaunched.isPrepared)
        #expect(try AccountLogoutCleanupJournal(root: root).pendingMarker()
            == nil)
        try await relaunched.database.saveDraft(
            "new authenticated generation",
            accountID: accountID,
            chatID: chatID
        )
        #expect(try await relaunched.database.draft(
            accountID: accountID,
            chatID: chatID
        ) == "new authenticated generation")
    }

    private func expectBlockedAccountSessionCannotRestart(
        _ coordinator: NexusAppCoordinator
    ) async throws {
        #expect(coordinator.isPrivacyCleanupBlocked)
        let before = coordinator
            .accountExitSynchronizationSnapshotForTesting()
        #expect(before.teardownCount == 1)
        #expect(await coordinator.pushActiveAccountForTesting() == nil)
        try await expectAllOutgoingCallEntrypointsDenied(coordinator)

        // Exercise every public route-driven entry after termination has
        // completed. None may consume a generation or reopen push/socket/call
        // ownership while the privacy transaction remains blocked.
        await coordinator.synchronizeNotificationSession()
        await coordinator.synchronizeRealtimeSession()
        await coordinator.synchronizeCallSession()
        for _ in 0..<10 { await Task.yield() }

        #expect(
            coordinator.accountExitSynchronizationSnapshotForTesting()
                == before
        )
        #expect(await coordinator.pushActiveAccountForTesting() == nil)
    }

    private func expectAllOutgoingCallEntrypointsDenied(
        _ coordinator: NexusAppCoordinator
    ) async throws {
        let userID = UserID("nexus-preview-user")
        let chat = ChatSummary(
            accountID: AccountID(userID.rawValue),
            chatID: ChatID("blocked-call-chat"),
            kind: .personal,
            title: "Blocked peer"
        )
        let record = CallHistoryRecord(
            callID: try CallID("blocked-call"),
            peerID: try CallUserID("blocked-peer"),
            peerName: "Blocked peer",
            peerAvatarURL: nil,
            direction: .outgoing,
            media: .audio,
            status: "completed",
            startedAt: nil,
            durationSeconds: nil
        )

        await expectOutgoingCallUnavailable {
            try await coordinator.startCall(
                in: chat,
                currentUserID: userID,
                video: false
            )
        }
        await expectOutgoingCallUnavailable {
            try await coordinator.startCall(
                withPeerID: "blocked-peer",
                video: false
            )
        }
        await expectOutgoingCallUnavailable {
            try await coordinator.repeatCall(record, video: false)
        }
        #expect(
            coordinator.outgoingCallSideEffectAttemptCountForTesting() == 0
        )
    }

    private func expectOutgoingCallUnavailable(
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Blocked outgoing call unexpectedly reached admission")
        } catch {
            #expect(error as? NexusOutgoingCallError == .unavailable)
        }
    }
    #endif
}

private final class ObservationInvalidationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var didInvalidate: Bool {
        lock.withLock { value }
    }

    func record() {
        lock.withLock { value = true }
    }
}
