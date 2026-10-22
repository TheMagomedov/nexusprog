# P10: committed history and message-index reads from Rust

Parent: `39409bbc4d04c991e3d32dbc05bc663d2e53c873`, tree
`047761dceb58a7119df19d0def6d2b75e773496d`.

This increment promotes the committed raw rows of **t4 (message index) and t7
(message history)** to a cursor-pinned Rust read provider for eligible local-preview
accounts. The existing native decoders, history-window logic and UI consume a
complete verified snapshot of those Rust rows through a scoped ValueBox adapter.
Native transactions remain the durable mutation ingress; their in-progress writes
are represented by a transaction overlay. The current sender remains native.

This is a bounded history-read cutover. It does not move the remaining history
indices, outbox dispatch, codecs, media files or the entire application into Rust.
The visual contract is unchanged, and no server functions are activated. P8 draft
reads and P9 capture/replay continue under their existing contracts.

## Exact source scope

The seven approved native paths are:

- `submodules/Postbox/Sources/NexusHistoryAuthority.swift` (new own source)
- `submodules/Postbox/Sources/NexusHistoryJournal.swift`
- `submodules/Postbox/Sources/Postbox.swift`
- `submodules/Postbox/Sources/ViewTracker.swift`
- `submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift`
- `submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift`
- `submodules/TelegramUI/Sources/SharedAccountContext.swift`

Parent integration exceptions are the canonical source patch,
`.github/workflows/native-source-ci.yml` and the reviewed root `README.md` update. P10 extends the existing independent
`native_history` Rust modules and their tests; it adds no FFI source module,
external package, C ABI entry point or persistent NXH1 schema version. The
56-package dependency graph and all P0–P9 approval bytes, origins and historical
source pins remain immutable. The new approval describes only the P9→P10 delta.

Current exact mode/hash checks and canonical patch replay are required in addition
to the scope grant. Own-source test extraction accepts only the current approved
source bytes. A source approval or passing host fixture alone is not a production
runtime qualification. Final runtime receipts and verification results belong in a
separate verification report; this document records the implementation boundary.

## Read contract

Rust `read_begin` identifies the account/source epoch, exact committed NXH1 cursor,
exact linked draft cursor and sorted unique table/key-policy scope. It acquires a
SQLite transaction and returns a session-owned read token. `get`, `exists`, ordered
query and count operate on that same snapshot until `read_end` or session close.
Stale cursors/tokens, owner or scope mismatches, missing storage and corruption are
errors, never an absent message or an empty replacement history. Status remains
available while a read is pinned; mutation, reload, old snapshot paging and a
second begin are rejected until the read ends.

A temporary, derivable SQLite index stores decoded keys. t4/t7 use `blob-v1`:
lexicographic **raw-byte** ordering, including composite keys with signed fields.
Base64 text order must not substitute for this order. The generic Rust provider
also supports whole eight-byte signed big-endian `int64-be-v1` keys, but P10 does
not promote any native INTEGER-keyed table. Index caching is tied to table policies,
committed cursor and externally audited SQLite data version; committed local
changes update touched index rows atomically. No persistent legacy row is rewritten
to introduce this query index.

Queries return at most 512 rows and 32 MiB of encoded response data, with explicit
continuation and no skipped records. The decoded-key and value limits remain 1 MiB
and 8 MiB respectively. Rust supports explicit inclusive/exclusive lower and upper
bounds and both directions. The native adapter preserves the existing API's
exclusive range endpoints, direction, early callback stop and limit behavior;
native count uses its original exclusive lower/upper predicate without swapping
reversed bounds. Key-only scans and zero-length values remain distinguishable from
missing rows.

## Complete snapshot and transaction safety

The native APIs are nonthrowing. A lazy storage failure in the middle of an existing
native mutation cannot safely be converted to “missing,” nor can an already-run
caller closure be retried. Therefore the coordinator hydrates **all** committed
t4/t7 rows before entering a caller closure or publishing a new committed state.
It checks the exact cursor/draft witness, page ordering, canonical binary fields,
complete continuation and physical source parity before installing the immutable
cache. Point, range, scan and count reads then use that cache plus staged updates,
deletions and rekeys. They do not fall back to native rows when a key is absent or
when a Rust operation fails.

The complete cache is capped at **128 MiB of decoded key-plus-value bytes and
1,000,000 rows, combined across t4 and t7**. The limits exclude object, dictionary,
sort-index, JSON/base64 and temporary allocation overhead; they are not a process
memory ceiling. Exceeding either limit fails before promotion/publication, retaining
source data and withholding completion. It must never truncate history or silently
activate a native-only provider. Large accounts beyond this boundary need a later
bounded nonthrowing snapshot design or a throwing/rollback-safe read integration
before qualification. Hydration may still be expensive below the cap; runtime
measurements are required separately. In this implementation, a draft-only NXJ1
cursor change also advances the linked NXH1 cursor, which triggers complete t4/t7
hydration and native projection comparison even when those two tables did not
change. Therefore autosave can perform work proportional to all history bytes on
the Postbox queue. The cap is not a latency guarantee, and this cutover is limited
to eligible preview accounts; small-fixture startup/autosave measurements cannot
qualify large-account scrolling or typing performance. Future reuse across such
commits needs a verified scoped-content witness proving that t4/t7 bytes are
unchanged across the exact cursor chain, rather than substituting a newer cursor
on an old cache without evidence.

The existing native source lock fences cursor validation, ingress capture,
transaction-local read-your-writes and the durability/publication sequence.
Following native commit, the shared draft/history gate drains complete NXJ1/NXH1
transactions, verifies durable acknowledgements, installs the new t4/t7 snapshot
and invalidates dependent caches before view/subscriber success. Failures retain
the original caller result and durable source events while retrying synchronization;
they do not rerun the caller's mutation closure. When an external transaction commits during a retry, the original captured delta
is replayed once, current history/message/chat-list/unsent views are refreshed under
the same source lock, and lazy per-pipe notifications are coalesced until that
refresh finishes. This prevents an older captured insert from being published
before a later external edit or deletion. The batch retains first-seen pipe order
and clears itself before callbacks; the existing transaction gate still owns
reentrant mutation sequencing. Legacy accounts and transactions without that
external-version change retain their existing per-view publication sequence without
this coalescing step. An unchanged verified
cursor may reuse its complete immutable cache; this is not a fresh disk read on
every accessor.

Native source rows remain recovery projections and parity evidence. They are not
removed in this phase. The DEBUG-only projection-suppression probe belongs in an
isolated QA account and must restore the physical rows before commit; production
reads do not perform this probe. A temporary successful probe is evidence for the
specific queried paths, not for untested feature or failure coverage.

## Preserved responsibilities and remaining work

P9 still captures its 48-table logical history/unsent scope. Only t4/t7 committed
reads are promoted here; tag/thread/group/search and other dependent tables remain
native and are fenced to the same native transaction version. Existing decoding,
rendering, attributes, attachments, media references and external media files retain
their previous owners. Existing NXM1 and NXJ1 databases are not merged or silently
replaced. NXH1 remains schema version 1, with the P9 chunk, receipt and acknowledgement
contracts unchanged.

In particular, t11 unsent membership and the pending-message manager still feed the
existing sender. A linked NXJ1/NXH1 cursor does not make composer clearing and enqueue
one atomic Rust command, and an NXH1 acknowledgement is not permission to dispatch.
The next sending transition requires durable operation IDs, one atomic live
consume-draft/history/outbox transaction, retained projection intent, single sender
ownership, idempotent delivery/reconciliation and recovery before changing dispatch.

Qualification must distinguish independent Rust tests, exact native-source harnesses,
actual production Swift/C ABI/Rust parity and actual app runtime proof. Actual message
lookup, windows, groups, threads/namespaces, equal timestamps, timestamp/server-ID
rekeys, edits/deletions, tags/holes, previews, restart, publication faults, external
commits and projection restoration need evidence appropriate to each claim. Synthetic
raw-key fixtures preserve unknown bytes and establish ordering/paging behavior; they
do not independently implement or qualify the retained native message codec.

P10 authorizes no source retirement, no deletion of recovery projections, no new
network behavior and no claim of complete application independence. All 239 tracked
feature IDs remain. Existing pre-initialization native-corruption handling described
in [PHASE10_READINESS.md](PHASE10_READINESS.md) is outside this read-provider change.
