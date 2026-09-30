import Foundation
import NexusCore
import Security
import Testing
@testable import NexusRollout

@Suite("Protected rollout cache and monotonic record")
struct RemoteRolloutCacheTests {
    @Test("Cache construction rejects every non-file URL")
    func nonFileCacheRootIsRejected() throws {
        let remoteRoot = try #require(
            URL(string: "https://rollout.invalid/cache")
        )
        #expect(throws: NexusRolloutStorageError.unsafeStorage) {
            _ = try NexusProtectedRolloutEnvelopeCache(root: remoteRoot)
        }
    }

    @Test("Scope paths are opaque, exact-digest, private and account isolated")
    func protectedOpaqueFileCache() async throws {
        let fixture = try TemporaryRolloutCacheFixture()
        defer { fixture.remove() }
        let cache = try NexusProtectedRolloutEnvelopeCache(
            root: fixture.cacheRoot
        )
        let accountSecret = "account-super-secret-A_20260810"
        let account = try NexusRolloutAccountBinding(rawValue: accountSecret)
        let other = try NexusRolloutAccountBinding(rawValue: "opaque-B_20260810")
        let scope = NexusRolloutScope.account(binding: account)
        let domain = cacheTestDomain(scope)
        let otherDomain = cacheTestDomain(.account(binding: other))
        let digest = try payloadDigest(0xA1)
        let envelope = Data("signed-envelope-account-A".utf8)

        try await cache.store(envelope, digest: digest, for: domain)
        #expect(try await cache.load(digest: digest, for: domain) == envelope)
        #expect(
            try await cache.load(
                digest: digest,
                for: otherDomain
            ) == nil
        )

        let token = NexusRolloutAuthorityStorageToken(
            domain: domain
        ).lowercaseHex
        #expect(token.utf8.count == 64)
        #expect(!token.localizedCaseInsensitiveContains(accountSecret))
        let directory = fixture.cacheRoot.appendingPathComponent(token)
        let slot = directory.appendingPathComponent(digest.lowercaseHex)
        #expect(FileManager.default.fileExists(atPath: slot.path))
        #expect(!slot.path.localizedCaseInsensitiveContains(accountSecret))

        let directoryAttributes = try FileManager.default
            .attributesOfItem(atPath: directory.path)
        let fileAttributes = try FileManager.default
            .attributesOfItem(atPath: slot.path)
        #expect(
            (directoryAttributes[FileAttributeKey.posixPermissions]
                as? NSNumber)?.intValue
                == 0o700
        )
        #expect(
            (fileAttributes[FileAttributeKey.posixPermissions]
                as? NSNumber)?.intValue
                == 0o600
        )
        #if os(iOS)
        #expect(
            try directory.resourceValues(
                forKeys: [.isExcludedFromBackupKey]
            ).isExcludedFromBackup == true
        )
        #expect(
            try slot.resourceValues(
                forKeys: [.isExcludedFromBackupKey]
            ).isExcludedFromBackup == true
        )
        #endif

        // Read-time validation repairs backup exclusion before returning LKG.
        var mutableSlot = slot
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try mutableSlot.setResourceValues(values)
        #expect(try await cache.load(digest: digest, for: domain) == envelope)
        #if os(iOS)
        #expect(
            try slot.resourceValues(
                forKeys: [.isExcludedFromBackupKey]
            ).isExcludedFromBackup == true
        )
        #endif
    }

    @Test("Orphan cleanup retains one exact committed digest")
    func boundedOrphanCleanup() async throws {
        let fixture = try TemporaryRolloutCacheFixture()
        defer { fixture.remove() }
        let cache = try NexusProtectedRolloutEnvelopeCache(
            root: fixture.cacheRoot
        )
        let domain = cacheTestDomain(.global)
        let first = try payloadDigest(1)
        let second = try payloadDigest(2)
        let third = try payloadDigest(3)

        try await cache.store(Data([1]), digest: first, for: domain)
        try await cache.store(Data([2]), digest: second, for: domain)
        try await cache.store(Data([3]), digest: third, for: domain)
        try await cache.removeAll(except: second, for: domain)

        #expect(try await cache.load(digest: first, for: domain) == nil)
        #expect(try await cache.load(digest: second, for: domain) == Data([2]))
        #expect(try await cache.load(digest: third, for: domain) == nil)
        let directory = fixture.cacheRoot.appendingPathComponent(
            NexusRolloutAuthorityStorageToken(domain: domain).lowercaseHex
        )
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: directory.path)
                == [second.lowercaseHex]
        )
    }

    @Test("Authority cache namespaces isolate environment and bundle after reopen")
    func authorityNamespaceIsolationAndReopen() async throws {
        let fixture = try TemporaryRolloutCacheFixture()
        defer { fixture.remove() }
        let digest = try payloadDigest(0x44)
        let production = cacheTestDomain(.global)
        let staging = cacheTestDomain(
            .global,
            environment: .staging
        )
        let otherBundle = cacheTestDomain(
            .global,
            bundleID: "ru.nexus.other"
        )
        let domains = [production, staging, otherBundle]
        #expect(
            Set(
                domains.map {
                    NexusRolloutAuthorityStorageToken(domain: $0).lowercaseHex
                }
            ).count == domains.count
        )

        let cache = try NexusProtectedRolloutEnvelopeCache(
            root: fixture.cacheRoot
        )
        try await cache.store(Data("production".utf8), digest: digest, for: production)
        try await cache.store(Data("staging".utf8), digest: digest, for: staging)
        try await cache.store(Data("other-bundle".utf8), digest: digest, for: otherBundle)

        let reopened = try NexusProtectedRolloutEnvelopeCache(
            root: fixture.cacheRoot
        )
        #expect(
            try await reopened.load(digest: digest, for: production)
                == Data("production".utf8)
        )
        #expect(
            try await reopened.load(digest: digest, for: staging)
                == Data("staging".utf8)
        )
        #expect(
            try await reopened.load(digest: digest, for: otherBundle)
                == Data("other-bundle".utf8)
        )
    }

    @Test("Foreign and symlink entries block cleanup without deleting evidence")
    func hostileCleanupEntriesAreNotFollowedOrPartiallyDeleted() async throws {
        let fixture = try TemporaryRolloutCacheFixture()
        defer { fixture.remove() }
        let cache = try NexusProtectedRolloutEnvelopeCache(
            root: fixture.cacheRoot
        )
        let domain = cacheTestDomain(.global)
        let digest = try payloadDigest(4)
        try await cache.store(Data([4]), digest: digest, for: domain)
        let directory = fixture.cacheRoot.appendingPathComponent(
            NexusRolloutAuthorityStorageToken(domain: domain).lowercaseHex
        )
        let slot = directory.appendingPathComponent(digest.lowercaseHex)
        let foreign = directory.appendingPathComponent("foreign-file")
        #expect(
            FileManager.default.createFile(
                atPath: foreign.path,
                contents: Data("foreign".utf8),
                attributes: [.posixPermissions: NSNumber(value: 0o600)]
            )
        )

        await #expect(throws: NexusRolloutStorageError.unsafeStorage) {
            try await cache.removeAll(except: nil, for: domain)
        }
        #expect(FileManager.default.fileExists(atPath: slot.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        try FileManager.default.removeItem(at: foreign)

        let external = fixture.root.appendingPathComponent("external")
        try Data("must-survive".utf8).write(to: external)
        let symlink = directory.appendingPathComponent(
            ".pending-01234567-89ab-4cde-8fab-0123456789ab"
        )
        try FileManager.default.createSymbolicLink(
            at: symlink,
            withDestinationURL: external
        )
        await #expect(throws: NexusRolloutStorageError.unsafeStorage) {
            try await cache.removeAll(except: nil, for: domain)
        }
        #expect(FileManager.default.fileExists(atPath: slot.path))
        #expect(try Data(contentsOf: external) == Data("must-survive".utf8))
        #expect(
            try symlink.resourceValues(
                forKeys: [URLResourceKey.isSymbolicLinkKey]
            )
                .isSymbolicLink == true
        )
    }

    @Test("fsync failure aborts before the Keychain commit boundary")
    func durabilityFailurePreventsStateCommit() async throws {
        let fixture = try TemporaryRolloutCacheFixture()
        defer { fixture.remove() }
        let durability = FailingFileDurabilitySynchronizer()
        let cache = try NexusProtectedRolloutEnvelopeCache(
            root: fixture.cacheRoot,
            durabilitySynchronizer: durability
        )
        let state = CacheBoundaryStateStore()
        let now = Date(timeIntervalSince1970: 1_786_354_800)
        let candidate = try verifiedManifest(now: now)
        let machine = NexusRolloutAcceptanceStateMachine(
            stateStore: state,
            envelopeCache: cache,
            cacheVerifier: CacheBoundaryVerifier(candidate: candidate)
        )
        let context = try NexusRolloutAcceptanceContext(
            environment: .production,
            platform: .iOS,
            bundleID: "ru.nexus.app",
            currentBuild: 150,
            scope: .global,
            timePolicy: NexusRolloutTimePolicy(
                maximumManifestLifetime: 3_600,
                maximumFutureIssuedAtSkew: 30,
                maximumSameBootWallClockDrift: 2,
                maximumCrossBootWallClockRollback: 1,
                maximumCrossBootWallClockAdvance: 86_400
            )
        )
        let sample = try NexusRolloutClockSample(
            wallTime: now,
            systemUptime: 100,
            bootSessionIdentifier: NexusRolloutBootSessionIdentifier(
                bytes: Data(repeating: 1, count: 32)
            ),
            wallClockTrust: .trusted
        )

        await #expect(throws: NexusRolloutStorageError.fileSystem) {
            try await machine.accept(
                candidate,
                context: context,
                clock: sample
            )
        }
        #expect(await state.commitAttempts == 0)
        #expect(await state.value == nil)
    }

    @Test("Canonical monotonic record round-trips and rejects mutation/scope swap")
    func canonicalMonotonicRecord() throws {
        let scopeA = NexusRolloutScope.global
        let scopeB = NexusRolloutScope.account(
            binding: try NexusRolloutAccountBinding(rawValue: "opaque-B_01")
        )
        let tokenA = NexusRolloutAuthorityStorageToken(
            domain: cacheTestDomain(scopeA)
        )
        let state = try committedState()
        let encoded = try NexusRolloutMonotonicRecordCodec.encode(
            state,
            authorityToken: tokenA
        )

        #expect(
            try NexusRolloutMonotonicRecordCodec.decode(
                encoded,
                expectedAuthorityToken: tokenA
            ) == state
        )
        #expect(throws: NexusRolloutStorageError.corruptMonotonicRecord) {
            try NexusRolloutMonotonicRecordCodec.decode(
                Data([0x20]) + encoded,
                expectedAuthorityToken: tokenA
            )
        }
        #expect(throws: NexusRolloutStorageError.corruptMonotonicRecord) {
            let text = try #require(String(data: encoded, encoding: .utf8))
            let mutated = Data(
                text.dropLast().appending(",\"unknown\":true}").utf8
            )
            _ = try NexusRolloutMonotonicRecordCodec.decode(
                mutated,
                expectedAuthorityToken: tokenA
            )
        }
        #expect(throws: NexusRolloutStorageError.corruptMonotonicRecord) {
            try NexusRolloutMonotonicRecordCodec.decode(
                encoded,
                expectedAuthorityToken:
                    NexusRolloutAuthorityStorageToken(
                        domain: cacheTestDomain(scopeB)
                    )
            )
        }
        #expect(throws: NexusRolloutStorageError.oversizedMonotonicRecord) {
            try NexusRolloutMonotonicRecordCodec.decode(
                Data(repeating: 0x20, count: 8 * 1_024 + 1),
                expectedAuthorityToken: tokenA
            )
        }
    }

    @Test("Committed-state and codec invariants reject impossible trust records")
    func committedStateInvariantValidation() throws {
        let wall = Date(timeIntervalSince1970: 1_786_354_800)
        let digest = try payloadDigest(9)
        let identifier = try NexusRolloutBootSessionIdentifier(
            bytes: Data(repeating: 9, count: 32)
        )
        let validAnchor = NexusRolloutTrustedTimeAnchor(
            bootSessionIdentifier: identifier,
            bootObservedWallTime: wall,
            bootTrustedWallTime: wall,
            latestTrustedWallTimeFloor: wall,
            bootSystemUptime: 100
        )

        #expect(throws: NexusRolloutAcceptanceStateError.corruptMonotonicState) {
            _ = try NexusRolloutCommittedState(
                version: 1,
                payloadDigest: digest,
                issuedAt: wall.addingTimeInterval(-60),
                expiresAt: wall.addingTimeInterval(600),
                stickyRestrictions: .none,
                positiveTimeWasValidated: true,
                trustedTimeAnchor: nil
            )
        }
        #expect(throws: NexusRolloutAcceptanceStateError.corruptMonotonicState) {
            _ = try NexusRolloutCommittedState(
                version: 1,
                payloadDigest: digest,
                issuedAt: wall.addingTimeInterval(-60),
                expiresAt: wall.addingTimeInterval(600),
                stickyRestrictions: .none,
                positiveTimeWasValidated: true,
                trustedTimeAnchor: NexusRolloutTrustedTimeAnchor(
                    bootSessionIdentifier: identifier,
                    bootObservedWallTime: wall,
                    bootTrustedWallTime: wall,
                    latestTrustedWallTimeFloor:
                        wall.addingTimeInterval(-1),
                    bootSystemUptime: 100
                )
            )
        }
        #expect(throws: NexusRolloutAcceptanceStateError.corruptMonotonicState) {
            _ = try NexusRolloutCommittedState(
                version: 1,
                payloadDigest: digest,
                issuedAt: wall.addingTimeInterval(-60),
                expiresAt: wall.addingTimeInterval(600),
                stickyRestrictions: NexusRolloutStickyRestrictions(
                    disablesAllFeatures: true,
                    disabledFeatures: [.nativeCallsV1]
                ),
                positiveTimeWasValidated: true,
                trustedTimeAnchor: validAnchor
            )
        }

        let token = NexusRolloutAuthorityStorageToken(
            domain: cacheTestDomain(.global)
        )
        let encoded = try NexusRolloutMonotonicRecordCodec.encode(
            committedState(),
            authorityToken: token
        )
        let mutations: [(inout [String: Any]) -> Void] = [
            { record in
                record["positiveTimeWasValidated"] = true
                record["trustedTimeAnchor"] = NSNull()
            },
            { record in
                guard var anchor = record["trustedTimeAnchor"]
                    as? [String: Any]
                else { return }
                anchor["latestTrustedWallTimeFloor"] =
                    wall.addingTimeInterval(-1).timeIntervalSince1970
                record["trustedTimeAnchor"] = anchor
            },
            { record in
                record["disablesAllFeatures"] = true
                record["disabledFeatures"] = [NexusFeature.nativeCallsV1.rawValue]
            },
        ]
        for mutation in mutations {
            let mutated = try mutateCanonicalRecord(encoded, mutation: mutation)
            #expect(throws: NexusRolloutStorageError.corruptMonotonicRecord) {
                _ = try NexusRolloutMonotonicRecordCodec.decode(
                    mutated,
                    expectedAuthorityToken: token
                )
            }
        }
    }

    @Test("Keychain accessibility values are normalized and fail closed")
    func keychainAttributeNormalization() {
        let expected = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #expect(
            NexusKeychainRolloutMonotonicStateStore
                .matchesExpectedAccessibility(expected as String)
        )
        #expect(
            NexusKeychainRolloutMonotonicStateStore
                .matchesExpectedAccessibility(expected)
        )
        #expect(
            !NexusKeychainRolloutMonotonicStateStore
                .matchesExpectedAccessibility(kSecAttrAccessibleWhenUnlocked)
        )
        #expect(
            NexusKeychainRolloutMonotonicStateStore
                .isExplicitlyNonSynchronizable(nil)
        )
        #expect(
            NexusKeychainRolloutMonotonicStateStore
                .isExplicitlyNonSynchronizable(false)
        )
        #expect(
            NexusKeychainRolloutMonotonicStateStore
                .isExplicitlyNonSynchronizable(NSNumber(value: false))
        )
        #expect(
            !NexusKeychainRolloutMonotonicStateStore
                .isExplicitlyNonSynchronizable(true)
        )
        #expect(
            !NexusKeychainRolloutMonotonicStateStore
                .isExplicitlyNonSynchronizable("false")
        )
    }

    private func payloadDigest(
        _ byte: UInt8
    ) throws -> NexusRolloutPayloadDigest {
        try NexusRolloutPayloadDigest(bytes: Data(repeating: byte, count: 32))
    }

    private func committedState() throws -> NexusRolloutCommittedState {
        let wall = Date(timeIntervalSince1970: 1_786_354_800)
        return try NexusRolloutCommittedState(
            version: 7,
            payloadDigest: payloadDigest(7),
            issuedAt: wall.addingTimeInterval(-60),
            expiresAt: wall.addingTimeInterval(600),
            stickyRestrictions: NexusRolloutStickyRestrictions(
                disablesAllFeatures: false,
                disabledFeatures: [.nativeCallsV1, .nativeStoriesV1]
            ),
            positiveTimeWasValidated: true,
            trustedTimeAnchor: NexusRolloutTrustedTimeAnchor(
                bootSessionIdentifier: try NexusRolloutBootSessionIdentifier(
                    bytes: Data(repeating: 9, count: 32)
                ),
                bootObservedWallTime: wall,
                bootTrustedWallTime: wall,
                latestTrustedWallTimeFloor: wall,
                bootSystemUptime: 123.5
            )
        )
    }

    private func verifiedManifest(
        now: Date
    ) throws -> NexusVerifiedRolloutManifest {
        let manifest = try NexusRolloutManifest(
            version: 1,
            manifestID: UUID(
                uuidString: "01234567-89ab-4cde-8fab-0123456789ab"
            )!,
            environment: .production,
            platform: .iOS,
            bundleID: "ru.nexus.app",
            minimumBuild: 100,
            maximumBuild: 200,
            scope: .global,
            issuedAt: now.addingTimeInterval(-60),
            expiresAt: now.addingTimeInterval(600),
            policy: .normal,
            featureRoutes: [.nativeAuthV1: .native]
        )
        return NexusVerifiedRolloutManifest(
            keyID: "cache-boundary-test",
            payloadDigest: try payloadDigest(1),
            manifest: manifest,
            signedEnvelopeBytes: Data("cache-boundary-envelope".utf8)
        )
    }

    private func mutateCanonicalRecord(
        _ encoded: Data,
        mutation: (inout [String: Any]) -> Void
    ) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: encoded)
        var values = try #require(object as? [String: Any])
        mutation(&values)
        return try JSONSerialization.data(
            withJSONObject: values,
            options: [.sortedKeys]
        )
    }
}

private struct TemporaryRolloutCacheFixture {
    let root: URL
    let cacheRoot: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-rollout-cache-tests-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        cacheRoot = root.appendingPathComponent("cache", isDirectory: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private struct FailingFileDurabilitySynchronizer:
    NexusRolloutFileDurabilitySynchronizing
{
    func synchronizeFile(at _: URL) throws {
        throw NexusRolloutStorageError.fileSystem
    }

    func synchronizeDirectory(at _: URL) throws {}
}

private actor CacheBoundaryStateStore: NexusRolloutMonotonicStateStoring {
    private(set) var value: NexusRolloutCommittedState?
    private(set) var commitAttempts = 0

    func load(
        for _: NexusRolloutAuthorityDomain
    ) -> NexusRolloutCommittedState? {
        value
    }

    func compareAndSwap(
        _ next: NexusRolloutCommittedState,
        expected: NexusRolloutCommittedState?,
        for _: NexusRolloutAuthorityDomain
    ) -> Bool {
        commitAttempts += 1
        guard value == expected else { return false }
        value = next
        return true
    }

    func remove(for _: NexusRolloutAuthorityDomain) {
        value = nil
    }
}

private func cacheTestDomain(
    _ scope: NexusRolloutScope,
    environment: NexusRolloutEnvironment = .production,
    bundleID: String = "ru.nexus.app"
) -> NexusRolloutAuthorityDomain {
    NexusRolloutAuthorityDomain(
        environment: environment,
        platform: .iOS,
        bundleID: bundleID,
        scope: scope
    )
}

private struct CacheBoundaryVerifier: NexusRolloutCachedEnvelopeVerifying {
    let candidate: NexusVerifiedRolloutManifest

    func verifyCachedEnvelope(
        _ envelope: Data
    ) throws -> NexusVerifiedRolloutManifest {
        guard envelope == candidate.signedEnvelopeBytes else {
            throw NexusRolloutRejection.invalidSignature
        }
        return candidate
    }
}
