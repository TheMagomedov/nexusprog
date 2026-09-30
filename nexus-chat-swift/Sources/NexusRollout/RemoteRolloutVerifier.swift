import CryptoKit
import Foundation
import NexusCore

public protocol NexusRolloutPublicKeyProviding: Sendable {
    func ed25519PublicKey(for keyID: String) -> Data?
}

/// Deliberately contains no key material. Production rollout remains
/// unavailable until Security publishes an owned, pinned key set.
public struct NexusUnavailableRolloutPublicKeyProvider:
    NexusRolloutPublicKeyProviding
{
    public init() {}

    public func ed25519PublicKey(for _: String) -> Data? { nil }
}

public protocol NexusRolloutSignatureVerifying: Sendable {
    func verify(
        signature: Data,
        signedMessage: Data,
        keyID: String
    ) throws
}

public struct NexusEd25519RolloutSignatureVerifier:
    NexusRolloutSignatureVerifying
{
    private let keyProvider: any NexusRolloutPublicKeyProviding

    init(keyProvider: any NexusRolloutPublicKeyProviding) {
        self.keyProvider = keyProvider
    }

    public func verify(
        signature: Data,
        signedMessage: Data,
        keyID: String
    ) throws {
        guard let rawKey = keyProvider.ed25519PublicKey(for: keyID) else {
            throw NexusRolloutRejection.signingKeyUnavailable
        }
        guard rawKey.count == 32,
              let publicKey = try? Curve25519.Signing.PublicKey(
                  rawRepresentation: rawKey
              )
        else {
            throw NexusRolloutRejection.invalidSigningKey
        }
        guard publicKey.isValidSignature(signature, for: signedMessage) else {
            throw NexusRolloutRejection.invalidSignature
        }
    }
}

public struct NexusRolloutEnvelopeVerifier: Sendable {
    public static let envelopeSchema = "nexus.rollout.envelope.v1"
    static let signatureDomain = Data("NEXUS-ROLLOUT-MANIFEST-V1\0".utf8)

    private let signatureVerifier: any NexusRolloutSignatureVerifying

    /// Production-safe construction is intentionally wired to an empty key
    /// registry. It can parse no authoritative manifest until a separately
    /// reviewed, compile-time pinned production registry is shipped.
    public init() {
        signatureVerifier = NexusEd25519RolloutSignatureVerifier(
            keyProvider: NexusUnavailableRolloutPublicKeyProvider()
        )
    }

    /// Module-internal until a production pinned-key capability is published.
    /// This prevents callers from minting a verified trust token with an
    /// always-success test verifier.
    init(signatureVerifier: any NexusRolloutSignatureVerifying) {
        self.signatureVerifier = signatureVerifier
    }

    public func verify(
        envelopeData: Data
    ) throws -> NexusVerifiedRolloutManifest {
        guard envelopeData.count <= NexusRolloutLimits.maximumEnvelopeByteCount
        else {
            throw NexusRolloutRejection.envelopeTooLarge
        }

        var parser = try NexusStrictJSONParser(data: envelopeData)
        let root = try parser.parse()
        let object = try root.exactObject(fields: [
            "schema", "kid", "payload", "signature",
        ])
        guard try object.requiredString("schema") == Self.envelopeSchema else {
            throw NexusRolloutRejection.wrongEnvelopeSchema
        }

        let keyID = try object.requiredString("kid")
        guard Self.isValidKeyID(keyID) else {
            throw NexusRolloutRejection.invalidKeyID
        }
        let payload = try Self.decodeCanonicalBase64URL(
            object.requiredString("payload")
        )
        guard !payload.isEmpty,
              payload.count <= NexusRolloutLimits.maximumEnvelopeByteCount
        else {
            throw NexusRolloutRejection.payloadTooLarge
        }
        let signature = try Self.decodeCanonicalBase64URL(
            object.requiredString("signature")
        )
        guard signature.count == 64 else {
            throw NexusRolloutRejection.invalidSignatureLength
        }

        var signedMessage = Self.signatureDomain
        signedMessage.append(payload)
        try signatureVerifier.verify(
            signature: signature,
            signedMessage: signedMessage,
            keyID: keyID
        )

        // Policy bytes are deliberately not interpreted until their exact
        // bytes have passed Ed25519 verification above.
        let manifest = try NexusRolloutPayloadDecoder.decode(payload)
        let digest = try NexusRolloutPayloadDigest(
            bytes: Data(SHA256.hash(data: payload))
        )
        return NexusVerifiedRolloutManifest(
            keyID: keyID,
            payloadDigest: digest,
            manifest: manifest,
            signedEnvelopeBytes: envelopeData
        )
    }

    private static func isValidKeyID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard !bytes.isEmpty,
              bytes.count <= NexusRolloutLimits.maximumKeyIDByteCount,
              let first = bytes.first,
              let last = bytes.last,
              isASCIIAlphaNumeric(first),
              isASCIIAlphaNumeric(last)
        else { return false }
        return bytes.allSatisfy { byte in
            isASCIIAlphaNumeric(byte) || byte == 45 || byte == 46 || byte == 95
        }
    }

    private static func isASCIIAlphaNumeric(_ byte: UInt8) -> Bool {
        (48 ... 57).contains(byte)
            || (65 ... 90).contains(byte)
            || (97 ... 122).contains(byte)
    }

    private static func decodeCanonicalBase64URL(_ value: String) throws -> Data {
        let bytes = Array(value.utf8)
        guard !bytes.isEmpty,
              bytes.allSatisfy({ byte in
                  isASCIIAlphaNumeric(byte) || byte == 45 || byte == 95
              }),
              bytes.count % 4 != 1
        else {
            throw NexusRolloutRejection.invalidBase64URL
        }

        var standard = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
        guard let decoded = Data(base64Encoded: standard) else {
            throw NexusRolloutRejection.invalidBase64URL
        }
        let roundTrip = decoded.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        guard roundTrip == value else {
            throw NexusRolloutRejection.invalidBase64URL
        }
        return decoded
    }
}

private enum NexusRolloutPayloadDecoder {
    private static let fields: Set<String> = [
        "schema", "version", "manifest_id", "environment", "platform",
        "bundle_id", "min_build", "max_build", "scope", "issued_at",
        "expires_at", "policy", "features",
    ]

    static func decode(_ data: Data) throws -> NexusRolloutManifest {
        guard data.count <= NexusRolloutLimits.maximumEnvelopeByteCount else {
            throw NexusRolloutRejection.payloadTooLarge
        }
        var parser = try NexusStrictJSONParser(data: data)
        let object = try parser.parse().exactObject(fields: fields)

        guard try object.requiredString("schema") == NexusRolloutManifest.schema
        else {
            throw NexusRolloutRejection.wrongPayloadSchema
        }
        let version = try parseUInt64(
            object.requiredString("version"),
            rejection: .invalidVersion
        )
        let manifestID = try parseManifestID(
            object.requiredString("manifest_id")
        )
        guard let environment = NexusRolloutEnvironment(
            rawValue: try object.requiredString("environment")
        ) else {
            throw NexusRolloutRejection.invalidEnvironment
        }
        guard let platform = NexusRolloutPlatform(
            rawValue: try object.requiredString("platform")
        ) else {
            throw NexusRolloutRejection.invalidPlatform
        }
        let minimumBuild = try parseUInt64(
            object.requiredString("min_build"),
            rejection: .invalidBuildRange
        )
        let maximumBuild = try parseUInt64(
            object.requiredString("max_build"),
            rejection: .invalidBuildRange
        )
        let scope = try parseScope(object.required("scope"))
        let issuedAt = try parseTimestamp(object.requiredString("issued_at"))
        let expiresAt = try parseTimestamp(object.requiredString("expires_at"))
        guard let policy = NexusRolloutPolicy(
            rawValue: try object.requiredString("policy")
        ) else {
            throw NexusRolloutRejection.invalidPolicy
        }
        let featureRoutes = try parseFeatures(object.required("features"))

        return try NexusRolloutManifest(
            version: version,
            manifestID: manifestID,
            environment: environment,
            platform: platform,
            bundleID: object.requiredString("bundle_id"),
            minimumBuild: minimumBuild,
            maximumBuild: maximumBuild,
            scope: scope,
            issuedAt: issuedAt,
            expiresAt: expiresAt,
            policy: policy,
            featureRoutes: featureRoutes
        )
    }

    private static func parseUInt64(
        _ value: String,
        rejection: NexusRolloutRejection
    ) throws -> UInt64 {
        let bytes = Array(value.utf8)
        guard !bytes.isEmpty,
              bytes.allSatisfy({ (48 ... 57).contains($0) }),
              (bytes.count == 1 || bytes[0] != 48),
              let result = UInt64(value)
        else {
            throw rejection
        }
        return result
    }

    private static func parseManifestID(_ value: String) throws -> UUID {
        guard value.utf8.count == 36,
              let result = UUID(uuidString: value),
              result.uuidString.lowercased() == value,
              value != "00000000-0000-0000-0000-000000000000"
        else {
            throw NexusRolloutRejection.invalidManifestID
        }
        return result
    }

    private static func parseScope(
        _ value: NexusStrictJSONValue
    ) throws -> NexusRolloutScope {
        guard case let .object(unchecked) = value else {
            throw NexusRolloutRejection.invalidFieldType
        }
        guard let kindValue = unchecked["kind"] else {
            throw NexusRolloutRejection.missingField
        }
        let kind = try kindValue.stringValue()
        switch kind {
        case "global":
            _ = try value.exactObject(fields: ["kind"])
            return .global
        case "account":
            let object = try value.exactObject(
                fields: ["kind", "account_binding"]
            )
            return .account(
                binding: try NexusRolloutAccountBinding(
                    rawValue: object.requiredString("account_binding")
                )
            )
        default:
            throw NexusRolloutRejection.invalidScope
        }
    }

    private static func parseFeatures(
        _ value: NexusStrictJSONValue
    ) throws -> [NexusFeature: FeatureRoute] {
        let values = try value.arrayValue()
        guard values.count <= NexusFeature.allCases.count else {
            throw NexusRolloutRejection.tooManyFeatures
        }
        var result: [NexusFeature: FeatureRoute] = [:]
        for value in values {
            let object = try value.exactObject(fields: ["id", "route"])
            guard let feature = NexusFeature(
                rawValue: try object.requiredString("id")
            ) else {
                throw NexusRolloutRejection.unknownFeature
            }
            guard result[feature] == nil else {
                throw NexusRolloutRejection.duplicateFeature
            }
            guard let route = FeatureRoute(
                rawValue: try object.requiredString("route")
            ) else {
                throw NexusRolloutRejection.invalidRoute
            }
            result[feature] = route
        }
        return result
    }

    private static func parseTimestamp(_ value: String) throws -> Date {
        let bytes = Array(value.utf8)
        guard bytes.count == 20,
              bytes[4] == 45,
              bytes[7] == 45,
              bytes[10] == 84,
              bytes[13] == 58,
              bytes[16] == 58,
              bytes[19] == 90
        else {
            throw NexusRolloutRejection.invalidTimestamp
        }
        let digitIndexes = [
            0, 1, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15, 17, 18,
        ]
        guard digitIndexes.allSatisfy({ (48 ... 57).contains(bytes[$0]) })
        else {
            throw NexusRolloutRejection.invalidTimestamp
        }

        func integer(_ range: Range<Int>) -> Int {
            range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = integer(0 ..< 4)
        components.month = integer(5 ..< 7)
        components.day = integer(8 ..< 10)
        components.hour = integer(11 ..< 13)
        components.minute = integer(14 ..< 16)
        components.second = integer(17 ..< 19)
        guard let date = calendar.date(from: components),
              calendar.dateComponents(
                  [.year, .month, .day, .hour, .minute, .second],
                  from: date
              ).matches(components)
        else {
            throw NexusRolloutRejection.invalidTimestamp
        }
        return date
    }
}

private extension Dictionary where Key == String, Value == NexusStrictJSONValue {
    func required(_ field: String) throws -> NexusStrictJSONValue {
        guard let value = self[field] else {
            throw NexusRolloutRejection.missingField
        }
        return value
    }

    func requiredString(_ field: String) throws -> String {
        try required(field).stringValue()
    }
}

private extension DateComponents {
    func matches(_ expected: DateComponents) -> Bool {
        year == expected.year
            && month == expected.month
            && day == expected.day
            && hour == expected.hour
            && minute == expected.minute
            && second == expected.second
    }
}
