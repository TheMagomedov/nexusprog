# Archived Dart source retirement

Status: retired from active source on 2026-10-21 after the local Feed, native
build and runtime preservation checks passed. All 979 inventoried files are
removed from the working tree and retained at the pushed archive tag; no other
source files or application data are deleted.

The project owner explicitly requested completing the Feed migration, then
removing all Dart and unused repository content and pushing the result. This is
a new, narrow retention decision under the exception process in the existing
legacy freeze policy. It supersedes that policy's default prohibition on deleting
the paths listed below; it does not assert that the historical post-launch G7
conditions have passed. The dated readiness report and its evidence are unchanged.

Owner/approval: the project owner, through the current explicit request.
Implementation/review: Codex migration task, with the source-boundary tests,
archive inventory and active-build reference audit retained here for review.

## Exact archive and scope

The pushed tag `nexus-pre-feed-rust-20261021` points to
`c6572f1e7c7c1b9d0b851f6a6236dfac2a83ce76`. It retains all removed source bytes,
file modes and root repository history. The earlier `nexus-pre-rust-20261020`
checkpoint remains unchanged. No nested `.git` directory exists in these paths.

- `nexus-chat-flutter/`: 973 tracked files, including its self-contained obsolete
  platform scaffolding, dependency files, assets and attribution files.
- Root `lib/`: five tracked Dart prototype files.
- Root `test/`: one tracked Dart prototype test.

The machine-readable [inventory](dart-retirement-inventory.json) records every
one of the 979 paths, its original Git blob, mode, SHA-256 and byte length. There
are 769 Dart files. No other frozen historical documentation, backend contracts,
active native resources, root licences or dependency notices are in this scope.

## Runtime, data and rollback

The active Swift package/Xcode graphs and native build automation do not import,
build or load these paths. Existing boundary mutation tests already support an
absent historical directory and continue rejecting any reintroduced runtime
dependency. Deletion therefore changes repository content, not stored app data
or runtime behaviour. Native compatibility/migration/purge adapters and their
tests remain: their references to old data formats do not require the old Dart
source to remain in the active checkout.

No user database, simulator container, credentials, media or exported personal
data is deleted or archived by this operation. The archive is existing tracked
source; generated/untracked files are excluded. If cleanup is reverted, restore
these exact paths from the archive tag. Restoring source must not be confused
with rolling a user database back after migration.

Before deletion, pass the current Feed domain/storage/FFI/Swift adapter checks,
including persistence/reopen and failed-import preservation. After deletion,
verify zero tracked `*.dart` files, the exact deletion inventory, native boundary
checks and the migration guard. The guard approves only each recorded old file
or its absence; it does not allow arbitrary changes under the retired prefixes.

Archival destination: the pushed Git tag above, with no scheduled expiry. This
source cleanup is not approval to publish the obsolete client or a statement
that every current client module is already independent.

## Completion evidence

Before removal, all 979 files matched the inventory modes, byte lengths and
SHA-256 values. The archive tag matched the approved parent commit. Production
Rust/Swift adapter checks, 16 storage preservation regressions, 1,471 Swift tests,
the universal simulator Release build and the active native build passed.
Existing QA data preserved all 27 posts, nine original comments and its draft;
the initial Rust document matched every original JSON field. A new comment
survived an app restart, and like/save actions persisted. Original source and
backup bytes remained unchanged. These checks do not qualify server features.

After removal, the migration boundary validates each exact deletion against the
archive; no wildcard deletion approval is used. The final native boundary and
source-guard results are recorded in [P4 verification](PHASE4_VERIFICATION.md).
