import CryptoKit
import Foundation
import NexusCore
import Testing
@testable import NexusRollout

@Suite("Strict signed rollout envelope")
struct RemoteRolloutParserTests {
    @Test("A domain-separated Ed25519 fixture yields one typed trust token")
    func validFixture() throws {
        let fixture = try RolloutFixture()
        let payload = fixture.validPayload()
        let envelope = try fixture.envelope(payload: payload)

        let verified = try fixture.verifier.verify(envelopeData: envelope)

        #expect(
            NexusRolloutEnvelopeVerifier.signatureDomain
                == Data("NEXUS-ROLLOUT-MANIFEST-V1\0".utf8)
        )
        #expect(verified.keyID == RolloutFixture.keyID)
        #expect(verified.signedEnvelopeBytes == envelope)
        #expect(verified.manifest.version == 7)
        #expect(
            verified.manifest.manifestID.uuidString.lowercased()
                == "01234567-89ab-4cde-8fab-0123456789ab"
        )
        #expect(verified.manifest.environment == .production)
        #expect(verified.manifest.platform == .iOS)
        #expect(verified.manifest.bundleID == "ru.nexus.app")
        #expect(verified.manifest.minimumBuild == 100)
        #expect(verified.manifest.maximumBuild == 200)
        #expect(verified.manifest.scope == .global)
        #expect(verified.manifest.policy == .normal)
        #expect(verified.manifest.route(for: .nativeAuthV1) == .native)
        #expect(verified.manifest.route(for: .nativeSettingsV1) == .disabled)
        #expect(
            verified.payloadDigest.bytes
                == Data(SHA256.hash(data: payload))
        )
        #expect(String(describing: verified) == "NexusVerifiedRolloutManifest(redacted)")
        #expect(String(reflecting: verified) == "NexusVerifiedRolloutManifest(redacted)")
        #expect(Array(Mirror(reflecting: verified).children).isEmpty)
    }

    @Test("Public construction remains fail-closed without a production key")
    func productionKeyIsUnavailable() throws {
        let fixture = try RolloutFixture()
        let envelope = try fixture.envelope(payload: fixture.validPayload())

        #expect(throws: NexusRolloutRejection.signingKeyUnavailable) {
            try NexusRolloutEnvelopeVerifier().verify(envelopeData: envelope)
        }
    }

    @Test("Signature verification precedes policy decoding and binds the domain")
    func signatureOrderAndDomain() throws {
        let fixture = try RolloutFixture()
        let malformedPayload = Data("{".utf8)
        let validlySignedMalformed = try fixture.envelope(
            payload: malformedPayload
        )
        #expect(throws: NexusRolloutRejection.malformedJSON) {
            try fixture.verifier.verify(envelopeData: validlySignedMalformed)
        }

        let payload = fixture.validPayload()
        let payloadOnlySignature = try fixture.privateKey.signature(for: payload)
        let wrongDomainEnvelope = fixture.envelope(
            payload: payload,
            signature: payloadOnlySignature
        )
        #expect(throws: NexusRolloutRejection.invalidSignature) {
            try fixture.verifier.verify(envelopeData: wrongDomainEnvelope)
        }

        var semanticallyEquivalentPayload = payload
        semanticallyEquivalentPayload.append(0x20)
        let staleExactBytesSignature = fixture.envelope(
            payload: semanticallyEquivalentPayload,
            signature: try fixture.signature(payload: payload)
        )
        #expect(throws: NexusRolloutRejection.invalidSignature) {
            try fixture.verifier.verify(
                envelopeData: staleExactBytesSignature
            )
        }

        var invalidSignature = Data(repeating: 0, count: 64)
        invalidSignature[0] = 1
        let invalidlySignedMalformed = fixture.envelope(
            payload: malformedPayload,
            signature: invalidSignature
        )
        #expect(throws: NexusRolloutRejection.invalidSignature) {
            try fixture.verifier.verify(envelopeData: invalidlySignedMalformed)
        }
    }

    @Test("Envelope is exact, bounded and duplicate-key hostile")
    func strictEnvelopeShape() throws {
        let fixture = try RolloutFixture()
        let valid = try fixture.envelope(payload: fixture.validPayload())
        let text = try #require(String(data: valid, encoding: .utf8))

        var exactLimit = valid
        exactLimit.append(
            Data(
                repeating: 0x20,
                count: NexusRolloutLimits.maximumEnvelopeByteCount
                    - valid.count
            )
        )
        let exactLimitVerified = try fixture.verifier.verify(
            envelopeData: exactLimit
        )
        #expect(exactLimitVerified.signedEnvelopeBytes == exactLimit)

        #expect(throws: NexusRolloutRejection.envelopeTooLarge) {
            _ = try fixture.verifier.verify(
                envelopeData: Data(
                    repeating: 0x20,
                    count: NexusRolloutLimits.maximumEnvelopeByteCount + 1
                )
            )
        }
        #expect(throws: NexusRolloutRejection.unknownField) {
            try fixture.verifier.verify(
                envelopeData: Data(
                    text.dropLast().appending(",\"extra\":\"x\"}").utf8
                )
            )
        }
        #expect(throws: NexusRolloutRejection.missingField) {
            let missing = "{\"schema\":\"nexus.rollout.envelope.v1\","
                + "\"kid\":\"\(RolloutFixture.keyID)\","
                + "\"payload\":\"\(RolloutFixture.base64URL(fixture.validPayload()))\"}"
            _ = try fixture.verifier.verify(envelopeData: Data(missing.utf8))
        }
        #expect(throws: NexusRolloutRejection.duplicateField) {
            let duplicate = text.replacingOccurrences(
                of: "{\"schema\":",
                with: "{\"schema\":\"nexus.rollout.envelope.v1\",\"schema\":"
            )
            _ = try fixture.verifier.verify(envelopeData: Data(duplicate.utf8))
        }
        #expect(throws: NexusRolloutRejection.duplicateField) {
            let escapedDuplicate = text.replacingOccurrences(
                of: "{\"schema\":",
                with: "{\"\\u0073chema\":\"nexus.rollout.envelope.v1\",\"schema\":"
            )
            _ = try fixture.verifier.verify(
                envelopeData: Data(escapedDuplicate.utf8)
            )
        }
        #expect(throws: NexusRolloutRejection.invalidUTF8) {
            try fixture.verifier.verify(envelopeData: Data([0x7B, 0xFF, 0x7D]))
        }
    }

    @Test("Key ID and base64url encodings are canonical")
    func canonicalTransportStrings() throws {
        let fixture = try RolloutFixture()
        let payload = fixture.validPayload()
        let signature = try fixture.signature(payload: payload)

        for keyID in [
            "-leading",
            "trailing_",
            "has space",
            "ключ",
            "",
            "k" + String(repeating: "x", count: 64),
        ] {
            let envelope = fixture.envelope(
                payload: payload,
                signature: signature,
                keyID: keyID
            )
            #expect(throws: NexusRolloutRejection.invalidKeyID) {
                try fixture.verifier.verify(envelopeData: envelope)
            }
        }

        let paddedPayload = RolloutFixture.base64URL(payload) + "="
        let validSignature = RolloutFixture.base64URL(signature)
        #expect(throws: NexusRolloutRejection.invalidBase64URL) {
            try fixture.verifier.verify(
                envelopeData: fixture.rawEnvelope(
                    payloadEncoding: paddedPayload,
                    signatureEncoding: validSignature
                )
            )
        }
        #expect(throws: NexusRolloutRejection.invalidBase64URL) {
            try fixture.verifier.verify(
                envelopeData: fixture.rawEnvelope(
                    payloadEncoding: "Zh",
                    signatureEncoding: validSignature
                )
            )
        }
        #expect(throws: NexusRolloutRejection.invalidSignatureLength) {
            try fixture.verifier.verify(
                envelopeData: fixture.rawEnvelope(
                    payloadEncoding: RolloutFixture.base64URL(payload),
                    signatureEncoding: RolloutFixture.base64URL(Data([1]))
                )
            )
        }
        #expect(throws: NexusRolloutRejection.signingKeyUnavailable) {
            let unknownKidEnvelope = fixture.envelope(
                payload: payload,
                signature: signature,
                keyID: "unknown-rollout-key"
            )
            _ = try fixture.verifier.verify(envelopeData: unknownKidEnvelope)
        }
    }

    @Test("Malformed structure, UTF-8 and pinned key material fail closed")
    func malformedStructureAndKeyMaterial() throws {
        let fixture = try RolloutFixture()
        let payload = fixture.validPayload()
        let envelope = try fixture.envelope(payload: payload)
        let text = try #require(String(data: envelope, encoding: .utf8))

        #expect(throws: NexusRolloutRejection.wrongEnvelopeSchema) {
            _ = try fixture.verifier.verify(
                envelopeData: Data(
                    text.replacingOccurrences(
                        of: "nexus.rollout.envelope.v1",
                        with: "nexus.rollout.envelope.v2"
                    ).utf8
                )
            )
        }
        #expect(throws: NexusRolloutRejection.nestingLimitExceeded) {
            let nested = String(
                repeating: "[",
                count: NexusRolloutLimits.maximumJSONNestingDepth + 1
            ) + String(
                repeating: "]",
                count: NexusRolloutLimits.maximumJSONNestingDepth + 1
            )
            _ = try fixture.verifier.verify(envelopeData: Data(nested.utf8))
        }

        let signedInvalidUTF8 = try fixture.envelope(payload: Data([0xFF]))
        #expect(throws: NexusRolloutRejection.invalidUTF8) {
            try fixture.verifier.verify(envelopeData: signedInvalidUTF8)
        }

        let invalidKeyVerifier = NexusRolloutEnvelopeVerifier(
            signatureVerifier: NexusEd25519RolloutSignatureVerifier(
                keyProvider: FixtureKeyProvider(
                    keyID: RolloutFixture.keyID,
                    key: Data(repeating: 7, count: 31)
                )
            )
        )
        #expect(throws: NexusRolloutRejection.invalidSigningKey) {
            try invalidKeyVerifier.verify(envelopeData: envelope)
        }
    }

    @Test("Payload rejects unknown, missing and duplicate fields")
    func strictPayloadShape() throws {
        let fixture = try RolloutFixture()
        let payload = try #require(
            String(data: fixture.validPayload(), encoding: .utf8)
        )

        try fixture.expectSignedPayload(
            payload.dropLast().appending(",\"future\":\"x\"}"),
            throws: .unknownField
        )
        try fixture.expectSignedPayload(
            payload.replacingOccurrences(
                of: ",\"policy\":\"normal\"",
                with: ""
            ),
            throws: .missingField
        )
        try fixture.expectSignedPayload(
            payload.replacingOccurrences(
                of: "{\"schema\":",
                with: "{\"schema\":\"nexus.rollout.manifest.v1\",\"schema\":"
            ),
            throws: .duplicateField
        )
        try fixture.expectSignedPayload(
            payload.replacingOccurrences(
                of: "\"schema\":\"nexus.rollout.manifest.v1\"",
                with: "\"schema\":\"nexus.rollout.manifest.v2\""
            ),
            throws: .wrongPayloadSchema
        )
    }

    @Test("Decimal integers and UUIDs use one canonical representation")
    func strictIntegerAndUUIDFields() throws {
        let fixture = try RolloutFixture()

        try fixture.expectSignedPayload(
            fixture.payload(version: "\"01\""),
            throws: .invalidVersion
        )
        try fixture.expectSignedPayload(
            fixture.payload(version: "7"),
            throws: .invalidFieldType
        )
        try fixture.expectSignedPayload(
            fixture.payload(version: "\"18446744073709551616\""),
            throws: .invalidVersion
        )
        try fixture.expectSignedPayload(
            fixture.payload(version: "\"0\""),
            throws: .invalidVersion
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                manifestID: "\"01234567-89AB-4CDE-8FAB-0123456789AB\""
            ),
            throws: .invalidManifestID
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                manifestID: "\"00000000-0000-0000-0000-000000000000\""
            ),
            throws: .invalidManifestID
        )
    }

    @Test("Environment, platform, bundle and build bounds fail closed")
    func targetBounds() throws {
        let fixture = try RolloutFixture()

        try fixture.expectSignedPayload(
            fixture.payload(environment: "\"preview\""),
            throws: .invalidEnvironment
        )
        try fixture.expectSignedPayload(
            fixture.payload(platform: "\"android\""),
            throws: .invalidPlatform
        )
        for bundleID in ["nexus", ".ru.nexus", "ru..nexus", "ru.-nexus"] {
            try fixture.expectSignedPayload(
                fixture.payload(bundleID: "\"\(bundleID)\""),
                throws: .invalidBundleID
            )
        }
        try fixture.expectSignedPayload(
            fixture.payload(minimumBuild: "\"0\""),
            throws: .invalidBuildRange
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                minimumBuild: "\"201\"",
                maximumBuild: "\"200\""
            ),
            throws: .invalidBuildRange
        )
    }

    @Test("Scope is exact, account-bound and global canary is impossible")
    func strictScope() throws {
        let fixture = try RolloutFixture()

        try fixture.expectSignedPayload(
            fixture.payload(scope: "{\"kind\":\"global\",\"account_binding\":\"acct_123\"}"),
            throws: .unknownField
        )
        try fixture.expectSignedPayload(
            fixture.payload(scope: "{\"kind\":\"account\"}"),
            throws: .missingField
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                scope: "{\"kind\":\"account\",\"account_binding\":\"bad binding\"}"
            ),
            throws: .invalidAccountBinding
        )
        try fixture.expectSignedPayload(
            fixture.payload(scope: "{\"kind\":\"cohort\"}"),
            throws: .invalidScope
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                features: "[{\"id\":\"native_auth_v1\",\"route\":\"canary\"}]"
            ),
            throws: .globalCanaryForbidden
        )

        let accountPayload = fixture.payload(
            scope: "{\"kind\":\"account\",\"account_binding\":\"acct_opaque-0123456789\"}",
            features: "[{\"id\":\"native_auth_v1\",\"route\":\"canary\"}]"
        )
        let account = try fixture.verifier.verify(
            envelopeData: fixture.envelope(payload: Data(accountPayload.utf8))
        )
        #expect(
            account.manifest.scope
                == .account(
                    binding: try NexusRolloutAccountBinding(
                        rawValue: "acct_opaque-0123456789"
                    )
                )
        )
        #expect(account.manifest.route(for: .nativeAuthV1) == .canary)
    }

    @Test("Timestamps are exact UTC seconds with a bounded increasing range")
    func strictTimestamps() throws {
        let fixture = try RolloutFixture()

        for issuedAt in [
            "\"2026-08-10T10:00:00+00:00\"",
            "\"2026-08-10T10:00:00.000Z\"",
            "\"2026-02-29T10:00:00Z\"",
            "\"2019-12-31T23:59:59Z\"",
        ] {
            try fixture.expectSignedPayload(
                fixture.payload(issuedAt: issuedAt),
                throws: .invalidTimestamp
            )
        }
        try fixture.expectSignedPayload(
            fixture.payload(
                issuedAt: "\"2026-08-11T10:00:00Z\"",
                expiresAt: "\"2026-08-11T10:00:00Z\""
            ),
            throws: .invalidTimeRange
        )
    }

    @Test("Feature allowlist rejects unknown, duplicate and malformed routes")
    func strictFeatures() throws {
        let fixture = try RolloutFixture()

        try fixture.expectSignedPayload(
            fixture.payload(
                features: "[{\"id\":\"remote_script\",\"route\":\"native\"}]"
            ),
            throws: .unknownFeature
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                features: "[{\"id\":\"native_auth_v1\",\"route\":\"native\"},{\"id\":\"native_auth_v1\",\"route\":\"disabled\"}]"
            ),
            throws: .duplicateFeature
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                features: "[{\"id\":\"native_auth_v1\",\"route\":\"legacy_flutter\"}]"
            ),
            throws: .invalidRoute
        )
        try fixture.expectSignedPayload(
            fixture.payload(
                features: "[{\"id\":\"native_auth_v1\",\"route\":\"native\",\"url\":\"https://attacker.test\"}]"
            ),
            throws: .unknownField
        )
        let oversized = (NexusFeature.allCases + [.nativeAuthV1]).map {
            "{\"id\":\"\($0.rawValue)\",\"route\":\"disabled\"}"
        }.joined(separator: ",")
        try fixture.expectSignedPayload(
            fixture.payload(features: "[\(oversized)]"),
            throws: .tooManyFeatures
        )
        try fixture.expectSignedPayload(
            fixture.payload(policy: "\"force_enable\""),
            throws: .invalidPolicy
        )
    }
}

private struct RolloutFixture {
    // Release gates assert that both sentinels remain confined to Tests.
    static let keyID = "test-rollout-fixture-20260810"
    static let privateSeedMarker =
        "NEXUS_TEST_ROLLOUT_PRIVATE_SEED_DO_NOT_SHIP_20260810"

    let privateKey: Curve25519.Signing.PrivateKey
    let verifier: NexusRolloutEnvelopeVerifier

    init() throws {
        let seed = Data(SHA256.hash(data: Data(Self.privateSeedMarker.utf8)))
        privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        verifier = NexusRolloutEnvelopeVerifier(
            signatureVerifier: NexusEd25519RolloutSignatureVerifier(
                keyProvider: FixtureKeyProvider(
                    keyID: Self.keyID,
                    key: privateKey.publicKey.rawRepresentation
                )
            )
        )
    }

    func validPayload() -> Data { Data(payload().utf8) }

    func payload(
        schema: String = "\"nexus.rollout.manifest.v1\"",
        version: String = "\"7\"",
        manifestID: String = "\"01234567-89ab-4cde-8fab-0123456789ab\"",
        environment: String = "\"production\"",
        platform: String = "\"ios\"",
        bundleID: String = "\"ru.nexus.app\"",
        minimumBuild: String = "\"100\"",
        maximumBuild: String = "\"200\"",
        scope: String = "{\"kind\":\"global\"}",
        issuedAt: String = "\"2026-08-10T10:00:00Z\"",
        expiresAt: String = "\"2026-08-11T10:00:00Z\"",
        policy: String = "\"normal\"",
        features: String = "[{\"id\":\"native_auth_v1\",\"route\":\"native\"},{\"id\":\"native_calls_v1\",\"route\":\"shadow\"}]"
    ) -> String {
        "{\"schema\":\(schema),\"version\":\(version),"
            + "\"manifest_id\":\(manifestID),\"environment\":\(environment),"
            + "\"platform\":\(platform),\"bundle_id\":\(bundleID),"
            + "\"min_build\":\(minimumBuild),\"max_build\":\(maximumBuild),"
            + "\"scope\":\(scope),\"issued_at\":\(issuedAt),"
            + "\"expires_at\":\(expiresAt),\"policy\":\(policy),"
            + "\"features\":\(features)}"
    }

    func signature(payload: Data) throws -> Data {
        var message = Data("NEXUS-ROLLOUT-MANIFEST-V1\0".utf8)
        message.append(payload)
        return try privateKey.signature(for: message)
    }

    func envelope(payload: Data) throws -> Data {
        try envelope(payload: payload, signature: signature(payload: payload))
    }

    func envelope(
        payload: Data,
        signature: Data,
        keyID: String = Self.keyID
    ) -> Data {
        rawEnvelope(
            payloadEncoding: Self.base64URL(payload),
            signatureEncoding: Self.base64URL(signature),
            keyID: keyID
        )
    }

    func rawEnvelope(
        payloadEncoding: String,
        signatureEncoding: String,
        keyID: String = Self.keyID
    ) -> Data {
        Data(
            ("{\"schema\":\"nexus.rollout.envelope.v1\","
                + "\"kid\":\"\(keyID)\",\"payload\":\"\(payloadEncoding)\","
                + "\"signature\":\"\(signatureEncoding)\"}").utf8
        )
    }

    func expectSignedPayload(
        _ payload: String,
        throws rejection: NexusRolloutRejection
    ) throws {
        let envelope = try envelope(payload: Data(payload.utf8))
        #expect(throws: rejection) {
            try verifier.verify(envelopeData: envelope)
        }
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private struct FixtureKeyProvider: NexusRolloutPublicKeyProviding {
    let keyID: String
    let key: Data

    func ed25519PublicKey(for keyID: String) -> Data? {
        keyID == self.keyID ? key : nil
    }
}
