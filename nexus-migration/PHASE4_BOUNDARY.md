# Phase four: local Feed integration boundary

The phase-zero source checkpoint and phase-two/three approval records remain
immutable. Phase four adds an explicit, content-addressed exception record for
the local Feed adapter and the separately authorized Dart archive cleanup.
Approval is not a directory-wide exemption for existing app source.

`phase4-approval.json` records every reviewed existing/new/deleted integration
file by exact mode and SHA-256. The `origin` must match the immutable checkpoint
(or be absent for a new file). Both the reviewed baseline and final states are
retained so the guard can check a working change, its staged state and the final
commit. Unapproved committed or staged bytes cannot be concealed by restoring
the working file. Assumed-unchanged/skip-worktree entries and unexpected modes or
symlinks still fail. Views, styling and unrelated application files keep the old
default protection. Canonical native patch replay remains a separate check.

## Rust and dependencies

The core still forbids its own unsafe code, source inclusion from the old client,
custom build scripts, networking and environment expansion. Local filesystem,
locking and database operations remain confined to the storage modules. The
new document engine belongs to the pure Feed domain; callers explicitly supply
time, identities, document values and media descriptors.

The safe FFI command module `src/document.rs` is explicitly permitted. It cannot
perform direct filesystem/ambient effects or unsafe operations. Raw pointer/C ABI
operations remain in `src/lib.rs`. The wrapper depends only on the new core and
the already reviewed JSON dependencies; its panic-containment unwind profile
remains required.

`phase4-dependencies.json` extends the immutable 45-package P2 graph to 56 locked
registry packages. The three added direct dependencies have exact versions:
unicode-segmentation 1.13.3 for grapheme parity, unicode-normalization 0.1.26
for canonical comparison keys, and sha2 0.10.9 for local integrity.
Every prior registry record is identical. Both workspaces use the same external
graph. Archive checksums, normalized manifest hashes and all build/proc-macro
entry points are checked before compilation; downloaded metadata is verified
offline after fetch. Licence copies and the new build-script explanation are in
`../nexus-core/THIRD_PARTY.md`.

## Verification and limits

The guard regression tests use synthetic temporary Git repositories. They cover
approved edits/additions/removals and rejection of hidden index/commit changes,
mode changes, symlinks, neighbouring unapproved files and extra FFI effects.
Domain/storage/FFI tests must cover preserved document fields, stale/failed
mutations, import/reopen and data integrity. Swift adapter tests exercise the
same local Rust path now selected by the application composition. Native build
and visual qualification are tracked separately in PHASE4_VERIFICATION.md.

The unrelated media projection race test now waits for observable cleanup rather
than sleeping 130 ms after a 100 ms transport delay. It retains all original
winner, idle phase, poster URL and durable expected-projection CAS assertions.
An identical pre-fix commit passed on rerun; this fixes a scheduler-dependent
test wait, without changing the native media implementation.

The [Dart retirement exception](DART_RETIREMENT_2026-10-21.md) is a distinct source
cleanup after Feed verification. Its archive tag and exact per-file inventory
preserve rollback evidence. It does not delete current app data or native
compatibility adapters, and does not rewrite the historical G7 readiness report.

Passing the source boundary is not by itself visual parity, personal-data
migration evidence, a backend integration test, device qualification, independent
licensing certification or release approval. The current app retains other
legacy implementation modules outside the new Rust core.
