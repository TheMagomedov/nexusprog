# P12 verification: Rust initial dispatch admission

Parent checkpoint: `6be731031c329239e2e420a1b40bb7d6c4597a04`.
Scope: [P12 boundary](PHASE12_BOUNDARY.md). Implementation: 22 October 2026.
Final copied-Simulator qualification: 28 October 2026.

P12 transfers the initial execution decision for the eligible local-preview
pending queue to Rust. It retains native ingress, the sender executor, internal
continuations, media lifetime, request encoding and UI. This report does not claim
full sender migration, independently owned wire payloads or server delivery.

## Core and protocol qualification

- Rust core: 228 tests passed; one existing subprocess fixture remains ignored.
- C ABI/FFI: 13 tests passed. No new C exports, dependency or FFI source module.
- Both crates: formatting and all-target Clippy with warnings denied passed.
- Dedicated dispatch admission checks exact current receipt, candidate identity,
  all six t11/t4/t7 key/payload fields, account/source and generation/revision.
- A fresh request admits once. Exact replay, another operation ID, reopened unknown
  state, native source mutation/removal and generic ledger fail/retry controls
  cannot issue a second initial grant for the same native queue identity.
- Persisted dispatch records are checked against their snapshot membership,
  immutable payload digest, attempt token, generation and result provenance.
- Production Swift transport: 202 adversarial cases passed, 897 C responses
  released. Coverage includes strict unique JSON keys, exact request/response
  fields, malformed/forged grants, owner/candidate mismatch and denied replay.
- Actual Swift → Rust native-history fixture passed: wrong source bytes reject,
  exact bytes admit, another operation ID/restart/changed version deny execution.
- Actual authority tests passed: startup readiness, exact cache proof, changed
  message timestamp, malformed/replayed grants, and a saved grant revoked after
  publication failure and authority recovery.

The review found and fixed delayed handoff races: publication recovery previously
could return an already-invalid grant; retained message contexts could be reused
after removal; topic completion could append a message after an identity-mismatch
skip. Revocable authority lifetimes, context incarnations, captured continuation
grants and identity checks now fence those paths. These are tests of initial
execution and the reviewed adapter boundaries, not every retained network callback.

## Compatibility

P12 opens the existing P11 NXO1 schema without replacing stored messages. A real
frozen P11 reader was compiled and run against a stopped synthetic P12 database
containing a dispatch admission. It rejected the new operation with InvalidDatabase
before mutation; the database bytes remained identical. Automatic binary downgrade
is therefore unsupported after new dispatch records exist. The copied P11 data
and binary remain private recovery/baseline artifacts.

## Build, source and runtime qualification

The combined development check passed: 134 migration Python tests, 21 integration
helper tests, the Rust/FFI suites and lint checks. The full Swift bridge with
`--apple-targets` passed, including host and Apple archives, real native journal
fixtures, strict transports, history reads and initial-dispatch qualification.
Final exact source replay, working-tree comparison and source snapshot passed;
historical P0–P11 approvals and the pinned native gitlink are unchanged.

The final native Debug Simulator build passed (924 seconds); strict deep code-signature
verification passed. The earlier build was deliberately interrupted after review
found the stale-grant recovery race; that artifact was not installed for QA.

The copied account passed the actual UI scenarios:

- Ordinary Send created one durable admission and exactly one recorded initial
  executor start. Restart preserved the message and did not repeat that start.
  The offline native failure remained a local failure, never delivery proof.
- Delete removed only the synthetic message and stayed removed after restart.
- A DEBUG hold after durable admission, before native handoff, preserved a pending
  message. Restart, including a normal launch without the hold flag, produced no
  executor start for that admitted identity. Its outcome stayed unknown.
- With that pending message present, removing the acknowledged NXO1 file fenced
  startup without creating an empty replacement. Restoring the original file
  preserved history and recovered the authority; no duplicate start occurred.
- Actual Cancel Sending removed the held synthetic message and survived restart.
- The existing Unicode/multiline saved draft passed its real UI/read-authority
  verification without Send or Return.
- Final snapshots matched 953 raw rows in 48 native/Rust tables at history
  sequence 367. All 16 baseline t7 rows were byte-identical and all seven original
  local media files kept their hashes. The current pending queue was empty.
- NXO1 retained four candidates: the two original source-absent candidates and
  two new unknown attempts. Both durable admissions had distinct native queue
  identities, valid original payload/receipt/attempt provenance and no acceptance
  receipt. Logs recorded one initial start and one deliberate pre-handoff hold.

The first held-scenario attempt on 22 October timed out while launching the app,
before enqueue was exercised. The same scenario passed after booting the fixture
on 28 October. This is recorded as a failed launch attempt followed by successful
qualification, not erased or counted as a passing run.

Visual comparison passed at 1206×2622: the preserved P11 binary and P12 final
chat screenshots, both taken on 28 October, match pixel-for-pixel outside the
clock. All differences fit (156,79)–(289,117). The P11 executable hash was checked
against its preserved pre-P12 copy. This qualifies the selected unchanged group
screen, not every screen or animation.

Private logs, database snapshots, manifests and screenshots remain under ignored
`.local/phase12-20261022/`; no user data or Simulator containers enter the commit.

## Remaining work

The regular pending queue now has a Rust initial-admission boundary. Native
explicit resend still creates a new local identity; cancel still removes native
source data; composer clear and enqueue are separate. Topic/upload/reupload
continuations and subsequent request builders remain native and may reread native
transaction data. Secret, scheduled and ephemeral paths need separate migration.
No removed queue row is interpreted as verified delivery. An interrupted admitted
attempt stays unknown until a real reconciliation contract can settle it.

Large-account performance, retention/compaction, independent attachment leases,
complete codec coverage and backend transport remain unqualified. All 239 feature
statuses and evidence are unchanged; application independence and source retirement
remain false. Server configuration, DNS and TestFlight publication are outside P12.
