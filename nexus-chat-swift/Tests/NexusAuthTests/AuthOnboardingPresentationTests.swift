import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusSecurity
import Testing
@testable import NexusAuth

@Suite("Authentication onboarding continuity")
struct AuthOnboardingPresentationTests {
    @Test func welcomeCannotObscureRestoredChallengesProfileSetupRecoveryOrErrors() {
        let challenge = PendingAuthChallenge(email: "user@example.test", mode: .registration, expiresAt: .distantFuture)
        for route in [AuthRoute.bootstrapping, .code(challenge), .profileSetup(userID: nil), .sessionRecovery] {
            #expect(!AuthOnboardingPresentation.showsWelcome(route: route, hasEnteredFlow: false, hasError: false, isWorking: false))
        }
        #expect(AuthOnboardingPresentation.showsWelcome(route: .email(.signIn), hasEnteredFlow: false, hasError: false, isWorking: false))
        #expect(!AuthOnboardingPresentation.showsWelcome(route: .email(.signIn), hasEnteredFlow: false, hasError: true, isWorking: false))
        #expect(!AuthOnboardingPresentation.showsWelcome(route: .email(.registration), hasEnteredFlow: true, hasError: false, isWorking: false))
        #expect(!AuthOnboardingPresentation.showsWelcome(route: .email(.signIn), hasEnteredFlow: false, hasError: false, isWorking: true))
    }

    @Test func stepsReflectExistingSignInAndRegistrationContractsWithoutInventingPassword() {
        for mode in [AuthMode.signIn, .registration] {
            let challenge = PendingAuthChallenge(email: "user@example.test", mode: mode, expiresAt: .distantFuture)
            #expect(AuthOnboardingPresentation.progress(for: .email(mode))?.step == 1)
            #expect(AuthOnboardingPresentation.progress(for: .code(challenge))?.step == 2)
            #expect(AuthOnboardingPresentation.progress(for: .code(challenge))?.total == (mode == .registration ? 3 : 2))
        }
        #expect(AuthOnboardingPresentation.progress(for: .profileSetup(userID: nil))?.step == 3)
        #expect(AuthOnboardingPresentation.progress(for: .sessionRecovery) == nil)
    }

    @Test @MainActor func switchingEmailModePreservesInputAndInvalidSubmitNeverContactsServer() async throws {
        let client = OnboardingHTTPProbe()
        let store = AuthStore(repository: AuthRepository(remote: LiveAuthRemoteAPI(client: client), vault: InMemoryCredentialVault()))
        store.start()
        for _ in 0..<200 where store.isWorking || store.route == .bootstrapping {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .email(.signIn))
        store.email = "not-an-email"
        store.chooseMode(.registration)
        #expect(store.email == "not-an-email")
        store.submitEmail()
        #expect(store.userMessage == .invalidEmail)
        #expect(store.route == .email(.registration))
        #expect(!store.isWorking)
        store.chooseMode(.signIn)
        #expect(store.email == "not-an-email")
        #expect(store.userMessage == nil)
        #expect(await client.requestCount == 0)
    }
}

private actor OnboardingHTTPProbe: NexusHTTPClient {
    private(set) var requestCount = 0
    func send(_ request: APIRequest) throws -> HTTPResponse {
        requestCount += 1
        throw NexusError.transport
    }
}
