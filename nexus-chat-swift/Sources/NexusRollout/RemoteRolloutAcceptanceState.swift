import Foundation
import NexusCore

/// A post-verification authority token. Only the acceptance state machine can
/// construct one, after the signed manifest has passed its exact runtime
/// context, time and monotonic replay checks and its state commit is durable.
///
/// The stored manifest is deliberately module-internal: routing code in this
/// target can consume it, while application logs and generic reflection cannot
/// expose account binding, feature membership, digest or envelope bytes.
struct NexusAcceptedRolloutManifest:
    Equatable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    let verified: NexusVerifiedRolloutManifest
    let contextBinding: NexusRolloutAcceptedContextBinding

    init(
        verified: NexusVerifiedRolloutManifest,
        context: NexusRolloutAcceptanceContext
    ) {
        self.verified = verified
        contextBinding = NexusRolloutAcceptedContextBinding(context: context)
    }

    var manifest: NexusRolloutManifest { verified.manifest }
    var payloadDigest: NexusRolloutPayloadDigest {
        verified.payloadDigest
    }

    var description: String {
        "<NexusAcceptedRolloutManifest redacted>"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(
            self,
            children: ["status": "accepted-redacted"],
            displayStyle: .struct
        )
    }
}

struct NexusRolloutAcceptedContextBinding: Equatable, Sendable {
    let environment: NexusRolloutEnvironment
    let platform: NexusRolloutPlatform
    let bundleID: String
    let currentBuild: UInt64
    let scope: NexusRolloutScope

    init(context: NexusRolloutAcceptanceContext) {
        environment = context.environment
        platform = context.platform
        bundleID = context.bundleID
        currentBuild = context.currentBuild
        scope = context.scope
    }

    func hasSameRuntime(as other: Self) -> Bool {
        environment == other.environment
            && platform == other.platform
            && bundleID == other.bundleID
            && currentBuild == other.currentBuild
    }
}

public enum NexusRolloutAcceptanceStateError: Error, Equatable, Sendable {
    case invalidTimePolicy
    case invalidClockSample
    case invalidAcceptanceContext
    case corruptMonotonicState
    case storageConflict
}

public enum NexusRolloutClockTrustFailure: Error, Equatable, Sendable {
    case noTrustedTimeAnchor
    case untrustedWallClockAfterReboot
    case uptimeMovedBackwards
    case wallClockRollback
    case wallClockDiscontinuity
}

public enum NexusRolloutAcceptanceRejection: Equatable, Sendable {
    case environmentMismatch
    case platformMismatch
    case bundleMismatch
    case buildNotEligible
    case scopeMismatch
    case lowerVersion
    case equalVersionDifferentDigest
    case issuedAtRegression
    case manifestLifetimeExceedsPolicy
    case issuedInFuture
    case expired
    case untrustedClock(NexusRolloutClockTrustFailure)
}

/// All timing tolerances are supplied by an eventual approved backend/product
/// contract. There are intentionally no production defaults in this target.
public struct NexusRolloutTimePolicy: Equatable, Sendable {
    public let maximumManifestLifetime: TimeInterval
    public let maximumFutureIssuedAtSkew: TimeInterval
    public let maximumSameBootWallClockDrift: TimeInterval
    public let maximumCrossBootWallClockRollback: TimeInterval
    public let maximumCrossBootWallClockAdvance: TimeInterval

    public init(
        maximumManifestLifetime: TimeInterval,
        maximumFutureIssuedAtSkew: TimeInterval,
        maximumSameBootWallClockDrift: TimeInterval,
        maximumCrossBootWallClockRollback: TimeInterval,
        maximumCrossBootWallClockAdvance: TimeInterval
    ) throws {
        guard maximumManifestLifetime.isFinite,
              maximumManifestLifetime > 0,
              maximumFutureIssuedAtSkew.isFinite,
              maximumFutureIssuedAtSkew >= 0,
              maximumSameBootWallClockDrift.isFinite,
              maximumSameBootWallClockDrift >= 0,
              maximumCrossBootWallClockRollback.isFinite,
              maximumCrossBootWallClockRollback >= 0,
              maximumCrossBootWallClockAdvance.isFinite,
              maximumCrossBootWallClockAdvance >= 0
        else {
            throw NexusRolloutAcceptanceStateError.invalidTimePolicy
        }
        self.maximumManifestLifetime = maximumManifestLifetime
        self.maximumFutureIssuedAtSkew = maximumFutureIssuedAtSkew
        self.maximumSameBootWallClockDrift =
            maximumSameBootWallClockDrift
        self.maximumCrossBootWallClockRollback =
            maximumCrossBootWallClockRollback
        self.maximumCrossBootWallClockAdvance =
            maximumCrossBootWallClockAdvance
    }
}

/// Opaque identity supplied by a platform clock adapter. The Phase A target
/// deliberately does not invent a production boot-ID source.
public struct NexusRolloutBootSessionIdentifier:
    Equatable,
    Hashable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    let bytes: Data

    public init(bytes: Data) throws {
        guard bytes.count == 32 else {
            throw NexusRolloutAcceptanceStateError.invalidClockSample
        }
        self.bytes = bytes
    }

    public var description: String {
        "<NexusRolloutBootSessionIdentifier redacted>"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["status": "redacted"],
            displayStyle: .struct
        )
    }
}

public struct NexusRolloutClockSample: Equatable, Sendable {
    public enum WallClockTrust: Equatable, Sendable {
        case trusted
        case untrusted
    }

    public let wallTime: Date
    public let systemUptime: TimeInterval
    public let bootSessionIdentifier: NexusRolloutBootSessionIdentifier
    public let wallClockTrust: WallClockTrust

    public init(
        wallTime: Date,
        systemUptime: TimeInterval,
        bootSessionIdentifier: NexusRolloutBootSessionIdentifier,
        wallClockTrust: WallClockTrust
    ) throws {
        guard wallTime.timeIntervalSince1970.isFinite,
              wallTime >= NexusRolloutLimits.earliestTimestamp,
              wallTime <= NexusRolloutLimits.latestTimestamp,
              systemUptime.isFinite,
              systemUptime >= 0
        else {
            throw NexusRolloutAcceptanceStateError.invalidClockSample
        }
        self.wallTime = wallTime
        self.systemUptime = systemUptime
        self.bootSessionIdentifier = bootSessionIdentifier
        self.wallClockTrust = wallClockTrust
    }
}

/// Exact runtime constraints that signature verification alone cannot prove.
/// Callers must supply all fields; the isolated target has no Bundle/env
/// lookup, singleton or inferred product fallback.
public struct NexusRolloutAcceptanceContext:
    Equatable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public let environment: NexusRolloutEnvironment
    public let platform: NexusRolloutPlatform
    public let bundleID: String
    public let currentBuild: UInt64
    public let scope: NexusRolloutScope
    public let timePolicy: NexusRolloutTimePolicy

    public init(
        environment: NexusRolloutEnvironment,
        platform: NexusRolloutPlatform,
        bundleID: String,
        currentBuild: UInt64,
        scope: NexusRolloutScope,
        timePolicy: NexusRolloutTimePolicy
    ) throws {
        let bundleBytes = Array(bundleID.utf8)
        guard !bundleBytes.isEmpty,
              bundleBytes.count <= NexusRolloutLimits.maximumBundleIDByteCount,
              !bundleID.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }),
              currentBuild > 0
        else {
            throw NexusRolloutAcceptanceStateError.invalidAcceptanceContext
        }
        self.environment = environment
        self.platform = platform
        self.bundleID = bundleID
        self.currentBuild = currentBuild
        self.scope = scope
        self.timePolicy = timePolicy
    }

    public var description: String {
        "<NexusRolloutAcceptanceContext redacted>"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["status": "redacted"],
            displayStyle: .struct
        )
    }
}

/// Durable replay state is partitioned by immutable authority identity, not
/// merely global/account scope. Current build is deliberately excluded so an
/// app upgrade retains its watermark within the same signed authority domain.
struct NexusRolloutAuthorityDomain: Equatable, Hashable, Sendable {
    let environment: NexusRolloutEnvironment
    let platform: NexusRolloutPlatform
    let bundleID: String
    let scope: NexusRolloutScope

    init(context: NexusRolloutAcceptanceContext) {
        environment = context.environment
        platform = context.platform
        bundleID = context.bundleID
        scope = context.scope
    }

    init(
        environment: NexusRolloutEnvironment,
        platform: NexusRolloutPlatform,
        bundleID: String,
        scope: NexusRolloutScope
    ) {
        self.environment = environment
        self.platform = platform
        self.bundleID = bundleID
        self.scope = scope
    }
}

/// Disable decisions survive expiry, offline operation, clock faults and
/// cache loss. A later valid, higher-version manifest replaces this snapshot;
/// an equal or lower version can never lift it.
public struct NexusRolloutStickyRestrictions:
    Equatable,
    Sendable,
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public let disablesAllFeatures: Bool
    let disabledFeatures: Set<NexusFeature>

    init(
        disablesAllFeatures: Bool,
        disabledFeatures: Set<NexusFeature>
    ) {
        self.disablesAllFeatures = disablesAllFeatures
        self.disabledFeatures = disabledFeatures
    }

    public func disables(_ feature: NexusFeature) -> Bool {
        disablesAllFeatures || disabledFeatures.contains(feature)
    }

    var hasAnyRestriction: Bool {
        disablesAllFeatures || !disabledFeatures.isEmpty
    }

    func isAtLeastAsRestrictive(
        as previous: NexusRolloutStickyRestrictions
    ) -> Bool {
        if previous.disablesAllFeatures { return disablesAllFeatures }
        if disablesAllFeatures { return true }
        return disabledFeatures.isSuperset(of: previous.disabledFeatures)
    }

    public var description: String {
        "<NexusRolloutStickyRestrictions redacted>"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: ["status": "redacted"],
            displayStyle: .struct
        )
    }

    static let none = NexusRolloutStickyRestrictions(
        disablesAllFeatures: false,
        disabledFeatures: []
    )

    static func from(_ manifest: NexusRolloutManifest)
        -> NexusRolloutStickyRestrictions
    {
        guard manifest.policy != .disableAll else {
            return NexusRolloutStickyRestrictions(
                disablesAllFeatures: true,
                disabledFeatures: []
            )
        }
        return NexusRolloutStickyRestrictions(
            disablesAllFeatures: false,
            disabledFeatures: Set(
                NexusFeature.allCases.filter {
                    manifest.route(for: $0) == .disabled
                }
            )
        )
    }
}

enum NexusRolloutAcceptanceOutcome: Equatable, Sendable {
    case accepted(NexusAcceptedRolloutManifest)
    case idempotent(NexusAcceptedRolloutManifest)
    case acceptedRestrictionsOnly(NexusRolloutStickyRestrictions)
    case rejected(NexusRolloutAcceptanceRejection)
}

public enum NexusRolloutSafeFallbackReason: Equatable, Sendable {
    case noLastKnownGood
    case cacheMissing
    case cacheInvalid
    case contextMismatch
    case restrictionsOnly
    case timePolicyRejected
    case expired
    case untrustedClock(NexusRolloutClockTrustFailure)
}

enum NexusRolloutPositiveAuthority: Equatable, Sendable {
    case accepted(NexusAcceptedRolloutManifest)
    case requiresProductSafeFallback(NexusRolloutSafeFallbackReason)
}

struct NexusRolloutEvaluation: Equatable, Sendable {
    let positiveAuthority: NexusRolloutPositiveAuthority
    let stickyRestrictions: NexusRolloutStickyRestrictions

    init(
        positiveAuthority: NexusRolloutPositiveAuthority,
        stickyRestrictions: NexusRolloutStickyRestrictions
    ) {
        self.positiveAuthority = positiveAuthority
        self.stickyRestrictions = stickyRestrictions
    }
}

struct NexusRolloutTrustedTimeAnchor: Equatable, Sendable {
    let bootSessionIdentifier: NexusRolloutBootSessionIdentifier
    let bootObservedWallTime: Date
    let bootTrustedWallTime: Date
    let latestTrustedWallTimeFloor: Date
    let bootSystemUptime: TimeInterval
}

struct NexusRolloutCommittedState: Equatable, Sendable {
    let version: UInt64
    let payloadDigest: NexusRolloutPayloadDigest
    let issuedAt: Date
    let expiresAt: Date
    let stickyRestrictions: NexusRolloutStickyRestrictions
    let positiveTimeWasValidated: Bool
    let trustedTimeAnchor: NexusRolloutTrustedTimeAnchor?

    init(
        version: UInt64,
        payloadDigest: NexusRolloutPayloadDigest,
        issuedAt: Date,
        expiresAt: Date,
        stickyRestrictions: NexusRolloutStickyRestrictions,
        positiveTimeWasValidated: Bool,
        trustedTimeAnchor: NexusRolloutTrustedTimeAnchor?
    ) throws {
        guard version > 0,
              issuedAt >= NexusRolloutLimits.earliestTimestamp,
              issuedAt < expiresAt,
              expiresAt <= NexusRolloutLimits.latestTimestamp,
              !positiveTimeWasValidated || trustedTimeAnchor != nil,
              !stickyRestrictions.disablesAllFeatures
                  || stickyRestrictions.disabledFeatures.isEmpty,
              Self.isValid(trustedTimeAnchor)
        else {
            throw NexusRolloutAcceptanceStateError.corruptMonotonicState
        }
        self.version = version
        self.payloadDigest = payloadDigest
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.stickyRestrictions = stickyRestrictions
        self.positiveTimeWasValidated = positiveTimeWasValidated
        self.trustedTimeAnchor = trustedTimeAnchor
    }

    private static func isValid(
        _ anchor: NexusRolloutTrustedTimeAnchor?
    ) -> Bool {
        guard let anchor else { return true }
        return anchor.bootObservedWallTime
                >= NexusRolloutLimits.earliestTimestamp
            && anchor.bootObservedWallTime
                <= NexusRolloutLimits.latestTimestamp
            && anchor.bootTrustedWallTime
                >= NexusRolloutLimits.earliestTimestamp
            && anchor.bootTrustedWallTime
                <= NexusRolloutLimits.latestTimestamp
            && anchor.latestTrustedWallTimeFloor
                >= NexusRolloutLimits.earliestTimestamp
            && anchor.latestTrustedWallTimeFloor
                <= NexusRolloutLimits.latestTimestamp
            && anchor.bootTrustedWallTime >= anchor.bootObservedWallTime
            && anchor.latestTrustedWallTimeFloor
                >= anchor.bootTrustedWallTime
            && anchor.bootSystemUptime.isFinite
            && anchor.bootSystemUptime >= 0
    }
}

protocol NexusRolloutMonotonicStateStoring: Sendable {
    func load(for domain: NexusRolloutAuthorityDomain) async throws
        -> NexusRolloutCommittedState?

    /// Atomically writes `next` iff the full current record equals `expected`.
    /// A false result is a normal concurrent-writer conflict.
    func compareAndSwap(
        _ next: NexusRolloutCommittedState,
        expected: NexusRolloutCommittedState?,
        for domain: NexusRolloutAuthorityDomain
    ) async throws -> Bool

    func remove(for domain: NexusRolloutAuthorityDomain) async throws
}

protocol NexusRolloutEnvelopeCaching: Sendable {
    func store(
        _ signedEnvelope: Data,
        digest: NexusRolloutPayloadDigest,
        for domain: NexusRolloutAuthorityDomain
    ) async throws

    func load(
        digest: NexusRolloutPayloadDigest,
        for domain: NexusRolloutAuthorityDomain
    ) async throws -> Data?

    func removeAll(
        except digest: NexusRolloutPayloadDigest?,
        for domain: NexusRolloutAuthorityDomain
    ) async throws
}

protocol NexusRolloutCachedEnvelopeVerifying: Sendable {
    func verifyCachedEnvelope(_ envelope: Data) throws
        -> NexusVerifiedRolloutManifest
}

extension NexusRolloutEnvelopeVerifier: NexusRolloutCachedEnvelopeVerifying {
    func verifyCachedEnvelope(_ envelope: Data) throws
        -> NexusVerifiedRolloutManifest
    {
        try verify(envelopeData: envelope)
    }
}

actor NexusRolloutAcceptanceStateMachine {
    private static let maximumCommitAttempts = 8

    private let stateStore: any NexusRolloutMonotonicStateStoring
    private let envelopeCache: any NexusRolloutEnvelopeCaching
    private let cacheVerifier: any NexusRolloutCachedEnvelopeVerifying

    init(
        stateStore: any NexusRolloutMonotonicStateStoring,
        envelopeCache: any NexusRolloutEnvelopeCaching,
        cacheVerifier: any NexusRolloutCachedEnvelopeVerifying
    ) {
        self.stateStore = stateStore
        self.envelopeCache = envelopeCache
        self.cacheVerifier = cacheVerifier
    }

    func accept(
        _ candidate: NexusVerifiedRolloutManifest,
        context: NexusRolloutAcceptanceContext,
        clock sample: NexusRolloutClockSample
    ) async throws -> NexusRolloutAcceptanceOutcome {
        let domain = NexusRolloutAuthorityDomain(context: context)
        if let rejection = Self.contextRejection(
            candidate.manifest,
            context: context
        ) {
            return .rejected(rejection)
        }

        for _ in 0 ..< Self.maximumCommitAttempts {
            let existing = try await stateStore.load(for: domain)
            let isIdempotent: Bool
            if let existing {
                if candidate.manifest.version < existing.version {
                    return .rejected(.lowerVersion)
                }
                if candidate.manifest.version == existing.version {
                    guard candidate.payloadDigest == existing.payloadDigest else {
                        return .rejected(.equalVersionDifferentDigest)
                    }
                    try Self.requireMatchingCommittedMetadata(
                        existing,
                        candidate: candidate
                    )
                    isIdempotent = true
                } else {
                    guard candidate.manifest.issuedAt >= existing.issuedAt else {
                        return .rejected(.issuedAtRegression)
                    }
                    isIdempotent = false
                }
            } else {
                isIdempotent = false
            }

            if let rejection = Self.intrinsicTimeRejection(
                candidate.manifest,
                policy: context.timePolicy
            ) {
                return .rejected(rejection)
            }

            let candidateRestrictions = NexusRolloutStickyRestrictions.from(
                candidate.manifest
            )
            let time: TrustedTimeAssessment
            switch Self.assessTrustedTime(
                sample,
                previous: existing?.trustedTimeAnchor,
                policy: context.timePolicy
            ) {
            case let .success(value):
                time = value
            case let .failure(reason):
                if isIdempotent {
                    guard existing?.positiveTimeWasValidated == false else {
                        return .rejected(.untrustedClock(reason))
                    }
                    _ = try await loadVerifiedCandidate(
                        candidate,
                        context: context,
                        preserving: existing?.payloadDigest
                    )
                    return .acceptedRestrictionsOnly(
                        existing!.stickyRestrictions
                    )
                }
                let previousRestrictions = existing?.stickyRestrictions
                    ?? .none
                guard candidateRestrictions.hasAnyRestriction,
                      candidateRestrictions.isAtLeastAsRestrictive(
                          as: previousRestrictions
                      )
                else {
                    return .rejected(.untrustedClock(reason))
                }
                let cached = try await loadVerifiedCandidate(
                    candidate,
                    context: context,
                    preserving: existing?.payloadDigest
                )
                let next = try NexusRolloutCommittedState(
                    version: cached.manifest.version,
                    payloadDigest: cached.payloadDigest,
                    issuedAt: cached.manifest.issuedAt,
                    expiresAt: cached.manifest.expiresAt,
                    stickyRestrictions: candidateRestrictions,
                    positiveTimeWasValidated: false,
                    trustedTimeAnchor: existing?.trustedTimeAnchor
                )
                guard try await stateStore.compareAndSwap(
                    next,
                    expected: existing,
                    for: domain
                ) else {
                    continue
                }
                try? await envelopeCache.removeAll(
                    except: cached.payloadDigest,
                    for: domain
                )
                return .acceptedRestrictionsOnly(candidateRestrictions)
            }
            if let rejection = Self.timeRejection(
                candidate.manifest,
                trustedNow: time.now,
                policy: context.timePolicy
            ) {
                return .rejected(rejection)
            }
            if isIdempotent, existing?.positiveTimeWasValidated == false {
                _ = try await loadVerifiedCandidate(
                    candidate,
                    context: context,
                    preserving: existing?.payloadDigest
                )
                return .acceptedRestrictionsOnly(existing!.stickyRestrictions)
            }

            let cached = try await loadVerifiedCandidate(
                candidate,
                context: context,
                preserving: existing?.payloadDigest
            )
            let restrictions = isIdempotent
                ? existing!.stickyRestrictions
                : candidateRestrictions
            let next = try NexusRolloutCommittedState(
                version: cached.manifest.version,
                payloadDigest: cached.payloadDigest,
                issuedAt: cached.manifest.issuedAt,
                expiresAt: cached.manifest.expiresAt,
                stickyRestrictions: restrictions,
                positiveTimeWasValidated: true,
                trustedTimeAnchor: time.nextAnchor
            )
            guard try await stateStore.compareAndSwap(
                next,
                expected: existing,
                for: domain
            ) else {
                continue
            }

            // The Keychain record is the authoritative commit point. Cleanup
            // happens only after it and can be retried safely after a crash.
            try? await envelopeCache.removeAll(
                except: cached.payloadDigest,
                for: domain
            )
            let accepted = NexusAcceptedRolloutManifest(
                verified: cached,
                context: context
            )
            return isIdempotent
                ? .idempotent(accepted)
                : .accepted(accepted)
        }
        throw NexusRolloutAcceptanceStateError.storageConflict
    }

    func evaluate(
        context: NexusRolloutAcceptanceContext,
        clock sample: NexusRolloutClockSample
    ) async throws -> NexusRolloutEvaluation {
        let domain = NexusRolloutAuthorityDomain(context: context)
        for _ in 0 ..< Self.maximumCommitAttempts {
            guard let existing = try await stateStore.load(for: domain)
            else {
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(
                        .noLastKnownGood
                    ),
                    stickyRestrictions: .none
                )
            }

            let envelope: Data
            do {
                guard let loaded = try await envelopeCache.load(
                    digest: existing.payloadDigest,
                    for: domain
                ) else {
                    return NexusRolloutEvaluation(
                        positiveAuthority: .requiresProductSafeFallback(
                            .cacheMissing
                        ),
                        stickyRestrictions: existing.stickyRestrictions
                    )
                }
                envelope = loaded
            } catch {
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(
                        .cacheInvalid
                    ),
                    stickyRestrictions: existing.stickyRestrictions
                )
            }

            let cached: NexusVerifiedRolloutManifest
            do {
                cached = try cacheVerifier.verifyCachedEnvelope(envelope)
            } catch {
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(
                        .cacheInvalid
                    ),
                    stickyRestrictions: existing.stickyRestrictions
                )
            }
            guard Self.matches(
                cached,
                committed: existing,
                context: context
            ) else {
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(
                        .contextMismatch
                    ),
                    stickyRestrictions: existing.stickyRestrictions
                )
            }
            guard existing.positiveTimeWasValidated else {
                try? await envelopeCache.removeAll(
                    except: existing.payloadDigest,
                    for: domain
                )
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(
                        .restrictionsOnly
                    ),
                    stickyRestrictions: existing.stickyRestrictions
                )
            }

            let time: TrustedTimeAssessment
            switch Self.assessTrustedTime(
                sample,
                previous: existing.trustedTimeAnchor,
                policy: context.timePolicy
            ) {
            case let .success(value):
                time = value
            case let .failure(reason):
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(
                        .untrustedClock(reason)
                    ),
                    stickyRestrictions: existing.stickyRestrictions
                )
            }
            if let rejection = Self.timeRejection(
                cached.manifest,
                trustedNow: time.now,
                policy: context.timePolicy
            ) {
                let reason: NexusRolloutSafeFallbackReason
                switch rejection {
                case .expired:
                    reason = .expired
                case .manifestLifetimeExceedsPolicy, .issuedInFuture:
                    reason = .timePolicyRejected
                default:
                    reason = .cacheInvalid
                }
                return NexusRolloutEvaluation(
                    positiveAuthority: .requiresProductSafeFallback(reason),
                    stickyRestrictions: existing.stickyRestrictions
                )
            }
            let anchored = try NexusRolloutCommittedState(
                version: existing.version,
                payloadDigest: existing.payloadDigest,
                issuedAt: existing.issuedAt,
                expiresAt: existing.expiresAt,
                stickyRestrictions: existing.stickyRestrictions,
                positiveTimeWasValidated: true,
                trustedTimeAnchor: time.nextAnchor
            )
            guard try await stateStore.compareAndSwap(
                anchored,
                expected: existing,
                for: domain
            ) else {
                continue
            }
            try? await envelopeCache.removeAll(
                except: anchored.payloadDigest,
                for: domain
            )
            return NexusRolloutEvaluation(
                positiveAuthority: .accepted(
                    NexusAcceptedRolloutManifest(
                        verified: cached,
                        context: context
                    )
                ),
                stickyRestrictions: anchored.stickyRestrictions
            )
        }
        throw NexusRolloutAcceptanceStateError.storageConflict
    }

    private func loadVerifiedCandidate(
        _ candidate: NexusVerifiedRolloutManifest,
        context: NexusRolloutAcceptanceContext,
        preserving committedDigest: NexusRolloutPayloadDigest?
    ) async throws -> NexusVerifiedRolloutManifest {
        // Removing stale orphan generations before the candidate write bounds
        // crash debris to the committed slot plus at most one pending slot.
        let domain = NexusRolloutAuthorityDomain(context: context)
        try await envelopeCache.removeAll(
            except: committedDigest,
            for: domain
        )
        try await envelopeCache.store(
            candidate.signedEnvelopeBytes,
            digest: candidate.payloadDigest,
            for: domain
        )
        guard let storedEnvelope = try await envelopeCache.load(
            digest: candidate.payloadDigest,
            for: domain
        ) else {
            throw NexusRolloutAcceptanceStateError.corruptMonotonicState
        }
        let cached = try cacheVerifier.verifyCachedEnvelope(storedEnvelope)
        guard Self.matches(
            cached,
            candidate: candidate,
            context: context
        ) else {
            throw NexusRolloutAcceptanceStateError.corruptMonotonicState
        }
        return cached
    }

    /// Account logout/deletion removes the Keychain commit first. A crash can
    /// then leave only an ignored envelope orphan, never account authority.
    func discardAccountState(
        context: NexusRolloutAcceptanceContext
    ) async throws {
        guard case .account = context.scope else {
            throw NexusRolloutAcceptanceStateError.invalidAcceptanceContext
        }
        let domain = NexusRolloutAuthorityDomain(context: context)
        try await stateStore.remove(for: domain)
        try await envelopeCache.removeAll(except: nil, for: domain)
    }

    private static func contextRejection(
        _ manifest: NexusRolloutManifest,
        context: NexusRolloutAcceptanceContext
    ) -> NexusRolloutAcceptanceRejection? {
        guard manifest.environment == context.environment else {
            return .environmentMismatch
        }
        guard manifest.platform == context.platform else {
            return .platformMismatch
        }
        guard manifest.bundleID == context.bundleID else {
            return .bundleMismatch
        }
        guard manifest.minimumBuild <= context.currentBuild,
              context.currentBuild <= manifest.maximumBuild
        else {
            return .buildNotEligible
        }
        guard manifest.scope == context.scope else {
            return .scopeMismatch
        }
        return nil
    }

    private static func timeRejection(
        _ manifest: NexusRolloutManifest,
        trustedNow: Date,
        policy: NexusRolloutTimePolicy
    ) -> NexusRolloutAcceptanceRejection? {
        if let rejection = intrinsicTimeRejection(manifest, policy: policy) {
            return rejection
        }
        let latestPermittedIssue = trustedNow.addingTimeInterval(
            policy.maximumFutureIssuedAtSkew
        )
        guard manifest.issuedAt <= latestPermittedIssue else {
            return .issuedInFuture
        }
        guard manifest.expiresAt > trustedNow else {
            return .expired
        }
        return nil
    }

    private static func intrinsicTimeRejection(
        _ manifest: NexusRolloutManifest,
        policy: NexusRolloutTimePolicy
    ) -> NexusRolloutAcceptanceRejection? {
        let lifetime = manifest.expiresAt.timeIntervalSince(manifest.issuedAt)
        guard lifetime.isFinite,
              lifetime > 0,
              lifetime <= policy.maximumManifestLifetime
        else {
            return .manifestLifetimeExceedsPolicy
        }
        return nil
    }

    private struct TrustedTimeAssessment {
        let now: Date
        let nextAnchor: NexusRolloutTrustedTimeAnchor
    }

    private static func assessTrustedTime(
        _ sample: NexusRolloutClockSample,
        previous: NexusRolloutTrustedTimeAnchor?,
        policy: NexusRolloutTimePolicy
    ) -> Result<TrustedTimeAssessment, NexusRolloutClockTrustFailure> {
        guard let previous else {
            guard sample.wallClockTrust == .trusted else {
                return .failure(.noTrustedTimeAnchor)
            }
            return .success(
                TrustedTimeAssessment(
                    now: sample.wallTime,
                    nextAnchor: NexusRolloutTrustedTimeAnchor(
                        bootSessionIdentifier: sample.bootSessionIdentifier,
                        bootObservedWallTime: sample.wallTime,
                        bootTrustedWallTime: sample.wallTime,
                        latestTrustedWallTimeFloor: sample.wallTime,
                        bootSystemUptime: sample.systemUptime
                    )
                )
            )
        }

        let trustedNow: Date
        let nextAnchor: NexusRolloutTrustedTimeAnchor
        if sample.bootSessionIdentifier == previous.bootSessionIdentifier {
            let elapsed = sample.systemUptime - previous.bootSystemUptime
            guard elapsed >= 0 else {
                return .failure(.uptimeMovedBackwards)
            }
            // Both drift and monotonic time derive from the fixed boot anchor,
            // so repeated samples cannot accumulate the skew allowance.
            let expectedObserved = previous.bootObservedWallTime
                .addingTimeInterval(elapsed)
            let drift = sample.wallTime.timeIntervalSince(expectedObserved)
            guard abs(drift) <= policy.maximumSameBootWallClockDrift else {
                return .failure(
                    drift < 0
                        ? .wallClockRollback
                        : .wallClockDiscontinuity
                )
            }
            let monotonicFloor = previous.bootTrustedWallTime
                .addingTimeInterval(elapsed)
            trustedNow = max(
                previous.latestTrustedWallTimeFloor,
                monotonicFloor,
                sample.wallTime
            )
            nextAnchor = NexusRolloutTrustedTimeAnchor(
                bootSessionIdentifier: previous.bootSessionIdentifier,
                bootObservedWallTime: previous.bootObservedWallTime,
                bootTrustedWallTime: previous.bootTrustedWallTime,
                latestTrustedWallTimeFloor: trustedNow,
                bootSystemUptime: previous.bootSystemUptime
            )
        } else {
            guard sample.wallClockTrust == .trusted else {
                return .failure(.untrustedWallClockAfterReboot)
            }
            let rollback = previous.latestTrustedWallTimeFloor
                .timeIntervalSince(sample.wallTime)
            guard rollback <= policy.maximumCrossBootWallClockRollback else {
                return .failure(.wallClockRollback)
            }
            let advance = sample.wallTime.timeIntervalSince(
                previous.latestTrustedWallTimeFloor
            )
            guard advance <= policy.maximumCrossBootWallClockAdvance else {
                return .failure(.wallClockDiscontinuity)
            }
            trustedNow = max(
                previous.latestTrustedWallTimeFloor,
                sample.wallTime
            )
            nextAnchor = NexusRolloutTrustedTimeAnchor(
                bootSessionIdentifier: sample.bootSessionIdentifier,
                bootObservedWallTime: sample.wallTime,
                bootTrustedWallTime: trustedNow,
                latestTrustedWallTimeFloor: trustedNow,
                bootSystemUptime: sample.systemUptime
            )
        }

        guard trustedNow >= NexusRolloutLimits.earliestTimestamp,
              trustedNow <= NexusRolloutLimits.latestTimestamp
        else {
            return .failure(.wallClockDiscontinuity)
        }
        return .success(
            TrustedTimeAssessment(
                now: trustedNow,
                nextAnchor: nextAnchor
            )
        )
    }

    private static func matches(
        _ cached: NexusVerifiedRolloutManifest,
        candidate: NexusVerifiedRolloutManifest,
        context: NexusRolloutAcceptanceContext
    ) -> Bool {
        cached.payloadDigest == candidate.payloadDigest
            && cached.manifest == candidate.manifest
            && contextRejection(cached.manifest, context: context) == nil
    }

    private static func matches(
        _ cached: NexusVerifiedRolloutManifest,
        committed: NexusRolloutCommittedState,
        context: NexusRolloutAcceptanceContext
    ) -> Bool {
        cached.manifest.version == committed.version
            && cached.payloadDigest == committed.payloadDigest
            && cached.manifest.issuedAt == committed.issuedAt
            && cached.manifest.expiresAt == committed.expiresAt
            && NexusRolloutStickyRestrictions.from(cached.manifest)
                == committed.stickyRestrictions
            && contextRejection(cached.manifest, context: context) == nil
    }

    private static func requireMatchingCommittedMetadata(
        _ committed: NexusRolloutCommittedState,
        candidate: NexusVerifiedRolloutManifest
    ) throws {
        guard candidate.manifest.issuedAt == committed.issuedAt,
              candidate.manifest.expiresAt == committed.expiresAt,
              NexusRolloutStickyRestrictions.from(candidate.manifest)
                == committed.stickyRestrictions
        else {
            throw NexusRolloutAcceptanceStateError.corruptMonotonicState
        }
    }
}
