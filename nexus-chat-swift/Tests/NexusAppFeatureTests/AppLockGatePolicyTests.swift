import Testing
@testable import NexusAppFeature

@Suite("Startup presentation policy")
struct NexusStartupPresentationPolicyTests {
    @Test("One splash stays visible through preparation and auth restoration")
    func splashCoversEveryStartupPhase() {
        #expect(NexusStartupPresentationPolicy.showsSplash(
            isPrepared: false,
            authRoute: .bootstrapping
        ))
        #expect(NexusStartupPresentationPolicy.showsSplash(
            isPrepared: true,
            authRoute: .bootstrapping
        ))
    }

    @Test("Interactive authentication replaces the startup splash")
    func authFlowAppearsAfterRestoration() {
        #expect(!NexusStartupPresentationPolicy.showsSplash(
            isPrepared: true,
            authRoute: .email(.signIn)
        ))
    }
}

@Suite("App lock gate policy")
struct AppLockGatePolicyTests {
    @Test("Authoritative app-lock state always wins")
    func authoritativeStateWins() {
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: false,
            authoritative: true
        ) == .locked)
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: true,
            authoritative: false
        ) == .unlocked)
    }

    @Test("Unknown or enabled offline state fails closed")
    func offlineStateFailsClosed() {
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: nil,
            authoritative: nil
        ) == .locked)
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: true,
            authoritative: nil
        ) == .locked)
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: false,
            authoritative: nil
        ) == .unlocked)
    }

    @Test("Startup presentation uses a bounded seven-second deadline")
    func boundedStartupConfiguration() {
        #expect(AppLockGatePolicy.startupTimeout == .seconds(7))
        #expect(AppLockGatePolicy.startupPollInterval < .seconds(1))
        #expect(AppLockGatePolicy.initialPhase(cached: nil) == .checking)
        #expect(AppLockGatePolicy.initialPhase(cached: false) == .checking)
        #expect(AppLockGatePolicy.initialPhase(cached: true) == .locked)
    }

    @Test("Cached disabled opens at deadline but late enabled re-locks")
    func lateEnabledResponseRelocksOfflineOpen() {
        var gate = AppLockStartupGateState()
        gate.beginAuthoritativeLookup(cached: false)
        #expect(gate.phase == .checking)
        #expect(gate.isAuthoritativeLookupPending)

        gate.startupDeadlineElapsed()
        #expect(gate.phase == .unlocked)
        #expect(gate.isAuthoritativeLookupPending)
        #expect(!gate.canRetryServerCheck)

        gate.receiveAuthoritativeState(enabled: true)
        #expect(gate.phase == .locked)
        #expect(!gate.isAuthoritativeLookupPending)
        #expect(!gate.canRetryServerCheck)
    }

    @Test("Unknown and enabled caches fail closed at deadline with retry")
    func failClosedDeadlineStatesOfferRetry() {
        for cached in [Bool?.none, true] {
            var gate = AppLockStartupGateState()
            gate.beginAuthoritativeLookup(cached: cached)
            gate.startupDeadlineElapsed()

            #expect(gate.phase == .locked)
            #expect(gate.isAuthoritativeLookupPending)
            #expect(gate.canRetryServerCheck)
        }
    }

    @Test("Late disabled response unlocks a fail-closed deadline")
    func lateDisabledResponseUnlocks() {
        var gate = AppLockStartupGateState()
        gate.beginAuthoritativeLookup(cached: nil)
        gate.startupDeadlineElapsed()
        #expect(gate.phase == .locked)

        gate.receiveAuthoritativeState(enabled: false)
        #expect(gate.phase == .unlocked)
        #expect(!gate.isAuthoritativeLookupPending)
        #expect(!gate.canRetryServerCheck)
    }

    @Test("Completed lookup failure uses cache policy deterministically")
    func completedFailureUsesCachePolicy() {
        var unknownGate = AppLockStartupGateState()
        unknownGate.beginAuthoritativeLookup(cached: nil)
        unknownGate.authoritativeLookupUnavailable()
        #expect(unknownGate.phase == .locked)
        #expect(!unknownGate.isAuthoritativeLookupPending)
        #expect(unknownGate.canRetryServerCheck)

        var disabledGate = AppLockStartupGateState()
        disabledGate.beginAuthoritativeLookup(cached: false)
        disabledGate.authoritativeLookupUnavailable()
        #expect(disabledGate.phase == .unlocked)
        #expect(!disabledGate.isAuthoritativeLookupPending)
        #expect(!disabledGate.canRetryServerCheck)
    }

    @Test("Successful user unlock ends startup re-lock observation")
    func verifiedUnlockEndsStartupObservation() {
        var gate = AppLockStartupGateState()
        gate.beginAuthoritativeLookup(cached: true)
        gate.userDidUnlock()

        #expect(gate.phase == .unlocked)
        #expect(!gate.isAuthoritativeLookupPending)
        #expect(!gate.canRetryServerCheck)
    }
}
