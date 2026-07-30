import Foundation
import NexusAuth
import NexusDomain
import Testing
@testable import NexusAppFeature

@Suite("Auth session synchronization ownership")
struct AuthSessionSynchronizationTests {
    @Test("A suspended route A continuation cannot publish into route B")
    func newerRouteInvalidatesOlderAttempt() {
        var state = NexusSessionSynchronizationState()
        let routeA = authenticatedRoute(
            accountID: "account-a",
            displayName: "Account A"
        )
        let routeB = authenticatedRoute(
            accountID: "account-b",
            displayName: "Account B"
        )

        let attemptA = state.begin(.mainRealtime, route: routeA)
        #expect(state.isCurrent(attemptA, route: routeA))

        let attemptB = state.begin(.mainRealtime, route: routeB)

        #expect(!state.isCurrent(attemptA, route: routeA))
        #expect(!state.isCurrent(attemptA, route: routeB))
        #expect(state.isCurrent(attemptB, route: routeB))
        #expect(
            !state.authorizes(
                attemptA,
                route: routeB,
                activeAccountID: AccountID("account-b")
            )
        )
        #expect(
            state.authorizes(
                attemptB,
                route: routeB,
                activeAccountID: AccountID("account-b")
            )
        )
    }

    @Test("Realtime callbacks require the exact route generation and account")
    func realtimeCallbackAuthorizationIsExact() {
        var state = NexusSessionSynchronizationState()
        let firstRoute = authenticatedRoute(
            accountID: "account-a",
            displayName: "Original profile"
        )
        let first = state.begin(.mainRealtime, route: firstRoute)

        #expect(
            state.authorizes(
                first,
                route: firstRoute,
                activeAccountID: AccountID("account-a")
            )
        )
        #expect(
            !state.authorizes(
                first,
                route: firstRoute,
                activeAccountID: AccountID("account-b")
            )
        )

        // Even a profile refresh for the same account is a distinct route
        // snapshot. Its new task owns the handlers from this point onward.
        let refreshedRoute = authenticatedRoute(
            accountID: "account-a",
            displayName: "Refreshed profile"
        )
        let refreshed = state.begin(.mainRealtime, route: refreshedRoute)

        #expect(
            !state.authorizes(
                first,
                route: refreshedRoute,
                activeAccountID: AccountID("account-a")
            )
        )
        #expect(
            state.authorizes(
                refreshed,
                route: refreshedRoute,
                activeAccountID: AccountID("account-a")
            )
        )
    }

    @Test("A nil reset cursor preserves only the captured realtime generation")
    func replayResetCursorGenerationOwnership() throws {
        var synchronization = NexusSessionSynchronizationState()
        let route = authenticatedRoute(
            accountID: "account-a",
            displayName: "Account A"
        )
        let firstAttempt = synchronization.begin(
            .mainRealtime,
            route: route
        )
        let accountID = AccountID("account-a")
        var registry = MainRealtimeReplayResetRegistry()

        let capturedValue = registry.observe(
            accountID: accountID,
            cursor: 1_200,
            synchronizationAttempt: firstAttempt
        )
        let captured = try #require(capturedValue)
        let omittedValue = registry.observe(
            accountID: accountID,
            cursor: nil,
            synchronizationAttempt: firstAttempt
        )
        let omittedInSameReplay = try #require(omittedValue)
        #expect(omittedInSameReplay == captured)

        let replacementAttempt = synchronization.begin(
            .mainRealtime,
            route: route
        )
        #expect(registry.observe(
            accountID: accountID,
            cursor: nil,
            synchronizationAttempt: replacementAttempt
        ) == nil)
        #expect(registry.boundary(
            accountID: accountID,
            synchronizationAttempt: firstAttempt
        ) == captured)

        // Authenticated session synchronization may rebind only after its
        // account-scoped checkpoint read establishes current ownership.
        registry.rebindBoundary(
            accountID: accountID,
            to: replacementAttempt
        )
        let rebound = try #require(registry.boundary(
            accountID: accountID,
            synchronizationAttempt: replacementAttempt
        ))
        #expect(rebound.id == captured.id)
        #expect(rebound.cursor == captured.cursor)
    }

    @Test("A newer reset generation cannot consume an older boundary")
    func newerReplayResetSupersedesOlderBoundary() throws {
        var synchronization = NexusSessionSynchronizationState()
        let route = authenticatedRoute(
            accountID: "account-a",
            displayName: "Account A"
        )
        let attempt = synchronization.begin(.mainRealtime, route: route)
        let accountID = AccountID("account-a")
        var registry = MainRealtimeReplayResetRegistry()

        let firstValue = registry.observe(
            accountID: accountID,
            cursor: 1_200,
            synchronizationAttempt: attempt
        )
        let first = try #require(firstValue)
        let replacementValue = registry.observe(
            accountID: accountID,
            // Equal numeric cursors can still belong to distinct server reset
            // controls and therefore must not share completion ownership.
            cursor: 1_200,
            synchronizationAttempt: attempt
        )
        let replacement = try #require(replacementValue)

        #expect(first.id != replacement.id)
        #expect(registry.consume(
            accountID: accountID,
            boundaryID: first.id
        ) == nil)
        #expect(registry.boundary(
            accountID: accountID,
            synchronizationAttempt: attempt
        ) == replacement)
    }

    @MainActor
    @Test("Call teardown finishes before the replacement account starts")
    func callStopStartOrderingIsSerialized() async {
        let lane = NexusSessionSynchronizationLane()
        let probe = SessionSynchronizationOrderProbe()

        let oldStart = Task { @MainActor in
            await lane.run {
                await probe.record("start-a.begin")
                await probe.suspendFirstOperation()
                await probe.record("start-a.end")
            }
        }
        await probe.waitUntilFirstOperationSuspends()

        let replacement = Task { @MainActor in
            await lane.run {
                await probe.record("stop-a")
                await probe.record("start-b")
            }
        }
        await Task.yield()
        #expect(await probe.events == ["start-a.begin"])

        await probe.resumeFirstOperation()
        await oldStart.value
        await replacement.value

        #expect(
            await probe.events
                == ["start-a.begin", "start-a.end", "stop-a", "start-b"]
        )
    }
}

private func authenticatedRoute(
    accountID: String,
    displayName: String
) -> AuthRoute {
    .authenticated(
        UserProfile(
            userID: UserID(accountID),
            email: "\(accountID)@example.test",
            username: accountID,
            displayName: displayName,
            avatarURL: nil
        )
    )
}

private actor SessionSynchronizationOrderProbe {
    private(set) var events: [String] = []
    private var suspendedContinuation: CheckedContinuation<Void, Never>?
    private var suspensionWaiters: [CheckedContinuation<Void, Never>] = []

    func record(_ event: String) {
        events.append(event)
    }

    func suspendFirstOperation() async {
        let waiters = suspensionWaiters
        suspensionWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        await withCheckedContinuation { continuation in
            suspendedContinuation = continuation
        }
    }

    func waitUntilFirstOperationSuspends() async {
        if suspendedContinuation != nil { return }
        await withCheckedContinuation { continuation in
            suspensionWaiters.append(continuation)
        }
    }

    func resumeFirstOperation() {
        suspendedContinuation?.resume()
        suspendedContinuation = nil
    }
}
