# Nexus client repository manifest

Status: active  
Effective date: 2026-10-21
Release boundary: native iOS only

## Independent Rust migration — current development track

The interface and behaviour at tag `nexus-pre-rust-20261020` remain the reference.
The production local Feed path now uses the independent Rust document domain
and SQLite repository through the current Swift UI. The pre-integration checkpoint
is `nexus-pre-feed-rust-20261021`. Final native/visual qualification is recorded
separately in the dated P4 verification report, not inferred from host tests.

| Area | Entry point | Current boundary |
| --- | --- | --- |
| Feature parity and roadmap | [`nexus-migration/README.md`](nexus-migration/README.md) | Catalogue, visual reference, explicit unfinished work |
| Production Feed domain/storage | [`nexus-migration/FEED_PORT_STATUS.md`](nexus-migration/FEED_PORT_STATUS.md) | Full local Feed commands, separate SQLite container, preserved source and recovery export |
| Platform adapter | [`nexus-migration/swift-bridge/README.md`](nexus-migration/swift-bridge/README.md) | Current Swift UI → isolated C ABI → Rust; OS codecs and locale matching stay platform-owned |
| Verification | [`nexus-migration/PHASE4_VERIFICATION.md`](nexus-migration/PHASE4_VERIFICATION.md) | Actual commands/results, remaining native/device/server checks |
| Developer commands | [`nexus-migration/DEVELOPMENT.md`](nexus-migration/DEVELOPMENT.md) | Apple artifacts, canonical native build, checks and separate review simulator |
| Dart archive | [`nexus-migration/DART_RETIREMENT_2026-10-21.md`](nexus-migration/DART_RETIREMENT_2026-10-21.md) | Authorized retirement scope, exact inventory and recovery tag |

The source guard preserves the original checkpoint and historical P2/P3 records.
The exact P4 approval covers the production Feed adapter, native build integration
and separately authorized Dart retirement. It is not a blanket exemption for
views, unrelated app code, resources or dependencies. Unsafe C buffer conversion
remains outside the domain crate. Generated caches, Apple archives/XCFrameworks,
builds and private data remain ignored.

The old `LocalFeedRepository` is a comparison oracle in synthetic tests, not the
active application writer. The normalized P2/P3 `FeedState` remains an experimental
API; current user documents use `feed::document::DocumentState`. Chats, calls,
settings, server sync and the remaining inherited UI are not claimed migrated.

## Active native client integration

The active UI implementation is now the pinned `telegram-ios` source fork,
bootstrapped by `telegram-integration/scripts/nexus_telegram.py`. The user-directed
migration replaces the previous chats, calls and settings with native
implementations. Only Nexus email Auth, Feed, their dependencies and
branding are bridged from `nexus-chat-swift`. The old chat/call/settings modules
are not dependencies of this new application target. Debug simulator launches now
open the local messenger directly; authentication source is preserved behind the
internal `--nexus-auth` development argument. Ordinary Release builds retain the
authentication boundary. The explicitly separate `NEXUS_LOCAL_PREVIEW` offline
TestFlight flavour is described below; it does not connect to messaging services.

This path is authorized for local development, compilation and isolated simulator
testing. Its reproducible inputs are the official upstream gitlink, all pinned
nested submodules, the parent patch series, the recorded Nexus source snapshot,
and the integration scripts. Use `telegram-integration/README.md` to build it.
The local preview does not demonstrate server messaging, calls, push or Nexus
account synchronization. Those require a Nexus messaging and Postbox adapter.
The migration does not authorize shipping an unqualified replacement client.

## Previous native implementation and release boundary

The existing production/release verification boundary remains below while the
new source integration is qualified. Its tests verify the previous native client
and preserved Nexus modules; they do not qualify the native source fork:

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

## Historical and non-release material

The historical Dart/Flutter paths (`nexus-chat-flutter/`, root `lib/`, `test/`,
Android/iOS/web/desktop scaffolding and related tooling) are covered by the
explicit user-authorized [retirement exception](nexus-migration/DART_RETIREMENT_2026-10-21.md).
The archive tag and content-addressed inventory preserve recovery without keeping
these sources in the active native build. The dated G7 readiness report remains
unchanged as historical evidence; it is not rewritten to imply G7 passed.

Native compatibility readers for previously deployed data remain protected.
Historical architecture notes, backend contract snapshots, visual references,
licenses and required provenance are separate from the Dart deletion scope.
They are not build or publication targets and are not removed merely for size.
The older [freeze policy](nexus-chat-swift/Docs/LEGACY_FREEZE_POLICY.md) and
[dated readiness report](nexus-chat-swift/Docs/Migration/FLUTTER_RETIREMENT_READINESS_2026-08-10.md)
remain available alongside the newer explicit exception.

## Verification contract

From the repository root, prepare the generated Rust binary dependency first:

```sh
python3 telegram-integration/scripts/prepare_rust_feed.py --platform all --swift-package
nexus-chat-swift/scripts/verify_native_release.sh
```

The canonical active native build remains
`python3 telegram-integration/scripts/nexus_telegram.py build`. The Swift-package
verifier and active Bazel application build are distinct checks.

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

## Offline TestFlight preview — 2026-10-08

The explicitly requested intermediate native beta uses the separate
`NEXUS_LOCAL_PREVIEW` build flavour described in
[`telegram-integration/TESTFLIGHT.md`](telegram-integration/TESTFLIGHT.md).
It has an isolated Application Support container, disabled messaging transport,
no sign-in override and no app extensions. This authorizes an offline TestFlight
preview, not qualification of a connected production release. The existing
simulator launcher and ordinary Release entry remain separate.

The earlier cleanup removed the byte-identical July 15 `extracted/` copy while
retaining its original ZIP and normalized snapshot. The separately authorized
October 21 Dart retirement has its own inventory and recovery tag. Native source,
contract snapshots, design evidence, compatibility readers and required licenses
remain outside that deletion scope.
