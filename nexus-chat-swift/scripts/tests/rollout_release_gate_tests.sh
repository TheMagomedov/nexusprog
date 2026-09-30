#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/../lib/rollout_release_gate.sh"

fixture_root="$(mktemp -d "${TMPDIR:-/tmp}/nexus-rollout-gate.XXXXXX")"
trap 'rm -rf "$fixture_root"' EXIT

baseline="$fixture_root/baseline"
mkdir -p \
  "$baseline/Nexus.xcodeproj" \
  "$baseline/NexusApp" \
  "$baseline/Sources/NexusAppFeature" \
  "$baseline/Sources/NexusRollout" \
  "$baseline/Tests/NexusRolloutTests"

cat > "$baseline/Package.swift" <<'SWIFT'
let package = Package(
    products: [],
    targets: [
        .target(name: "NexusCore"),
        .target(
            name: "NexusRollout",
            dependencies: ["NexusCore"]
        ),
        .target(name: "NexusAppFeature", dependencies: ["NexusCore"]),
        .target(name: "NexusMessaging", dependencies: ["NexusCore"]),
        // TEST_TARGETS_BEGIN
        .testTarget(name: "NexusCoreTests", dependencies: ["NexusCore"]),
        // LATE_TEST_TARGETS_BEGIN
        .testTarget(
            name: "NexusRolloutTests",
            dependencies: ["NexusRollout", "NexusCore"]
        ),
    ]
)
SWIFT

cat > "$baseline/Nexus.xcodeproj/project.pbxproj" <<'PBX'
// NexusApp links only the NexusAppFeature package product.
PBX

cat > "$baseline/NexusApp/NexusApp.swift" <<'SWIFT'
import NexusAppFeature

func bootstrap() async throws {
    _ = try await NexusAppComposition.productionAsync(
        rollout: .bundledProduction
    )
}
SWIFT

cat > "$baseline/Sources/NexusAppFeature/NexusAppCoordinator.swift" <<'SWIFT'
public enum NexusRemoteKillSwitchUnavailableReason {
    case signedBackendContractNotPublished
}

public enum NexusRemoteKillSwitchState {
    case unavailable(reason: NexusRemoteKillSwitchUnavailableReason)

    public var isAvailable: Bool { false }
}

let bundledRemoteState = NexusRemoteKillSwitchState.unavailable(
    reason: .signedBackendContractNotPublished
)
SWIFT

cat > "$baseline/Sources/NexusRollout/RemoteRolloutModels.swift" <<'SWIFT'
public struct NexusRolloutAccountBinding:
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public var description: String { "NexusRolloutAccountBinding(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

public enum NexusRolloutScope:
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public var description: String { "NexusRolloutScope(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

public struct NexusRolloutManifest:
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public var description: String { "NexusRolloutManifest(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

public struct NexusRolloutAcceptanceContext:
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public var description: String {
        "NexusRolloutAcceptanceContext(redacted)"
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

public struct NexusVerifiedRolloutManifest:
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    public let keyID: String
    init() { keyID = "opaque" }
    public var description: String {
        "NexusVerifiedRolloutManifest(redacted)"
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

struct NexusAcceptedRolloutManifest:
    CustomStringConvertible,
    CustomDebugStringConvertible,
    CustomReflectable
{
    let manifest: Int
    init() { manifest = 0 }
    public var description: String {
        "NexusAcceptedRolloutManifest(redacted)"
    }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: [])
    }
}

actor NexusRolloutAcceptanceStateMachine {
    init(storage: Any) {}
    func accept() {
        _ = NexusAcceptedRolloutManifest()
    }
    func evaluate() {
        _ = NexusAcceptedRolloutManifest()
    }
}
SWIFT

cat > "$baseline/Sources/NexusRollout/RemoteRolloutVerifier.swift" <<'SWIFT'
public protocol NexusRolloutPublicKeyProviding {
    func ed25519PublicKey(for keyID: String) -> Data?
}

public struct NexusUnavailableRolloutPublicKeyProvider:
    NexusRolloutPublicKeyProviding
{
    public init() {}
    public func ed25519PublicKey(for _: String) -> Data? { nil }
}

public protocol NexusRolloutSignatureVerifying {}

public struct NexusRolloutEnvelopeVerifier {
    public static let envelopeSchema = "nexus.rollout.envelope.v1"
    private let signatureVerifier: any NexusRolloutSignatureVerifying
    public init() {
        signatureVerifier = NexusEd25519RolloutSignatureVerifier(
            keyProvider: NexusUnavailableRolloutPublicKeyProvider()
        )
    }
    init(signatureVerifier: any NexusRolloutSignatureVerifying) {}
    public func verify() -> NexusVerifiedRolloutManifest {
        NexusVerifiedRolloutManifest()
    }
}

public struct NexusEd25519RolloutSignatureVerifier:
    NexusRolloutSignatureVerifying
{
    private let keyProvider: NexusRolloutPublicKeyProviding
    init(keyProvider: NexusRolloutPublicKeyProviding) {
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
SWIFT

cat > "$baseline/Sources/NexusRollout/RemoteRolloutRouting.swift" <<'SWIFT'
struct NexusRolloutDependencyPolicy {
    let shadowForbiddenFeatures: Set<NexusFeature>
}

enum NexusRolloutRouteResolver {
    static func resolve(
        global: NexusAcceptedRolloutManifest,
        account acceptedAccount: NexusAcceptedRolloutManifest?,
        expectedAccountBinding: NexusRolloutAccountBinding?,
        dependencies: NexusRolloutDependencyPolicy
    ) {
        if acceptedAccount != nil {
            _ = expectedAccountBinding
        } else if expectedAccountBinding != nil {
            fatalError()
        }
        _ = dependencies
    }

    static func applyCompiledRouteHoles(
        _ route: FeatureRoute,
        feature: NexusFeature,
        policy: NexusRolloutDependencyPolicy,
        hasAccountAuthority: Bool
    ) -> FeatureRoute {
        if route == .canary, !hasAccountAuthority {
            return .disabled
        }
        if route == .shadow,
           policy.shadowForbiddenFeatures.contains(feature)
        {
            return .disabled
        }
        return route
    }
}
SWIFT

cat > "$baseline/Sources/NexusRollout/RemoteRolloutCache.swift" <<'SWIFT'
protocol NexusRolloutMonotonicStateStoring {}
protocol NexusRolloutEnvelopeCaching {}
protocol NexusRolloutCachedEnvelopeVerifying {}

actor NexusProtectedRolloutEnvelopeCache {
    init(root: URL) {
        guard root.isFileURL, !root.path.isEmpty else { fatalError() }
    }
}

final class NexusKeychainRolloutMonotonicStateStore {
    static let nativeService =
        "com.nexuscorp.chat.native.rollout.monotonic.v1"
    init() {}
}

struct NexusRolloutAuthorityStorageToken {
    init(domain: NexusRolloutAuthorityDomain) {
        var material = Data("NEXUS-ROLLOUT-AUTHORITY-V1\0".utf8)
        material.append(Data(domain.environment.rawValue.utf8))
        material.append(Data(domain.platform.rawValue.utf8))
        material.append(Data(domain.bundleID.utf8))
        switch domain.scope {
        case .global:
            material.append(Data([0]))
        case let .account(binding):
            material.append(Data([1]))
            material.append(Data(binding.rawValue.utf8))
        }
    }
}
SWIFT

cat > "$baseline/Tests/NexusRolloutTests/RemoteRolloutParserTests.swift" <<'SWIFT'
let fixtureKid = "test-rollout-fixture-20260810"
let privateSeedMarker =
    "NEXUS_TEST_ROLLOUT_PRIVATE_SEED_DO_NOT_SHIP_20260810"
SWIFT

pass_count=0
negative_count=0

expect_boundary_pass() {
  local name="$1"
  local root="$2"
  local log_file="$fixture_root/$name.log"
  if ! verify_rollout_release_boundary "$root" >"$log_file" 2>&1; then
    echo "rollout gate self-test unexpectedly failed: $name" >&2
    cat "$log_file" >&2
    exit 1
  fi
  ((pass_count += 1))
}

expect_boundary_fail() {
  local name="$1"
  local root="$2"
  local log_file="$fixture_root/$name.log"
  if verify_rollout_release_boundary "$root" >"$log_file" 2>&1; then
    echo "rollout gate self-test unexpectedly passed: $name" >&2
    exit 1
  fi
  ((negative_count += 1))
}

expect_artifact_pass() {
  local name="$1"
  local app="$2"
  local executable="$3"
  local log_file="$fixture_root/$name.log"
  if ! verify_rollout_release_artifact \
    "$app" "$executable" >"$log_file" 2>&1
  then
    echo "rollout artifact self-test unexpectedly failed: $name" >&2
    cat "$log_file" >&2
    exit 1
  fi
  ((pass_count += 1))
}

expect_artifact_fail() {
  local name="$1"
  local app="$2"
  local executable="$3"
  local log_file="$fixture_root/$name.log"
  if verify_rollout_release_artifact \
    "$app" "$executable" >"$log_file" 2>&1
  then
    echo "rollout artifact self-test unexpectedly passed: $name" >&2
    exit 1
  fi
  ((negative_count += 1))
}

copy_case() {
  local name="$1"
  local destination="$fixture_root/$name"
  cp -R "$baseline" "$destination"
  printf '%s\n' "$destination"
}

replace_exact_line() {
  local file="$1"
  local before="$2"
  local after="$3"
  local temporary="$file.rewrite"
  awk -v before="$before" -v after="$after" '
    $0 == before { print after; next }
    { print }
  ' "$file" > "$temporary"
  mv "$temporary" "$file"
}

expect_boundary_pass baseline "$baseline"

case_root="$(copy_case graph-product-leak)"
replace_exact_line \
  "$case_root/Package.swift" \
  '        // TEST_TARGETS_BEGIN' \
  '        .target(name: "Runtime", dependencies: ["NexusRollout"]),'
expect_boundary_fail graph-product-leak "$case_root"

case_root="$(copy_case late-test-dependency-leak)"
replace_exact_line \
  "$case_root/Package.swift" \
  '        // LATE_TEST_TARGETS_BEGIN' \
  '        .testTarget(name: "LateTests", dependencies: ["NexusRollout"]),'
expect_boundary_fail late-test-dependency-leak "$case_root"

case_root="$(copy_case remapped-target-source)"
replace_exact_line \
  "$case_root/Package.swift" \
  '            dependencies: ["NexusCore"]' \
  '            dependencies: ["NexusCore"], path: "Sources/Runtime"'
expect_boundary_fail remapped-target-source "$case_root"

case_root="$(copy_case app-import-leak)"
printf '\nimport NexusRollout\n' >> "$case_root/NexusApp/NexusApp.swift"
expect_boundary_fail app-import-leak "$case_root"

case_root="$(copy_case xcode-link-leak)"
printf '\nNexusRollout in Frameworks\n' \
  >> "$case_root/Nexus.xcodeproj/project.pbxproj"
expect_boundary_fail xcode-link-leak "$case_root"

case_root="$(copy_case private-key-leak)"
printf '\nlet key = Curve25519.Signing.PrivateKey()\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail private-key-leak "$case_root"

case_root="$(copy_case fetch-origin-leak)"
printf '\nlet endpoint = "https://rollout.invalid"\nlet request: URLRequest? = nil\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail fetch-origin-leak "$case_root"

case_root="$(copy_case posix-socket-leak)"
printf '\nlet fd = socket(AF_INET, SOCK_STREAM, 0)\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail posix-socket-leak "$case_root"

case_root="$(copy_case url-connection-leak)"
printf '\nlet connection = NSURLConnection()\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail url-connection-leak "$case_root"

case_root="$(copy_case dynamic-key-leak)"
printf '\nlet dynamicKey = Bundle.main.object(forInfoDictionaryKey: "kid")\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail dynamic-key-leak "$case_root"

case_root="$(copy_case command-path-leak)"
printf '\nlet selector = NSSelectorFromString("disableEverything")\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail command-path-leak "$case_root"

case_root="$(copy_case data-contents-url-leak)"
printf '\nlet remoteBytes = try Data(contentsOf: injectedURL)\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail data-contents-url-leak "$case_root"

case_root="$(copy_case public-verifier-injection)"
printf '\npublic init(keyProvider: Any) {}\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift"
expect_boundary_fail public-verifier-injection "$case_root"

case_root="$(copy_case alternate-key-provider)"
cat >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift" <<'SWIFT'
struct AlternateKeyProvider: NexusRolloutPublicKeyProviding {
    func ed25519PublicKey(for _: String) -> Data? { Data(repeating: 1, count: 32) }
}
SWIFT
expect_boundary_fail alternate-key-provider "$case_root"

case_root="$(copy_case rewired-public-verifier)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift" \
  '        signatureVerifier = NexusEd25519RolloutSignatureVerifier(' \
  '        signatureVerifier = AlwaysAcceptingVerifier('
expect_boundary_fail rewired-public-verifier "$case_root"

case_root="$(copy_case always-success-ed25519-verifier)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift" \
  '        guard let rawKey = keyProvider.ed25519PublicKey(for: keyID) else {' \
  '        return'
expect_boundary_fail always-success-ed25519-verifier "$case_root"

case_root="$(copy_case aliased-verifier-injection)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift" \
  '    init(signatureVerifier: any NexusRolloutSignatureVerifying) {}' \
  '    public init(source: Any) {}'
expect_boundary_fail aliased-verifier-injection "$case_root"

case_root="$(copy_case verifier-extension-factory)"
cat >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift" <<'SWIFT'
extension NexusRolloutEnvelopeVerifier {
    public init(storage: Any) { self.init() }
}
SWIFT
expect_boundary_fail verifier-extension-factory "$case_root"

case_root="$(copy_case accepted-token-forge)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift" \
  '    init() { manifest = 0 }' \
  '    public init() { manifest = 0 }'
expect_boundary_fail accepted-token-forge "$case_root"

case_root="$(copy_case public-accepted-capability)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift" \
  'struct NexusAcceptedRolloutManifest:' \
  'public struct NexusAcceptedRolloutManifest:'
expect_boundary_fail public-accepted-capability "$case_root"

case_root="$(copy_case public-state-store-injection)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift" \
  '    init(storage: Any) {}' \
  '    public init(storage: Any) {}'
expect_boundary_fail public-state-store-injection "$case_root"

case_root="$(copy_case public-acceptance-actor)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift" \
  'actor NexusRolloutAcceptanceStateMachine {' \
  'public actor NexusRolloutAcceptanceStateMachine {'
expect_boundary_fail public-acceptance-actor "$case_root"

case_root="$(copy_case token-extension-factory)"
cat >> "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift" <<'SWIFT'
extension NexusAcceptedRolloutManifest {
    public static func forged() -> Self { fatalError() }
}
SWIFT
expect_boundary_fail token-extension-factory "$case_root"

case_root="$(copy_case free-token-factory)"
printf '\npublic func forgedToken() -> NexusAcceptedRolloutManifest { fatalError() }\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift"
expect_boundary_fail free-token-factory "$case_root"

case_root="$(copy_case verifier-file-token-factory)"
cat >> "$case_root/Sources/NexusRollout/RemoteRolloutVerifier.swift" <<'SWIFT'
public func forgedInVerifier() -> NexusVerifiedRolloutManifest {
    NexusVerifiedRolloutManifest()
}
SWIFT
expect_boundary_fail verifier-file-token-factory "$case_root"

case_root="$(copy_case accepted-wrapper-constructor)"
printf '\npublic let wrappedAuthority: Any = NexusAcceptedRolloutManifest()\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift"
expect_boundary_fail accepted-wrapper-constructor "$case_root"

case_root="$(copy_case free-runtime-factory)"
printf '\npublic func makeEngine() -> NexusRolloutAcceptanceStateMachine { fatalError() }\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift"
expect_boundary_fail free-runtime-factory "$case_root"

case_root="$(copy_case public-cache-constructor)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutCache.swift" \
  '    init(root: URL) {' \
  '    public init(root: URL) {'
expect_boundary_fail public-cache-constructor "$case_root"

case_root="$(copy_case non-file-cache-root)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutCache.swift" \
  '        guard root.isFileURL, !root.path.isEmpty else { fatalError() }' \
  '        guard !root.path.isEmpty else { fatalError() }'
expect_boundary_fail non-file-cache-root "$case_root"

case_root="$(copy_case authority-namespace-omits-environment)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutCache.swift" \
  '        material.append(Data(domain.environment.rawValue.utf8))' \
  '        material.append(Data("all-environments".utf8))'
expect_boundary_fail authority-namespace-omits-environment "$case_root"

case_root="$(copy_case authority-namespace-omits-account)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutCache.swift" \
  '            material.append(Data(binding.rawValue.utf8))' \
  '            material.append(Data("all-accounts".utf8))'
expect_boundary_fail authority-namespace-omits-account "$case_root"

case_root="$(copy_case pre-acceptance-routing)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutRouting.swift" \
  '        global: NexusAcceptedRolloutManifest,' \
  '        global: NexusVerifiedRolloutManifest,'
expect_boundary_fail pre-acceptance-routing "$case_root"

case_root="$(copy_case public-route-resolver)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutRouting.swift" \
  'enum NexusRolloutRouteResolver {' \
  'public enum NexusRolloutRouteResolver {'
expect_boundary_fail public-route-resolver "$case_root"

case_root="$(copy_case default-account-authority)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutRouting.swift" \
  '        expectedAccountBinding: NexusRolloutAccountBinding?,' \
  '        expectedAccountBinding: NexusRolloutAccountBinding? = nil,'
expect_boundary_fail default-account-authority "$case_root"

case_root="$(copy_case canary-without-account-authority)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutRouting.swift" \
  '        if route == .canary, !hasAccountAuthority {' \
  '        if false {'
expect_boundary_fail canary-without-account-authority "$case_root"

case_root="$(copy_case compiled-shadow-hole-removed)"
replace_exact_line \
  "$case_root/Sources/NexusRollout/RemoteRolloutRouting.swift" \
  '           policy.shadowForbiddenFeatures.contains(feature)' \
  '           false'
expect_boundary_fail compiled-shadow-hole-removed "$case_root"

case_root="$(copy_case public-accepted-outcome)"
printf '\npublic enum NexusRolloutAcceptanceOutcome {}\n' \
  >> "$case_root/Sources/NexusRollout/RemoteRolloutModels.swift"
expect_boundary_fail public-accepted-outcome "$case_root"

case_root="$(copy_case fixture-sentinel-leak)"
printf '\nlet leakedKid = "test-rollout-fixture-20260810"\n' \
  >> "$case_root/NexusApp/NexusApp.swift"
expect_boundary_fail fixture-sentinel-leak "$case_root"

case_root="$(copy_case positive-marketing-claim)"
printf '\nlet claim = "Remote kill switch is available"\n' \
  >> "$case_root/NexusApp/NexusApp.swift"
expect_boundary_fail positive-marketing-claim "$case_root"

artifact_app="$fixture_root/Nexus.app"
mkdir -p "$artifact_app"
artifact_executable="$artifact_app/Nexus"
printf 'native application without remote policy\n' > "$artifact_executable"
chmod +x "$artifact_executable"
expect_artifact_pass artifact-baseline "$artifact_app" "$artifact_executable"

artifact_leak_app="$fixture_root/Nexus-leak.app"
cp -R "$artifact_app" "$artifact_leak_app"
artifact_leak_executable="$artifact_leak_app/Nexus"
printf 'NEXUS_TEST_ROLLOUT_PRIVATE_SEED_DO_NOT_SHIP_20260810\n' \
  >> "$artifact_leak_executable"
expect_artifact_fail artifact-fixture-leak \
  "$artifact_leak_app" "$artifact_leak_executable"

artifact_authority_app="$fixture_root/Nexus-authority-leak.app"
cp -R "$artifact_app" "$artifact_authority_app"
artifact_authority_executable="$artifact_authority_app/Nexus"
printf 'NEXUS-ROLLOUT-AUTHORITY-V1\n' \
  >> "$artifact_authority_executable"
expect_artifact_fail artifact-authority-leak \
  "$artifact_authority_app" "$artifact_authority_executable"

printf 'Rollout release-gate self-tests passed: %d positive, %d negative.\n' \
  "$pass_count" "$negative_count"
