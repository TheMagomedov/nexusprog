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

    @Test("Only a confirmed local enabled state remains locked offline")
    func offlineStateUsesConfirmedLocalSetting() {
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: nil,
            authoritative: nil
        ) == .unlocked)
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: true,
            authoritative: nil
        ) == .locked)
        #expect(AppLockGatePolicy.resolvedPhase(
            cached: false,
            authoritative: nil
        ) == .unlocked)
    }

    @Test("Startup presentation uses a bounded one-second deadline")
    func boundedStartupConfiguration() {
        #expect(AppLockGatePolicy.startupTimeout == .seconds(1))
        #expect(AppLockGatePolicy.startupPollInterval < .seconds(1))
        #expect(AppLockGatePolicy.initialPhase(cached: nil) == .checking)
        #expect(AppLockGatePolicy.initialPhase(cached: false) == .checking)
        #expect(AppLockGatePolicy.initialPhase(cached: true) == .locked)
    }

    @Test("Cached disabled opens at deadline while observing a late response")
    func cachedDisabledCanOpenAtDeadline() {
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

    @Test("Only confirmed enabled cache offers retry at deadline")
    func deadlineStatesMatchLocalSetting() {
        for cached in [Bool?.none, false] {
            var gate = AppLockStartupGateState()
            gate.beginAuthoritativeLookup(cached: cached)
            gate.startupDeadlineElapsed()

            #expect(gate.phase == .unlocked)
            #expect(gate.isAuthoritativeLookupPending)
            #expect(!gate.canRetryServerCheck)
        }

        var enabledGate = AppLockStartupGateState()
        enabledGate.beginAuthoritativeLookup(cached: true)
        enabledGate.startupDeadlineElapsed()
        #expect(enabledGate.phase == .locked)
        #expect(enabledGate.canRetryServerCheck)
    }

    @Test("Late enabled response locks an offline-opened gate")
    func lateEnabledResponseLocks() {
        var gate = AppLockStartupGateState()
        gate.beginAuthoritativeLookup(cached: nil)
        gate.startupDeadlineElapsed()
        #expect(gate.phase == .unlocked)

        gate.receiveAuthoritativeState(enabled: true)
        #expect(gate.phase == .locked)
        #expect(!gate.isAuthoritativeLookupPending)
        #expect(!gate.canRetryServerCheck)
    }

    @Test("Completed lookup failure follows confirmed local setting")
    func completedFailureUsesLocalSetting() {
        var unknownGate = AppLockStartupGateState()
        unknownGate.beginAuthoritativeLookup(cached: nil)
        unknownGate.authoritativeLookupUnavailable()
        #expect(unknownGate.phase == .unlocked)
        #expect(!unknownGate.isAuthoritativeLookupPending)
        #expect(!unknownGate.canRetryServerCheck)

        var disabledGate = AppLockStartupGateState()
        disabledGate.beginAuthoritativeLookup(cached: false)
        disabledGate.authoritativeLookupUnavailable()
        #expect(disabledGate.phase == .unlocked)
        #expect(!disabledGate.isAuthoritativeLookupPending)
        #expect(!disabledGate.canRetryServerCheck)

        var enabledGate = AppLockStartupGateState()
        enabledGate.beginAuthoritativeLookup(cached: true)
        enabledGate.authoritativeLookupUnavailable()
        #expect(enabledGate.phase == .locked)
        #expect(enabledGate.canRetryServerCheck)
    }

    @Test("Successful user unlock ends startup re-lock observation")
    func verifiedUnlockEndsStartupObservation() {
        var gate = AppLockStartupGateState()
        gate.beginAuthoritativeLookup(cached: true)
        _ = gate.userDidUnlock(attemptID: gate.unlockAttemptID)

        #expect(gate.phase == .unlocked)
        #expect(!gate.isAuthoritativeLookupPending)
        #expect(!gate.canRetryServerCheck)
    }

    @Test("A background lock rejects an older asynchronous unlock result")
    func staleUnlockAttemptCannotCrossBackgroundBoundary() {
        var gate = AppLockStartupGateState()
        gate.receiveAuthoritativeState(enabled: true)
        let staleAttempt = gate.unlockAttemptID

        gate.lock()

        let acceptedStaleAttempt = gate.userDidUnlock(
            attemptID: staleAttempt
        )
        #expect(!acceptedStaleAttempt)
        #expect(gate.phase == .locked)
        let currentAttempt = gate.unlockAttemptID
        let acceptedCurrentAttempt = gate.userDidUnlock(
            attemptID: currentAttempt
        )
        #expect(acceptedCurrentAttempt)
        #expect(gate.phase == .unlocked)
    }
}
