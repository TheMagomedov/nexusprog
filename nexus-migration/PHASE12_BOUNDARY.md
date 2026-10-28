# P12: Rust admission before the retained message executor

Parent checkpoint: `6be731031c329239e2e420a1b40bb7d6c4597a04`.
Date: 22 October 2026. Results: [verification](PHASE12_VERIFICATION.md).

P12 moves the decision to start an initial queued-message execution into Rust.
The existing sender becomes the retained executor behind that admission. This
extends P11's durable queue reads; it does not replace the native message producer,
media uploader, wire protocol, editor or every internal sender continuation.
The account remains the isolated local-preview account. No server is connected.

## Ownership and preserved behavior

| Responsibility | Owner and boundary |
| --- | --- |
| Committed drafts/history/queue reads | Existing NXJ1/NXH1/NXO1 Rust paths and publication barrier |
| Durable initial dispatch admission | Rust, tied to current account/source, acknowledged queue receipt, candidate, exact native payload and generation/revision |
| Initial message handed to executor | The same decoded message validated on the owning Postbox queue; not an ID followed by a later mutable reread |
| Queue membership, pending status and removal | Retained native view/presentation; withholding admission is not deletion or cancellation |
| Sender's live continuation | Retained executor for the original in-process execution; topic binding, upload, retry details and wire requests are not independent Rust implementations |
| Source payload evolution | Immutable NXO versions remain intact; ambiguous changes/removal never imply server acceptance |
| Media bytes and lifetime | Retained native owner; no independent resource lease or cleanup claim |
| Enqueue, resend and live composer consumption | Native ingress remains; no atomic Rust editor-to-message transaction is claimed |
| UI and resources | Existing code and assets retained |

The eligible account is fenced from construction, before the later history
adapter is installed. A missing adapter or unready store must not silently start
the old initial-dispatch path. Accounts outside the established eligibility keep
their existing path. The normal pending membership remains observable separately
from permission to start an executor.

## One durable admission, one initial handoff

A dedicated dispatch operation is distinct from P11's bookkeeping controls. It
validates the acknowledged snapshot and exact t11/t4/t7 identity and payload before
persisting the attempt. Only a fresh successful admission authorizes the initial
handoff. Replaying a request returns its recorded attempt without permission to
start it again. Reopening the repository fences interrupted work as unknown.

This is deliberately not an exactly-once network-delivery claim. A crash after
persistence but before the native executor receives the message can leave the
attempt awaiting reconciliation. The queue and original message remain available;
the client cannot infer whether a remote system accepted a request. Backend
idempotency and status queries are still required before automatic recovery of
unknown network outcomes can be enabled.

Every grant also has a revocable in-process authority lifetime. Closing or
recovering the authority invalidates issued grants before delayed publication
can hand them to the executor. Removal revokes the message-context incarnation;
reusing an object with status subscribers cannot revive an older handoff.

A current live executor may perform its retained internal continuations. These
do not become fresh initial dispatch grants, and later mutable source versions
must not authorize another initial executor while the original outcome is
unresolved. Sender mutations remain native operations and are not falsely
classified as independently encoded Rust commands. The retained request builders
still read native transaction data later; P12 does not claim that the complete
wire request is immutable or Rust-owned. P11's immutable payload,
source-absence and quarantine rules remain in force.

## Failure and verification boundary

All admission calls run through the existing authority on the owning Postbox
queue. A stale generation/revision, changed payload, absent candidate, pending
projection, bad acknowledgement, invalid response or unavailable repository must
withhold initial execution. UI data is preserved. Neither an empty queue nor a
removed native source row proves delivery, cancellation acceptance or read state.
No public client-controlled JSON field can manufacture verified acceptance.

Qualification uses a copied local account and a separate Simulator. It covers
actual composer enqueue and deletion, restart, durable-admission interruption,
original draft/history/media preservation and the selected chat's visual parity.
Host checks cover protocol and state-machine failure cases. The verification
report lists actual completed checks and limitations; this boundary alone is not
qualification of every media kind, account, screen or server scenario.

## Storage compatibility and scale

P12 reads existing P11 NXO1 stores without deleting or reimporting the queue. The
SQLite table schema is unchanged, but a recorded `dispatchAdmit` operation is a
new request variant. The old P11 binary cannot decode that operation and must fail
closed before modifying the store. Installing an old binary over P12 data is not
a supported automatic downgrade; the preserved stopped P11 snapshot is the
baseline recovery artifact. Never replace a newer user store with that snapshot
without an explicit reconciliation/export of subsequent changes.

P11's snapshot/cache size limits and lack of retention compaction remain. The
cross-version duplicate-admission check scans durable operations; long-running
account size, memory and latency remain unqualified. No recovery evidence is
silently pruned to make the queue smaller.

## Remaining independent-client work

The live producer still needs a typed durable command before native mutation,
atomic binding to the exact editor generation, attachment leases, explicit
resend/cancel commands and a safe projection receipt. Explicit native resend creates a new local message identity; the previous
candidate stays retained. Automatic replay of an old identity is forbidden. Native
internal retries, scheduled, secret and ephemeral send paths require their own
ownership transition.
Independent codecs, media transport, incoming synchronization and verified server
acknowledgements remain separate work. The original client cannot be retired yet.
P0–P11 approvals and all 239 feature rows retain their historical evidence; P12
does not promote unrelated features or authorize source deletion.
