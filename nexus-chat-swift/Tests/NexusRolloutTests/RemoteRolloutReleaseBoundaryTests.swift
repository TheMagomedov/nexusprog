import Foundation
import NexusCore
import Testing
@testable import NexusRollout

@Suite("Remote rollout release/privacy boundary")
struct RemoteRolloutReleaseBoundaryTests {
    @Test("Trust tokens redact descriptions, debug strings, dump and mirrors")
    func trustTokensDoNotReflectPolicyMaterial() throws {
        let accountSecret = "account_release_boundary_secret_20260810"
        let envelopeSecret = "signature-envelope-release-secret-20260810"
        let keySecret = "kid-release-boundary-secret-20260810"
        let binding = try NexusRolloutAccountBinding(rawValue: accountSecret)
        let accountScope = NexusRolloutScope.account(binding: binding)
        let manifest = try NexusRolloutManifest(
            version: 42,
            manifestID: UUID(
                uuidString: "fedcba98-7654-4cba-8fed-cba987654321"
            )!,
            environment: .production,
            platform: .iOS,
            bundleID: "ru.nexus.release-boundary",
            minimumBuild: 1,
            maximumBuild: 999,
            scope: accountScope,
            issuedAt: Date(timeIntervalSince1970: 1_786_354_800),
            expiresAt: Date(timeIntervalSince1970: 1_786_441_200),
            policy: .normal,
            featureRoutes: [
                .nativeGiftsV1: .canary,
                .nativeCallsV1: .disabled,
            ]
        )
        let verified = NexusVerifiedRolloutManifest(
            keyID: keySecret,
            payloadDigest: try NexusRolloutPayloadDigest(
                bytes: Data(repeating: 0xA5, count: 32)
            ),
            manifest: manifest,
            signedEnvelopeBytes: Data(envelopeSecret.utf8)
        )
        let timePolicy = try NexusRolloutTimePolicy(
            maximumManifestLifetime: 172_800,
            maximumFutureIssuedAtSkew: 60,
            maximumSameBootWallClockDrift: 60,
            maximumCrossBootWallClockRollback: 60,
            maximumCrossBootWallClockAdvance: 86_400
        )
        let context = try NexusRolloutAcceptanceContext(
            environment: .production,
            platform: .iOS,
            bundleID: manifest.bundleID,
            currentBuild: 100,
            scope: accountScope,
            timePolicy: timePolicy
        )
        let accepted = NexusAcceptedRolloutManifest(
            verified: verified,
            context: context
        )
        let secrets = [
            accountSecret,
            envelopeSecret,
            keySecret,
            manifest.bundleID,
            NexusFeature.nativeGiftsV1.rawValue,
            manifest.manifestID.uuidString.lowercased(),
        ]

        try assertRedacted(binding, secrets: secrets)
        try assertRedacted(accountScope, secrets: secrets)
        try assertRedacted(manifest, secrets: secrets)
        try assertRedacted(context, secrets: secrets)
        try assertRedacted(verified, secrets: secrets)
        try assertRedacted(accepted, secrets: secrets)
    }

    private func assertRedacted<T>(
        _ value: T,
        secrets: [String]
    ) throws {
        let description = String(describing: value)
        let debugDescription = String(reflecting: value)
        var dumped = ""
        dump(value, to: &dumped)
        let mirror = Mirror(reflecting: value)
        let mirrorText = mirror.children.map { child in
            "\(child.label ?? "")=\(String(reflecting: child.value))"
        }.joined(separator: ";")

        #expect(description.lowercased().contains("redacted"))
        #expect(debugDescription.lowercased().contains("redacted"))
        #expect(dumped.lowercased().contains("redacted"))

        for secret in secrets {
            #expect(!description.localizedCaseInsensitiveContains(secret))
            #expect(!debugDescription.localizedCaseInsensitiveContains(secret))
            #expect(!dumped.localizedCaseInsensitiveContains(secret))
            #expect(!mirrorText.localizedCaseInsensitiveContains(secret))
        }
    }
}
