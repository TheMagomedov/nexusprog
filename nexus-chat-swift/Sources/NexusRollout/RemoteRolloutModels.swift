import Foundation
import NexusCore

public enum NexusRolloutLimits {
    public static let maximumEnvelopeByteCount = 32 * 1_024
    public static let maximumJSONNestingDepth = 16
    public static let maximumKeyIDByteCount = 64
    public static let maximumBundleIDByteCount = 255
    public static let maximumAccountBindingByteCount = 128
    public static let earliestTimestamp = Date(timeIntervalSince1970: 1_577_836_800)
    public static let latestTimestamp = Date(timeIntervalSince1970: 4_102_444_800)
}

public enum NexusRolloutRejection: Error, Equatable, Sendable {
    case envelopeTooLarge
    case payloadTooLarge
    case invalidUTF8
    case malformedJSON
    case nestingLimitExceeded
    case duplicateField
    case unknownField
    case missingField
    case invalidFieldType
    case wrongEnvelopeSchema
    case invalidKeyID
    case invalidBase64URL
    case invalidSignatureLength
    case signingKeyUnavailable
    case invalidSigningKey
    case invalidSignature
    case wrongPayloadSchema
    case invalidVersion
    case invalidManifestID
    case invalidEnvironment
    case invalidPlatform
    case invalidBundleID
    case invalidBuildRange
    case invalidScope
    case invalidAccountBinding
    case invalidTimestamp
    case invalidTimeRange
    case invalidPolicy
    case tooManyFeatures
    case unknownFeature
    case duplicateFeature
    case invalidRoute
    case globalCanaryForbidden
    case invalidDigest
    case scopeMismatch
    case runtimeContextMismatch
}

public enum NexusRolloutEnvironment: String, CaseIterable, Sendable {
    case development
    case staging
    case production
}

public enum NexusRolloutPlatform: String, Sendable {
    case iOS = "ios"
}

public enum NexusRolloutPolicy: String, Sendable {
    case normal
    case disableAll = "disable_all"
}

public struct NexusRolloutAccountBinding:
    Equatable,
    Hashable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public let rawValue: String

    public init(rawValue: String) throws {
        let bytes = Array(rawValue.utf8)
        guard !bytes.isEmpty,
              bytes.count <= NexusRolloutLimits.maximumAccountBindingByteCount,
              bytes.allSatisfy(Self.isAllowedByte)
        else {
            throw NexusRolloutRejection.invalidAccountBinding
        }
        self.rawValue = rawValue
    }

    public var description: String {
        "<NexusRolloutAccountBinding redacted>"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["status": "redacted"], displayStyle: .struct)
    }

    private static func isAllowedByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 48 ... 57, 65 ... 90, 97 ... 122:
            true
        case 45, 46, 95, 126: // - . _ ~
            true
        default:
            false
        }
    }
}

public enum NexusRolloutScope:
    Equatable,
    Hashable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    case global
    case account(binding: NexusRolloutAccountBinding)

    public var description: String { "<NexusRolloutScope redacted>" }
    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["status": "redacted"], displayStyle: .enum)
    }
}

public struct NexusRolloutPayloadDigest: Equatable, Hashable, Sendable {
    public let bytes: Data

    public init(bytes: Data) throws {
        guard bytes.count == 32 else {
            throw NexusRolloutRejection.invalidDigest
        }
        self.bytes = bytes
    }

    public var lowercaseHex: String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

public struct NexusRolloutManifest:
    Equatable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public static let schema = "nexus.rollout.manifest.v1"

    public let version: UInt64
    public let manifestID: UUID
    public let environment: NexusRolloutEnvironment
    public let platform: NexusRolloutPlatform
    public let bundleID: String
    public let minimumBuild: UInt64
    public let maximumBuild: UInt64
    public let scope: NexusRolloutScope
    public let issuedAt: Date
    public let expiresAt: Date
    public let policy: NexusRolloutPolicy
    public let featureRoutes: FeatureFlagSnapshot

    public init(
        version: UInt64,
        manifestID: UUID,
        environment: NexusRolloutEnvironment,
        platform: NexusRolloutPlatform,
        bundleID: String,
        minimumBuild: UInt64,
        maximumBuild: UInt64,
        scope: NexusRolloutScope,
        issuedAt: Date,
        expiresAt: Date,
        policy: NexusRolloutPolicy,
        featureRoutes: [NexusFeature: FeatureRoute]
    ) throws {
        guard version > 0 else {
            throw NexusRolloutRejection.invalidVersion
        }
        guard manifestID != UUID.zero else {
            throw NexusRolloutRejection.invalidManifestID
        }
        guard Self.isValidBundleID(bundleID) else {
            throw NexusRolloutRejection.invalidBundleID
        }
        guard minimumBuild > 0, minimumBuild <= maximumBuild else {
            throw NexusRolloutRejection.invalidBuildRange
        }
        guard issuedAt >= NexusRolloutLimits.earliestTimestamp,
              issuedAt < NexusRolloutLimits.latestTimestamp,
              expiresAt > NexusRolloutLimits.earliestTimestamp,
              expiresAt <= NexusRolloutLimits.latestTimestamp
        else {
            throw NexusRolloutRejection.invalidTimestamp
        }
        guard issuedAt < expiresAt else {
            throw NexusRolloutRejection.invalidTimeRange
        }
        guard featureRoutes.count <= NexusFeature.allCases.count else {
            throw NexusRolloutRejection.tooManyFeatures
        }
        if scope == .global,
           featureRoutes.values.contains(.canary)
        {
            throw NexusRolloutRejection.globalCanaryForbidden
        }

        self.version = version
        self.manifestID = manifestID
        self.environment = environment
        self.platform = platform
        self.bundleID = bundleID
        self.minimumBuild = minimumBuild
        self.maximumBuild = maximumBuild
        self.scope = scope
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.policy = policy
        self.featureRoutes = FeatureFlagSnapshot(values: featureRoutes)
    }

    public func route(for feature: NexusFeature) -> FeatureRoute {
        policy == .disableAll ? .disabled : featureRoutes[feature]
    }

    public var description: String { "<NexusRolloutManifest redacted>" }
    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["status": "redacted"], displayStyle: .struct)
    }

    private static func isValidBundleID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard !bytes.isEmpty,
              bytes.count <= NexusRolloutLimits.maximumBundleIDByteCount,
              value.contains("."),
              !value.hasPrefix("."),
              !value.hasSuffix("."),
              !value.contains("..")
        else { return false }

        return value.split(separator: ".", omittingEmptySubsequences: false)
            .allSatisfy { component in
                guard !component.isEmpty,
                      component.first != "-",
                      component.last != "-"
                else { return false }
                return component.utf8.allSatisfy { byte in
                    switch byte {
                    case 48 ... 57, 65 ... 90, 97 ... 122, 45:
                        true
                    default:
                        false
                    }
                }
            }
    }
}

public struct NexusVerifiedRolloutManifest:
    Equatable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public let keyID: String
    let payloadDigest: NexusRolloutPayloadDigest
    let manifest: NexusRolloutManifest
    /// Original bounded transport bytes for atomic LKG storage and mandatory
    /// strict re-verification. Kept module-internal so logs/consumers cannot
    /// casually expose the payload or signature.
    let signedEnvelopeBytes: Data

    init(
        keyID: String,
        payloadDigest: NexusRolloutPayloadDigest,
        manifest: NexusRolloutManifest,
        signedEnvelopeBytes: Data
    ) {
        self.keyID = keyID
        self.payloadDigest = payloadDigest
        self.manifest = manifest
        self.signedEnvelopeBytes = signedEnvelopeBytes
    }

    public var description: String {
        "NexusVerifiedRolloutManifest(redacted)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        let children: [(label: String?, value: Any)] = []
        return Mirror(self, children: children, displayStyle: .struct)
    }
}

private extension UUID {
    static let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}
