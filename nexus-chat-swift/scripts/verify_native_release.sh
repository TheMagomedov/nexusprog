#!/usr/bin/env bash
set -euo pipefail

scope="all"
bootstrap=0
skip_audit=0
require_tracked_inputs=1
cargo_audit_version="0.22.2"

usage() {
  cat <<'USAGE'
Usage: scripts/verify_native_release.sh [options]

Options:
  --scope all|boundary|swift|rust
      all       Run boundary, artifact, Swift, and Rust verification (default).
      boundary  Run canonical-boundary and tracked-secret checks only.
      swift     Run boundary, artifact, and Swift package checks.
      rust      Run boundary, artifact, and Rust checks.
  --bootstrap
      Install missing rustfmt, Clippy, and cargo-audit before verification.
      This mode may access the network and modifies the active Rust toolchain.
  --skip-audit
      Skip cargo-audit. Intended only when CI runs an equivalent dedicated
      dependency-audit step.
  --allow-untracked-inputs
      Permit newly created canonical inputs in a local worktree. This is only
      for pre-commit development; CI and release verification must not use it.
  -h, --help
      Show this help.
USAGE
}

while (($# > 0)); do
  case "$1" in
    --scope)
      (($# >= 2)) || {
        echo "Missing value for --scope" >&2
        exit 2
      }
      scope="$2"
      shift 2
      ;;
    --bootstrap)
      bootstrap=1
      shift
      ;;
    --skip-audit)
      skip_audit=1
      shift
      ;;
    --allow-untracked-inputs)
      require_tracked_inputs=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$scope" in
  all|boundary|swift|rust) ;;
  *)
    echo "Invalid scope: $scope" >&2
    exit 2
    ;;
esac

log() {
  printf '\n==> %s\n' "$1"
}

fail() {
  echo "ERROR: $1" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "Missing required command: $1"
}

require_command git

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
swift_root="$(cd "$script_dir/.." && pwd)"
repo_root="$(git -C "$swift_root" rev-parse --show-toplevel)"
expected_swift_root="$repo_root/nexus-chat-swift"
rust_root="$swift_root/Native/E2EE/nexus_e2ee_core_v2"
rust_manifest="$rust_root/Cargo.toml"
rust_lockfile="$rust_root/Cargo.lock"
artifact_manifest="$rust_root/IOS_RELEASE_SHA256.txt"
webrtc_artifact_manifest="$swift_root/Vendor/WEBRTC_RELEASE_SHA256.txt"
webrtc_provenance="$swift_root/Vendor/WEBRTC_PROVENANCE.md"
rollout_gate_library="$script_dir/lib/rollout_release_gate.sh"
legacy_retirement_gate_library="$script_dir/lib/legacy_retirement_gate.sh"

[[ -f "$rollout_gate_library" ]] || fail \
  "Missing remote-rollout release-gate library: $rollout_gate_library"
source "$rollout_gate_library"
[[ -f "$legacy_retirement_gate_library" ]] || fail \
  "Missing legacy-retirement boundary library: $legacy_retirement_gate_library"
source "$legacy_retirement_gate_library"

[[ "$swift_root" == "$expected_swift_root" ]] || fail \
  "Canonical Swift root must be $expected_swift_root (found $swift_root)"

verify_e2ee_release_gate() {
  log "E2EE fail-closed release contract"

  local policy_source="$swift_root/Sources/NexusE2EE/E2EEWire.swift"
  [[ -f "$policy_source" ]] || fail \
    "Missing E2EE release policy source"
  grep -Fqx \
    '    public static let clientBuildReady = false' \
    "$policy_source" || fail \
    "E2EE client build readiness is not pinned false"
  grep -Fqx \
    '    public static let releaseQualification = E2EEReleaseQualification.currentlyBlocked' \
    "$policy_source" || fail \
    "E2EE release qualification is not pinned to the blocked manifest"
  grep -Fqx \
    '        clientBuildReady && releaseQualification.isApproved' \
    "$policy_source" || fail \
    "E2EE activation no longer requires both reviewed release gates"
  grep -Fqx \
    '    public static let marketingClaimAuthorized = false' \
    "$policy_source" || fail \
    "E2EE marketing authorization is not pinned false"
  grep -Fqx \
    '        blockers: E2EEReleaseBlocker.allCases' \
    "$policy_source" || fail \
    "E2EE release qualification no longer includes every declared blocker"
  local blocker_marker
  for blocker_marker in \
    'case messagingIntegration = "messaging_integration"' \
    'case authenticatedBackendContract = "authenticated_backend_contract"' \
    'case physicalCrossPlatformInterop = "physical_cross_platform_interop"' \
    'case independentCryptoReviewAndProvenance =' \
    '"independent_crypto_review_and_provenance"'
  do
    grep -Fq "$blocker_marker" "$policy_source" || fail \
      "E2EE release blocker manifest is incomplete: $blocker_marker"
  done
  if grep -Fq \
    '        clientBuildReady: Bool,' \
    "$policy_source"
  then
    fail "E2EE availability must not accept caller-provided build readiness"
  fi
  if grep -R -Eq \
    'public[[:space:]]+(static[[:space:]]+)?func[[:space:]]+(call|execute|send|receive)AfterReleaseAuthorization' \
    "$swift_root/Sources/NexusE2EE"
  then
    fail "E2EE qualification-only helpers must remain internal to @testable"
  fi

  local messaging_target_block
  messaging_target_block="$(
    awk '
      function paren_delta(text, copy, opens, closes) {
        copy = text
        opens = gsub(/\(/, "", copy)
        copy = text
        closes = gsub(/\)/, "", copy)
        return opens - closes
      }
      !capturing && /^[[:space:]]*\.target\([[:space:]]*$/ {
        capturing = 1
        depth = 1
        block = $0 ORS
        next
      }
      capturing {
        block = block $0 ORS
        depth += paren_delta($0)
        if (depth == 0) {
          if (block ~ /name: "NexusMessaging"/) {
            printf "%s", block
            exit
          }
          capturing = 0
          block = ""
        }
      }
    ' "$swift_root/Package.swift"
  )"
  [[ -n "$messaging_target_block" ]] || fail \
    "Unable to locate the NexusMessaging target declaration"
  if grep -Fq '"NexusE2EE"' <<<"$messaging_target_block"; then
    fail "NexusMessaging must remain isolated from NexusE2EE while release-blocked"
  fi
  if git -C "$repo_root" grep -Eq \
    '^[[:space:]]*import[[:space:]]+NexusE2EE([[:space:]]|$)' \
    -- nexus-chat-swift/Sources/NexusMessaging
  then
    fail "NexusMessaging imports NexusE2EE while release-blocked"
  fi

  local forbidden_activation_routes
  forbidden_activation_routes="$(
    git -C "$repo_root" grep -n -E \
      '/(e2ee|prekeys)(/|[^[:alnum:]_]|$)' \
      -- \
      nexus-chat-swift/NexusApp \
      nexus-chat-swift/Sources \
      ':(exclude)nexus-chat-swift/Sources/NexusE2EE' \
      2>/dev/null || true
  )"
  if [[ -n "$forbidden_activation_routes" ]]; then
    printf 'E2EE routes outside the gated adapter:\n%s\n' \
      "$forbidden_activation_routes" >&2
    fail "Release source contains an E2EE backend bypass"
  fi

  local forbidden_core_imports
  forbidden_core_imports="$(
    git -C "$repo_root" grep -n -E \
      '(^[[:space:]]*import[[:space:]]+NexusE2EECoreC([[:space:]]|$)|nexus_e2ee_(call|string_free))' \
      -- \
      nexus-chat-swift/NexusApp \
      nexus-chat-swift/Sources \
      ':(exclude)nexus-chat-swift/Sources/NexusE2EE' \
      2>/dev/null || true
  )"
  if [[ -n "$forbidden_core_imports" ]]; then
    printf 'Direct E2EE C-core imports outside the gated adapter:\n%s\n' \
      "$forbidden_core_imports" >&2
    fail "Release source bypasses the E2EE Swift adapter"
  fi

  local positive_e2ee_claims
  positive_e2ee_claims="$(
    git -C "$repo_root" grep -n -Ei \
      '"[^"]*(end[- ]to[- ]end encrypted|e2ee (is )?(enabled|available|ready|active)|e2ee (включено|доступно|готово|активно)|сквозное шифрование (включено|доступно)|защищено сквозным шифрованием)[^"]*"' \
      -- \
      'nexus-chat-swift/NexusApp/*.swift' \
      'nexus-chat-swift/NexusApp/*.plist' \
      'nexus-chat-swift/Sources/**/*.swift' \
      'nexus-chat-swift/Sources/**/*.strings' \
      'nexus-chat-swift/Sources/**/*.xcstrings' \
      2>/dev/null | \
      grep -Ev '^[^:]+:[0-9]+:[[:space:]]*(//|/\*|\*)' || true
  )"
  if [[ -n "$positive_e2ee_claims" ]]; then
    printf 'Positive E2EE readiness claims in release-facing strings:\n%s\n' \
      "$positive_e2ee_claims" >&2
    fail "E2EE availability marketing is forbidden while release-blocked"
  fi

  echo "E2EE release gate is fail closed."
}

verify_backend_0061_release_gate() {
  log "Backend handoff 0061 source-only release contract"

  local policy_source="$swift_root/Sources/NexusNetworking/NexusBackendReleasePolicy.swift"
  local contract_root="$repo_root/backend-contract-20260812/normalized"
  [[ -f "$policy_source" ]] || fail \
    "Missing backend release policy source"
  grep -Fqx \
    '    public static let productionMessagePushEnrollmentEnabled = false' \
    "$policy_source" || fail \
    "Production message-push enrollment is not pinned false"
  grep -Fqx \
    '    public static let productionVoIPPushEnrollmentEnabled = false' \
    "$policy_source" || fail \
    "Production PushKit enrollment is not pinned false"

  grep -Fq \
    '.productionMessagePushEnrollmentEnabled' \
    "$swift_root/NexusApp/NexusApp.swift" || fail \
    "The iOS application does not enforce the message-push release gate"
  grep -Fq \
    '.productionVoIPPushEnrollmentEnabled' \
    "$swift_root/Sources/NexusCalls/NexusCallRuntime.swift" || fail \
    "The call runtime does not enforce the PushKit release gate"
  if grep -R -Fq \
    'e2ee_notification_target_v1' \
    "$swift_root/NexusApp" \
    "$swift_root/Sources/NexusAppFeature" \
    "$swift_root/Sources/NexusCalls"
  then
    fail "A blocked E2EE notification capability is advertised by production source"
  fi

  if command -v shasum >/dev/null 2>&1; then
    (
      cd "$contract_root"
      shasum -a 256 -c SOURCE_SNAPSHOT_SHA256SUMS.txt
    ) || fail "Backend handoff 0061 snapshot checksum mismatch"
  elif command -v sha256sum >/dev/null 2>&1; then
    (
      cd "$contract_root"
      sha256sum -c SOURCE_SNAPSHOT_SHA256SUMS.txt
    ) || fail "Backend handoff 0061 snapshot checksum mismatch"
  else
    fail "Neither shasum nor sha256sum is available"
  fi

  echo "Backend 0061 push enrollment remains fail closed."
}

run_boundary_checks() {
  log "Canonical repository boundary"

  local required_relative_path
  local -a required_relative_paths=(
    ".github/workflows/native-swift-ci.yml"
    ".gitignore"
    "PROJECT_MANIFEST.md"
    "nexus-chat-swift/.gitignore"
    "nexus-chat-swift/Docs/LEGACY_FREEZE_POLICY.md"
    "nexus-chat-swift/Docs/Migration/FLUTTER_RETIREMENT_READINESS_2026-08-10.md"
    "nexus-chat-swift/scripts/verify_native_release.sh"
    "nexus-chat-swift/scripts/lib/legacy_retirement_gate.sh"
    "nexus-chat-swift/scripts/lib/rollout_release_gate.sh"
    "nexus-chat-swift/scripts/tests/legacy_retirement_gate_tests.sh"
    "nexus-chat-swift/scripts/tests/rollout_release_gate_tests.sh"
    "nexus-chat-swift/Package.swift"
    "telegram-integration/scripts/prepare_rust_feed.py"
    "nexus-core/Cargo.toml"
    "nexus-core/Cargo.lock"
    "nexus-core-ffi/Cargo.toml"
    "nexus-core-ffi/Cargo.lock"
    "nexus-chat-swift/Nexus.xcodeproj/project.pbxproj"
    "nexus-chat-swift/Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme"
    "nexus-chat-swift/Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    "nexus-chat-swift/NexusApp/Info.plist"
    "nexus-chat-swift/NexusApp/PrivacyInfo.xcprivacy"
    "nexus-chat-swift/NexusApp/GoogleService-Info.plist"
    "nexus-chat-swift/Vendor/WEBRTC_PROVENANCE.md"
    "nexus-chat-swift/Vendor/WEBRTC_RELEASE_SHA256.txt"
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.toml"
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.lock"
    "backend-contract-20260812/normalized/openapi.json"
    "backend-contract-20260812/normalized/README_RU.md"
    "backend-contract-20260812/normalized/SOURCE_PACKAGE_MANIFEST.json"
    "backend-contract-20260812/normalized/SOURCE_SNAPSHOT_SHA256SUMS.txt"
  )
  for required_relative_path in "${required_relative_paths[@]}"; do
    [[ -e "$repo_root/$required_relative_path" ]] || fail \
      "Missing canonical release input: $required_relative_path"
    if ((require_tracked_inputs == 1)); then
      git -C "$repo_root" ls-files --error-unmatch \
        "$required_relative_path" >/dev/null 2>&1 || fail \
        "Canonical release input is not tracked: $required_relative_path"
    fi
  done

  if ((require_tracked_inputs == 1)); then
    local untracked_canonical_path
    local -a untracked_canonical_paths=()
    while IFS= read -r untracked_canonical_path; do
      [[ -n "$untracked_canonical_path" ]] &&
        untracked_canonical_paths+=("$untracked_canonical_path")
    done < <(
      git -C "$repo_root" ls-files --others --exclude-standard -- \
        ".github/workflows/native-swift-ci.yml" \
        "PROJECT_MANIFEST.md" \
        "backend-contract-20260812/normalized" \
        "nexus-chat-swift"
    )
    if ((${#untracked_canonical_paths[@]} > 0)); then
      echo "ERROR: Untracked files exist inside the canonical release boundary:" >&2
      printf '  %s\n' "${untracked_canonical_paths[@]}" >&2
      exit 1
    fi
  fi

  if ((require_tracked_inputs == 0)); then
    echo "WARNING: untracked canonical inputs are allowed for this local run."
  fi

  [[ ! -d "$swift_root/.git" ]] || fail \
    "Nested Git repository is forbidden inside the canonical Swift root"

  if git -C "$repo_root" grep -Eiq \
    'nexus-chat-flutter|Runner\.xcworkspace|GeneratedPluginRegistrant|Flutter\.framework|import[[:space:]]+Flutter|package:flutter|xcode_backend\.sh' \
    -- \
    nexus-chat-swift/Package.swift \
    nexus-chat-swift/Nexus.xcodeproj/project.pbxproj \
    nexus-chat-swift/Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme \
    nexus-chat-swift/NexusApp \
    nexus-chat-swift/Sources; then
    fail "Native release configuration references a frozen Flutter build input"
  fi

  log "Retained Flutter evidence isolation"
  bash "$script_dir/tests/legacy_retirement_gate_tests.sh" || fail \
    "Legacy-retirement boundary mutation tests failed"
  verify_legacy_retirement_boundary "$repo_root" "$swift_root" || fail \
    "Retained Flutter source escaped its evidence-only boundary"
  echo "Archived client source cannot enter the native release graph."

  verify_e2ee_release_gate
  verify_backend_0061_release_gate

  log "Remote-rollout Phase A isolation"
  bash "$script_dir/tests/rollout_release_gate_tests.sh" || fail \
    "Remote-rollout release-gate mutation tests failed"
  verify_rollout_release_boundary "$swift_root" || fail \
    "Remote rollout escaped its unavailable, target-only boundary"
  echo "Remote rollout remains unlinked and production authority is unavailable."

  log "Tracked-secret filename policy"

  local tracked
  local -a forbidden_paths=()
  while IFS= read -r -d '' tracked; do
    case "$tracked" in
      .env.example|*/.env.example)
        ;;
      nexus-chat-swift/NexusApp/GoogleService-Info.plist)
        # Firebase's iOS client plist contains public application identifiers.
        # It is the one allowlisted reproducible client configuration; APNs
        # and service-account private keys remain forbidden below.
        ;;
      *.p8|*.p12|*.pem|*.mobileprovision|*/GoogleService-Info.plist|\
      *service-account*.json|*service_account*.json|*firebase-adminsdk*.json|\
      .env|*/.env|.env.*|*/.env.*)
        forbidden_paths+=("$tracked")
        ;;
    esac
  done < <(git -C "$repo_root" ls-files -z)

  if ((${#forbidden_paths[@]} > 0)); then
    printf 'Tracked secret-like paths:\n' >&2
    printf '  %s\n' "${forbidden_paths[@]}" >&2
    fail "Remove secret material from Git and rotate it through the incident process"
  fi

  local private_key_files
  private_key_files="$(
    git -C "$repo_root" grep -Il -E -- \
      '-----BEGIN ([A-Z0-9]+[[:space:]]+)*PRIVATE KEY-----' \
      -- . 2>/dev/null || true
  )"
  if [[ -n "$private_key_files" ]]; then
    printf 'Tracked private-key markers:\n%s\n' "$private_key_files" >&2
    fail "Private key material is forbidden in tracked files"
  fi

  echo "Boundary and tracked-secret checks passed."
}

verify_artifact_hashes() {
  log "Pinned vendored artifact hashes"

  [[ -f "$artifact_manifest" ]] || fail \
    "Missing E2EE artifact manifest: $artifact_manifest"
  [[ -f "$webrtc_artifact_manifest" ]] || fail \
    "Missing WebRTC artifact manifest: $webrtc_artifact_manifest"
  [[ -f "$webrtc_provenance" ]] || fail \
    "Missing WebRTC provenance record: $webrtc_provenance"
  [[ -f "$swift_root/Vendor/WebRTC.xcframework/LICENSE" ]] || fail \
    "WebRTC binary dependency is missing its license"

  local -a sha256_command
  if command -v shasum >/dev/null 2>&1; then
    sha256_command=(shasum -a 256)
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256_command=(sha256sum)
  else
    fail "Neither shasum nor sha256sum is available"
  fi

  (
    cd "$swift_root"
    "${sha256_command[@]}" -c "$artifact_manifest"
    "${sha256_command[@]}" -c "$webrtc_artifact_manifest"
  )

  local expected_webrtc_tree_hash actual_webrtc_tree_hash
  expected_webrtc_tree_hash="$(
    sed -nE \
      's/^# tree-sha256: ([0-9a-f]{64})$/\1/p' \
      "$webrtc_artifact_manifest"
  )"
  [[ "$expected_webrtc_tree_hash" =~ ^[0-9a-f]{64}$ ]] || fail \
    "WebRTC artifact manifest has no valid full-tree SHA-256"

  actual_webrtc_tree_hash="$(
    (
      cd "$swift_root"
      local artifact_path artifact_line artifact_hash
      while IFS= read -r artifact_path; do
        if [[ -L "$artifact_path" ]]; then
          printf 'link %s %s\n' \
            "$artifact_path" "$(readlink "$artifact_path")"
        elif [[ -f "$artifact_path" ]]; then
          artifact_line="$("${sha256_command[@]}" "$artifact_path")"
          artifact_hash="${artifact_line%% *}"
          printf 'file %s %s\n' "$artifact_path" "$artifact_hash"
        fi
      done < <(
        find Vendor/WebRTC.xcframework \
          \( -type f -o -type l \) -print |
          LC_ALL=C sort
      )
    ) | "${sha256_command[@]}" | cut -d ' ' -f 1
  )"
  [[ "$actual_webrtc_tree_hash" == "$expected_webrtc_tree_hash" ]] || fail \
    "WebRTC XCFramework tree differs from its reviewed artifact manifest"
}

bootstrap_rust_tools() {
  [[ "$scope" == "all" || "$scope" == "rust" ]] || return

  log "Bootstrap Rust verification tools"
  require_command rustup
  require_command cargo
  rustup component add rustfmt clippy
  if ! command -v cargo-audit >/dev/null 2>&1; then
    cargo install cargo-audit --locked --version "$cargo_audit_version"
  fi
}

verify_app_privacy_manifest() {
  log "App privacy-manifest required-reason contract"

  local manifest="$swift_root/NexusApp/PrivacyInfo.xcprivacy"
  [[ "$(plutil -extract NSPrivacyTracking raw "$manifest")" == "false" ]] ||
    fail "The native app privacy manifest must remain non-tracking"

  local api_count index category reason_count reason_index reason
  local system_boot_timer_reason=0
  api_count="$(plutil -extract NSPrivacyAccessedAPITypes raw "$manifest")"
  [[ "$api_count" =~ ^[0-9]+$ ]] ||
    fail "Unable to inspect app required-reason API declarations"
  for ((index = 0; index < api_count; index += 1)); do
    category="$(
      plutil -extract \
        "NSPrivacyAccessedAPITypes.${index}.NSPrivacyAccessedAPIType" \
        raw "$manifest"
    )"
    [[ "$category" == "NSPrivacyAccessedAPICategorySystemBootTime" ]] ||
      continue
    reason_count="$(
      plutil -extract \
        "NSPrivacyAccessedAPITypes.${index}.NSPrivacyAccessedAPITypeReasons" \
        raw "$manifest"
    )"
    [[ "$reason_count" =~ ^[0-9]+$ ]] ||
      fail "Unable to inspect SystemBootTime privacy reasons"
    for ((reason_index = 0; reason_index < reason_count; reason_index += 1)); do
      reason="$(
        plutil -extract \
          "NSPrivacyAccessedAPITypes.${index}.NSPrivacyAccessedAPITypeReasons.${reason_index}" \
          raw "$manifest"
      )"
      if [[ "$reason" == "35F9.1" ]]; then
        system_boot_timer_reason=1
      fi
    done
  done
  ((system_boot_timer_reason == 1)) || fail \
    "ProcessInfo.systemUptime timer use is missing required reason 35F9.1"

  echo "App required-reason API declarations are present."
}

run_swift_checks() {
  log "Swift toolchain and package tests"

  [[ "$(uname -s)" == "Darwin" ]] || fail \
    "Swift verification requires macOS with Xcode"
  require_command swift
  require_command xcodebuild
  require_command plutil

  local swift_version swift_components swift_major swift_minor
  swift_version="$(swift --version)"
  swift_components="$(
    printf '%s\n' "$swift_version" |
      sed -nE \
        's/.*(Apple )?Swift version ([0-9]+)\.([0-9]+).*/\2 \3/p' |
      sed -n '1p'
  )"
  read -r swift_major swift_minor <<<"$swift_components"
  [[ "$swift_major" =~ ^[0-9]+$ && "$swift_minor" =~ ^[0-9]+$ ]] || fail \
    "Unable to parse Swift toolchain version"
  ((swift_major > 6 || (swift_major == 6 && swift_minor >= 2))) || fail \
    "Swift 6.2 or newer is required"

  local xcode_version
  xcode_version="$(xcodebuild -version | sed -n '1p')"
  [[ "$xcode_version" == "Xcode 26.5" ]] || fail \
    "Xcode 26.5 is required (found: $xcode_version)"

  plutil -lint \
    "$swift_root/Nexus.xcodeproj/project.pbxproj" \
    "$swift_root/NexusApp/Info.plist" \
    "$swift_root/NexusApp/PrivacyInfo.xcprivacy" \
    "$swift_root/NexusApp/GoogleService-Info.plist"
  verify_app_privacy_manifest
  [[ "$(
    plutil -extract BUNDLE_ID raw \
      "$swift_root/NexusApp/GoogleService-Info.plist"
  )" == "com.nexuscorp.chat" ]] || fail \
    "Firebase client bundle does not match com.nexuscorp.chat"
  [[ "$(
    plutil -extract IS_GCM_ENABLED raw \
      "$swift_root/NexusApp/GoogleService-Info.plist"
  )" == "true" ]] || fail \
    "Firebase Cloud Messaging is not enabled in the client configuration"
  [[ "$(
    plutil -extract PROJECT_ID raw \
      "$swift_root/NexusApp/GoogleService-Info.plist"
  )" == "nexus-chat-fc954" ]] || fail \
    "Firebase client project does not match the approved native environment"
  [[ "$(
    plutil -extract GOOGLE_APP_ID raw \
      "$swift_root/NexusApp/GoogleService-Info.plist"
  )" == "1:15326458534:ios:e65def5df07155a417fa67" ]] || fail \
    "Firebase iOS app identity does not match the approved native environment"
  [[ "$(
    plutil -extract GCM_SENDER_ID raw \
      "$swift_root/NexusApp/GoogleService-Info.plist"
  )" == "15326458534" ]] || fail \
    "Firebase sender identity does not match the approved native environment"

  local firebase_key
  while IFS= read -r firebase_key; do
    case "$firebase_key" in
      API_KEY|BUNDLE_ID|GCM_SENDER_ID|GOOGLE_APP_ID|IS_ADS_ENABLED|\
      IS_ANALYTICS_ENABLED|IS_APPINVITE_ENABLED|IS_GCM_ENABLED|\
      IS_SIGNIN_ENABLED|PLIST_VERSION|PROJECT_ID|STORAGE_BUCKET)
        ;;
      *)
        fail "Unexpected Firebase client configuration key: $firebase_key"
        ;;
    esac
  done < <(
    plutil -p "$swift_root/NexusApp/GoogleService-Info.plist" |
      sed -nE 's/^  "([^"]+)" =>.*/\1/p'
  )

  log "Build the approved independent Rust Feed for SwiftPM and Apple targets"
  require_command python3
  require_command cargo
  require_command rustup
  python3 "$repo_root/telegram-integration/scripts/prepare_rust_feed.py" \
    --platform all --swift-package

  local module_cache="${NEXUS_SWIFT_MODULE_CACHE:-$swift_root/.build/ci-module-cache}"
  local scratch_path="${NEXUS_SWIFT_SCRATCH_PATH:-$swift_root/.build/ci-scratch}"
  mkdir -p "$module_cache" "$scratch_path"
  export CLANG_MODULE_CACHE_PATH="$module_cache"
  export SWIFTPM_MODULECACHE_OVERRIDE="$module_cache"

  swift test \
    --package-path "$swift_root" \
    --scratch-path "$scratch_path" \
    --no-parallel

  log "Release iOS Simulator application build"

  local xcode_derived_data="${NEXUS_XCODE_DERIVED_DATA_PATH:-$swift_root/.build/ci-derived-data}"
  local xcode_source_packages="${NEXUS_XCODE_SOURCE_PACKAGES_PATH:-$swift_root/.build/ci-source-packages}"
  mkdir -p "$xcode_derived_data" "$xcode_source_packages"
  xcodebuild -quiet \
    -project "$swift_root/Nexus.xcodeproj" \
    -scheme Nexus \
    -configuration Release \
    -destination "generic/platform=iOS Simulator" \
    -derivedDataPath "$xcode_derived_data" \
    -clonedSourcePackagesDirPath "$xcode_source_packages" \
    -onlyUsePackageVersionsFromResolvedFile \
    -skipPackageUpdates \
    CODE_SIGNING_ALLOWED=NO \
    COMPILER_INDEX_STORE_ENABLE=NO \
    build

  log "Release artifact Flutter-runtime exclusion"

  local release_app="$xcode_derived_data/Build/Products/Release-iphonesimulator/Nexus.app"
  [[ -d "$release_app" ]] || fail \
    "Release application was not produced at $release_app"

  log "Release artifact privacy manifests"

  local app_privacy_manifest="$release_app/PrivacyInfo.xcprivacy"
  local webrtc_privacy_manifest="$release_app/Frameworks/WebRTC.framework/PrivacyInfo.xcprivacy"
  local messaging_privacy_manifest="$release_app/Firebase_FirebaseMessaging.bundle/PrivacyInfo.xcprivacy"
  [[ -f "$app_privacy_manifest" ]] || fail \
    "Release application is missing its app-owned privacy manifest"
  [[ -f "$webrtc_privacy_manifest" ]] || fail \
    "Release WebRTC framework is missing its privacy manifest"
  [[ -f "$messaging_privacy_manifest" ]] || fail \
    "Release Firebase Messaging bundle is missing its privacy manifest"

  local bundled_privacy_manifest privacy_manifest_count=0
  while IFS= read -r -d '' bundled_privacy_manifest; do
    plutil -lint "$bundled_privacy_manifest" >/dev/null || fail \
      "Invalid bundled privacy manifest: $bundled_privacy_manifest"
    ((privacy_manifest_count += 1))
  done < <(
    find "$release_app" -type f -name PrivacyInfo.xcprivacy -print0
  )
  ((privacy_manifest_count >= 3)) || fail \
    "Release artifact has an incomplete privacy-manifest inventory"

  log "Release artifact RU/EN localization catalogs"

  local localization_bundle="$release_app/NexusNative_NexusLocalization.bundle"
  local localization_language localization_catalog
  [[ -d "$localization_bundle" ]] || fail \
    "Release application is missing the NexusLocalization resource bundle"
  for localization_language in ru en; do
    localization_catalog="$localization_bundle/$localization_language.lproj/Localizable.strings"
    [[ -s "$localization_catalog" ]] || fail \
      "Release localization catalog is missing or empty: $localization_language"
    plutil -lint "$localization_catalog" >/dev/null || fail \
      "Invalid Release localization catalog: $localization_language"
  done

  local forbidden_flutter_artifact
  forbidden_flutter_artifact="$(
    find "$release_app" \
      \( \
        -name Flutter.framework -o \
        -name App.framework -o \
        -name flutter_assets \
      \) \
      -print -quit
  )"
  [[ -z "$forbidden_flutter_artifact" ]] || fail \
    "Release artifact embeds frozen Flutter content at $forbidden_flutter_artifact"

  require_command otool
  local app_executable_name
  app_executable_name="$(
    plutil -extract CFBundleExecutable raw -o - "$release_app/Info.plist"
  )"
  [[ -n "$app_executable_name" ]] || fail \
    "Release application has no CFBundleExecutable"
  [[ -x "$release_app/$app_executable_name" ]] || fail \
    "Release application executable is missing"

  local ui_test_marker
  for ui_test_marker in \
    'NEXUS_UI_TEST_' \
    '--nexus-ui-' \
    '--nexus-local-lab' \
    'NEXUS_LOCAL_NETWORK'
  do
    if grep -aF -- "$ui_test_marker" \
      "$release_app/$app_executable_name" >/dev/null
    then
      fail "Release executable embeds a debug UI-test control marker"
    fi
  done
  verify_rollout_release_artifact \
    "$release_app" "$release_app/$app_executable_name" || fail \
    "Release application embeds inactive rollout authority or test fixtures"
  if otool -L "$release_app/$app_executable_name" |
    grep -E '/(Flutter|App)\.framework/' >/dev/null
  then
    fail "Release executable links a frozen Flutter runtime framework"
  fi
}

run_rust_checks() {
  log "Rust format, lint, locked tests, and dependency audit"

  require_command cargo
  require_command rustc

  cargo fmt --version >/dev/null 2>&1 || fail \
    "rustfmt is missing; run this script with --bootstrap"
  cargo clippy --version >/dev/null 2>&1 || fail \
    "Clippy is missing; run this script with --bootstrap"

  cargo metadata \
    --manifest-path "$rust_manifest" \
    --locked \
    --no-deps \
    --format-version 1 >/dev/null
  cargo fmt --manifest-path "$rust_manifest" -- --check
  # Preserve the reviewed E2EE source while allowing its one Rust 1.97
  # style-only lint; every other Clippy warning remains release-blocking.
  cargo clippy \
    --manifest-path "$rust_manifest" \
    --locked \
    --all-targets \
    --all-features \
    -- \
    -D warnings \
    -A clippy::needless-borrows-for-generic-args
  cargo test --manifest-path "$rust_manifest" --locked

  if ((skip_audit == 0)); then
    command -v cargo-audit >/dev/null 2>&1 || fail \
      "cargo-audit is missing; run this script with --bootstrap"
    cargo audit --file "$rust_lockfile"
  else
    echo "cargo-audit skipped by explicit request."
  fi
}

run_boundary_checks

if ((bootstrap == 1)); then
  bootstrap_rust_tools
fi

case "$scope" in
  boundary)
    ;;
  swift)
    verify_artifact_hashes
    run_swift_checks
    ;;
  rust)
    verify_artifact_hashes
    run_rust_checks
    ;;
  all)
    verify_artifact_hashes
    run_swift_checks
    run_rust_checks
    ;;
esac

log "Verification complete"
echo "Scope '$scope' passed."
