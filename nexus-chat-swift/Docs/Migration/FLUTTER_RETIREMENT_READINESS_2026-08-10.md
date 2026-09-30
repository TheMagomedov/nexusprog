# Flutter retirement readiness — immutable evidence snapshot

Status: **BLOCKED — RETAIN SOURCE AND ROLLBACK-READABLE DATA**  
Evidence date: 2026-08-10 (Europe/Moscow)  
Decision owner: unassigned; Gate G7 requires Product, iOS, Backend, Security,
QA, Release, Support/Export/Legal approval

This file records a point-in-time retirement decision. Do not rewrite this
snapshot when the repository changes; add a new dated snapshot and link it from
`PROJECT_MANIFEST.md`. Hashes identify content, not a release approval.

## 1. Decision

The native application is the only release boundary, and Flutter must not be
built, linked, bundled, signed, uploaded, or reintroduced as a dependency.
That does **not** authorize deleting `nexus-chat-flutter/`. It remains retained
source evidence and a rollback/migration oracle until Gate G7 is separately
approved. This slice changes native migration safety and the boundary sentinel;
it intentionally deletes none of the versioned legacy source, nested Git
metadata, or legacy-readable data.

A separate local hygiene cleanup removed only these ignored/regenerable paths:

- `nexus-chat-flutter/ios/Pods/`
- `nexus-chat-flutter/ios/.symlinks/`
- `nexus-chat-flutter/ios/Flutter/ephemeral/`
- `nexus-chat-flutter/ios/Flutter/Generated.xcconfig`
- `nexus-chat-flutter/ios/Flutter/Flutter.podspec`
- `nexus-chat-flutter/ios/Flutter/flutter_export_environment.sh`
- `nexus-chat-flutter/ios/Runner/GeneratedPluginRegistrant.h`
- `nexus-chat-flutter/ios/Runner/GeneratedPluginRegistrant.m`
- `nexus-chat-flutter/ios/Runner.xcodeproj/xcuserdata/`
- `nexus-chat-flutter/ios/Runner.xcworkspace/xcuserdata/`
- `nexus-chat-flutter/.flutter-plugins-dependencies`
- `nexus-chat-flutter/.DS_Store`
- `nexus-chat-flutter/flutter_01.log`
- `nexus-chat-flutter/flutter_02.log`
- `nexus-chat-flutter/flutter_03.log`
- `nexus-chat-flutter/flutter_04.log`
- `nexus-chat-flutter/ios/Runner/GoogleService-Info.plist`
- `nexus-chat-flutter/firebase_handoff/GoogleService-Info.plist`

This reduced the local directory footprint to about `19 MiB`, produced no
root-index diff below the legacy path, is not G7/source retirement, and is not
archival evidence.

## 2. Content-addressed repository evidence

Commands were run from the canonical root worktree. At this snapshot the root
index reported no changes below `nexus-chat-flutter/`.

| Evidence | Exact value |
| --- | --- |
| Root commit | `6030df3b8fbe2854a296af1ed6d3b4ee6c01ac20` |
| Root tree for `nexus-chat-flutter/` | `c3974d1fdc69715956070acf6d25ec8884db8621` |
| Root-tracked legacy files | `984` |
| Root-tracked legacy bytes | `13,547,030` |
| Nested legacy HEAD | `a983d772e35a0f8569bbe9eb04aefcf5756d0249` |
| Nested legacy HEAD tree | `70ab8776150fe19cfecd20b9deca9a5380e3ecb7` |
| Nested origin recorded locally | `https://github.com/grock6555-lgtm/nexus-chat-flutter.git` |
| Nested view relative to its older HEAD | `89` modified/deleted, `97` untracked |

The root commit/tree pair is the authority for the retained current source.
The nested HEAD describes an older independent history and must not be mistaken
for the current source snapshot. The nested `.git` directory is not a build
input, but removing or rewriting it requires an approved history-preservation
procedure; none is authorized here.

## 3. What is already native

- `Nexus.xcodeproj`, the shared `Nexus` scheme, and `Package.swift` contain the
  only supported release graph. The Release verifier already excludes Flutter,
  `Runner`, generated plugin registrants, and Flutter/App frameworks from both
  source references and the produced application.
- Bundle identifier, Keychain access group, associated domains, URL schemes,
  Firebase client identifiers, and the 15 shipping AppIcon PNGs have native
  counterparts. This is configuration continuity evidence, not install-over
  proof.
- `KeychainCredentialVault` recognizes the five deployed authentication keys:
  `accounts_v1`, `active_account_id_v1`, `access_token`, `refresh_token`, and
  `pending_auth_challenge_v1`. Migration is copy-only, marker-last, bounded by
  the retained Flutter three-account contract and the shared native 160-byte
  account-identifier policy. An oversized identifier fails before native writes
  and leaves its legacy row retryable. Deterministic tests cover zero/one/three
  accounts, owner, malformed, oversized, duplicate, stale, conflict, retry,
  marker, idempotence, and account isolation.
- Native account deletion has allowlisted legacy Keychain/UserDefaults/file
  cleanup tests. Cleanup coverage does not yet constitute signed-device
  upgrade/downgrade or rollback evidence.

## 4. Gate G7 blockers at this snapshot

`PHASE_GATES.md` makes G7 post-launch and requires every item below. Every item
is currently open, so physical deletion is prohibited.

| G7 requirement | Snapshot status / missing proof |
| --- | --- |
| GA stability and data-integrity observation criteria pass | **BLOCKED.** There is no approved GA cohort or completed observation window. |
| Rollback window closed by Product, iOS, Backend, Security, QA, Release | **BLOCKED.** No signed closure exists; `ROLLBACK_MATRIX.md` still requires legacy values to remain. |
| No cohort needs Flutter or legacy-readable data | **BLOCKED.** Cohort/kill-switch ownership and provider remain unknown under U-014; supported installed-version inventory is not approved. |
| Support/export/legal old-data requirements complete | **BLOCKED.** No owner approvals or retention disposition are recorded. |
| Credential/draft/file cleanup idempotent, tested, separately approved | **PARTIAL/BLOCKED.** Direct Keychain credential fixtures now exist, but full UserDefaults, drafts, outbox, database, media/file, interruption/resume, downgrade and signed-device rehearsal do not. |
| Repository history retained; secret removal uses approved procedure | **BLOCKED.** The root tree is content-addressed, but the divergent nested history has no approved archival destination or integrity/signature record. |

Additional deletion blockers remain outside the literal G7 list:

- G6 migration rehearsal is not complete for database, Keychain, files,
  settings and drafts with backup, interruption, resume, downgrade and rollback.
- Real-device install-over access to deployed Keychain services/access groups is
  not proven across every supported Flutter build.
- The legacy background upload identifier
  `com.nexus.message-transfers.upload`, CallKit/PushKit durable namespaces, and
  protected-media formats (`NXEPH001`/`NXKW`) have no approved continuity or
  retirement decision.
- Product scope for the Flutter web surface remains unknown under U-016.
- Full visual/interaction parity evidence remains incomplete; source and dated
  design evidence cannot yet be discarded as an implementation oracle.
- `Docs/final/RELEASE_BLOCKERS.md` still records signed-device
  upgrade/downgrade and rollback as `P0-DATA-01`.

## 5. Evidence required before a future removal change

1. Freeze the supported installed Flutter-version matrix and produce sanitized,
   content-addressed fixtures for every legacy Keychain/UserDefaults/database/
   file schema. Fixtures must contain no production credentials or user data.
2. Run signed physical-device install-over, interruption/resume, account switch,
   logout/deletion, token rotation, downgrade and rollback rehearsals for zero,
   one and three accounts; retain redacted results and OS/app/build identities.
3. Prove the migration marker and cleanup journals under injected Keychain/file/
   database faults, process death and low-storage conditions.
4. Resolve every durable namespace and format above, U-014 cohort authority,
   U-016 web ownership, support/export/legal retention, and the nested-history
   archive.
5. Complete GA monitoring and obtain explicit G7 sign-off from every named role.
6. Only then create a separate destructive change. Re-run the strict boundary
   verifier and Release artifact inspection from a clean checkout before and
   after removal, and retain both results.

## 6. Future removal boundary (not authorized by this snapshot)

After G7, a reviewed destructive change may remove the legacy executable/source
tree `nexus-chat-flutter/` and obsolete root Dart prototypes only if the approved
archive and migration fixtures make them unnecessary. That future change must
rewrite any archival documentation link that assumes an in-worktree source
path.

The following remain canonical evidence and are not implicitly removable:

- `backend-contract-20260718/normalized/` and approved dated contracts;
- native compatibility tests and sanitized migration fixtures needed for
  supported installed cohorts;
- `Docs/Discovery/`, `Docs/Migration/`, ADRs, security reports, provenance,
  checksum manifests and release evidence;
- Figma/design evidence selected by the design owner;
- approved archived Git history and its integrity/signature record.

Runtime/source retirement and evidence retention are separate decisions. A
future verifier may require the legacy path to be absent only after G7; the
current sentinel deliberately permits a retained ordinary directory while
forbidding any build or dependency edge to it.
