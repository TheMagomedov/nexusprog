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
