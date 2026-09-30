import NexusAuth
import NexusDomain
import Testing
@testable import NexusAppFeature

@Suite("Startup warning presentation")
struct StartupWarningPresentationTests {
    @Test("Credential migration does not duplicate session recovery")
    func credentialMigrationIsHiddenDuringRecovery() {
        let presentation = NexusStartupWarningPresentationPolicy.resolve(
            message: "migration failed",
            source: .credentialMigration,
            authRoute: .sessionRecovery,
            isPrivacyCleanupBlocked: false,
            hasMandatoryUpdate: false
        )

        #expect(presentation == nil)
    }

    @Test("Credential migration is hidden and cleared after authentication")
    func credentialMigrationIsRecoveredAfterAuthentication() {
        let route = authenticatedRoute
        let presentation = NexusStartupWarningPresentationPolicy.resolve(
            message: "migration failed",
            source: .credentialMigration,
            authRoute: route,
            isPrivacyCleanupBlocked: false,
            hasMandatoryUpdate: false
        )
        var state = NexusStartupWarningState()
        state.present("migration failed", source: .credentialMigration)

        state.reconcile(authRoute: route)

        #expect(presentation == nil)
        #expect(state.message == nil)
        #expect(state.source == nil)
    }

    @Test("Signed-out migration warning remains actionable")
    func credentialMigrationRemainsVisibleForSignIn() {
        let presentation = NexusStartupWarningPresentationPolicy.resolve(
            message: "migration failed",
            source: .credentialMigration,
            authRoute: .email(.signIn),
            isPrivacyCleanupBlocked: false,
            hasMandatoryUpdate: false
        )

        #expect(presentation?.message == "migration failed")
        #expect(presentation?.source == .credentialMigration)
        #expect(presentation?.automaticallyDismisses == false)
    }

    @Test("Blocking gates suppress every non-blocking warning")
    func blockingGatesTakePriority() {
        #expect(NexusStartupWarningPresentationPolicy.resolve(
            message: "warning",
            source: .mainRealtime,
            authRoute: .email(.signIn),
            isPrivacyCleanupBlocked: true,
            hasMandatoryUpdate: false
        ) == nil)
        #expect(NexusStartupWarningPresentationPolicy.resolve(
            message: "warning",
            source: .mainRealtime,
            authRoute: .email(.signIn),
            isPrivacyCleanupBlocked: false,
            hasMandatoryUpdate: true
        ) == nil)
    }

    @Test("Authenticated realtime recovery remains transient and visible")
    func realtimeRecoveryIsUnaffectedByMigrationPolicy() {
        let presentation = NexusStartupWarningPresentationPolicy.resolve(
            message: "realtime recovering",
            source: .mainRealtime,
            authRoute: authenticatedRoute,
            isPrivacyCleanupBlocked: false,
            hasMandatoryUpdate: false
        )

        #expect(presentation?.message == "realtime recovering")
        #expect(presentation?.source == .mainRealtime)
        #expect(presentation?.automaticallyDismisses == true)
    }

    @Test("Route reconciliation preserves unrelated warnings")
    func authenticationDoesNotClearUnrelatedWarning() {
        var state = NexusStartupWarningState()
        state.present("call unavailable", source: .callSession)

        state.reconcile(authRoute: authenticatedRoute)

        #expect(state.message == "call unavailable")
        #expect(state.source == .callSession)
    }

    private var authenticatedRoute: AuthRoute {
        .authenticated(UserProfile(
            userID: UserID("startup-warning-account"),
            email: "startup-warning@example.test",
            username: "startup-warning",
            displayName: "Startup Warning"
        ))
    }
}
