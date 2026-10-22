# P8: Rust reads of committed drafts, with native transactional ingress

Parent: `0608bcc40a53b832ed41e48017f3f7e04dee2f4e`, tree
`6c95198a6967425ccbc2abd5a0ba07d84df3afde`.
The saved draft read route is moved behind a verified Rust NXJ1 snapshot for the
existing local preview account. Native transactions still encode and durably
journal changes. A synchronous durable Rust acknowledgement gates exposure of
new committed values. This is coordinated committed storage/read authority with
native ingress; it is **not** an independent editor, sole Rust writer, history or
sender cutover. The visual contract is unchanged.

## Exact additive scope

The P8 native overlay permits exactly these ten paths:

- `submodules/Postbox/Sources/Postbox.swift`
- `submodules/Postbox/Sources/PeerChatInterfaceStateTable.swift`
- `submodules/Postbox/Sources/PeerChatThreadInterfaceStateTable.swift`
- `submodules/Postbox/Sources/PreferencesTable.swift`
- `submodules/Postbox/Sources/PreferencesView.swift`
- `submodules/Postbox/Sources/ViewTracker.swift`
- `submodules/Postbox/Sources/NexusDraftAuthority.swift` (new own source)
- `submodules/TelegramUI/Sources/NexusLiveDraftMirror.swift`
- `submodules/TelegramUI/Sources/NexusLiveDraftTransport.swift`
- `submodules/TelegramUI/Sources/SharedAccountContext.swift`

Only the canonical native patch and source-replay workflow are additional parent
integration exceptions. The four C ABI entry points, current FFI modules,
56-package dependency graph, native pin, nested gitlinks, catalogues, resources,
layout and all P0–P7 approval bytes are preserved. Historical replay verifies
P5→P6 and P6→P7 before the exact P7→P8 delta. No blanket directory permission is
introduced; exact mode/hash states cover every changed integration source.

`storage::native_journal::NativeJournalRepository` adds a verified current-state
snapshot over the existing NXJ1 format. `nexus-core-ffi/src/native_journal.rs`
exposes it through the existing request/response ABI. Native table getters route
peer, topic and scoped composer-preference reads through the authority adapter;
this must cover chat-list reads and table caches, not just public transaction
getters. The two view adapters refresh scoped preference/combined views when an external
commit arrives during a withheld publication. Noneligible behavior and native
history authority remain unchanged. Native raw codecs and the native
compatibility projection remain.

## Commit, bootstrap and failure gates

The serialized native transaction remains the ingress boundary. The journal and
native raw projection are committed together. Ordered events reach Rust, whose
cursor and receipts must match the exact committed journal. The Rust snapshot
must match owner, source, cursor and identities before it can become readable.
Snapshots are bounded to 64 MiB for the whole account, including initial values
and tombstones. Exceeding that cap fences the read operation without truncating
native rows; paged qualification remains future work. Only complete snapshots are installed; invalid/duplicate keys, malformed bytes,
wrong source/owner and a cursor gap cannot become an empty draft or a successful
read. Unacknowledged source events remain available for recovery.

The compatibility source transaction commits first. A second native
`BEGIN IMMEDIATE` then holds the source lock across ordered Rust apply,
acknowledgement, snapshot installation and deferred view refresh. It commits
before the active status receipt and successful completion. An external writer
cannot enter between snapshot validation and its view consumer. If a later
batch fails, only already verified acknowledgement prefixes can commit;
unacknowledged intents and the original caller result remain for retry. The
caller mutation is never re-executed merely to retry publication. Scoped
preference replay resolves current verified values instead of stale captured
operations, including confirmed tombstones and new prefix keys.

Bootstrap catches up and validates the saved rows before exposing the authority.
The completion/view-publication order must not report a successful new draft
save while Rust lacks its durable acknowledgement. During failure, preserve
pending native bytes and the last verified committed snapshot; do not silently
re-enable a writable native fallback, prune pending events, or invent a clear.
A missing database after acknowledgement cannot be accepted as a new empty
store. Recovery must replay retained source data and re-establish an exact cursor
before writes become visible again. Runtime results are recorded separately in
[PHASE8_VERIFICATION.md](PHASE8_VERIFICATION.md); these requirements are not
claims that every failure mode has already been qualified.

A DEBUG read-origin proof may temporarily suppress a native projection only
inside one serialized transaction, restore it in `defer` before commit, and call
the actual table getters. It must never delete persistent user state, commit the
suppressed projection, publish intermediate views or substitute a handwritten
copy of a production getter. Host tests compile the exact new own authority
source; the modified native table routes require the full app/runtime proof.

## Next implementation: history and outbox

P6's `MessagingRepository`/NXM1 remains isolated. Its existing atomic
draft→history→outbox transaction is the target contract, not evidence that the
current application already uses it. The next gate must bind actual native
callers and preserve all identity/index semantics. Existing FFI entry points are
`messaging_enqueue_from_draft`, `messaging_history`, `messaging_outbox_page` and
`messaging_outbox_execute`. Crucially, P6 enqueue consumes a structured DraftState
inside **NXM1**, whereas active P8 saved values live in the separate **NXJ1**
database as native-compatible bytes. Merely binding the existing enqueue command
does not atomically clear the actual active draft. A single Rust transaction
domain or an explicitly recoverable cross-store coordinator must be qualified
before claiming atomic real draft/history/outbox ownership:

1. Freeze/capture an account-consistent baseline and all intervening native
   mutations, with stable peer/namespace/message/topic identities and raw media
   references. Include edits, deletion, replies, reactions, read state, tags,
   search, chat-list and thread indices; a `getMessage` wrapper is insufficient.
2. Bind normal and resend flows in `EnqueueMessage.swift` to one Rust command
   identity for history insertion, pending status and draft clearing. Current
   UI draft-clear callbacks are separate from enqueue. Resend replacement must
   preserve the old→new identity mapping and cannot duplicate delivery.
3. Fence both `Account.swift`'s `unsentMessageIdsView()` sender subscription and
   the direct `_internal_sendEphemeralOutgoingMessage` path. Disabling only the
   pending-message watcher leaves a second sender path active.
4. Preserve unsent/failed/scheduled state and reconcile unknown sends with a
   future server idempotency/ack contract. Local queue ownership must not imply
   server delivery or authorize automatic re-send after an uncertain outcome.
5. Add actual UI, process-stop, corrupt/missing-store, low-storage, owner/thread,
   replay, rollback and original-data parity qualification before changing
   runtime authority. Prove Rust-origin reads and one sender, not matching copies.

The next smallest additive implementation should capture real committed history
and unsent effects at `Postbox.beforeCommit`, retaining
`currentOperationsByPeerId`/`currentUnsentOperations` before their reset and the
final flushed raw table state. Insert/remove/read-state/embedded-media/timestamp/
group-info operations, identity rekeys, related indices, unknown fields and
resource references must share one ordered source receipt. `addMessages`,
`updateMessage` and `deleteMessages` are live mutation entry points; the ordinary
enqueue route eventually calls `transaction.addMessages`. Start with durable
ordered replay into Rust and coherent read-only parity while native history and
the sender remain active. Classify that increment as a live mirror, not a cutover.
The existing NXM1 importer rejects another snapshot after populated state and has
no live edit/delete/rekey source cursor. Extending it requires an explicitly
reviewed versioned upgrade or copy, retaining the original NXM1/NXJ1 files and
source witnesses.
Use a common native transaction identity/source epoch and committed source cursor
as the barrier between the history/unsent receipt and its associated NXJ1 draft
cursor range. Two independently successful drains do not prove atomic enqueue.
Capture a complete baseline as an immutable chunked manifest at one cursor, then
replay its ordered tail. If one source transaction requires multiple chunks,
acknowledge/publish only after the complete manifest commits atomically in Rust;
do not extend the current whole-account 64 MiB in-memory snapshot pattern to
arbitrary message history.

Active history reads additionally require the real table access paths, including
message groups and direct range queries; redirecting `Transaction.getMessage`
alone does not change history views. Qualify by-ID, around-anchor, both directions,
thread/namespace/group/hole/tag queries. Active sending needs one atomic command
with an immutable composer snapshot, expected draft witness, stable operation and
outgoing unique IDs, plus the native projection mapping. Preserve those IDs through
local-to-server replacement. A transport acknowledgement is distinct from the
server result; imported inflight/unknown entries remain awaiting reconciliation.
P6's fixture had no pending messages, and NXM1 currently uses SQLite synchronous
FULL versus NXJ1 EXTRA. A real local queued/failed/restart corpus, deterministic
transport receipts and durability qualification are prerequisites to claiming
outbox parity, rather than extrapolating from the existing empty queue.

Unsaved editor/IME state, recording frames, independent codecs/rendering/media
ownership, full history/outbox cutover, reverse export and source retirement
remain unfinished. No native source, licence, resource or user data may be
removed because P8 exists. All 239 baseline feature IDs remain in the ledger.
