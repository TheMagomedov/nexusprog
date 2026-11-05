# P13 — live producer commands and composer generations

Status: integration in progress; native Simulator build and the ten-mode real
composer/Gallery recovery chain passed on 2026-11-05. Wider runtime qualification
remains incomplete. See [current evidence](PHASE13_VERIFICATION.md).
The full independence objective is unchanged. This phase does not authorize
retiring the native client, its codecs, execution machinery or assets.

On 2026-11-05 the recovered-draft Swift JSON boundary was corrected: an ordinary
chat must encode `threadID: null`, rather than omit that required nullable field.
The defect was reproduced through the actual Swift/C/Rust ABI before the fix.
The corrected production DTO now passes ordinary-chat and topic recovery,
including preservation of a different current draft. The prior failed Simulator
run remains failed; the fresh ten-mode scenario passes separately. This is
local serialization/recovery evidence, not a claim of successful network delivery.

## Owned state

NXC1 is a separate Rust SQLite repository for logical editor generations,
immutable ordered producer commands, prepared inputs, media leases, cancellation
and replacement intent. It uses the existing bridge entry point and adds no
external dependency or C export. NXJ1/NXH1/NXO1 retain their established roles.
There is no atomic transaction spanning all repositories and the native database.

- A draft witness binds account, peer/thread scope, editor identity, draft
  identity, generation, revision and full snapshot hash. Old saves cannot replace
  a newer generation or a recreated editor. Returning to the same text after
  editing is a different generation.
- Preparation preserves the original ordered input, its source references and
  owned copies of available local bytes before asynchronous conversion. An
  unresolved platform asset remains a prepared intent; it is not a successful
  send and does not consume a draft.
- Admission atomically freezes the final command, Rust-generated stable member
  identities, the exact consumed witness, its precise post-send snapshot and the
  pending projection intent. Sending A after typing B consumes A and preserves B.
  Sending media need not erase the text field.
- Typed members include destination peer/thread, reply/quote/story, entities,
  send options, media references and grouping. Versioned retained native payloads
  preserve remaining attribute/codecs losslessly as compatibility material.
  Their continued use is not a claim that the codecs have been rewritten.
- No-consumption auxiliary sends leave the canonical draft intact. Explicit
  later actions get new operation IDs; repeated text submission retains the
  original operation until its outcome is known.
- Cancellation and replacement are durable intents. An unknown earlier
  dispatch cannot become safe to retry merely because its source row was deleted
  or a native failed flag appeared. Replacement ancestry is included in this
  rule. Backend reconciliation remains unavailable in local preview.

## Native projections and UI

The native history projection stores an operation receipt in the same native
transaction as the projected rows. Recovery uses this receipt to avoid allocating
fresh local IDs or repeating insertion after an interrupted acknowledgement.
Only committed, acknowledged projection can satisfy the ordinary composer's
completion gate. The original history-transition boundary still controls when
the visible input clears; acknowledgement alone does not change animation timing.

Startup validates durable preparations and their owned bytes, then recovers
already-admitted commands. Unresolved platform assets do not hold account
readiness: account-owned recovery retains their fetches, bounds command attempts
and rereads the same durable operation on retry. A deferred attempt is never
treated as nonacceptance or a successful send. Logout disposes this work.

Opening a controller adopts an unchanged canonical editor without creating a
new draft. Restored consumed projections remain read-only until an actual edit
or deliberate action. An initial read racing an acknowledgement is reconciled
by a current-value observer that rereads Rust; only the exact untouched restored
editor may clear after both receipts agree. A new same-session send retains the
existing history transition gate. Prepared retries retain original archive and
consumption-projection bytes, including encoded video frames.

The UI adapter captures a complete versioned draft archive before asynchronous
work, including structural rich text, reply/forward metadata, media preview data
and the chosen author. It restores canonical draft state before exposing a new
editor. Raw native autosaves are conditional projections of the same current
unconsumed witness, rather than a second authority that can resurrect stale text.

Text, gallery/camera, files, contacts, polls, stickers/GIFs, voice/video recording
and inline-result entry points carry their captured context and presentation
options through preparation. Final qualification must exercise these real entry
points; merely calling the bridge with a synthetic command is insufficient.

Ephemeral bot and secret-chat execution still use distinct retained lifecycles. Their clear
callback is generation-fenced at the existing native history boundary; it does
not fabricate Rust send ownership or an atomic NXC command receipt. Replacing
those executors and their restart semantics is still required by the full goal.

The UI, source/resources and all non-promoted application areas remain present.
The native upload, wire request builders, special operation managers and
incoming updates are not made independent by this producer phase. No server is
enabled and no message is declared remotely delivered by a local receipt.

## Required qualification

1. Full existing Rust, FFI, bridge, authority and exact-source checks; native
   simulator build and signature validation.
2. Actual send and clear; duplicate submission; reply/forward/rich options;
   attachment preparation and resource lifetime; cancellation and explicit retry.
3. Type B while A is prepared/admitted, including A→B→A, controller recreation,
   thread navigation, and delayed native autosave.
4. Restart before admission, after admission, after native commit and before ACK;
   missing/corrupt/rolled-back command store; failed storage/projection; no
   repeated insertion or unqualified network restart.
5. Unchanged preexisting messages/media, preserved drafts and screen comparison
   on an isolated copied Simulator. User/original containers are not fixtures.

Passing a subset must be reported as a subset. Until these checks are complete,
P12 remains the last fully qualified native checkpoint.
