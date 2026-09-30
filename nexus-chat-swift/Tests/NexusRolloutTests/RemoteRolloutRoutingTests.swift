import Foundation
import NexusCore
import Testing
@testable import NexusRollout

@Suite("Accepted rollout route lattice")
struct RemoteRolloutRoutingTests {
    @Test("Remote policy cannot exceed local eligibility or compiled maximum")
    func boundedIntersectionAndMissingFeature() throws {
        let global = try accepted(
            scope: .global,
            routes: [
                .nativeAuthV1: .native,
                .nativeCallsV1: .shadow,
            ]
        )
        let resolved = try NexusRolloutRouteResolver.resolve(
            localEligibility: FeatureFlagSnapshot(values: [
                .nativeAuthV1: .native,
                .nativeCallsV1: .native,
                .nativeSettingsV1: .native,
            ]),
            compiledMaximum: FeatureFlagSnapshot(values: [
                .nativeAuthV1: .shadow,
                .nativeCallsV1: .native,
                .nativeSettingsV1: .native,
            ]),
            global: global,
            account: nil,
            expectedAccountBinding: nil,
            dependencies: .init(
                requirements: [:],
                shadowForbiddenFeatures: []
            )
        )

        #expect(resolved[.nativeAuthV1] == .shadow)
        #expect(resolved[.nativeCallsV1] == .shadow)
        #expect(resolved[.nativeSettingsV1] == .disabled)
        #expect(resolved[.nativeStoriesV1] == .disabled)
    }

    @Test("Account canary needs the exact accepted account token")
    func exactAccountAuthority() throws {
        let binding = try NexusRolloutAccountBinding(
            rawValue: "acct_opaque-0123456789"
        )
        let otherBinding = try NexusRolloutAccountBinding(
            rawValue: "acct_other-0123456789"
        )
        let global = try accepted(
            scope: .global,
            routes: [
                .nativeAuthV1: .native,
                .nativeCallsV1: .native,
                .nativeMediaV1: .native,
            ]
        )
        let account = try accepted(
            scope: .account(binding: binding),
            routes: [
                .nativeAuthV1: .canary,
                .nativeCallsV1: .disabled,
            ]
        )
        let open = FeatureFlagSnapshot(values: [
            .nativeAuthV1: .native,
            .nativeCallsV1: .native,
            .nativeMediaV1: .native,
        ])

        let resolved = try NexusRolloutRouteResolver.resolve(
            localEligibility: open,
            compiledMaximum: open,
            global: global,
            account: account,
            expectedAccountBinding: binding,
            dependencies: .init(
                requirements: [:],
                shadowForbiddenFeatures: []
            )
        )
        #expect(resolved[.nativeAuthV1] == .canary)
        #expect(resolved[.nativeCallsV1] == .disabled)
        #expect(resolved[.nativeMediaV1] == .disabled)

        #expect(throws: NexusRolloutRejection.scopeMismatch) {
            try NexusRolloutRouteResolver.resolve(
                localEligibility: open,
                compiledMaximum: open,
                global: global,
                account: account,
                expectedAccountBinding: otherBinding,
                dependencies: .init(
                    requirements: [:],
                    shadowForbiddenFeatures: []
                )
            )
        }
        #expect(throws: NexusRolloutRejection.scopeMismatch) {
            try NexusRolloutRouteResolver.resolve(
                localEligibility: open,
                compiledMaximum: open,
                global: global,
                account: nil,
                expectedAccountBinding: binding,
                dependencies: .init(
                    requirements: [:],
                    shadowForbiddenFeatures: []
                )
            )
        }
        #expect(throws: NexusRolloutRejection.scopeMismatch) {
            try NexusRolloutRouteResolver.resolve(
                localEligibility: open,
                compiledMaximum: open,
                global: account,
                account: nil,
                expectedAccountBinding: nil,
                dependencies: .init(
                    requirements: [:],
                    shadowForbiddenFeatures: []
                )
            )
        }
    }

    @Test("Typed dependency graph converges through chains and cycles")
    func boundedDependencyFixedPoint() throws {
        let global = try accepted(
            scope: .global,
            routes: [
                .nativeAdvancedMessagingV1: .native,
                .nativeTextMessagingV1: .native,
                .nativeMediaV1: .shadow,
                .nativeCallsV1: .native,
                .nativeStoriesV1: .shadow,
            ]
        )
        let open = FeatureFlagSnapshot(values: [
            .nativeAdvancedMessagingV1: .native,
            .nativeTextMessagingV1: .native,
            .nativeMediaV1: .native,
            .nativeCallsV1: .native,
            .nativeStoriesV1: .native,
        ])
        let resolved = try NexusRolloutRouteResolver.resolve(
            localEligibility: open,
            compiledMaximum: open,
            global: global,
            account: nil,
            expectedAccountBinding: nil,
            dependencies: NexusRolloutDependencyPolicy(requirements: [
                .nativeAdvancedMessagingV1: [.nativeTextMessagingV1],
                .nativeTextMessagingV1: [.nativeMediaV1],
                .nativeCallsV1: [.nativeStoriesV1],
                .nativeStoriesV1: [.nativeCallsV1],
            ], shadowForbiddenFeatures: [])
        )

        #expect(resolved[.nativeMediaV1] == .shadow)
        #expect(resolved[.nativeTextMessagingV1] == .shadow)
        #expect(resolved[.nativeAdvancedMessagingV1] == .shadow)
        #expect(resolved[.nativeCallsV1] == .shadow)
        #expect(resolved[.nativeStoriesV1] == .shadow)
    }

    @Test("Global-only authority cannot activate a canary route")
    func globalOnlyCanaryIsClosed() throws {
        let global = try accepted(
            scope: .global,
            routes: [.nativeAuthV1: .native]
        )
        let canary = FeatureFlagSnapshot(values: [.nativeAuthV1: .canary])

        let resolved = try NexusRolloutRouteResolver.resolve(
            localEligibility: canary,
            compiledMaximum: canary,
            global: global,
            account: nil,
            expectedAccountBinding: nil,
            dependencies: .init(
                requirements: [:],
                shadowForbiddenFeatures: []
            )
        )

        #expect(resolved[.nativeAuthV1] == .disabled)
    }

    @Test("Global and account tokens cannot cross runtime contexts")
    func acceptedRuntimeContextCannotMix() throws {
        let binding = try NexusRolloutAccountBinding(
            rawValue: "acct_context-0123456789"
        )
        let global = try accepted(
            scope: .global,
            routes: [.nativeAuthV1: .native]
        )
        let open = FeatureFlagSnapshot(values: [.nativeAuthV1: .native])
        let policy = NexusRolloutDependencyPolicy(
            requirements: [:],
            shadowForbiddenFeatures: []
        )

        for account in [
            try accepted(
                scope: .account(binding: binding),
                environment: .staging,
                routes: [.nativeAuthV1: .canary]
            ),
            try accepted(
                scope: .account(binding: binding),
                bundleID: "ru.nexus.other",
                routes: [.nativeAuthV1: .canary]
            ),
            try accepted(
                scope: .account(binding: binding),
                currentBuild: 151,
                routes: [.nativeAuthV1: .canary]
            ),
        ] {
            #expect(throws: NexusRolloutRejection.runtimeContextMismatch) {
                try NexusRolloutRouteResolver.resolve(
                    localEligibility: open,
                    compiledMaximum: open,
                    global: global,
                    account: account,
                    expectedAccountBinding: binding,
                    dependencies: policy
                )
            }
        }
    }

    @Test("Disable-all is sticky at the route boundary")
    func disableAllClosesEveryRoute() throws {
        let global = try accepted(
            scope: .global,
            policy: .disableAll,
            routes: [.nativeAuthV1: .native, .nativeCallsV1: .native]
        )
        let open = FeatureFlagSnapshot(values: [
            .nativeAuthV1: .native,
            .nativeCallsV1: .native,
        ])
        let resolved = try NexusRolloutRouteResolver.resolve(
            localEligibility: open,
            compiledMaximum: open,
            global: global,
            account: nil,
            expectedAccountBinding: nil,
            dependencies: .init(
                requirements: [:],
                shadowForbiddenFeatures: []
            )
        )

        for feature in NexusFeature.allCases {
            #expect(resolved[feature] == .disabled)
        }
    }

    @Test("Compiled shadow holes close and propagate through dependencies")
    func shadowForbiddenPolicy() throws {
        let global = try accepted(
            scope: .global,
            routes: [
                .nativeCallsV1: .shadow,
                .nativeTextMessagingV1: .native,
            ]
        )
        let open = FeatureFlagSnapshot(values: [
            .nativeCallsV1: .native,
            .nativeTextMessagingV1: .native,
        ])
        let resolved = try NexusRolloutRouteResolver.resolve(
            localEligibility: open,
            compiledMaximum: open,
            global: global,
            account: nil,
            expectedAccountBinding: nil,
            dependencies: NexusRolloutDependencyPolicy(
                requirements: [
                    .nativeTextMessagingV1: [.nativeCallsV1],
                ],
                shadowForbiddenFeatures: [.nativeCallsV1]
            )
        )

        #expect(resolved[.nativeCallsV1] == .disabled)
        #expect(resolved[.nativeTextMessagingV1] == .disabled)
    }

    private func accepted(
        scope: NexusRolloutScope,
        policy: NexusRolloutPolicy = .normal,
        environment: NexusRolloutEnvironment = .production,
        bundleID: String = "ru.nexus.app",
        currentBuild: UInt64 = 150,
        routes: [NexusFeature: FeatureRoute]
    ) throws -> NexusAcceptedRolloutManifest {
        let manifest = try NexusRolloutManifest(
            version: 7,
            manifestID: UUID(uuidString: "01234567-89ab-4cde-8fab-0123456789ab")!,
            environment: environment,
            platform: .iOS,
            bundleID: bundleID,
            minimumBuild: 100,
            maximumBuild: 200,
            scope: scope,
            issuedAt: Date(timeIntervalSince1970: 1_786_354_800),
            expiresAt: Date(timeIntervalSince1970: 1_786_441_200),
            policy: policy,
            featureRoutes: routes
        )
        let verified = NexusVerifiedRolloutManifest(
            keyID: "internal-routing-test",
            payloadDigest: try NexusRolloutPayloadDigest(
                bytes: Data(repeating: 7, count: 32)
            ),
            manifest: manifest,
            signedEnvelopeBytes: Data("test-only-envelope".utf8)
        )
        let context = try NexusRolloutAcceptanceContext(
            environment: environment,
            platform: .iOS,
            bundleID: bundleID,
            currentBuild: currentBuild,
            scope: scope,
            timePolicy: NexusRolloutTimePolicy(
                maximumManifestLifetime: 86_400,
                maximumFutureIssuedAtSkew: 60,
                maximumSameBootWallClockDrift: 60,
                maximumCrossBootWallClockRollback: 0,
                maximumCrossBootWallClockAdvance: 86_400
            )
        )
        return NexusAcceptedRolloutManifest(
            verified: verified,
            context: context
        )
    }
}
