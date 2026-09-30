#!/usr/bin/env bash

# Static and artifact boundary for the deliberately unlinked NexusRollout
# package target. Keep this file sourceable: the canonical release verifier and
# its mutation tests must exercise exactly the same checks.

rollout_gate_error() {
  echo "ROLLOUT GATE ERROR: $1" >&2
}

rollout_gate_extract_target_block() {
  local package_file="$1"
  local target_kind="$2"
  local target_name="$3"

  awk -v kind="$target_kind" -v target="$target_name" '
    function paren_delta(text, copy, opens, closes) {
      copy = text
      opens = gsub(/\(/, "", copy)
      copy = text
      closes = gsub(/\)/, "", copy)
      return opens - closes
    }
    !capturing && index($0, "." kind "(") {
      capturing = 1
      depth = paren_delta($0)
      block = $0 ORS
      if (depth == 0) {
        if (block ~ ("name:[[:space:]]*\"" target "\"")) {
          printf "%s", block
          exit
        }
        capturing = 0
        block = ""
      }
      next
    }
    capturing {
      block = block $0 ORS
      depth += paren_delta($0)
      if (depth == 0) {
        if (block ~ ("name:[[:space:]]*\"" target "\"")) {
          printf "%s", block
          exit
        }
        capturing = 0
        block = ""
      }
    }
  ' "$package_file"
}

rollout_gate_extract_type_block() {
  local source_file="$1"
  local declaration="$2"

  awk -v declaration="$declaration" '
    function brace_delta(text, copy, opens, closes) {
      copy = text
      opens = gsub(/\{/, "", copy)
      copy = text
      closes = gsub(/\}/, "", copy)
      return opens - closes
    }
    !capturing && index($0, declaration) {
      capturing = 1
      block = $0 ORS
      line_delta = brace_delta($0)
      depth = line_delta
      if (line_delta > 0) saw_open = 1
      next
    }
    capturing {
      block = block $0 ORS
      line_delta = brace_delta($0)
      depth += line_delta
      if (line_delta > 0) saw_open = 1
      if (saw_open && depth == 0) {
        printf "%s", block
        exit
      }
    }
  ' "$source_file"
}

rollout_gate_extract_all_type_blocks() {
  local source_file="$1"
  local declaration="$2"

  awk -v declaration="$declaration" '
    function brace_delta(text, copy, opens, closes) {
      copy = text
      opens = gsub(/\{/, "", copy)
      copy = text
      closes = gsub(/\}/, "", copy)
      return opens - closes
    }
    !capturing && index($0, declaration) {
      capturing = 1
      block = $0 ORS
      line_delta = brace_delta($0)
      depth = line_delta
      saw_open = line_delta > 0
      next
    }
    capturing {
      block = block $0 ORS
      line_delta = brace_delta($0)
      depth += line_delta
      if (line_delta > 0) saw_open = 1
      if (saw_open && depth == 0) {
        printf "%s\n", block
        capturing = 0
        block = ""
        depth = 0
        saw_open = 0
      }
    }
  ' "$source_file"
}

rollout_gate_source_matches() {
  local source_root="$1"
  local pattern="$2"

  grep -R -n -E --include='*.swift' -- "$pattern" "$source_root" \
    2>/dev/null || true
}

rollout_gate_release_source_matches() {
  local swift_root="$1"
  local pattern="$2"
  local candidate match

  while IFS= read -r -d '' candidate; do
    case "$candidate" in
      "$swift_root/Sources/NexusRollout/"*)
        continue
        ;;
    esac
    match="$(grep -n -E -- "$pattern" "$candidate" 2>/dev/null || true)"
    if [[ -n "$match" ]]; then
      printf '%s:%s\n' "$candidate" "$match"
    fi
  done < <(
    find "$swift_root/NexusApp" "$swift_root/Sources" -type f \
      \( \
        -name '*.swift' -o \
        -name '*.plist' -o \
        -name '*.strings' -o \
        -name '*.xcstrings' \
      \) -print0
  )
}

rollout_gate_positive_claims() {
  local swift_root="$1"
  local phrase_pattern positive_pattern phrase_matches
  phrase_pattern='[Rr]emote[[:space:]_-]*([Rr]ollout|[Kk]ill[[:space:]_-]*[Ss]witch)|[Ss]igned[[:space:]_-]*[Rr]ollout|[Уу]дал[её]нн[^[:space:]"]*[[:space:]_-]*(роллаут|выключател|отключен)'
  positive_pattern='(^|[^a-z])(enabled|available|ready|active|working|live|production[[:space:]_-]*ready)([^a-z]|$)|(^|[[:space:]":])(включен|доступен|готов|активен|работает)'

  phrase_matches="$(
    rollout_gate_release_source_matches "$swift_root" "$phrase_pattern"
  )"
  [[ -n "$phrase_matches" ]] || return 0
  printf '%s\n' "$phrase_matches" |
    grep -Ei -- "$positive_pattern" |
    grep -E -- '"|<string>' || true
}

rollout_gate_require_constant_redaction() {
  local source_file="$1"
  local declaration="$2"
  local type_name="$3"
  local type_block conformance

  type_block="$(
    rollout_gate_extract_type_block "$source_file" "$declaration"
  )"
  [[ -n "$type_block" ]] || {
    rollout_gate_error "Missing privacy-boundary type: $type_name"
    return 1
  }
  for conformance in \
    CustomStringConvertible \
    CustomDebugStringConvertible \
    CustomReflectable
  do
    grep -Fq "$conformance" <<<"$type_block" || {
      rollout_gate_error "$type_name must redact $conformance output"
      return 1
    }
  done
  grep -Fq "$type_name" <<<"$type_block" &&
    grep -Eiq 'redacted' <<<"$type_block" || {
    rollout_gate_error "$type_name is not constant-redacted"
    return 1
  }
}

verify_rollout_release_boundary() {
  local swift_root="$1"
  local package_file="$swift_root/Package.swift"
  local project_file="$swift_root/Nexus.xcodeproj/project.pbxproj"
  local app_entry="$swift_root/NexusApp/NexusApp.swift"
  local coordinator="$swift_root/Sources/NexusAppFeature/NexusAppCoordinator.swift"
  local rollout_source="$swift_root/Sources/NexusRollout"
  local models="$rollout_source/RemoteRolloutModels.swift"
  local verifier="$rollout_source/RemoteRolloutVerifier.swift"
  local routing="$rollout_source/RemoteRolloutRouting.swift"
  local cache="$rollout_source/RemoteRolloutCache.swift"
  local parser_tests="$swift_root/Tests/NexusRolloutTests/RemoteRolloutParserTests.swift"
  local fixture_key_id='test-rollout-fixture-20260810'
  local fixture_private_marker='NEXUS_TEST_ROLLOUT_PRIVATE_SEED_DO_NOT_SHIP_20260810'
  local production_target_block test_target_block
  local package_rollout_occurrences package_rollout_text_occurrences
  local remote_state_block verified_block
  local candidate accepted_file accepted_block unsafe_matches positive_claims
  local leaked_fixture public_injection flattened_verifier route_block
  local acceptance_machine_block flattened_acceptance_machine
  local envelope_verifier_block extension_blocks normalized_source
  local signature_verifier_block signature_verify_block
  local compact_signature_verify storage_token_block
  local public_token_factories public_runtime_factories token_extensions
  local token_factory_count verified_constructors accepted_constructors
  local provider_reference_files provider_reference_count
  local signature_reference_files signature_reference_count
  local accepted_files=()

  for candidate in \
    "$package_file" \
    "$project_file" \
    "$app_entry" \
    "$coordinator" \
    "$models" \
    "$verifier" \
    "$routing" \
    "$cache" \
    "$parser_tests"
  do
    [[ -f "$candidate" ]] || {
      rollout_gate_error "missing rollout release input: $candidate"
      return 1
    }
  done

  production_target_block="$(
    rollout_gate_extract_target_block "$package_file" target NexusRollout
  )"
  [[ -n "$production_target_block" ]] || {
    rollout_gate_error "Package.swift has no isolated NexusRollout target"
    return 1
  }
  grep -Fq 'dependencies: ["NexusCore"]' <<<"$production_target_block" || {
    rollout_gate_error \
      "NexusRollout may depend only on NexusCore before production activation"
    return 1
  }

  package_rollout_occurrences="$(
    (grep -Fo '"NexusRollout"' "$package_file" || true) |
      wc -l | tr -d '[:space:]'
  )"
  [[ "$package_rollout_occurrences" == "2" ]] || {
    rollout_gate_error \
      "NexusRollout must appear only as its target and NexusRolloutTests dependency"
    return 1
  }
  package_rollout_text_occurrences="$(
    (grep -Fo 'NexusRollout' "$package_file" || true) |
      wc -l | tr -d '[:space:]'
  )"
  [[ "$package_rollout_text_occurrences" == "3" ]] || {
    rollout_gate_error \
      "Package.swift contains a hidden NexusRollout path, alias, or consumer"
    return 1
  }
  if grep -Eq \
    '(^|[^[:alnum:]_])(path|sources|resources|exclude|swiftSettings|linkerSettings|plugins)[[:space:]]*:' \
    <<<"$production_target_block"
  then
    rollout_gate_error \
      "The isolated NexusRollout target may not remap sources or add build hooks"
    return 1
  fi

  test_target_block="$(
    rollout_gate_extract_target_block \
      "$package_file" testTarget NexusRolloutTests
  )"
  [[ -n "$test_target_block" ]] || {
    rollout_gate_error "Package.swift has no NexusRolloutTests target"
    return 1
  }
  grep -Fq 'dependencies: ["NexusRollout", "NexusCore"]' \
    <<<"$test_target_block" || {
    rollout_gate_error \
      "Only NexusRolloutTests may consume the isolated target in Phase A"
    return 1
  }

  if grep -Fq 'NexusRollout' "$project_file"; then
    rollout_gate_error "The iOS Xcode application graph references NexusRollout"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_release_source_matches \
      "$swift_root" \
      '(^|[[:space:]])(@_exported[[:space:]]+|@_implementationOnly[[:space:]]+)?import[[:space:]]+NexusRollout([[:space:]]|$)'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Production imports of the isolated rollout module:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error "NexusRollout is not a runtime dependency yet"
    return 1
  fi

  [[ "$(grep -Fc 'rollout: .bundledProduction' "$app_entry")" == "1" ]] || {
    rollout_gate_error \
      "The native app must bootstrap exactly one bundledProduction rollout"
    return 1
  }

  remote_state_block="$(
    rollout_gate_extract_type_block \
      "$coordinator" 'public enum NexusRemoteKillSwitchState'
  )"
  [[ -n "$remote_state_block" ]] || {
    rollout_gate_error "Missing production remote-kill-switch state"
    return 1
  }
  [[ "$(
    (grep -Ec '^[[:space:]]*case[[:space:]]+' <<<"$remote_state_block" || true)
  )" == "1" ]] || {
    rollout_gate_error \
      "The production remote-kill-switch state must expose only unavailable"
    return 1
  }
  grep -Fq \
    'case unavailable(reason: NexusRemoteKillSwitchUnavailableReason)' \
    <<<"$remote_state_block" || {
    rollout_gate_error "Remote authority is no longer pinned unavailable"
    return 1
  }
  grep -Fq 'public var isAvailable: Bool { false }' \
    <<<"$remote_state_block" || {
    rollout_gate_error "Remote authority availability must remain constant false"
    return 1
  }
  grep -Fq 'reason: .signedBackendContractNotPublished' "$coordinator" || {
    rollout_gate_error "Bundled production no longer records the missing authority"
    return 1
  }

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      '(^|[^[:alnum:]_])(URLSession|URLRequest|HTTPURLResponse|URLProtocol|NSURLConnection|NWConnection|NWPathMonitor|CFHTTPMessage|CFReadStream|CFWriteStream|CFSocket|webSocketTask|dataTask|uploadTask|downloadTask|NexusAPIClient|AccountScopedHTTPClient)([^[:alnum:]_]|$)|(^|[^[:alnum:]_])(socket|connect|getaddrinfo|sendto|recvfrom)[[:space:]]*[(]|URL[[:space:]]*[(][[:space:]]*string[[:space:]]*:|Data[[:space:]]*[(][[:space:]]*contentsOf[[:space:]]*:|^[[:space:]]*import[[:space:]]+(NexusNetworking|Network|WebKit|CFNetwork)([[:space:]]|$)|"(https?|wss?)://'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Forbidden rollout network/origin path:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error "Phase A must contain no remote fetch or origin"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      'Bundle[.]main|ProcessInfo[.]processInfo[.]environment|UserDefaults|NSUbiquitousKeyValueStore|CommandLine[.]arguments'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Forbidden dynamic rollout configuration source:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error \
      "Rollout keys/routes may not be loaded from app-controlled dynamic configuration"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      'NSClassFromString|NSSelectorFromString|Selector[[:space:]]*[(]|perform[[:space:]]*[(]|dlopen|dlsym|evaluateJavaScript|WKWebView|JavaScriptCore|(^|[^[:alnum:]_])Process[[:space:]]*[(]'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Forbidden rollout command/dispatch primitive:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error "Remote policy must never become a command path"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      '(static|class)[[:space:]]+(let|var)[[:space:]]+shared[[:space:]:=]'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Forbidden rollout runtime singleton:\n%s\n' "$unsafe_matches" >&2
    rollout_gate_error "The isolated rollout subsystem must remain injected"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      '(^|[^[:alnum:]_])(print|debugPrint|dump|NSLog|os_log)[[:space:]]*[(]|Logger[[:space:]]*[(]|^[[:space:]]*import[[:space:]]+(OSLog|Logging)([[:space:]]|$)'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Ungated rollout logging primitive:\n%s\n' "$unsafe_matches" >&2
    rollout_gate_error \
      "Phase A must not log payloads, signatures, accounts, or feature membership"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      'Curve25519[.]Signing[.]PrivateKey|privateSigningKey|signingPrivateKey|privateKeySeed|secretKey|NEXUS_TEST_ROLLOUT_PRIVATE_SEED|test-rollout-fixture'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Private/test rollout signing material in production source:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error "Rollout signing fixtures belong to tests only"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      '(Nexus|Remote)?ProductionRollout(Key|Authority|Registry|Provider)|production(Key|KeyID|Kid|Authority|Registry|Provider)[[:space:]]*[:=]'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Unreviewed production rollout authority:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error "No production key/provider has been published"
    return 1
  fi

  grep -Fq \
    'public func ed25519PublicKey(for _: String) -> Data? { nil }' \
    "$verifier" || {
    rollout_gate_error "The public rollout key registry must remain empty"
    return 1
  }
  provider_reference_files="$(
    grep -R -l -F --include='*.swift' \
      'NexusRolloutPublicKeyProviding' "$rollout_source" 2>/dev/null || true
  )"
  provider_reference_count="$(
    (grep -Fo 'NexusRolloutPublicKeyProviding' "$verifier" || true) |
      wc -l | tr -d '[:space:]'
  )"
  [[ "$provider_reference_files" == "$verifier" && \
      "$provider_reference_count" == "4" ]] || {
    rollout_gate_error \
      "Phase A may contain only the canonical empty rollout key provider"
    return 1
  }
  signature_reference_files="$(
    grep -R -l -F --include='*.swift' \
      'NexusRolloutSignatureVerifying' "$rollout_source" 2>/dev/null || true
  )"
  signature_reference_count="$(
    (grep -Fo 'NexusRolloutSignatureVerifying' "$verifier" || true) |
      wc -l | tr -d '[:space:]'
  )"
  [[ "$signature_reference_files" == "$verifier" && \
      "$signature_reference_count" == "4" ]] || {
    rollout_gate_error \
      "Phase A may contain only the canonical Ed25519 signature verifier"
    return 1
  }
  grep -Fq 'public init() {' "$verifier" || {
    rollout_gate_error "The public envelope verifier needs a fail-closed initializer"
    return 1
  }
  grep -Fq 'keyProvider: NexusUnavailableRolloutPublicKeyProvider()' \
    "$verifier" || {
    rollout_gate_error \
      "The public envelope verifier is not wired to the empty registry"
    return 1
  }
  envelope_verifier_block="$(
    rollout_gate_extract_type_block \
      "$verifier" 'public struct NexusRolloutEnvelopeVerifier'
  )"
  [[ -n "$envelope_verifier_block" ]] || {
    rollout_gate_error "Unable to inspect the envelope verifier"
    return 1
  }
  [[ "$(
    (grep -Ec '^[[:space:]]*public[[:space:]]+init[[:space:]]*[(]' \
      <<<"$envelope_verifier_block" || true)
  )" == "1" ]] || {
    rollout_gate_error \
      "The envelope verifier may expose only one zero-argument public initializer"
    return 1
  }
  grep -Eq 'public[[:space:]]+init[[:space:]]*[(][[:space:]]*[)]' \
    <<<"$envelope_verifier_block" || {
    rollout_gate_error \
      "The envelope verifier public initializer must accept no authority input"
    return 1
  }
  local public_verifier_initializer compact_public_verifier_initializer
  public_verifier_initializer="$(
    rollout_gate_extract_type_block \
      /dev/stdin 'public init()' <<<"$envelope_verifier_block"
  )"
  compact_public_verifier_initializer="$(
    tr -d '[:space:]' <<<"$public_verifier_initializer"
  )"
  [[ "$compact_public_verifier_initializer" == \
    'publicinit(){signatureVerifier=NexusEd25519RolloutSignatureVerifier(keyProvider:NexusUnavailableRolloutPublicKeyProvider())}' ]] || {
    rollout_gate_error \
      "The public verifier initializer must bind only the empty Ed25519 registry"
    return 1
  }
  if grep -Eq \
    'public[[:space:]]+(static|class)[[:space:]]+func[[:space:]]+' \
    <<<"$envelope_verifier_block"
  then
    rollout_gate_error "Public envelope-verifier factories are forbidden"
    return 1
  fi
  [[ "$(
    (grep -Ec '^[[:space:]]*public[[:space:]]+func[[:space:]]+' \
      <<<"$envelope_verifier_block" || true)
  )" == "1" ]] || {
    rollout_gate_error \
      "The envelope verifier may expose only its canonical verify operation"
    return 1
  }
  [[ "$(
    (grep -Ec '^[[:space:]]*public[[:space:]]+static[[:space:]]+(let|var)[[:space:]]+' \
      <<<"$envelope_verifier_block" || true)
  )" == "1" ]] || {
    rollout_gate_error \
      "The envelope verifier may expose only its schema static property"
    return 1
  }
  grep -Fq \
    'public static let envelopeSchema = "nexus.rollout.envelope.v1"' \
    <<<"$envelope_verifier_block" || {
    rollout_gate_error "The sole public verifier static must be envelopeSchema"
    return 1
  }
  flattened_verifier="$(tr '\n' ' ' < "$verifier")"
  public_injection="$(
    grep -E \
      'public[[:space:]]+init[[:space:]]*[(][^)]*(signatureVerifier|keyProvider)' \
      <<<"$flattened_verifier" || true
  )"
  if [[ -n "$public_injection" ]]; then
    rollout_gate_error \
      "Caller-selected keys/verifiers may not mint production trust tokens"
    return 1
  fi

  signature_verifier_block="$(
    rollout_gate_extract_type_block \
      "$verifier" 'public struct NexusEd25519RolloutSignatureVerifier'
  )"
  [[ -n "$signature_verifier_block" ]] || {
    rollout_gate_error "Missing canonical Ed25519 rollout verifier"
    return 1
  }
  signature_verify_block="$(
    rollout_gate_extract_type_block \
      /dev/stdin 'public func verify(' <<<"$signature_verifier_block"
  )"
  compact_signature_verify="$(
    tr -d '[:space:]' <<<"$signature_verify_block"
  )"
  [[ "$compact_signature_verify" == \
    'publicfuncverify(signature:Data,signedMessage:Data,keyID:String)throws{guardletrawKey=keyProvider.ed25519PublicKey(for:keyID)else{throwNexusRolloutRejection.signingKeyUnavailable}guardrawKey.count==32,letpublicKey=try?Curve25519.Signing.PublicKey(rawRepresentation:rawKey)else{throwNexusRolloutRejection.invalidSigningKey}guardpublicKey.isValidSignature(signature,for:signedMessage)else{throwNexusRolloutRejection.invalidSignature}}' ]] || {
    rollout_gate_error \
      "The canonical Ed25519 verifier must consult the empty provider and fail closed"
    return 1
  }

  extension_blocks=""
  while IFS= read -r -d '' candidate; do
    extension_blocks+="$(
      rollout_gate_extract_all_type_blocks \
        "$candidate" 'extension NexusRolloutEnvelopeVerifier'
    )"
  done < <(find "$rollout_source" -type f -name '*.swift' -print0)
  if [[ -n "$extension_blocks" ]] &&
    grep -Eq '(^|[[:space:]])public[[:space:]]+' <<<"$extension_blocks"
  then
    rollout_gate_error \
      "Envelope-verifier extensions must remain module-internal and non-minting"
    return 1
  fi

  unsafe_matches="$(
    rollout_gate_source_matches \
      "$rollout_source" \
      'public[[:space:]]+(protocol|actor|class|final[[:space:]]+class)[[:space:]]+(NexusRolloutMonotonicStateStoring|NexusRolloutEnvelopeCaching|NexusRolloutCachedEnvelopeVerifying|NexusProtectedRolloutEnvelopeCache|NexusKeychainRolloutMonotonicStateStore)'
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Public rollout persistence injection surface:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error \
      "Protected cache/watermark implementations must remain module-internal"
    return 1
  fi
  if grep -Eq 'public[[:space:]]+init[[:space:]]*[(]' "$cache"; then
    rollout_gate_error \
      "Rollout cache/keychain constructors must remain module-internal"
    return 1
  fi
  grep -Fq 'guard root.isFileURL, !root.path.isEmpty else {' "$cache" || {
    rollout_gate_error "Rollout cache roots must remain local file URLs"
    return 1
  }
  grep -Fq 'NEXUS-ROLLOUT-AUTHORITY-V1\0' "$cache" || {
    rollout_gate_error "Rollout authority storage is no longer domain separated"
    return 1
  }
  storage_token_block="$(
    rollout_gate_extract_type_block \
      "$cache" 'struct NexusRolloutAuthorityStorageToken'
  )"
  [[ -n "$storage_token_block" ]] || {
    rollout_gate_error "Missing opaque rollout authority storage token"
    return 1
  }
  for candidate in \
    'material.append(Data(domain.environment.rawValue.utf8))' \
    'material.append(Data(domain.platform.rawValue.utf8))' \
    'material.append(Data(domain.bundleID.utf8))' \
    'switch domain.scope {' \
    'case .global:' \
    'case let .account(binding):' \
    'material.append(Data(binding.rawValue.utf8))'
  do
    [[ "$(grep -Fc "$candidate" <<<"$storage_token_block")" == "1" ]] || {
      rollout_gate_error \
        "Rollout storage namespace must bind environment/platform/bundle/scope"
      return 1
    }
  done
  grep -Fq 'com.nexuscorp.chat.native.rollout.monotonic.v1' "$cache" || {
    rollout_gate_error "Rollout Keychain service is no longer compile-time fixed"
    return 1
  }

  verified_block="$(
    rollout_gate_extract_type_block \
      "$models" 'public struct NexusVerifiedRolloutManifest'
  )"
  [[ -n "$verified_block" ]] || {
    rollout_gate_error "Missing signature-verified rollout trust token"
    return 1
  }
  if grep -Eq \
    'public[[:space:]]+init|(^|[^[:alnum:]_])(Codable|Decodable|Encodable)([^[:alnum:]_]|$)' \
    <<<"$verified_block"
  then
    rollout_gate_error \
      "Signature-verified rollout trust tokens must be unforgeable"
    return 1
  fi
  if grep -Eq \
    'public[[:space:]]+(static|class)[[:space:]]+func[[:space:]]+' \
    <<<"$verified_block"
  then
    rollout_gate_error "Verified rollout tokens may expose no public factory"
    return 1
  fi
  for conformance in \
    CustomStringConvertible \
    CustomDebugStringConvertible \
    CustomReflectable
  do
    grep -Fq "$conformance" <<<"$verified_block" || {
      rollout_gate_error \
        "Verified rollout tokens must redact $conformance output"
      return 1
    }
  done
  grep -Eq 'NexusVerifiedRolloutManifest[^"].*redacted' \
    <<<"$verified_block" || {
    rollout_gate_error "Verified rollout descriptions are not constant-redacted"
    return 1
  }

  rollout_gate_require_constant_redaction \
    "$models" 'public struct NexusRolloutAccountBinding' \
    NexusRolloutAccountBinding || return 1
  rollout_gate_require_constant_redaction \
    "$models" 'public enum NexusRolloutScope' \
    NexusRolloutScope || return 1
  rollout_gate_require_constant_redaction \
    "$models" 'public struct NexusRolloutManifest' \
    NexusRolloutManifest || return 1

  while IFS= read -r -d '' candidate; do
    if grep -Eq \
      '(^|[[:space:]])struct[[:space:]]+NexusAcceptedRolloutManifest([[:space:]:{]|$)' \
      "$candidate"
    then
      accepted_files+=("$candidate")
    fi
  done < <(find "$rollout_source" -type f -name '*.swift' -print0)
  [[ "${#accepted_files[@]}" == "1" ]] || {
    rollout_gate_error \
      "Exactly one post-context/time/replay accepted token must exist"
    return 1
  }
  accepted_file="${accepted_files[0]}"
  rollout_gate_require_constant_redaction \
    "$accepted_file" 'public struct NexusRolloutAcceptanceContext' \
    NexusRolloutAcceptanceContext || return 1
  accepted_block="$(
    rollout_gate_extract_type_block \
      "$accepted_file" 'struct NexusAcceptedRolloutManifest'
  )"
  [[ -n "$accepted_block" ]] || {
    rollout_gate_error "Unable to inspect the accepted rollout token"
    return 1
  }
  if grep -Eq \
    '^[[:space:]]*public[[:space:]]+struct[[:space:]]+NexusAcceptedRolloutManifest' \
    <<<"$accepted_block"
  then
    rollout_gate_error \
      "Accepted authority must remain module-internal until a runtime lease owner exists"
    return 1
  fi
  if grep -Eq \
    'public[[:space:]]+init|(^|[^[:alnum:]_])(Codable|Decodable|Encodable)([^[:alnum:]_]|$)' \
    <<<"$accepted_block"
  then
    rollout_gate_error "Accepted rollout tokens must be unforgeable"
    return 1
  fi
  if grep -Eq \
    'public[[:space:]]+(static|class)[[:space:]]+func[[:space:]]+' \
    <<<"$accepted_block"
  then
    rollout_gate_error "Accepted rollout tokens may expose no public factory"
    return 1
  fi
  if grep -Eq \
    'public[[:space:]]+(let|var)[[:space:]]+(manifest|verified|signedEnvelopeBytes|featureRoutes|scope|account)' \
    <<<"$accepted_block"
  then
    rollout_gate_error \
      "Accepted tokens may not expose account, envelope, or feature membership"
    return 1
  fi
  for conformance in \
    CustomStringConvertible \
    CustomDebugStringConvertible \
    CustomReflectable
  do
    grep -Fq "$conformance" <<<"$accepted_block" || {
      rollout_gate_error \
        "Accepted rollout tokens must redact $conformance output"
      return 1
    }
  done
  grep -Eq 'NexusAcceptedRolloutManifest[^"].*redacted' \
    <<<"$accepted_block" || {
    rollout_gate_error "Accepted rollout descriptions are not constant-redacted"
    return 1
  }

  acceptance_machine_block="$(
    rollout_gate_extract_type_block \
      "$accepted_file" 'actor NexusRolloutAcceptanceStateMachine'
  )"
  [[ -n "$acceptance_machine_block" ]] || {
    rollout_gate_error "Missing durable rollout acceptance state machine"
    return 1
  }
  if grep -Eq \
    '^[[:space:]]*public[[:space:]]+actor[[:space:]]+NexusRolloutAcceptanceStateMachine' \
    <<<"$acceptance_machine_block"
  then
    rollout_gate_error \
      "The timeless Phase A acceptance state machine must remain internal"
    return 1
  fi
  flattened_acceptance_machine="$(
    tr '\n' ' ' <<<"$acceptance_machine_block"
  )"
  public_injection="$(
    grep -E \
      'public[[:space:]]+(init|((static|class)[[:space:]]+)?func)[[:space:]]*[^()]*[(][^)]*(stateStore|envelopeCache|cacheVerifier)' \
      <<<"$flattened_acceptance_machine" || true
  )"
  if [[ -n "$public_injection" ]]; then
    rollout_gate_error \
      "Caller-selected replay store/cache/verifier may not mint accepted authority"
    return 1
  fi
  if grep -Eq 'public[[:space:]]+init[[:space:]]*[(]' \
    <<<"$acceptance_machine_block"
  then
    rollout_gate_error \
      "The Phase A acceptance state machine may expose no public initializer"
    return 1
  fi
  if grep -Eq \
    'public[[:space:]]+(static|class)[[:space:]]+func[[:space:]]+' \
    <<<"$acceptance_machine_block"
  then
    rollout_gate_error \
      "The Phase A acceptance state machine may expose no public factory"
    return 1
  fi

  token_extensions="$(
    grep -R -n -E --include='*.swift' \
      'extension[[:space:]]+Nexus(Verified|Accepted)RolloutManifest' \
      "$rollout_source" 2>/dev/null || true
  )"
  if [[ -n "$token_extensions" ]]; then
    printf 'Forbidden rollout trust-token extensions:\n%s\n' \
      "$token_extensions" >&2
    rollout_gate_error \
      "Verified/accepted trust-token construction is sealed to canonical blocks"
    return 1
  fi

  public_token_factories=""
  public_runtime_factories=""
  while IFS= read -r -d '' candidate; do
    normalized_source="$(tr '\n' ' ' < "$candidate")"
    token_factory_count="$(
      (grep -o -E \
        'public[[:space:]]+((static|class)[[:space:]]+)?func[[:space:]]+[^()]+[(][^)]*[)][^{;]*->[[:space:]]*Nexus(Verified|Accepted)RolloutManifest' \
        <<<"$normalized_source" || true) |
        wc -l | tr -d '[:space:]'
    )"
    if [[ "$candidate" == "$verifier" ]]; then
      [[ "$token_factory_count" == "1" ]] ||
        public_token_factories+="$candidate"$'\n'
    elif [[ "$token_factory_count" != "0" ]]; then
      public_token_factories+="$candidate"$'\n'
    fi
    if grep -Eq \
      'public[[:space:]]+((static|class)[[:space:]]+)?func[[:space:]]+[^()]+[(][^)]*[)][^{;]*->[[:space:]]*NexusRollout(EnvelopeVerifier|AcceptanceStateMachine)|public[[:space:]]+((static|class)[[:space:]]+)?(let|var)[[:space:]]+[^:;]+:[[:space:]]*NexusRollout(EnvelopeVerifier|AcceptanceStateMachine)' \
      <<<"$normalized_source"
    then
      public_runtime_factories+="$candidate"$'\n'
    fi
  done < <(find "$rollout_source" -type f -name '*.swift' -print0)
  if [[ -n "$public_token_factories" ]]; then
    printf 'Public trust-token factories outside canonical verifier:\n%s' \
      "$public_token_factories" >&2
    rollout_gate_error "Trust tokens may not be minted by extension/free factories"
    return 1
  fi
  if [[ -n "$public_runtime_factories" ]]; then
    printf 'Public rollout runtime factories/singletons:\n%s' \
      "$public_runtime_factories" >&2
    rollout_gate_error \
      "Phase A verifier/state-machine construction must remain unavailable"
    return 1
  fi

  unsafe_matches="$(
    grep -R -n -E --include='*.swift' \
      'public[[:space:]]+(enum|struct|class|actor)[[:space:]]+(NexusRolloutAcceptanceOutcome|NexusRolloutPositiveAuthority|NexusRolloutEvaluation)' \
      "$rollout_source" 2>/dev/null || true
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Public Phase A accepted-authority outcome surface:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error \
      "Accepted authority outcomes remain internal until generation-aware admission"
    return 1
  fi

  unsafe_matches="$(
    grep -R -n -E --include='*.swift' \
      'NexusRollout(EnvelopeVerifier|AcceptanceStateMachine)[[:space:]]*[(]' \
      "$rollout_source" 2>/dev/null || true
  )"
  if [[ -n "$unsafe_matches" ]]; then
    printf 'Rollout runtime constructed outside its canonical verifier:\n%s\n' \
      "$unsafe_matches" >&2
    rollout_gate_error "No hidden Phase A runtime factory is permitted"
    return 1
  fi

  verified_constructors="$(
    grep -R -n -E --include='*.swift' \
      '(^|[^"])NexusVerifiedRolloutManifest[[:space:]]*[(]' \
      "$rollout_source" 2>/dev/null || true
  )"
  [[ "$(
    (printf '%s\n' "$verified_constructors" | sed '/^$/d' || true) |
      wc -l | tr -d '[:space:]'
  )" == "1" && "$verified_constructors" == "$verifier:"* ]] || {
    printf 'Unexpected verified-token constructor sites:\n%s\n' \
      "$verified_constructors" >&2
    rollout_gate_error \
      "Verified tokens may be constructed only once in the canonical verifier"
    return 1
  }

  accepted_constructors="$(
    grep -R -n -E --include='*.swift' \
      '(^|[^"])NexusAcceptedRolloutManifest[[:space:]]*[(]' \
      "$rollout_source" 2>/dev/null || true
  )"
  [[ "$(
    (printf '%s\n' "$accepted_constructors" | sed '/^$/d' || true) |
      wc -l | tr -d '[:space:]'
  )" == "2" ]] || {
    printf 'Unexpected accepted-token constructor sites:\n%s\n' \
      "$accepted_constructors" >&2
    rollout_gate_error \
      "Accepted tokens may be constructed only at the two reviewed state commits"
    return 1
  }
  if printf '%s\n' "$accepted_constructors" |
    grep -Fv "$accepted_file:" >/dev/null
  then
    printf 'Accepted-token constructor escaped canonical state file:\n%s\n' \
      "$accepted_constructors" >&2
    rollout_gate_error "Accepted-token construction is not sealed"
    return 1
  fi

  route_block="$(
    rollout_gate_extract_type_block \
      "$routing" 'enum NexusRolloutRouteResolver'
  )"
  [[ -n "$route_block" ]] || {
    rollout_gate_error "Missing typed rollout route resolver"
    return 1
  }
  if grep -Eq \
    '^[[:space:]]*public[[:space:]]+enum[[:space:]]+NexusRolloutRouteResolver' \
    <<<"$route_block"
  then
    rollout_gate_error \
      "The Phase A route resolver must remain internal and non-consumable"
    return 1
  fi
  grep -Fq 'NexusAcceptedRolloutManifest' <<<"$route_block" || {
    rollout_gate_error \
      "Routes may be resolved only from post-validation accepted tokens"
    return 1
  }
  if grep -Fq 'NexusVerifiedRolloutManifest' <<<"$route_block"; then
    rollout_gate_error \
      "Signature-only tokens must not reach the effective route resolver"
    return 1
  fi
  for candidate in \
    'account acceptedAccount: NexusAcceptedRolloutManifest?,' \
    'expectedAccountBinding: NexusRolloutAccountBinding?,' \
    'dependencies: NexusRolloutDependencyPolicy' \
    '} else if expectedAccountBinding != nil {' \
    'if route == .canary, !hasAccountAuthority {' \
    'policy.shadowForbiddenFeatures.contains(feature)'
  do
    grep -Fq "$candidate" <<<"$route_block" || {
      rollout_gate_error \
        "Route resolution lost an explicit account/canary/compiled-hole boundary"
      return 1
    }
  done
  if tr '\n' ' ' <<<"$route_block" | grep -Eq \
    'NexusAcceptedRolloutManifest[?]?[[:space:]]*=[[:space:]]*nil|NexusRolloutAccountBinding[?][[:space:]]*=[[:space:]]*nil|NexusRolloutDependencyPolicy[[:space:]]*='
  then
    rollout_gate_error \
      "Phase A route authority and compiled policy may expose no defaults"
    return 1
  fi

  for sentinel in "$fixture_key_id" "$fixture_private_marker"; do
    grep -Fq "$sentinel" "$parser_tests" || {
      rollout_gate_error "Missing canonical test-only fixture sentinel: $sentinel"
      return 1
    }
    leaked_fixture="$(
      rollout_gate_release_source_matches "$swift_root" "$sentinel"
    )"
    if [[ -n "$leaked_fixture" ]]; then
      printf 'Test rollout fixture leaked into production source:\n%s\n' \
        "$leaked_fixture" >&2
      rollout_gate_error "Test signing material is forbidden in release source"
      return 1
    fi
  done

  positive_claims="$(rollout_gate_positive_claims "$swift_root")"
  if [[ -n "$positive_claims" ]]; then
    printf 'Positive remote-rollout claims in release-facing source:\n%s\n' \
      "$positive_claims" >&2
    rollout_gate_error \
      "Remote rollout/kill-switch readiness may not be marketed while unavailable"
    return 1
  fi

  return 0
}

verify_rollout_release_artifact() {
  local release_app="$1"
  local app_executable="$2"
  local forbidden_path candidate matched_file
  local artifact_pattern

  [[ -d "$release_app" && -f "$app_executable" ]] || {
    rollout_gate_error "missing Release app/executable for rollout inspection"
    return 1
  }

  forbidden_path="$(
    find "$release_app" -iname '*NexusRollout*' -print -quit
  )"
  if [[ -n "$forbidden_path" ]]; then
    rollout_gate_error \
      "The isolated rollout target entered the Release app at $forbidden_path"
    return 1
  fi

  artifact_pattern='NexusRollout|nexus[.]rollout[.](envelope|manifest)[.]v1|NEXUS-ROLLOUT-(MANIFEST|AUTHORITY)-V1|com[.]nexuscorp[.]chat[.]native[.]rollout[.]monotonic[.]v1|test-rollout-fixture-20260810|NEXUS_TEST_ROLLOUT_PRIVATE_SEED_DO_NOT_SHIP_20260810'
  matched_file=""
  while IFS= read -r -d '' candidate; do
    if LC_ALL=C grep -a -E -q -- "$artifact_pattern" "$candidate" \
      2>/dev/null
    then
      matched_file="$candidate"
      break
    fi
  done < <(find "$release_app" -type f -print0)
  if [[ -n "$matched_file" ]]; then
    rollout_gate_error \
      "Rollout module/schema/test fixture is embedded in Release: $matched_file"
    return 1
  fi

  return 0
}
