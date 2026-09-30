# E2EE handoff evidence status

Status: `HANDOFF 0035 SOURCE IMPORTED — XCFRAMEWORK HASHED — RELEASE GATE ENFORCED — FEATURE OFF`

Snapshot: `2026-08-10`

Backend handoff: `NexusChat_iOS_Backend_Handoff_0035.zip`

Protocol: `nexus-e2ee-v1`, native ABI `2`, algorithm `vodozemac_olm_v1`

## Evidence boundary

Handoff 0035 supplies a locked Rust source package, C header and deterministic
vectors. It does not supply a binary XCFramework, Android/iOS application
results, signed provenance, a reproducible-build comparison from a second
builder, physical-device logs, or an independent security review. Importing,
testing and linking the core is not authority to enable secret chats.

## Handoff 0035 source identity

The following hashes match the catalog at
`backend-contract-20260718/normalized/PACKAGE_SHA256SUMS.txt`:

| Supplied artifact | SHA-256 |
| --- | --- |
| `e2ee-ios/INTEROP_VECTORS.json` | `d782ba481bfbb0560057fdb46880c5fb9f4e1fe79182cc550cefea06151b7306` |
| `native/.../interop_vectors/android_ios_v2.json` | `c0257fc155fb04b7af2d6b42682307ec281d34a4e5f7ef47371335e08a84bd35` |
| `native/.../Cargo.toml` | `7a805509f80fb61a85c0bff68f93de5ed66c5bd4cfbf421e6822b12c9597f35f` |
| `native/.../Cargo.lock` | `43595bf33c086ba3b181f2464b7477e17f066cb15eb05197c46bdc549b24a2d8` |
| `native/.../include/nexus_e2ee.h` | `4d4086cd0435a2741b8014c16a0d9a32ed73d2e04367de47289bd339985c26dc` |
| `native/.../src/lib.rs` | `41306ed406bf5259da248f7477e49ed8ec897a4c70caf123329b31b66241dbb5` |
| `native/.../IOS_BUILD.md` | `0fe5b0291fc080f57a45a1dbc022785f14e7acadd91892274b0491e76191e33f` |
| `native/.../scripts/build_ios_xcframework.sh` | `65569630b78d1aadf38b434e06bfb03fe89cf3173c1393e18c956fbc8f884cf9` |

The project imports the supplied `Cargo.toml`, `Cargo.lock`, C header,
`src/lib.rs`, and full vector byte-for-byte. The upstream build document and
script assume a Flutter/CocoaPods layout, so the native Swift project uses
reviewable adaptations:

| Native adaptation | SHA-256 |
| --- | --- |
| `Native/E2EE/.../IOS_BUILD.md` | `8d028ce135df820cbda550cf565cff057fe970a8f5e9bfe5168df8a9e640f66e` |
| `Native/E2EE/.../scripts/build_ios_xcframework.sh` | `17c52b0162fc41959844f7b39c1040787b9de9521cd3a3e5a10888f7c16cfbae` |

The adaptation runs locked host tests, builds three Apple Rust targets, checks
architectures and both C symbols, adds SwiftPM module maps, stages publication,
and writes the release manifest. Its differing hash is intentional and must
not be described as an unchanged supplier artifact.

### Legacy catalog caveat

`Docs/Security/E2EEHandoff/PACKAGE-CONTENTS.sha256` belongs to the older
`v0.2.0-rc1` handoff and expects the former `INTEROP_VECTORS.json` hash
`df41562b...`. The current evidence directory now carries handoff 0035's vector
(`d782ba48...`) and an additional full vector (`c0257fc1...`). Therefore the
legacy catalog no longer validates that directory as one immutable package.
Use the handoff 0035 checksum catalog and the hashes above for current vector
provenance; retain the legacy catalog only as historical evidence.

## Generated binary evidence

`Vendor/NexusE2EECore.xcframework` is a local SwiftPM binary target. The current
`Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt` validates all seven
published files:

| Artifact | SHA-256 |
| --- | --- |
| XCFramework `Info.plist` | `c949d422caca1bc6367a1917035d267ae5f7d58fb10e3285b6b1435e9682a848` |
| Both module maps | `c804e6d38f515f315a5c7c0e503438b4ba1257ab539d0af892b9b0de8a0f5e53` |
| Both public headers | `4d4086cd0435a2741b8014c16a0d9a32ed73d2e04367de47289bd339985c26dc` |
| Device static library | `46ce25b61cb01ca0afbb867f997bde078085836ca52b10a5ad820f2c5f54e456` |
| Simulator static library | `e9457799f4df0fd5e94e6f67da15341f6c6fe05330ddc5a5da1a7a73d2a49192` |

`lipo -archs` reports `arm64` for the device archive and `x86_64 arm64` for the
Simulator archive. This proves artifact structure and identity, not runtime
protocol correctness or reproducibility across independent builders.

## Reproduced tests

Reproduced again on 2026-07-23:

```text
cargo test --manifest-path Native/E2EE/nexus_e2ee_core_v2/Cargo.toml --locked
10 passed; 0 failed; 0 ignored

shasum -a 256 -c Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt
7 files OK
```

The Rust suite covers the bounded C ABI probe, exact disclosure vector,
key/AAD/ciphertext-bound local-cache AEAD, wrong-key/oversize failure, signed
key tamper rejection, registration-ID separation, outer-metadata mismatch,
replay after persisted pickle, two-device restart, and the supplied scenario.

The test named `android_ios_v2_interop_vectors_cover_identity_ratchet_and_failures`
labels two actors Android and iOS but executes both through the same Rust library
in one host process. It is a deterministic scenario test, not independent
Android↔iPhone evidence. No current whole-app Swift test count is asserted in
this document; the final package/Xcode matrix is recorded separately after the
complete integration run.

## Native integration and activation

- `NexusE2EE` retains bounded C ABI ownership, canonical encoding and
  validation, backend adapters, ordered send/receive gates, rollback protection
  and ThisDeviceOnly Keychain-backed local state.
- Ordinary messaging continues to reject plaintext submission for a secret or
  active E2EE chat; no fallback to `/messages` is enabled.
- `E2EEProtocolPolicy.clientBuildReady` remains hardcoded `false`. Server
  capability checks are additional gates, not a way around client readiness.
- Neither a successful archive build, manifest check, link, nor simulator run
  may change the production flags.

### Fail-closed release contract

The release policy records four outstanding blockers in source: Messaging
integration, authenticated backend-contract evidence, physical
Android↔iPhone interoperability, and independent cryptographic review plus
provenance. `clientBuildReady` is separately pinned to `false`. Both reviewed
conditions must pass before activation or an availability claim can be
authorized; a caller can no longer inject its own build-readiness Boolean into
`E2EEAvailability`. Marketing authorization is a separate source constant and
also remains pinned to `false`; it is not derived from ABI health or a server
capability response.

While qualification is blocked, operational core, prekey/envelope backend,
send/receive, and local key/state entry points return the deterministic
`E2EEActivationError.releaseQualificationBlocked` error before invoking the C
ABI, HTTP client, Keychain vault, persistence closure, or plaintext display.
The exact version operation and the public capability read remain diagnostic
only. Key deletion and local wipe remain available so logout, account removal,
and confirmed deletion can always perform crypto-erasure.

The app coordinator's `.loaded(apiVersion:algorithm:)` state therefore means
only that the linked C ABI answered the read-only version health probe. It is
not production readiness, server conformance, active message encryption, or
permission to describe the product as E2EE-enabled. Internal `@testable`
qualification helpers retain deterministic ordering/vector coverage without
exposing a public production bypass.

The native release verifier independently requires the blocked source
manifest, keeps `NexusMessaging` isolated from `NexusE2EE`, rejects direct
E2EE/prekey routes or C-core imports outside the adapter, and rejects exact
positive E2EE-readiness strings in release-facing app source. Denial and
unavailable-context copy is not treated as a positive claim.

The older handoff's statement that the public capability response is the
source of truth is historical supplier guidance, not current activation
authority. No authenticated staging conformance evidence is available in this
workspace; even a server response with `enabled=true` must fail closed.

## Required evidence before activation

1. Establish signed source/dependency provenance, SBOM/license review,
   `cargo audit`, independent security review and an independently reproduced
   XCFramework hash or a documented reproducibility explanation.
2. Run the linked C ABI through the final signed iOS application, including
   version, limits, invalid keys, errors, allocation/free ownership and vectors.
3. Pass Android → physical iPhone and physical iPhone → Android prekey and
   ratcheted messages using independently built platform applications.
4. Pass restart/offline retry with identical ciphertext and `client_temp_id`,
   multi-device fanout, replay, tamper, identity change/reset, historical
   identity, disclosure/report and subscription cases.
5. Verify that push and diagnostics expose no token, key, pickle, plaintext,
   sensitive metadata, ciphertext URL, or report opening.
6. Verify key-first crypto-erasure for logout, account removal and confirmed
   deletion across crash/cold restart on a physical iPhone.
7. Preserve redacted device/OS/toolchain/source/binary hashes, results,
   reviewers and signed rollout approval.

Only after that matrix passes may the reviewed client set build readiness; the
backend owner must separately enable the server capability through a staged,
observable rollout.

## Related files

- [Backend handoff 0035 integration audit](../backend/HANDOFF_0035_INTEGRATION.md)
- [Current report commitment/vector](E2EEHandoff/INTEROP_VECTORS.json)
- [Current full scenario vector](E2EEHandoff/ANDROID_IOS_V2_INTEROP_VECTOR.json)
- [Legacy handoff contract](E2EEHandoff/HANDOFF_RU.md)
- [Legacy checksum catalog](E2EEHandoff/PACKAGE-CONTENTS.sha256)
- [Native build report](../Quality/NATIVE_BUILD_REPORT.md)
