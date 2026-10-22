# P9: committed history and unsent changes mirrored into Rust

Parent: `9b1b1ba3d57f2aff9d3bb0e65915c40317919246`, tree
`9cc576e08049a8c53a955294d15a4321e979072b`.

This increment captures actual committed local-preview history and unsent changes
into a durable native journal and replays them into a separate Rust **NXH1** store.
Native history reads, message indices and the existing sender remain authoritative.
P8 committed-draft reads and their durable acknowledgement gate remain active.
This is an intermediate live mirror, not history/outbox read or send cutover.
The visual contract is unchanged; server functions are not activated.

## Exact source scope

The seven approved native paths are:

- `submodules/Postbox/Sources/NexusHistoryJournal.swift` (new own source)
- `submodules/Postbox/Sources/SqliteValueBox.swift`
- `submodules/Postbox/Sources/Postbox.swift`
- `submodules/Postbox/Sources/NexusDraftJournal.swift`
- `submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift` (new own source)
- `submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift` (new own source)
- `submodules/TelegramUI/Sources/SharedAccountContext.swift`

The only additional parent integration exceptions are the canonical patch,
`.github/workflows/native-source-ci.yml`, and the single `/.local/` entry in root
`.gitignore` that keeps private QA output out of commits. The only new safe FFI module is
`src/native_history.rs`. The four C ABI entry points, existing manifest and
56-package dependency graph remain unchanged. All P0–P8 approval bytes, native
and nested pins, catalogues, layouts and user data are preserved.

`check_native_phase9.py` replays the immutable P5→P6→P7→P8 chain before checking
the exact P8→P9 delta, mode/hash states and optional initialized native checkout.
Own-source extraction accepts only the current final approved patch and source
states; an older approved origin cannot stand in for the tested implementation.
The scope grant alone does not approve in-progress source bytes or prove runtime
behavior. Final hashes and results belong in [PHASE9_VERIFICATION.md](PHASE9_VERIFICATION.md).

## Transaction contract and qualification gates

Capture belongs to the real native commit, after relevant tables have flushed and
before the native transaction commits. Every observed mutation must describe the
actual persisted effect, including no-op/conditional writes, deletion, ranges,
copy/rename and the logical full-text representation where relevant. Capture must
exclude its own journal writes, preserve exact unknown raw bytes, and never expose
a half transaction as a completed Rust state. A coherent baseline and ordered tail
must cover the declared table/resource scope; a partial table selection cannot be
described as complete history migration.

The declared scope has 48 logical tables: `t2,t3,t4,t6,t7,t8,t9,t10,t11,t12,t13,t14,
t15,t18,t20,t28,t29,t30,t31,t32,t33,t34,t39,t44,t45,t46,t47,t49,t52,t55,t56,t58,t59,
t62,t63,t64,t71,t72,t73,t75,t76,t77,t81,t82,t83,t84,t85` and logical `ft41` rows.
Contacts, general settings, stories and other unlisted domains are outside this
mirror. FTS derived token/index pages are not logical source rows. Exact raw
history/media references do not imply that every external media file has moved
to Rust. The overall app migration remains incomplete.

NXH1 is separate from the existing NXM1/NXJ1 files. Its ordered source identity,
epoch/cursor, manifest, chunk digests and exact draft-before/draft-after witnesses
bind one history/unsent commit to its accompanying draft journal position.
Duplicate replay must be idempotent; conflicting chunks, owners, scope, epochs,
cursor gaps or incomplete manifests must reject without changing visible state.
Partial chunks may be retained durably, but acknowledgement and native pruning
require verified atomic installation of the complete source transaction. Independent
successful NXJ1/NXH1 drains do not make real enqueue and draft clearing atomic.

Protocol limits are explicit: decoded key 1 MiB, decoded value 8 MiB, one wire
chunk 32 MiB, one transaction 4 GiB of canonical wire bytes and at most 65,536
chunks. Snapshot pages contain 1–512 rows, remain within 32 MiB and return explicit
continuation. Scope, account context and source epoch are immutable. Exceeding a
bound must fence the operation without silently truncating source data or issuing
an acknowledgement. These limits are not proof that every possible existing
account or large transaction can be mirrored without a further protocol upgrade.

Before a live mirror claim, qualify exact production native capture and transport,
Rust replay/reopen/conflicts, actual baseline parity, edit/delete/unsent changes,
lost acknowledgement/restart and original data preservation. Retain source events
until durable acknowledgement; a failure must not reset an acknowledged store or
invent a successful empty baseline. Host-only tests are separate from actual app
mutation and data proof. Private QA accounts, backups and exports stay outside Git.

## Subsequent cutover

History cutover still needs cursor-bound real table/view queries, anchors, groups,
threads/namespaces, holes/tags, edits/rekeys and all dependent indices. Sending
still needs one atomic Rust draft/history/outbox command, stable outgoing identity,
one sender owner and explicit unknown-delivery reconciliation. Native source and
codecs remain until those replacements and their rollback paths are qualified.
The 239 feature IDs remain; no prior P8 proof is promoted into P9 history/outbox
qualification automatically.

The inspected next implementation, query-order constraints, publication and sender
gates, and existing pre-initialization native-corruption limitation are recorded in
[PHASE10_READINESS.md](PHASE10_READINESS.md). That note is a plan, not qualification.
