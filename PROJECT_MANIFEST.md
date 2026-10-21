# Nexus client repository manifest

Status: active  
Effective date: 2026-10-21
Release boundary: native iOS only

## Independent Rust migration — current development track

The interface and behaviour at tag `nexus-pre-rust-20261020` remain the reference.
The new core is additive and is not yet the storage engine of the active app.

| Area | Entry point | Current boundary |
| --- | --- | --- |
| Feature parity and roadmap | [`nexus-migration/README.md`](nexus-migration/README.md) | Catalogue, visual reference, explicit unfinished work |
| Rust domain and storage | [`nexus-core/README.md`](nexus-core/README.md) | New SQLite database, Feed and text outbox; no implicit legacy migration |
| Platform adapter | [`nexus-migration/swift-bridge/README.md`](nexus-migration/swift-bridge/README.md) | Isolated Swift → Rust verification, not shipping-app linkage |
| Legacy Feed export | [`nexus-migration/legacy-feed/README.md`](nexus-migration/legacy-feed/README.md) | Read-only export and preflight, original data retained |
| Developer commands | [`nexus-migration/DEVELOPMENT.md`](nexus-migration/DEVELOPMENT.md) | Checks, separate review simulator and repository inventory |

The source guard keeps the original client, native patches, resources, build
inputs and licenses unchanged. The platform bridge has its own explicit review
boundary; unsafe C buffer conversion is not allowed in the domain crate.
Only the two repository navigation documents are reviewed exceptions among
existing files. Generated caches/builds and private data remain ignored.

The repository inventory found no proven disposable tracked source/assets to
remove in this step. Existing historical snapshots are retained for parity and
rollback evidence. A dry-run size inventory is available with
`python3 nexus-migration/dev.py audit`; it performs no deletion.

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

## Offline TestFlight preview — 2026-10-08

The explicitly requested intermediate native beta uses the separate
`NEXUS_LOCAL_PREVIEW` build flavour described in
[`telegram-integration/TESTFLIGHT.md`](telegram-integration/TESTFLIGHT.md).
It has an isolated Application Support container, disabled messaging transport,
no sign-in override and no app extensions. This authorizes an offline TestFlight
preview, not qualification of a connected production release. The existing
simulator launcher and ordinary Release entry remain separate.

Repository cleanup removes only the byte-identical July 15 `extracted/` copy
(the original ZIP and normalized snapshot remain) and machine-local agent
settings. Historical clients, contract snapshots, design evidence and required
licenses stay preserved.
