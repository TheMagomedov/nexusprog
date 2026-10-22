# P11: committed queue reads and durable outbox commands

Parent checkpoint: `7859da4ca08b72a46af5907a623e0928d3b955f3`.
Date: 22 October 2026. Current results: [verification](PHASE11_VERIFICATION.md).

P11 connects the real local-preview unsent queue to Rust. It extends P10's
complete committed read snapshot from t4/t7 to t4/t7/t11, and records immutable
queue candidates in a separate NXO1 SQLite repository before publication.
The original UI, composer, native codecs, media ownership and sender remain.
This is a queue storage/read transition and preparation for independent sending;
it does not yet transfer dispatch or consume the live composer atomically.

## Scope and authority

| Layer | P11 owner and limit |
| --- | --- |
| Saved drafts | Existing P8 Rust NXJ1 committed-read authority; native ingress/codecs retained |
| History index and message bytes | Existing P10 Rust NXH1 t4/t7 snapshot; native decoding/window logic retained |
| Committed unsent membership | NXO1 page results, verified against the same NXH1 t11 snapshot and physical projection before installing the read cache |
| Candidate payload | NXO1 immutable t11 identity plus associated t4/t7 bytes, tied to source/epoch and exact history/draft cursors |
| Native source changes | Existing transactional ingress and journal; changed payload creates retained versions rather than rewriting an older command |
| Publication | Existing Postbox synchronous gate; failed durable preparation/commit/receipt keeps completion withheld without rerunning the original mutation |
| Outbound transport | Existing native sender; NXO1 never authorizes network sending |
| Media | Existing native ownership and codecs; references/raw bytes are recovery material, not a claim that every resource has an independent codec or durable lease |
| Live editor clear plus enqueue | Still separate native operations; no cross-database atomicity or full producer cutover is claimed |

Eligibility is unchanged: the dedicated testing account `90000001`, non-supplementary,
inside local preview or DEBUG Simulator. The read-only export flow remains separate.
Ordinary production accounts and server configuration are not activated by P11.

## Durable preparation and recovery

The coordinator drains the existing history journal, validates the exact history
and draft cursors, and hydrates the bounded t4/t7/t11 snapshot. Rust derives queue
candidates from that same snapshot. NXO1 preparation records an immutable command
set and its receipt; commit establishes the queue projection. The native journal
stores a separate acknowledgement before the existing publication transaction
finishes. This is an explicit receipt barrier between stores, not one SQLite
transaction spanning NXJ1, NXH1, NXO1 and Postbox.

A crash can leave preparation, commit or native acknowledgement incomplete.
Recovery reuses the recorded receipt and immutable payload. It must not invent a
new user send, erase older attempts, or re-execute the caller's mutation closure.
An acknowledged NXO1 file that disappears is an error; opening cannot replace it
with an empty queue. Restoring the original store allows cursor reconciliation.
An empty initial queue also receives a durable acknowledgement, so later loss is
detectable even if there were no pending messages at bootstrap.

Queue removal is not evidence of remote acceptance: native failure, cancellation,
deletion and acknowledgement can all remove a source row. The candidate history
retains the distinction from verified acceptance. Generation/revision-fenced
claims reject stale callbacks, retries and controls. Interrupted work remains
unknown until reconciled. Tests qualify local control transitions; `accepted` remains a reserved state
with no production transition or public acceptance API. A JSON caller cannot
fabricate a verified delivery receipt. Claim/retry/cancel currently record ledger
intent only: they do not invoke or cancel the retained native sender.

## Bounds and failure behavior

The complete read cache retains the existing aggregate limit of 128 MiB decoded
keys/values and 1,000,000 rows, now across t4/t7/t11. This is not an RSS limit.
NXO1 additionally caps a snapshot at 65,536 candidates / 128 MiB serialized
source candidates, and an individual serialized payload at 24 MiB. These limits
hold publication rather than dropping queue entries. JSON/base64 buffers, candidate
payloads and indexes have additional costs. Draft-only
cursor advances can still trigger complete hydration/parity scans; large-account
latency, scrolling and memory need separate qualification. NXO1 retains each
observed history-cursor snapshot and its membership, including unchanged or empty
queues. Retention/compaction and long-running account growth remain unqualified;
this phase does not silently prune recovery evidence.

No truncation or silent native-read fallback is permitted after promotion. An
invalid receipt, missing source row, malformed payload, conflicting cursor or
unavailable store holds publication and preserves source data for recovery.
Source bytes retain the original format; the new journal is not proof of
independent codecs, renderer, scheduling, secret-chat operations or transport.

## Test-only dispatch hold

The DEBUG Simulator environment flag `NEXUS_OUTBOX_QA_HOLD_NATIVE_DISPATCH=1`
pauses the native pending-message subscription only for the eligible copied test
account. It allows the real composer to create a nonempty pending queue for
physical-projection suppression and restart checks. It is not a production
sender switch, and no real delivery is inferred from this fixture.

`NEXUS_OUTBOX_AUTHORITY_FAIL_ONCE=before_commit|after_commit` exercises the two
NXO1 receipt gaps. `NEXUS_HISTORY_AUTHORITY_PROBE=1` checks that t4/t7/t11 reads
continue through the installed cache while physical projection rows are
transiently suppressed and restored inside the DEBUG verification transaction.
Private databases, message bodies, media and screenshots stay under ignored
`.local/` directories.

## Source protection and remaining transition

[phase11-approval.json](phase11-approval.json) fixes the exact P10→P11 native delta,
parent integration/documentation changes and FFI module set. P0–P10 approvals,
Cargo dependency graph, gitlinks, resources, visual baseline and all 239 feature
rows retain their previous status. The source checker replays historical slices
before validating the final P11 patch and native checkout. Old source retirement
and full application independence remain false.

The next sender transition must capture a durable typed command before native
producer mutation, preserve all attachment leases and rich attributes, bind
composer consumption to the same operation, and route every resend/cancel/upload/
scheduled/secret/ephemeral path through a single owner. Only a verified backend
acceptance/status contract may settle unknown outcomes. That work must precede
removal of the existing sender or any claim of complete message-send migration.
