import Testing
@testable import NexusAuth

@Suite("Authentication notice presentation")
struct AuthNoticePresentationTests {
    @Test("Confirmed authentication feedback uses the success tone")
    func successFeedbackUsesSuccessTone() {
        #expect(
            AuthNoticePresentationPolicy.tone(for: .codeSent) == .success
        )
    }

    @Test("Session recovery remains advisory for every typed message")
    func sessionRecoveryUsesWarningTone() {
        #expect(
            AuthNoticePresentationPolicy.tone(
                for: .profileUnavailable,
                route: .sessionRecovery
            ) == .warning
        )
        #expect(
            AuthNoticePresentationPolicy.tone(
                for: .serverUnavailable,
                route: .sessionRecovery
            ) == .warning
        )
    }

    @Test("Authentication failures outside recovery remain critical")
    func ordinaryAuthenticationFailureUsesCriticalTone() {
        #expect(
            AuthNoticePresentationPolicy.tone(
                for: .invalidEmail,
                route: .email(.signIn)
            ) == .critical
        )
        #expect(
            AuthNoticePresentationPolicy.tone(
                for: .profileUnavailable,
                route: .profileSetup(userID: nil)
            ) == .critical
        )
    }
}
