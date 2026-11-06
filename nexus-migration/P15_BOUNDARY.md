# P15 — injectable auth presentation dependency with unchanged runtime

The P15 parent is `b5d6d6c3035380a5b24ed9fb398eeb7f18e04e60`, tree
`68be59f96cbddb8b3cee396fd2f111d84ed0dd28`. All P0–P14 approval files,
the original source baseline, dependency approval and native gitlink remain
unchanged. P14 approval SHA-256 remains
`d19fd6b1064db1b0fc4ceb75760f0341969521a190669fba9d911b3883bca1e0`.

## Exact source scope

There are exactly six reviewed root paths:

- `nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift`
- `nexus-chat-swift/Sources/NexusAuth/AuthStore.swift`
- `nexus-chat-swift/Sources/NexusAuth/AuthRepositoryProtocol.swift` (new)
- `nexus-chat-swift/Tests/NexusAuthTests/AuthRepositoryInjectionTests.swift` (new)
- `telegram-integration/patches/0001-nexus-telegram-source-integration.patch`
- `.github/workflows/native-source-ci.yml`

The existing actor gains conformance to a Sendable async protocol. AuthStore
accepts an existential of that protocol. The existing composition roots still
supply the same actor; method bodies, presentation state transitions, UI views,
credential storage, network requests and server activation are unchanged.
Two synthetic driver tests verify leading-zero OTP and duplicate-submit gating,
session-recovery bootstrap, complete profile propagation and logout-failure
preservation. They do not activate a Rust auth driver.

Only `NexusBridge/source-manifest.json` changes in the native patch. The manifest
moves from 96 to 97 own source/resource entries: two Auth digests change and the
new protocol is added. Other 94 entries are unchanged. `sourceRevision` records
the P14 parent above. The three generated files in `NexusBridge/Modules/NexusAuth/`
are verified mirrors and never become independent patch entries. Existing SwiftPM
source discovery and the native BUILD glob include the new protocol; no package,
BUILD, dependency or UI file changes are allowed.

The P14 Postbox startup guard and all P13 producer source identities remain
unchanged. No retained source, attribution or data is removed.

## Boundary and replay checks

P15 validates exact parent/tree/dependency identities, six literal root paths,
one literal native path, no additional FFI modules and no server activation.
Every record has two distinct states: its exact parent origin and its exact
replacement. Only the two new Swift files may have absent origins; all final
files must be regular, non-executable `100644` files. Deletions, wildcard paths,
unknown fields and mode substitutions are rejected.

The initial baseline still checks every original shared-source digest against
its immutable checkpoint. A new exception applies only to the two literal
AuthRepository/AuthStore paths and also verifies their exact P14 parent bytes.
Other shared sources stay frozen, including a neighbouring source mentioned in
a synthetic approval. Committed, staged and working-tree bytes are independently
checked; a good working copy cannot hide an unreviewed staged version.

`check_native_phase15.py` replays immutable P6–P14 deltas and then accepts only
the exact manifest delta. Its working-tree mode checks the complete materialized
native patch. Source extraction requires the current P15 patch and retains all
prior journal, draft, history, outbox, producer and startup-guard identities.
Rollback to the previously approved patch is rejected for current extraction.
`verify_source_snapshot.py` separately checks the manifest against own sources
and verifies clean patch application/reversal.

The existing Native Swift CI already runs the package's Swift tests, including
NexusAuthTests. No duplicate Swift job is added. Native source CI includes P15
triggers and executes the new complete historical replay. Remote macOS runner
availability and its next test result must be observed separately.

## Verification and limits

The local source qualification commands are:

```sh
python3 -m unittest discover -s nexus-migration -p test_boundary.py
python3 -m unittest discover -s nexus-migration -p test_native_journal_sources.py
python3 nexus-migration/check_boundary.py
python3 telegram-integration/scripts/verify_source_snapshot.py
python3 nexus-migration/check_native_phase15.py --working-tree
```

At source-review handoff, 93 boundary tests and 24 extraction tests pass; complete
P6–P15 working-tree replay passes with only the manifest in the current delta.
The full boundary check passes, including the offline dependency graphs.
Source-snapshot verification passes for 97 files in eight modules with clean
patch application and reversal. The active NexusAuth package run passes 82
tests, including both new driver cases. No source barrier was relaxed for the
separate pending-auth test fixture; its ordinary test-module layout passes the
existing checks.

P15 approval SHA-256:
`04d085331e5379332b55610b759d6d64664bdf1c602fc36c1d5ca2ffa60b483a`.
Canonical patch SHA-256:
`eefc56004f4bb1b60c6f0ece7fda57b183c32dc90fbcc985fe9d1c59e4a11aca`.
Native source manifest SHA-256:
`5c0b74d24abc8c4903ee1938c7db7ccc982f3b4509f4fe31b683346c0b85a060`.

The subsequent native Simulator build passes (Bazel 129.750 seconds). Strict
codesign verification and the installed 891-file bundle identity also pass.
The bundle content SHA-256 is
`c4f9815acdc373bb9db248387cbfbabf40d360e615a7c41008bf5d24f6b8891b`.
The separate [P15 runtime report](PHASE15_VERIFICATION.md) records the navigation
checks, retained failed expectations, limited visual comparison and exact
data-preservation scope. A successful navigation run is not a full visual or
accessibility qualification.

Neither source approval nor this Simulator build proves secure OS persistence,
server interoperability or release readiness. The separate staged pending-auth
codec remains unexported; it is not an auth authority. A future Rust repository
driver and its durable recovery/adoption rules need their own implementation and
qualification before any composition-root switch.
