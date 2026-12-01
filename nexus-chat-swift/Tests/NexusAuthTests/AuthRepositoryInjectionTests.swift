import Foundation
import Observation
import Testing
import NexusAuth
import NexusDomain

@Suite("Authentication presentation driver boundary", .timeLimit(.minutes(1)))
struct AuthRepositoryInjectionTests {
    @Test("An independent driver recovers accepted OTP without submitting it twice")
    @MainActor
    func acceptedCodeRecovery() async throws {
        let driver = PresentationDriver(verification: .sessionRecovery)
        let store = AuthStore(repository: driver)
        store.start(nativeCredentialStateIsPrepared: true)
        try await finish(store)
        #expect(store.route == .code(driver.challenge))

        store.code = "001234"
        store.submitCode()
        store.submitCode()
        try await finish(store)
        #expect(store.route == .sessionRecovery)
        #expect(store.code.isEmpty)

        store.retrySessionRecovery()
        try await finish(store)
        #expect(store.route == .authenticated(driver.profile))
        #expect(await driver.calls == [
            .bootstrap(true), .verify("001234"), .bootstrap(false),
        ])
        store.cancel()
    }

    @Test("An independent profile driver retains the full profile when logout fails")
    @MainActor
    func registrationAndFailedLogout() async throws {
        let driver = PresentationDriver(verification: .profileSetup(userID: nil))
        let store = AuthStore(repository: driver)
        store.start()
        try await finish(store)
        store.code = "001234"
        store.submitCode()
        try await finish(store)
        #expect(store.route == .profileSetup(userID: nil))
        #expect(store.code.isEmpty)

        store.username = "nexus_fixture"
        store.displayName = "Nexus Fixture"
        store.submitProfile()
        try await finish(store)
        #expect(store.route == .authenticated(driver.profile))
        #expect(store.username.isEmpty)
        #expect(store.displayName.isEmpty)

        let outcome: AuthLogoutOutcome = await withCheckedContinuation { continuation in
            store.logout { continuation.resume(returning: $0) }
        }
        try await finish(store)
        #expect(outcome == .failed)
        #expect(store.route == .authenticated(driver.profile))
        #expect(await driver.calls == [
            .bootstrap(false), .verify("001234"),
            .profile("nexus_fixture", "Nexus Fixture"), .logout,
        ])
        store.cancel()
    }

    @MainActor
    private func finish(_ store: AuthStore) async throws {
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        // Check and subscribe on the same actor that finishes the operation.
        let working = withObservationTracking {
            store.isWorking
        } onChange: {
            continuation.finish()
        }
        if working {
            var change = changes.makeAsyncIterator()
            _ = await change.next()
        }
        try #require(!store.isWorking, "Auth presentation operation did not finish")
        #expect(store.activeOperation == nil)
    }
}

/// Deliberately does not wrap AuthRepository or its vault/API. This exercises
/// the public presentation contract a future Rust driver must satisfy.
private actor PresentationDriver: AuthRepositoryProtocol {
    enum Call: Equatable, Sendable {
        case bootstrap(Bool)
        case verify(String)
        case profile(String, String)
        case logout
    }
    enum Failure: Error { case unexpectedCall, storageUnavailable }

    nonisolated let challenge = PendingAuthChallenge(
        email: "fixture@example.test", mode: .signIn,
        expiresAt: Date(timeIntervalSince1970: 2_100_000_000)
    )
    nonisolated let profile = UserProfile(
        userID: UserID("10000000-0000-4000-8000-000000000001"),
        email: "fixture@example.test", username: "nexus_fixture",
        displayName: "Nexus Fixture", localName: "Local fixture",
        avatarURL: URL(string: "https://media.example.test/avatar.png"),
        isOnline: true, lastSeenAt: Date(timeIntervalSince1970: 1_790_000_000),
        bio: "A complete presentation fixture", status: "Available",
        isBlocked: true, blockedMe: true
    )
    private let verification: AuthVerificationOutcome
    private(set) var calls: [Call] = []

    init(verification: AuthVerificationOutcome) {
        self.verification = verification
    }

    func bootstrap(nativeCredentialStateIsPrepared: Bool) -> AuthBootstrap {
        let isRecovery = !calls.isEmpty
        calls.append(.bootstrap(nativeCredentialStateIsPrepared))
        return isRecovery ? .authenticated(profile) : .challenge(challenge)
    }

    func verifyCode(challenge: PendingAuthChallenge, code: String) throws -> AuthVerificationOutcome {
        guard challenge == self.challenge else { throw Failure.unexpectedCall }
        calls.append(.verify(code))
        return verification
    }

    func completeProfile(username: String, displayName: String) -> AuthProfileCompletionOutcome {
        calls.append(.profile(username, displayName))
        return .authenticated(profile)
    }

    func logout() throws {
        calls.append(.logout)
        throw Failure.storageUnavailable
    }

    func sendCode(email: String, mode: AuthMode) throws -> PendingAuthChallenge {
        throw Failure.unexpectedCall
    }

    func cancelPendingChallenge() throws { throw Failure.unexpectedCall }
    func cancelPendingProfileSetup() throws { throw Failure.unexpectedCall }
}
