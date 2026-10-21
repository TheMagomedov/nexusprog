# P7: durable capture of live persisted native drafts

Parent: `2346bf1164fe62cfbe930d8074df3330e6c87578`, tree
`4083a62c4408ca1551287853332a7ba961112c33`.
This phase adds an ordered bridge from actual persisted native draft changes to
an independently authored Rust store. The native database remains authoritative
for the current composer, draft previews, history and sending. This is progress
beyond a one-time export; it is not an active-writer handoff or a complete rewrite.
The visible layout, controls, animations and sender are preserved.

## Scope and source protection

Pure and safe Rust code remains inside `nexus-core`; SQLite and filesystem effects
remain under `src/storage/`. The new FFI command module is exactly
`nexus-core-ffi/src/native_journal.rs`; the existing four-function C ABI and pinned
56-package dependency graph remain unchanged. `NXJ1` is a separate private store,
not a reinterpretation or replacement of the P5/P6 databases.

The native overlay permits exactly six reviewed paths:

- `submodules/Postbox/Sources/Postbox.swift`: collect affected draft keys and
  persist their committed changes inside the existing database transaction.
- `submodules/Postbox/Sources/NexusDraftJournal.swift`: baseline, durable journal,
  cursor and acknowledgement contract.
- `submodules/TelegramUI/Sources/NexusLiveDraftTransport.swift`: ordered C ABI
  transport to the independent Rust sink.
- `submodules/TelegramUI/Sources/NexusLiveDraftMirror.swift`: account-scoped
  draining and lifecycle coordination.
- `submodules/TelegramUI/Sources/SharedAccountContext.swift`: enable the bridge for
  the existing local preview account only.
- `submodules/TelegramUI/BUILD`: link the already approved Rust bridge module.

The parent overlay permits only the canonical native patch and its source-replay
workflow. `check_native_phase7.py` first replays and verifies the historical
P5-to-P6 delta, then the exact P6-to-P7 delta. Every modified native file has an
immutable parent hash and reviewed final bytes; neighbouring UI/resource edits,
mode changes, hidden index flags and unreviewed source changes fail validation.
The current native working tree must also match the canonical patch. Actual
source additions receive an independent whitespace check.

All P0–P6 approval records, catalogue IDs, dependency pins, native/nested gitlinks,
archive inventories and preserved source snapshots remain intact. Historical
P6 documents describe P6; this additive P7 record does not retroactively claim
that P6 switched runtime authority.

## Data contract and failure behavior

The initial baseline and cursor are taken inside one native transaction. Later
persistent draft writes enter the journal inside the same transaction as their
native data. This includes peer and topic state and the explicitly scoped
persistent composer preferences. Nil is an explicit tombstone, distinct from a
key that never existed. Native values remain exact bytes, including fields whose meaning is not yet
implemented independently. The kind, signed chat ID and optional signed topic ID
preserve the identity of each fixed-format native key.

Rust binds its database to the account, actor and stable journal source identity.
Batches are ordered, have before-state checks and durable retry identity, and
apply atomically. A repeated batch cannot create a second mutation; a gap,
identity mismatch, corruption or conflicting before-state must fail. The
immutable initial values remain available for qualification and recovery.

Native acknowledgement follows a verified durable Rust cursor. A process stop or
sink error leaves unacknowledged records available for replay. Neither native nor
Rust code may silently truncate unsynchronized data or turn an unknown write
outcome into success. A mirror failure must remain diagnosable without erasing
native drafts. This is controlled transaction-log replication, not two
independent autosave writers racing to own the composer.

This acknowledgement contract does not establish whole-application durability
against sudden hardware power loss. The authoritative native database retains
its existing SQLite WAL/NORMAL policy; P7 does not change it. Process termination
and replay checks are distinct from filesystem/device power-loss qualification.

The Rust protocol accepts at most 8 MiB per opaque value and 64 MiB per batch.
Native draining ordinarily sends at most 64 events and approximately 24 MiB per
batch. An individually oversized native event is retained and causes an explicit
sink failure rather than truncation. Unacknowledged source events are not pruned
to hide a stalled mirror; capacity recovery and controlled rebaselining remain
separate work. These bounds do not constrain or rewrite the native composer.

The bridge is limited to the existing local preview testing account. It does not
activate authenticated routes, network synchronization or sending. An explicitly
requested P6 read-only export must stay read-only; normal journal installation is
excluded from that route.

## What this phase does not prove

A persisted draft callback does not capture uncommitted IME text, in-flight audio
or video frames, or every live editor transition. Retaining opaque media state
is not an independent codec or media-ownership implementation. Rust restoration
into the active composer, draft-list indexing, send/clear atomicity with the
active outbox, crash-safe authority transfer, reverse export and rollback remain
separate gates before native writers can be removed.

Verification must exercise actual native edit/save/restart and clear/replay paths
on an isolated QA simulator, and inspect the new Rust database rather than infer
success from UI alone. Rich-state, thread, owner, replay/conflict and rollback
checks complement that test. Full application independence, backend qualification
and native-source retirement remain unfinished. See
[verification](PHASE7_VERIFICATION.md) and the [full ledger](FULL_MIGRATION_STATUS.md).
