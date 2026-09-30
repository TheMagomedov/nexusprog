import Foundation
import NexusCore
import Testing
@testable import NexusRollout

@Suite("Monotonic remote rollout acceptance")
struct RemoteRolloutAcceptanceStateTests {
    private let now = Date(timeIntervalSince1970: 1_786_354_800)

    @Test("Version watermark is idempotent and rejects lower/ABA manifests")
    func monotonicVersionAndDigest() async throws {
        let first = try manifest(version: 7, digestByte: 7)
        let lower = try manifest(version: 6, digestByte: 6)
        let aba = try manifest(version: 7, digestByte: 8)
        let harness = harness(verifying: [first, lower, aba])
        let context = try context(scope: .global)
        let clock = try sample(wall: now, uptime: 100, boot: 1)

        let accepted = try await harness.machine.accept(
            first,
            context: context,
            clock: clock
        )
        guard case .accepted = accepted else {
            Issue.record("Fresh manifest did not produce an accepted token")
            return
        }
        let repeated = try await harness.machine.accept(
            first,
            context: context,
            clock: clock
        )
        guard case .idempotent = repeated else {
            Issue.record("Exact version+digest must be idempotent")
            return
        }
        #expect(
            try await harness.machine.accept(
                lower,
                context: context,
                clock: clock
            ) == .rejected(.lowerVersion)
        )
        #expect(
            try await harness.machine.accept(
                aba,
                context: context,
                clock: clock
            ) == .rejected(.equalVersionDifferentDigest)
        )

        let state = try #require(await harness.state.value(for: .global))
        #expect(state.version == 7)
        #expect(state.payloadDigest == first.payloadDigest)
    }

    @Test("Unknown first clock grants restrictions only, never positive authority")
    func firstObservationRequiresExplicitClockTrust() async throws {
        let allNative = try manifest(
            version: 1,
            digestByte: 1,
            routes: Dictionary(
                uniqueKeysWithValues: NexusFeature.allCases.map {
                    ($0, FeatureRoute.native)
                }
            )
        )
        let kill = try manifest(
            version: 2,
            digestByte: 2,
            policy: .disableAll
        )
        let recovery = try manifest(
            version: 3,
            digestByte: 3,
            routes: Dictionary(
                uniqueKeysWithValues: NexusFeature.allCases.map {
                    ($0, FeatureRoute.native)
                }
            )
        )
        let harness = harness(verifying: [allNative, kill, recovery])
        let context = try context(scope: .global)
        let untrusted = try sample(
            wall: now,
            uptime: 50,
            boot: 1,
            trust: .untrusted
        )

        #expect(
            try await harness.machine.accept(
                allNative,
                context: context,
                clock: untrusted
            ) == .rejected(.untrustedClock(.noTrustedTimeAnchor))
        )
        let restricted = try await harness.machine.accept(
            kill,
            context: context,
            clock: untrusted
        )
        guard case let .acceptedRestrictionsOnly(sticky) = restricted else {
            Issue.record("Signed emergency kill was not retained")
            return
        }
        #expect(sticky.disablesAllFeatures)

        // Restoring the wall clock cannot turn the same version into positive
        // authority. Recovery requires a higher, time-valid signed manifest.
        let trusted = try sample(wall: now, uptime: 50, boot: 1)
        guard case .acceptedRestrictionsOnly = try await harness.machine.accept(
            kill,
            context: context,
            clock: trusted
        ) else {
            Issue.record("Restriction-only watermark was incorrectly lifted")
            return
        }
        let beforeRecovery = try await harness.machine.evaluate(
            context: context,
            clock: trusted
        )
        #expect(
            beforeRecovery.positiveAuthority
                == .requiresProductSafeFallback(.restrictionsOnly)
        )
        #expect(beforeRecovery.stickyRestrictions.disablesAllFeatures)

        guard case .accepted = try await harness.machine.accept(
            recovery,
            context: context,
            clock: trusted
        ) else {
            Issue.record("Higher time-valid recovery was not accepted")
            return
        }
        let recovered = try await harness.machine.evaluate(
            context: context,
            clock: trusted
        )
        guard case .accepted = recovered.positiveAuthority else {
            Issue.record("Higher recovery did not restore positive authority")
            return
        }
        #expect(!recovered.stickyRestrictions.disablesAllFeatures)
        for feature in NexusFeature.allCases {
            #expect(!recovered.stickyRestrictions.disables(feature))
        }
    }

    @Test("Same-boot uptime prevents wall rollback and uptime reset")
    func sameBootTrustedTime() async throws {
        let candidate = try manifest(
            version: 1,
            digestByte: 1,
            expiresAt: now.addingTimeInterval(300)
        )
        let harness = harness(verifying: [candidate])
        let context = try context(scope: .global)
        _ = try await harness.machine.accept(
            candidate,
            context: context,
            clock: try sample(wall: now, uptime: 1_000, boot: 1)
        )

        let healthy = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(30),
                uptime: 1_030,
                boot: 1,
                trust: .untrusted
            )
        )
        guard case .accepted = healthy.positiveAuthority else {
            Issue.record("Same-boot monotonic time was not trusted")
            return
        }

        let rollback = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(-60),
                uptime: 1_040,
                boot: 1
            )
        )
        #expect(
            rollback.positiveAuthority
                == .requiresProductSafeFallback(
                    .untrustedClock(.wallClockRollback)
                )
        )

        let uptimeReset = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(31),
                uptime: 900,
                boot: 1
            )
        )
        #expect(
            uptimeReset.positiveAuthority
                == .requiresProductSafeFallback(
                    .untrustedClock(.uptimeMovedBackwards)
                )
        )
    }

    @Test("Reboot requires a trusted non-rollback wall clock")
    func rebootAndWallRollback() async throws {
        let candidate = try manifest(version: 1, digestByte: 1)
        let harness = harness(verifying: [candidate])
        let context = try context(scope: .global)
        _ = try await harness.machine.accept(
            candidate,
            context: context,
            clock: try sample(wall: now, uptime: 5_000, boot: 1)
        )

        let untrustedReboot = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(60),
                uptime: 5,
                boot: 2,
                trust: .untrusted
            )
        )
        #expect(
            untrustedReboot.positiveAuthority
                == .requiresProductSafeFallback(
                    .untrustedClock(.untrustedWallClockAfterReboot)
                )
        )

        let rolledBackReboot = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(-30),
                uptime: 5,
                boot: 2
            )
        )
        #expect(
            rolledBackReboot.positiveAuthority
                == .requiresProductSafeFallback(
                    .untrustedClock(.wallClockRollback)
                )
        )

        let healthyReboot = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(60),
                uptime: 5,
                boot: 2
            )
        )
        guard case .accepted = healthyReboot.positiveAuthority else {
            Issue.record("Trusted forward wall time after reboot was rejected")
            return
        }

        let excessiveAdvance = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(90_000),
                uptime: 1,
                boot: 3
            )
        )
        #expect(
            excessiveAdvance.positiveAuthority
                == .requiresProductSafeFallback(
                    .untrustedClock(.wallClockDiscontinuity)
                )
        )
    }

    @Test("Same-boot skew allowance cannot accumulate across evaluations")
    func sameBootDriftUsesFixedAnchor() async throws {
        let candidate = try manifest(version: 1, digestByte: 1)
        let harness = harness(verifying: [candidate])
        let context = try context(scope: .global)
        _ = try await harness.machine.accept(
            candidate,
            context: context,
            clock: try sample(wall: now, uptime: 100, boot: 1)
        )
        guard case .accepted = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(2),
                uptime: 100,
                boot: 1
            )
        ).positiveAuthority else {
            Issue.record("One bounded drift sample should be accepted")
            return
        }
        let accumulated = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(4),
                uptime: 100,
                boot: 1
            )
        )
        #expect(
            accumulated.positiveAuthority
                == .requiresProductSafeFallback(
                    .untrustedClock(.wallClockDiscontinuity)
                )
        )
    }

    @Test("TTL, future issuance and expiry never mint a trust token")
    func timePolicyRejections() async throws {
        let tooLong = try manifest(
            version: 1,
            digestByte: 1,
            issuedAt: now.addingTimeInterval(-10),
            expiresAt: now.addingTimeInterval(7_200)
        )
        let future = try manifest(
            version: 2,
            digestByte: 2,
            issuedAt: now.addingTimeInterval(31),
            expiresAt: now.addingTimeInterval(300)
        )
        let expired = try manifest(
            version: 3,
            digestByte: 3,
            issuedAt: now.addingTimeInterval(-300),
            expiresAt: now
        )
        let harness = harness(verifying: [tooLong, future, expired])
        let context = try context(scope: .global)
        let clock = try sample(wall: now, uptime: 1, boot: 1)

        #expect(
            try await harness.machine.accept(
                tooLong,
                context: context,
                clock: clock
            ) == .rejected(.manifestLifetimeExceedsPolicy)
        )
        #expect(
            try await harness.machine.accept(
                future,
                context: context,
                clock: clock
            ) == .rejected(.issuedInFuture)
        )
        #expect(
            try await harness.machine.accept(
                expired,
                context: context,
                clock: clock
            ) == .rejected(.expired)
        )
        #expect(await harness.state.count == 0)
    }

    @Test("Restriction-only commits still enforce lifetime and issuer monotonicity")
    func restrictionOnlyIntrinsicTimeAndIssuerOrder() async throws {
        let oversizedKill = try manifest(
            version: 1,
            digestByte: 1,
            policy: .disableAll,
            issuedAt: now.addingTimeInterval(-10),
            expiresAt: now.addingTimeInterval(7_200)
        )
        let acceptedKill = try manifest(
            version: 2,
            digestByte: 2,
            policy: .disableAll,
            issuedAt: now.addingTimeInterval(-60),
            expiresAt: now.addingTimeInterval(600)
        )
        let regressedIssuer = try manifest(
            version: 3,
            digestByte: 3,
            policy: .disableAll,
            issuedAt: now.addingTimeInterval(-120),
            expiresAt: now.addingTimeInterval(600)
        )
        let harness = harness(
            verifying: [oversizedKill, acceptedKill, regressedIssuer]
        )
        let context = try context(scope: .global)
        let untrusted = try sample(
            wall: now,
            uptime: 1,
            boot: 1,
            trust: .untrusted
        )

        #expect(
            try await harness.machine.accept(
                oversizedKill,
                context: context,
                clock: untrusted
            ) == .rejected(.manifestLifetimeExceedsPolicy)
        )
        #expect(await harness.state.count == 0)
        _ = try await harness.machine.accept(
            acceptedKill,
            context: context,
            clock: try sample(wall: now, uptime: 1, boot: 1)
        )
        #expect(
            try await harness.machine.accept(
                regressedIssuer,
                context: context,
                clock: untrusted
            ) == .rejected(.issuedAtRegression)
        )
        #expect(await harness.state.value(for: .global)?.version == 2)
    }

    @Test("Expired positive falls back while sticky kill survives and lifts only higher")
    func expiredPositiveRetainsStickyDisable() async throws {
        let kill = try manifest(
            version: 5,
            digestByte: 5,
            policy: .disableAll,
            expiresAt: now.addingTimeInterval(60)
        )
        let lowerRecovery = try manifest(
            version: 4,
            digestByte: 4,
            routes: allNativeRoutes(),
            expiresAt: now.addingTimeInterval(600)
        )
        let higherRecovery = try manifest(
            version: 6,
            digestByte: 6,
            routes: allNativeRoutes(),
            expiresAt: now.addingTimeInterval(600)
        )
        let harness = harness(
            verifying: [kill, lowerRecovery, higherRecovery]
        )
        let context = try context(scope: .global)
        _ = try await harness.machine.accept(
            kill,
            context: context,
            clock: try sample(wall: now, uptime: 100, boot: 1)
        )

        let expired = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(61),
                uptime: 161,
                boot: 1
            )
        )
        #expect(
            expired.positiveAuthority
                == .requiresProductSafeFallback(.expired)
        )
        #expect(expired.stickyRestrictions.disablesAllFeatures)
        #expect(
            try await harness.machine.accept(
                lowerRecovery,
                context: context,
                clock: try sample(
                    wall: now.addingTimeInterval(61),
                    uptime: 161,
                    boot: 1
                )
            ) == .rejected(.lowerVersion)
        )
        guard case .accepted = try await harness.machine.accept(
            higherRecovery,
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(61),
                uptime: 161,
                boot: 1
            )
        ) else {
            Issue.record("Higher valid signed recovery was rejected")
            return
        }
        let recoveredState = try #require(
            await harness.state.value(for: .global)
        )
        #expect(!recoveredState.stickyRestrictions.disablesAllFeatures)
    }

    @Test("Global and exact account A/B state never cross scopes")
    func exactAccountIsolationAndDiscard() async throws {
        let accountA = try NexusRolloutAccountBinding(rawValue: "opaque_A-01")
        let accountB = try NexusRolloutAccountBinding(rawValue: "opaque_B-02")
        let global = try manifest(version: 1, digestByte: 1)
        let a = try manifest(
            version: 10,
            digestByte: 10,
            scope: .account(binding: accountA)
        )
        let b = try manifest(
            version: 20,
            digestByte: 20,
            scope: .account(binding: accountB)
        )
        let harness = harness(verifying: [global, a, b])
        let clock = try sample(wall: now, uptime: 1, boot: 1)
        _ = try await harness.machine.accept(
            global,
            context: context(scope: .global),
            clock: clock
        )
        _ = try await harness.machine.accept(
            a,
            context: context(scope: .account(binding: accountA)),
            clock: clock
        )

        let missingB = try await harness.machine.evaluate(
            context: context(scope: .account(binding: accountB)),
            clock: clock
        )
        #expect(
            missingB.positiveAuthority
                == .requiresProductSafeFallback(.noLastKnownGood)
        )
        #expect(
            try await harness.machine.accept(
                a,
                context: context(scope: .account(binding: accountB)),
                clock: clock
            ) == .rejected(.scopeMismatch)
        )

        _ = try await harness.machine.accept(
            b,
            context: context(scope: .account(binding: accountB)),
            clock: clock
        )
        try await harness.machine.discardAccountState(
            context: context(scope: .account(binding: accountA))
        )

        #expect(
            try await harness.machine.evaluate(
                context: context(scope: .account(binding: accountA)),
                clock: clock
            ).positiveAuthority
                == .requiresProductSafeFallback(.noLastKnownGood)
        )
        guard case .accepted = try await harness.machine.evaluate(
            context: context(scope: .account(binding: accountB)),
            clock: clock
        ).positiveAuthority else {
            Issue.record("Discarding A removed B")
            return
        }
        guard case .accepted = try await harness.machine.evaluate(
            context: context(scope: .global),
            clock: clock
        ).positiveAuthority else {
            Issue.record("Discarding A removed global state")
            return
        }
    }

    @Test("Crash before Keychain commit leaves bounded ignored cache debris")
    func cacheFirstCrashBoundaryAndRecovery() async throws {
        let committed = try manifest(version: 1, digestByte: 1)
        let pending = try manifest(version: 2, digestByte: 2)
        let harness = harness(verifying: [committed, pending])
        let context = try context(scope: .global)
        let clock = try sample(wall: now, uptime: 1, boot: 1)
        _ = try await harness.machine.accept(
            committed,
            context: context,
            clock: clock
        )
        await harness.state.forceConflicts(8)

        await #expect(throws: NexusRolloutAcceptanceStateError.storageConflict) {
            try await harness.machine.accept(
                pending,
                context: context,
                clock: clock
            )
        }
        let state = try #require(await harness.state.value(for: .global))
        #expect(state.version == 1)
        #expect(await harness.cache.slotCount(for: .global) == 2)

        // Evaluation trusts only the Keychain-committed digest and cleans the
        // pending orphan after re-verifying the committed envelope.
        let evaluation = try await harness.machine.evaluate(
            context: context,
            clock: clock
        )
        guard case .accepted = evaluation.positiveAuthority else {
            Issue.record("Committed LKG did not survive pre-commit crash")
            return
        }
        #expect(await harness.cache.slotCount(for: .global) == 1)
    }

    @Test("Missing/corrupt cache preserves sticky state and never advances time")
    func corruptedCacheDoesNotMutateCommittedState() async throws {
        let kill = try manifest(
            version: 1,
            digestByte: 1,
            policy: .disableAll
        )
        let harness = harness(verifying: [kill])
        let context = try context(scope: .global)
        _ = try await harness.machine.accept(
            kill,
            context: context,
            clock: try sample(wall: now, uptime: 100, boot: 1)
        )
        let before = try #require(await harness.state.value(for: .global))
        await harness.cache.forceLoadFailure(true)
        let readFailure = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(30),
                uptime: 130,
                boot: 1
            )
        )
        #expect(
            readFailure.positiveAuthority
                == .requiresProductSafeFallback(.cacheInvalid)
        )
        #expect(readFailure.stickyRestrictions.disablesAllFeatures)
        #expect(await harness.state.value(for: .global) == before)
        await harness.cache.forceLoadFailure(false)
        await harness.cache.overwrite(
            Data("corrupt-signed-envelope".utf8),
            digest: kill.payloadDigest,
            for: .global
        )

        let corrupt = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(30),
                uptime: 130,
                boot: 1
            )
        )
        #expect(
            corrupt.positiveAuthority
                == .requiresProductSafeFallback(.cacheInvalid)
        )
        #expect(corrupt.stickyRestrictions.disablesAllFeatures)
        #expect(await harness.state.value(for: .global) == before)

        await harness.cache.removeAllUnchecked(for: .global)
        let missing = try await harness.machine.evaluate(
            context: context,
            clock: try sample(
                wall: now.addingTimeInterval(30),
                uptime: 130,
                boot: 1
            )
        )
        #expect(
            missing.positiveAuthority
                == .requiresProductSafeFallback(.cacheMissing)
        )
        #expect(missing.stickyRestrictions.disablesAllFeatures)
        #expect(await harness.state.value(for: .global) == before)
    }

    @Test("Runtime environment, bundle, build and scope are exact")
    func exactRuntimeContext() async throws {
        let candidate = try manifest(version: 1, digestByte: 1)
        let harness = harness(verifying: [candidate])
        let clock = try sample(wall: now, uptime: 1, boot: 1)
        let policy = try timePolicy()

        #expect(
            try await harness.machine.accept(
                candidate,
                context: NexusRolloutAcceptanceContext(
                    environment: .staging,
                    platform: .iOS,
                    bundleID: "ru.nexus.app",
                    currentBuild: 150,
                    scope: .global,
                    timePolicy: policy
                ),
                clock: clock
            ) == .rejected(.environmentMismatch)
        )
        #expect(
            try await harness.machine.accept(
                candidate,
                context: NexusRolloutAcceptanceContext(
                    environment: .production,
                    platform: .iOS,
                    bundleID: "ru.nexus.other",
                    currentBuild: 150,
                    scope: .global,
                    timePolicy: policy
                ),
                clock: clock
            ) == .rejected(.bundleMismatch)
        )
        #expect(
            try await harness.machine.accept(
                candidate,
                context: NexusRolloutAcceptanceContext(
                    environment: .production,
                    platform: .iOS,
                    bundleID: "ru.nexus.app",
                    currentBuild: 201,
                    scope: .global,
                    timePolicy: policy
                ),
                clock: clock
            ) == .rejected(.buildNotEligible)
        )
        #expect(await harness.state.count == 0)
    }

    @Test("Staging and bundle namespaces cannot poison production watermark")
    func exactAuthorityDomainIsolation() async throws {
        let staging = try manifest(
            version: 100,
            digestByte: 100,
            environment: .staging
        )
        let production = try manifest(version: 1, digestByte: 1)
        let otherBundle = try manifest(
            version: 200,
            digestByte: 200,
            bundleID: "ru.nexus.other"
        )
        let harness = harness(verifying: [staging, production, otherBundle])
        let clock = try sample(wall: now, uptime: 1, boot: 1)
        let policy = try timePolicy()
        let stagingContext = try NexusRolloutAcceptanceContext(
            environment: .staging,
            platform: .iOS,
            bundleID: "ru.nexus.app",
            currentBuild: 150,
            scope: .global,
            timePolicy: policy
        )
        let productionContext = try context(scope: .global)
        let otherBundleContext = try NexusRolloutAcceptanceContext(
            environment: .production,
            platform: .iOS,
            bundleID: "ru.nexus.other",
            currentBuild: 150,
            scope: .global,
            timePolicy: policy
        )

        guard case .accepted = try await harness.machine.accept(
            staging,
            context: stagingContext,
            clock: clock
        ) else {
            Issue.record("Staging fixture was rejected")
            return
        }
        guard case .accepted = try await harness.machine.accept(
            production,
            context: productionContext,
            clock: clock
        ) else {
            Issue.record("Staging watermark poisoned production")
            return
        }
        guard case .accepted = try await harness.machine.accept(
            otherBundle,
            context: otherBundleContext,
            clock: clock
        ) else {
            Issue.record("Production bundle namespaces collided")
            return
        }
        #expect(await harness.state.count == 3)
    }

    private func harness(
        verifying candidates: [NexusVerifiedRolloutManifest]
    ) -> AcceptanceHarness {
        let state = MemoryRolloutStateStore()
        let cache = MemoryRolloutEnvelopeCache()
        return AcceptanceHarness(
            state: state,
            cache: cache,
            machine: NexusRolloutAcceptanceStateMachine(
                stateStore: state,
                envelopeCache: cache,
                cacheVerifier: FixtureCachedEnvelopeVerifier(
                    candidates: candidates
                )
            )
        )
    }

    private func context(
        scope: NexusRolloutScope
    ) throws -> NexusRolloutAcceptanceContext {
        try NexusRolloutAcceptanceContext(
            environment: .production,
            platform: .iOS,
            bundleID: "ru.nexus.app",
            currentBuild: 150,
            scope: scope,
            timePolicy: timePolicy()
        )
    }

    private func timePolicy() throws -> NexusRolloutTimePolicy {
        try NexusRolloutTimePolicy(
            maximumManifestLifetime: 3_600,
            maximumFutureIssuedAtSkew: 30,
            maximumSameBootWallClockDrift: 2,
            maximumCrossBootWallClockRollback: 1,
            maximumCrossBootWallClockAdvance: 86_400
        )
    }

    private func sample(
        wall: Date,
        uptime: TimeInterval,
        boot: UInt8,
        trust: NexusRolloutClockSample.WallClockTrust = .trusted
    ) throws -> NexusRolloutClockSample {
        try NexusRolloutClockSample(
            wallTime: wall,
            systemUptime: uptime,
            bootSessionIdentifier: NexusRolloutBootSessionIdentifier(
                bytes: Data(repeating: boot, count: 32)
            ),
            wallClockTrust: trust
        )
    }

    private func manifest(
        version: UInt64,
        digestByte: UInt8,
        scope: NexusRolloutScope = .global,
        environment: NexusRolloutEnvironment = .production,
        bundleID: String = "ru.nexus.app",
        policy: NexusRolloutPolicy = .normal,
        routes: [NexusFeature: FeatureRoute] = [.nativeAuthV1: .native],
        issuedAt: Date? = nil,
        expiresAt: Date? = nil
    ) throws -> NexusVerifiedRolloutManifest {
        let manifest = try NexusRolloutManifest(
            version: version,
            manifestID: UUID(uuid: (
                0x01, 0x23, 0x45, 0x67,
                0x89, 0xAB,
                0x4C, 0xDE,
                0x8F, 0xAB,
                0x01, 0x23, 0x45, 0x67, 0x89, digestByte
            )),
            environment: environment,
            platform: .iOS,
            bundleID: bundleID,
            minimumBuild: 100,
            maximumBuild: 200,
            scope: scope,
            issuedAt: issuedAt ?? now.addingTimeInterval(-60),
            expiresAt: expiresAt ?? now.addingTimeInterval(600),
            policy: policy,
            featureRoutes: routes
        )
        return NexusVerifiedRolloutManifest(
            keyID: "test-key-\(digestByte)",
            payloadDigest: try NexusRolloutPayloadDigest(
                bytes: Data(repeating: digestByte, count: 32)
            ),
            manifest: manifest,
            signedEnvelopeBytes: Data(
                "signed-envelope-v\(version)-d\(digestByte)".utf8
            )
        )
    }

    private func allNativeRoutes() -> [NexusFeature: FeatureRoute] {
        Dictionary(
            uniqueKeysWithValues: NexusFeature.allCases.map {
                ($0, FeatureRoute.native)
            }
        )
    }
}

private struct AcceptanceHarness {
    let state: MemoryRolloutStateStore
    let cache: MemoryRolloutEnvelopeCache
    let machine: NexusRolloutAcceptanceStateMachine
}

private struct FixtureCachedEnvelopeVerifier:
    NexusRolloutCachedEnvelopeVerifying
{
    let candidates: [Data: NexusVerifiedRolloutManifest]

    init(candidates: [NexusVerifiedRolloutManifest]) {
        self.candidates = Dictionary(
            uniqueKeysWithValues: candidates.map {
                ($0.signedEnvelopeBytes, $0)
            }
        )
    }

    func verifyCachedEnvelope(
        _ envelope: Data
    ) throws -> NexusVerifiedRolloutManifest {
        guard let candidate = candidates[envelope] else {
            throw NexusRolloutRejection.invalidSignature
        }
        return candidate
    }
}

private actor MemoryRolloutStateStore: NexusRolloutMonotonicStateStoring {
    private var values: [
        NexusRolloutAuthorityDomain: NexusRolloutCommittedState
    ] = [:]
    private var remainingForcedConflicts = 0

    var count: Int { values.count }

    func value(for scope: NexusRolloutScope) -> NexusRolloutCommittedState? {
        values[acceptanceTestDomain(scope)]
    }

    func forceConflicts(_ count: Int) {
        remainingForcedConflicts = count
    }

    func load(
        for domain: NexusRolloutAuthorityDomain
    ) -> NexusRolloutCommittedState? {
        values[domain]
    }

    func compareAndSwap(
        _ next: NexusRolloutCommittedState,
        expected: NexusRolloutCommittedState?,
        for domain: NexusRolloutAuthorityDomain
    ) -> Bool {
        if remainingForcedConflicts > 0 {
            remainingForcedConflicts -= 1
            return false
        }
        guard values[domain] == expected else { return false }
        values[domain] = next
        return true
    }

    func remove(for domain: NexusRolloutAuthorityDomain) {
        values[domain] = nil
    }
}

private actor MemoryRolloutEnvelopeCache: NexusRolloutEnvelopeCaching {
    private var slots: [
        NexusRolloutAuthorityDomain: [NexusRolloutPayloadDigest: Data]
    ] = [:]
    private var loadMustFail = false

    func store(
        _ signedEnvelope: Data,
        digest: NexusRolloutPayloadDigest,
        for domain: NexusRolloutAuthorityDomain
    ) {
        slots[domain, default: [:]][digest] = signedEnvelope
    }

    func load(
        digest: NexusRolloutPayloadDigest,
        for domain: NexusRolloutAuthorityDomain
    ) throws -> Data? {
        if loadMustFail { throw NexusRolloutStorageError.fileSystem }
        return slots[domain]?[digest]
    }

    func removeAll(
        except digest: NexusRolloutPayloadDigest?,
        for domain: NexusRolloutAuthorityDomain
    ) {
        guard let digest else {
            slots[domain] = nil
            return
        }
        let kept = slots[domain]?[digest]
        slots[domain] = kept.map { [digest: $0] } ?? [:]
    }

    func overwrite(
        _ data: Data,
        digest: NexusRolloutPayloadDigest,
        for scope: NexusRolloutScope
    ) {
        slots[acceptanceTestDomain(scope), default: [:]][digest] = data
    }

    func forceLoadFailure(_ enabled: Bool) {
        loadMustFail = enabled
    }

    func removeAllUnchecked(for scope: NexusRolloutScope) {
        slots[acceptanceTestDomain(scope)] = nil
    }

    func slotCount(for scope: NexusRolloutScope) -> Int {
        slots[acceptanceTestDomain(scope)]?.count ?? 0
    }
}

private func acceptanceTestDomain(
    _ scope: NexusRolloutScope
) -> NexusRolloutAuthorityDomain {
    NexusRolloutAuthorityDomain(
        environment: .production,
        platform: .iOS,
        bundleID: "ru.nexus.app",
        scope: scope
    )
}
