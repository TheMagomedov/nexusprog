import Foundation
import NexusCore
import NexusDomain
import NexusPersistence
import Testing
@testable import NexusAppFeature

@Suite("App navigation restoration")
struct AppNavigationRestorationTests {
    @Test("Old Status and Contacts locations migrate to Chats where stories now live")
    func legacyStatusMovesToChats() throws {
        let accountID = AccountID("migration-account")
        let current = try #require(makeRecord(accountID: accountID, tab: .feed, now: now))
        for oldTab in ["status", "contacts"] {
            var payload = try #require(JSONSerialization.jsonObject(with: current.payload) as? [String: Any])
            payload["last_tab"] = oldTab
            let legacy = DurableAppNavigationRestorationRecord(
                accountID: accountID, schemaVersion: current.schemaVersion,
                savedAtMilliseconds: current.savedAtMilliseconds,
                payload: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
            )
            let restored = AppNavigationRestorationCodec.decode(legacy, expectedAccountID: accountID, now: now)
            #expect(restored?.draft.lastTab == .chats)
        }
    }

    private let now = Date(timeIntervalSince1970: 1_786_377_600)

    @Test("Canonical v1 round-trips only the allowlisted content fields")
    func canonicalRoundTripAndFieldAllowlist() throws {
        let accountID = AccountID("account-a")
        let draft = AppNavigationRestorationDraft(
            lastTab: .chats,
            chatID: "chat-42",
            anchor: AppNavigationRestorationAnchor(
                kind: .serverMessageID,
                value: "message-73"
            )
        )
        let timestamp = try #require(
            AppNavigationRestorationCodec.timestampMilliseconds(for: now)
        )
        let record = try #require(AppNavigationRestorationCodec.makeRecord(
            accountID: accountID,
            draft: draft,
            savedAtMilliseconds: timestamp
        ))

        #expect(AppNavigationRestorationCodec.decode(
            record,
            expectedAccountID: accountID,
            now: now
        ) == AppNavigationRestorationSnapshot(
            draft: draft,
            savedAtMilliseconds: timestamp
        ))
        let root = try #require(
            JSONSerialization.jsonObject(with: record.payload)
                as? [String: Any]
        )
        #expect(Set(root.keys) == [
            "anchor", "chat_id", "last_tab", "saved_at_ms", "version",
        ])
        let anchor = try #require(root["anchor"] as? [String: Any])
        #expect(Set(anchor.keys) == ["kind", "value"])
        let serialized = String(decoding: record.payload, as: UTF8.self)
        for forbidden in [
            "draft", "message_text", "search", "modal", "sheet", "admin",
        ] {
            #expect(!serialized.contains(forbidden))
        }
    }

    @Test("Feature diagnostics redact every account, route and generation ID")
    @MainActor
    func featureReflectionIsMetadataOnly() throws {
        let accountMarker = "private-navigation-account"
        let chatMarker = "private-navigation-chat"
        let messageMarker = "private-navigation-message"
        let accountID = AccountID(accountMarker)
        let anchor = AppNavigationRestorationAnchor(
            kind: .serverMessageID,
            value: messageMarker
        )
        let draft = AppNavigationRestorationDraft(
            lastTab: .chats,
            chatID: chatMarker,
            anchor: anchor
        )
        let snapshot = AppNavigationRestorationSnapshot(
            draft: draft,
            savedAtMilliseconds: 1_000
        )
        let controller = AppNavigationRestorationController(
            clock: FixedNexusClock(now: now)
        )
        let lane = AppNavigationRestorationPersistenceLane()
        let permit = try #require(lane.permit(for: accountID))
        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: permit
        ))
        let attempt = try #require(controller.beginRestoration())
        let diagnostics = [
            navigationDiagnostics(anchor),
            navigationDiagnostics(draft),
            navigationDiagnostics(snapshot),
            navigationDiagnostics(permit),
            navigationDiagnostics(attempt),
        ].joined(separator: "\n")

        for marker in [accountMarker, chatMarker, messageMarker] {
            #expect(!diagnostics.contains(marker))
        }
        #expect(diagnostics.range(
            of: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#,
            options: .regularExpression
        ) == nil)
    }

    @Test("Unknown, corrupt, noncanonical and oversized payloads fail closed")
    func malformedPayloadsFailClosed() throws {
        let accountID = AccountID("account-a")
        let record = try #require(makeRecord(
            accountID: accountID,
            tab: .settings,
            now: now
        ))
        let text = String(decoding: record.payload, as: UTF8.self)
        let unknownPayload = Data(
            (String(text.dropLast()) + ",\"unknown\":1}").utf8
        )
        let unknown = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds: record.savedAtMilliseconds,
            payload: unknownPayload
        )
        let whitespace = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds: record.savedAtMilliseconds,
            payload: Data((" " + text).utf8)
        )
        let corrupt = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds: record.savedAtMilliseconds,
            payload: Data("not-json".utf8)
        )
        let oversized = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds: record.savedAtMilliseconds,
            payload: Data(repeating: 0x41, count: 2_049)
        )

        for candidate in [unknown, whitespace, corrupt, oversized] {
            #expect(AppNavigationRestorationCodec.decode(
                candidate,
                expectedAccountID: accountID,
                now: now
            ) == nil)
        }
    }

    @Test("Unknown version, timestamp mismatch, expiry and future skew fail")
    func versionAndTimeBoundsFailClosed() throws {
        let accountID = AccountID("account-a")
        let current = try #require(makeRecord(
            accountID: accountID,
            tab: .feed,
            now: now
        ))
        let unknownVersion = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 2,
            savedAtMilliseconds: current.savedAtMilliseconds,
            payload: current.payload
        )
        let mismatchedTime = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds: current.savedAtMilliseconds + 1,
            payload: current.payload
        )
        let excessiveTime = DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds:
                AppNavigationRestorationCodec.maximumTimestampMilliseconds + 1,
            payload: current.payload
        )
        #expect(AppNavigationRestorationCodec.decode(
            unknownVersion,
            expectedAccountID: accountID,
            now: now
        ) == nil)
        #expect(AppNavigationRestorationCodec.decode(
            mismatchedTime,
            expectedAccountID: accountID,
            now: now
        ) == nil)
        #expect(AppNavigationRestorationCodec.decode(
            excessiveTime,
            expectedAccountID: accountID,
            now: now
        ) == nil)

        let expiredDate = now.addingTimeInterval(
            -AppNavigationRestorationCodec.maximumAge - 1
        )
        let expired = try #require(makeRecord(
            accountID: accountID,
            tab: .calls,
            now: expiredDate
        ))
        #expect(AppNavigationRestorationCodec.decode(
            expired,
            expectedAccountID: accountID,
            now: now
        ) == nil)

        let futureDate = now.addingTimeInterval(
            AppNavigationRestorationCodec.maximumFutureClockSkew + 1
        )
        let future = try #require(makeRecord(
            accountID: accountID,
            tab: .calls,
            now: futureDate
        ))
        #expect(AppNavigationRestorationCodec.decode(
            future,
            expectedAccountID: accountID,
            now: now
        ) == nil)
    }

    @Test("Search, inconsistent fields, controls and excessive IDs are rejected")
    func semanticBoundsFailClosed() {
        let accountID = AccountID("account-a")
        let timestamp = AppNavigationRestorationCodec
            .timestampMilliseconds(for: now) ?? 1
        let invalidDrafts = [
            AppNavigationRestorationDraft(
                lastTab: .search,
                chatID: nil,
                anchor: nil
            ),
            AppNavigationRestorationDraft(
                lastTab: .settings,
                chatID: "chat",
                anchor: nil
            ),
            AppNavigationRestorationDraft(
                lastTab: .chats,
                chatID: nil,
                anchor: AppNavigationRestorationAnchor(
                    kind: .clientMessageID,
                    value: "client"
                )
            ),
            AppNavigationRestorationDraft(
                lastTab: .chats,
                chatID: "chat\ncontrol",
                anchor: nil
            ),
            AppNavigationRestorationDraft(
                lastTab: .chats,
                chatID: String(repeating: "x", count: 513),
                anchor: nil
            ),
            AppNavigationRestorationDraft(
                lastTab: .chats,
                chatID: "chat",
                anchor: AppNavigationRestorationAnchor(
                    kind: .serverMessageID,
                    value: "message\u{0000}control"
                )
            ),
        ]
        for draft in invalidDrafts {
            #expect(AppNavigationRestorationCodec.makeRecord(
                accountID: accountID,
                draft: draft,
                savedAtMilliseconds: timestamp
            ) == nil)
        }

        for invalidAccountID in [
            " padded-account",
            "account\u{0000}control",
            String(
                repeating: "a",
                count: NexusAccountIdentifierPolicy.maximumUTF8Bytes + 1
            ),
        ] {
            #expect(AppNavigationRestorationCodec.makeRecord(
                accountID: AccountID(invalidAccountID),
                draft: .tabOnly(.chats),
                savedAtMilliseconds: timestamp
            ) == nil)
        }
    }

    @Test("The same chat ID never crosses an account boundary")
    func exactAccountIsolation() throws {
        let first = AccountID("first-account")
        let second = AccountID("second-account")
        let record = try #require(makeRecord(
            accountID: first,
            tab: .chats,
            chatID: "same-chat-id",
            now: now
        ))

        #expect(AppNavigationRestorationCodec.decode(
            record,
            expectedAccountID: first,
            now: now
        ) != nil)
        #expect(AppNavigationRestorationCodec.decode(
            record,
            expectedAccountID: second,
            now: now
        ) == nil)
    }

    @Test("Restore admission requires exact auth, unlock and no explicit route")
    func restoreAdmissionPolicy() {
        let userID = UserID("account")
        let accountID = AccountID("account")
        #expect(AppNavigationRestorationAdmissionPolicy.permitsRestore(
            authenticatedUserID: userID,
            chatListAccountID: accountID,
            appLockPhase: .unlocked,
            isDevelopmentPreview: false,
            hasPendingExternalRoute: false,
            hasSelectedChatRoute: false
        ))
        for phase in [AppLockGatePhase.checking, .locked] {
            #expect(!AppNavigationRestorationAdmissionPolicy.permitsRestore(
                authenticatedUserID: userID,
                chatListAccountID: accountID,
                appLockPhase: phase,
                isDevelopmentPreview: false,
                hasPendingExternalRoute: false,
                hasSelectedChatRoute: false
            ))
        }
        #expect(!AppNavigationRestorationAdmissionPolicy.permitsRestore(
            authenticatedUserID: userID,
            chatListAccountID: AccountID("other"),
            appLockPhase: .unlocked,
            isDevelopmentPreview: false,
            hasPendingExternalRoute: false,
            hasSelectedChatRoute: false
        ))
        #expect(!AppNavigationRestorationAdmissionPolicy.permitsRestore(
            authenticatedUserID: userID,
            chatListAccountID: accountID,
            appLockPhase: .unlocked,
            isDevelopmentPreview: false,
            hasPendingExternalRoute: true,
            hasSelectedChatRoute: false
        ))
        #expect(!AppNavigationRestorationAdmissionPolicy.permitsRestore(
            authenticatedUserID: userID,
            chatListAccountID: accountID,
            appLockPhase: .unlocked,
            isDevelopmentPreview: true,
            hasPendingExternalRoute: false,
            hasSelectedChatRoute: false
        ))
    }

    @Test("Corrupt storage is removed through the permitted cache path")
    @MainActor
    func corruptStorageIsPurged() async throws {
        let accountID = AccountID("corrupt-account")
        let cache = MemoryNavigationRestorationCache()
        await cache.seed(DurableAppNavigationRestorationRecord(
            accountID: accountID,
            schemaVersion: 1,
            savedAtMilliseconds: 100,
            payload: Data("corrupt".utf8)
        ))
        let controller = AppNavigationRestorationController(
            clock: FixedNexusClock(now: now),
            debounce: .zero
        )
        let lane = AppNavigationRestorationPersistenceLane()
        let permit = try #require(lane.permit(for: accountID))
        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: permit
        ))
        let attempt = try #require(controller.beginRestoration())

        #expect(await controller.load(
            attempt,
            cache: cache,
            persistenceLane: lane
        ) == nil)
        #expect(await cache.record(accountID) == nil)
        #expect(await cache.removeCount == 1)
    }

    @Test("Latest debounced draft wins and background flush is immediate")
    @MainActor
    func debounceAndFlush() async throws {
        let accountID = AccountID("debounce-account")
        let cache = MemoryNavigationRestorationCache()
        let clock = SuspendedNavigationClock(now: now)
        let controller = AppNavigationRestorationController(
            clock: clock,
            debounce: .seconds(30)
        )
        let lane = AppNavigationRestorationPersistenceLane()
        let permit = try #require(lane.permit(for: accountID))
        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: permit
        ))
        controller.schedule(
            .tabOnly(.feed),
            cache: cache,
            persistenceLane: lane
        )
        controller.schedule(
            .tabOnly(.settings),
            cache: cache,
            persistenceLane: lane
        )

        await controller.flushAndWait(cache: cache, persistenceLane: lane)

        let stored = try #require(await cache.record(accountID))
        let snapshot = try #require(AppNavigationRestorationCodec.decode(
            stored,
            expectedAccountID: accountID,
            now: now
        ))
        #expect(snapshot.draft == .tabOnly(.settings))
        #expect(await cache.replaceCount == 1)
    }

    @Test("Account switch and logout cancel a suspended late debounce")
    @MainActor
    func accountSwitchAndLogoutCancelLateWrite() async throws {
        let first = AccountID("late-account-a")
        let second = AccountID("late-account-b")
        let cache = MemoryNavigationRestorationCache()
        let clock = SuspendedNavigationClock(now: now)
        let controller = AppNavigationRestorationController(
            clock: clock,
            debounce: .seconds(1)
        )
        let lane = AppNavigationRestorationPersistenceLane()
        let firstPermit = try #require(lane.permit(for: first))
        #expect(controller.activate(
            accountID: first,
            persistencePermit: firstPermit
        ))
        controller.schedule(
            .tabOnly(.feed),
            cache: cache,
            persistenceLane: lane
        )
        await waitForClockWaiter(clock)

        await lane.beginCancellationBarrier().value
        let secondPermit = try #require(lane.permit(for: second))
        #expect(controller.activate(
            accountID: second,
            persistencePermit: secondPermit
        ))
        clock.releaseAll()
        await Task.yield()
        await Task.yield()
        #expect(await cache.record(first) == nil)

        controller.schedule(
            .tabOnly(.calls),
            cache: cache,
            persistenceLane: lane
        )
        await waitForClockWaiter(clock)
        controller.prepareForAccountRemoval()
        clock.releaseAll()
        await Task.yield()
        await Task.yield()
        #expect(await cache.record(second) == nil)
    }

    @Test("A returning unlocked shell reactivates writes for its explicit route")
    @MainActor
    func shellReactivationRestoresWriteOwnership() async throws {
        let accountID = AccountID("reactivated-account")
        let cache = MemoryNavigationRestorationCache()
        let controller = AppNavigationRestorationController(
            clock: FixedNexusClock(now: now),
            debounce: .seconds(30)
        )
        let lane = AppNavigationRestorationPersistenceLane()
        let permit = try #require(lane.permit(for: accountID))
        let explicitRoute = AppNavigationRestorationDraft(
            lastTab: .chats,
            chatID: "explicit-chat",
            anchor: AppNavigationRestorationAnchor(
                kind: .clientMessageID,
                value: "explicit-anchor"
            )
        )

        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: permit
        ))
        controller.deactivate()
        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: permit
        ))
        controller.schedule(
            explicitRoute,
            cache: cache,
            persistenceLane: lane
        )
        await controller.flushAndWait(cache: cache, persistenceLane: lane)

        let stored = try #require(await cache.record(accountID))
        #expect(AppNavigationRestorationCodec.decode(
            stored,
            expectedAccountID: accountID,
            now: now
        )?.draft == explicitRoute)
    }

    @Test("User navigation invalidates a restore suspended on storage")
    @MainActor
    func explicitNavigationWinsLoadRace() async throws {
        let accountID = AccountID("load-race-account")
        let cache = MemoryNavigationRestorationCache()
        let record = try #require(makeRecord(
            accountID: accountID,
            tab: .settings,
            now: now
        ))
        await cache.seed(record)
        await cache.suspendReads()
        let controller = AppNavigationRestorationController(
            clock: FixedNexusClock(now: now)
        )
        let lane = AppNavigationRestorationPersistenceLane()
        let permit = try #require(lane.permit(for: accountID))
        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: permit
        ))
        let attempt = try #require(controller.beginRestoration())
        let task = Task { @MainActor in
            await controller.load(
                attempt,
                cache: cache,
                persistenceLane: lane
            )
        }
        await waitForSuspendedRead(cache)

        controller.invalidatePendingRestoration()
        await cache.releaseReads()

        #expect(await task.value == nil)
    }

    @Test(
        "Account teardown joins a non-cooperative mutation before purge and same-ID reuse"
    )
    @MainActor
    func teardownBarrierPreventsLateWriteResurrection() async throws {
        let accountID = AccountID("barrier-account")
        let cache = SuspendedMutationNavigationRestorationCache()
        let lane = AppNavigationRestorationPersistenceLane()
        let oldPermit = try #require(lane.permit(for: accountID))
        let controller = AppNavigationRestorationController(
            clock: FixedNexusClock(now: now)
        )
        #expect(controller.activate(
            accountID: accountID,
            persistencePermit: oldPermit
        ))
        await cache.suspendNextReplace()

        let writer = Task { @MainActor in
            await controller.replaceImmediately(
                .tabOnly(.feed),
                cache: cache,
                persistenceLane: lane
            )
        }
        await waitForSuspendedMutation(cache)

        // Mirrors the production ordering: quarantine is synchronous, all
        // producer handles are joined, then purge runs before release.
        await cache.installQuarantine(accountID)
        controller.prepareForAccountRemoval()
        let barrier = lane.beginCancellationBarrier()
        let teardown = Task { @MainActor in
            await barrier.value
            await cache.purgeThenRelease(accountID)
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(await cache.purgeCount == 0)

        // This cache intentionally ignores task cancellation once inside the
        // replace. The barrier must wait for its late commit, allowing purge
        // to remove it before the account quarantine is released.
        await cache.resumeSuspendedReplace()
        await writer.value
        await teardown.value
        #expect(await cache.record(accountID) == nil)
        #expect(await cache.purgeCount == 1)

        let newPermit = try #require(lane.permit(for: accountID))
        #expect(newPermit != oldPermit)
        let staleRecord = try #require(makeRecord(
            accountID: accountID,
            tab: .calls,
            now: now.addingTimeInterval(1)
        ))
        let staleWriteAccepted = await lane.replace(
            staleRecord,
            cache: cache,
            permit: oldPermit
        )
        #expect(!staleWriteAccepted)

        let replacement = AppNavigationRestorationController(
            clock: FixedNexusClock(now: now.addingTimeInterval(2))
        )
        #expect(replacement.activate(
            accountID: accountID,
            persistencePermit: newPermit
        ))
        await replacement.replaceImmediately(
            .tabOnly(.settings),
            cache: cache,
            persistenceLane: lane
        )
        let restored = try #require(await cache.record(accountID))
        #expect(AppNavigationRestorationCodec.decode(
            restored,
            expectedAccountID: accountID,
            now: now.addingTimeInterval(2)
        )?.draft == .tabOnly(.settings))
    }

    @Test("Absence closes while an eligible demotion rotates authorization")
    func routeRefreshFailsClosed() {
        let accountID = AccountID("route-account")
        let chatID = ChatID("route-chat")
        let owner = chat(
            accountID: accountID,
            chatID: chatID,
            kind: .group,
            role: .owner,
            version: 10
        )
        let route = SelectedChatRoute(
            chat: owner,
            restorationAnchor: .serverMessageID("message")
        )
        #expect(SelectedChatRouteRefreshPolicy.refreshed(
            route,
            from: [],
            absenceIsAuthoritative: false
        ) == route)
        #expect(SelectedChatRouteRefreshPolicy.refreshed(
            route,
            from: [],
            absenceIsAuthoritative: true
        ) == nil)

        let downgraded = chat(
            accountID: accountID,
            chatID: chatID,
            kind: .group,
            role: .member,
            version: 11
        )
        let demoted = SelectedChatRouteRefreshPolicy.refreshed(
            route,
            from: [downgraded],
            absenceIsAuthoritative: true
        )
        #expect(demoted?.chat == downgraded)
        #expect(demoted?.id != route.id)
        #expect(demoted?.restorationAnchor == route.restorationAnchor)

        let otherAccountSameChat = chat(
            accountID: AccountID("other-account"),
            chatID: chatID,
            kind: .group,
            role: .owner,
            version: 11
        )
        #expect(SelectedChatRouteRefreshPolicy.refreshed(
            route,
            from: [otherAccountSameChat],
            absenceIsAuthoritative: true
        ) == nil)
    }

    @Test("Eligible cached routes retain anchors across safe refreshes")
    func cachedRouteEligibilityAndAnchorContinuity() throws {
        let accountID = AccountID("route-account")
        let chatID = ChatID("route-chat")
        let member = chat(
            accountID: accountID,
            chatID: chatID,
            kind: .group,
            role: .member,
            version: 1
        )
        #expect(SelectedChatRouteRefreshPolicy.isEligibleForRestoration(
            member,
            accountID: accountID
        ))
        #expect(!SelectedChatRouteRefreshPolicy.isEligibleForRestoration(
            chat(
                accountID: accountID,
                chatID: chatID,
                kind: .group,
                role: .unknown,
                version: 2
            ),
            accountID: accountID
        ))

        let route = SelectedChatRoute(
            chat: member,
            restorationAnchor: .clientMessageID("client-anchor")
        )
        let refreshedChat = chat(
            accountID: accountID,
            chatID: chatID,
            kind: .group,
            role: .admin,
            version: 2
        )
        let refreshed = try #require(SelectedChatRouteRefreshPolicy.refreshed(
            route,
            from: [refreshedChat],
            absenceIsAuthoritative: true
        ))
        #expect(refreshed.restorationAnchor == route.restorationAnchor)
    }

    private func makeRecord(
        accountID: AccountID,
        tab: NexusShellTab,
        chatID: String? = nil,
        now date: Date
    ) -> DurableAppNavigationRestorationRecord? {
        guard let timestamp = AppNavigationRestorationCodec
            .timestampMilliseconds(for: date)
        else { return nil }
        return AppNavigationRestorationCodec.makeRecord(
            accountID: accountID,
            draft: AppNavigationRestorationDraft(
                lastTab: tab,
                chatID: chatID,
                anchor: nil
            ),
            savedAtMilliseconds: timestamp
        )
    }

    private func chat(
        accountID: AccountID,
        chatID: ChatID,
        kind: ChatKind,
        role: ChatRole,
        version: Int64
    ) -> ChatSummary {
        ChatSummary(
            accountID: accountID,
            chatID: chatID,
            kind: kind,
            title: "Route",
            role: role,
            version: version
        )
    }
}

private actor MemoryNavigationRestorationCache:
    AppNavigationRestorationCache
{
    private var records: [AccountID: DurableAppNavigationRestorationRecord] = [:]
    private var readIsSuspended = false
    private var readWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var replaceCount = 0
    private(set) var removeCount = 0

    func seed(_ record: DurableAppNavigationRestorationRecord) {
        records[record.accountID] = record
    }

    func suspendReads() { readIsSuspended = true }

    func releaseReads() {
        readIsSuspended = false
        let waiters = readWaiters
        readWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    var suspendedReadCount: Int { readWaiters.count }

    func record(
        _ accountID: AccountID
    ) -> DurableAppNavigationRestorationRecord? {
        records[accountID]
    }

    func appNavigationRestoration(
        accountID: AccountID
    ) async throws -> DurableAppNavigationRestorationRecord? {
        if readIsSuspended {
            await withCheckedContinuation { continuation in
                readWaiters.append(continuation)
            }
        }
        return records[accountID]
    }

    func replaceAppNavigationRestoration(
        _ record: DurableAppNavigationRestorationRecord
    ) async throws -> Bool {
        replaceCount += 1
        if let current = records[record.accountID],
           current.savedAtMilliseconds > record.savedAtMilliseconds
                || current.savedAtMilliseconds == record.savedAtMilliseconds
                    && current.payload != record.payload
        {
            return false
        }
        records[record.accountID] = record
        return true
    }

    func removeAppNavigationRestoration(
        matching record: DurableAppNavigationRestorationRecord
    ) async throws -> Bool {
        removeCount += 1
        guard records[record.accountID] == record else { return false }
        records[record.accountID] = nil
        return true
    }
}

private actor SuspendedMutationNavigationRestorationCache:
    AppNavigationRestorationCache
{
    private var records: [AccountID: DurableAppNavigationRestorationRecord] = [:]
    private var quarantinedAccounts: Set<AccountID> = []
    private var shouldSuspendNextReplace = false
    private var suspendedReplaceWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var purgeCount = 0

    func suspendNextReplace() { shouldSuspendNextReplace = true }

    func installQuarantine(_ accountID: AccountID) {
        quarantinedAccounts.insert(accountID)
    }

    func purgeThenRelease(_ accountID: AccountID) {
        precondition(quarantinedAccounts.contains(accountID))
        records[accountID] = nil
        purgeCount += 1
        quarantinedAccounts.remove(accountID)
    }

    var suspendedReplaceCount: Int { suspendedReplaceWaiters.count }

    func resumeSuspendedReplace() {
        let waiters = suspendedReplaceWaiters
        suspendedReplaceWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func record(
        _ accountID: AccountID
    ) -> DurableAppNavigationRestorationRecord? {
        records[accountID]
    }

    func appNavigationRestoration(
        accountID: AccountID
    ) async throws -> DurableAppNavigationRestorationRecord? {
        records[accountID]
    }

    func replaceAppNavigationRestoration(
        _ record: DurableAppNavigationRestorationRecord
    ) async throws -> Bool {
        if shouldSuspendNextReplace {
            shouldSuspendNextReplace = false
            await withCheckedContinuation { continuation in
                suspendedReplaceWaiters.append(continuation)
            }
        }
        // Deliberately non-cooperative: a mutation admitted before quarantine
        // commits after suspension even when its task was cancelled.
        records[record.accountID] = record
        return true
    }

    func removeAppNavigationRestoration(
        matching record: DurableAppNavigationRestorationRecord
    ) async throws -> Bool {
        guard records[record.accountID] == record else { return false }
        records[record.accountID] = nil
        return true
    }
}

private func navigationDiagnostics<Value>(_ value: Value) -> String {
    let childValues = Mirror(reflecting: value).children
        .map { String(reflecting: $0.value) }
        .joined(separator: "|")
    var dumpValue = ""
    dump(value, to: &dumpValue)
    return [
        String(describing: value),
        String(reflecting: value),
        childValues,
        dumpValue,
    ].joined(separator: "|")
}

private final class SuspendedNavigationClock: NexusClock, @unchecked Sendable {
    private let lock = NSLock()
    private let fixedNow: Date
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(now: Date) { fixedNow = now }

    var now: Date { fixedNow }

    func sleep(for _: Duration) async throws {
        await withCheckedContinuation { continuation in
            lock.lock()
            waiters.append(continuation)
            lock.unlock()
        }
    }

    var waiterCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return waiters.count
    }

    func releaseAll() {
        lock.lock()
        let continuations = waiters
        waiters.removeAll()
        lock.unlock()
        for continuation in continuations { continuation.resume() }
    }
}

@MainActor
private func waitForClockWaiter(_ clock: SuspendedNavigationClock) async {
    for _ in 0..<100 where clock.waiterCount == 0 { await Task.yield() }
}

@MainActor
private func waitForSuspendedRead(
    _ cache: MemoryNavigationRestorationCache
) async {
    for _ in 0..<100 {
        if await cache.suspendedReadCount > 0 { return }
        await Task.yield()
    }
}

@MainActor
private func waitForSuspendedMutation(
    _ cache: SuspendedMutationNavigationRestorationCache
) async {
    for _ in 0..<100 {
        if await cache.suspendedReplaceCount > 0 { return }
        await Task.yield()
    }
}
