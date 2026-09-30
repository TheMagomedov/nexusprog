# Nexus client repository manifest

Status: active  
Effective date: 2026-07-26  
Release boundary: native iOS only

## Canonical implementation

The only client implementation eligible for build, test, signing, distribution,
or release from this repository is:

| Concern | Canonical path |
| --- | --- |
| Native workspace root | `nexus-chat-swift/` |
| iOS application project | `nexus-chat-swift/Nexus.xcodeproj` |
| Shared Xcode scheme | `nexus-chat-swift/Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme` |
| Xcode package lock | `nexus-chat-swift/Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` |
| Swift package manifest | `nexus-chat-swift/Package.swift` |
| Production Swift modules | `nexus-chat-swift/Sources/` |
| Swift package tests | `nexus-chat-swift/Tests/` |
| iOS UI smoke tests | `nexus-chat-swift/NexusUITests/` |
| Rust E2EE source and lockfile | `nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/` |
| Reviewed binary dependencies | `nexus-chat-swift/Vendor/` |
| Current backend contract | `backend-contract-20260812/normalized/` |
| Local verification entry point | `nexus-chat-swift/scripts/verify_native_release.sh` |
| Required pull-request CI | `.github/workflows/native-swift-ci.yml` |

`Nexus.xcodeproj`, `Package.swift`, and the shared `Nexus` scheme must not
reference a Flutter SDK, Flutter generated files, or a legacy Runner workspace.
Compatibility code that reads or removes previously deployed local data remains
part of the native Swift boundary and must stay fail-closed and covered by tests.
Every canonical input listed above must be committed before CI/release
verification; a merely present untracked file is not a reproducible release
input.

## Frozen and non-release paths

These paths are retained only as historical evidence or migration input and are
not release sources:

- `nexus-chat-flutter/`
- root-level `lib/` and `test/` Dart prototypes
- root-level legacy architecture notes under `docs/`
- `backend-contract-20260715/`, except when reproducing a dated release

Do not build, publish, feature-develop, dependency-refresh, or copy secrets into
these paths. Do not silently delete them. Changes require the exception process
defined in
[`nexus-chat-swift/Docs/LEGACY_FREEZE_POLICY.md`](nexus-chat-swift/Docs/LEGACY_FREEZE_POLICY.md).
The content-addressed, point-in-time retirement decision is recorded in
[`FLUTTER_RETIREMENT_READINESS_2026-08-10.md`](nexus-chat-swift/Docs/Migration/FLUTTER_RETIREMENT_READINESS_2026-08-10.md).
It is currently **BLOCKED**: source must remain until migration, rollback,
retention and post-GA Gate G7 evidence is approved.

## Verification contract

From the repository root:

```sh
nexus-chat-swift/scripts/verify_native_release.sh
```

Before the first commit that introduces newly created canonical inputs, a local
developer may run the same checks explicitly with
`--allow-untracked-inputs`. CI and release evidence must use the strict default.

On a fresh development machine, the explicit bootstrap mode installs only the
missing Rust verification components and `cargo-audit`:

```sh
nexus-chat-swift/scripts/verify_native_release.sh --bootstrap
```

The verifier checks the repository boundary and tracked-secret policy, validates
the pinned E2EE artifact hashes, runs the Swift package suite, compiles the
Release iOS Simulator application from the locked Xcode package graph, and runs
Rust format, Clippy, locked tests, and dependency audit. CI runs the same
concerns in separate least-privilege jobs.

The boundary also treats the retained Flutter tree as evidence-only: it may be
present as an ordinary directory, but may not be a submodule/symlink, package or
Xcode dependency, CI build input, or native release command target.

Passing these automated checks is necessary but does not by itself approve
signing, TestFlight, App Store release, backend rollout, E2EE enablement, or
physical-device qualification.

## Secret and artifact policy

- APNs keys, signing identities, provisioning profiles, Firebase server
  credentials, `.env` files, and production configuration secrets never belong
  in Git.
- `nexus-chat-swift/NexusApp/GoogleService-Info.plist` is the sole allowed
  Firebase client configuration. It contains public app-routing identifiers,
  is required for a reproducible native build, and must use API restrictions
  for the production bundle. APNs `.p8` keys and Firebase service-account
  credentials remain forbidden.
- Generated `.build/`, `.swiftpm/`, DerivedData, Rust `target/`, logs, screenshots
  containing user data, and local caches are not release inputs.
- A changed `NexusE2EECore.xcframework` is accepted only with a reviewed Rust
  source/lockfile change and an updated
  `Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt`.
- A changed `WebRTC.xcframework` is accepted only with updated
  `Vendor/WEBRTC_RELEASE_SHA256.txt` and `Vendor/WEBRTC_PROVENANCE.md` in the
  same reviewed change. The checksum pins artifact bytes but does not replace
  the still-required upstream revision, build recipe, SBOM or signature.
- Historical reports may retain dated test totals as evidence. Current README,
  release, and status documents must cite a command and CI run instead of
  freezing a mutable whole-suite test count.
