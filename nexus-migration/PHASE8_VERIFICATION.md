# P8 verification: committed draft reads from Rust

Base: `0608bcc40a53b832ed41e48017f3f7e04dee2f4e`.
Qualification date: 22 October 2026.
Status: source, host, Apple-target bridge and full native build checks passed.
Isolated runtime saved-draft, read-origin, two injected failure, missing-store
recovery and two-way P7 compatibility rollback checks passed. The final extra
verification, coherent export and normal launch also passed. This completes the
bounded P8 qualification below; it does not qualify every draft variant or the
remaining messenger migration. Host checks do not substitute for runtime proof.
P7's completed mirror tests remain historical; they do not prove P8 read
routing, publication ordering or fault recovery.

## Qualification matrix

| Layer | Required evidence | Current result |
| --- | --- | --- |
| Boundary | Immutable P0–P7 approvals, exact ten-path P8 delta, no dependency/gitlink/layout changes | PASS |
| Native replay | Historical P5→P6→P7 plus P7→P8 replay and actual checkout equality | PASS |
| Rust snapshot | Reopen/read state, owner/source/cursor, tombstones, exact bytes, corrupt and replaced store rejection | PASS: Rust/FFI suites; Swift transport checks below |
| FFI/Swift transport | Exact JSON/ABI snapshot decode and invalid response rejection against current archive | PASS: host production contracts and Apple targets |
| Native authority | Exact own source host tests for verified snapshot/cache, publication gate, cancellation and concurrent submission | PASS: 5 groups; native app checks below provide separate read-route evidence |
| Native app | Full app build with actual table changes and unchanged visual contract | PASS: final ten-path source snapshot; full-chat P7/P8 comparison retains layout |
| Runtime read origin | Actual getters read verified Rust data while native draft projections are temporarily suppressed, then restored before commit | PASS: 3 chat, 3 persistent, 3 key-list and 3 enumeration reads; no native fallback. Zero thread rows: thread UI is not qualified |
| Runtime lifecycle | Synthetic Unicode/newline draft edit/save/reopen/restart, clear and restore | PASS for ordinary chat draft. Reply/topic/media/IME scenarios remain unqualified |
| Failure recovery | Retained pending source rows, explicit recovery and eventual equality | PASS: before-apply, after-apply and missing acknowledged store. No live corruption or hardware power-loss test |
| Data parity | Stopped native/Rust snapshot equality and unchanged unrelated history/outbox/media | PASS: final cursor 49, six current rows / 1,673 bytes, zero tombstones; unrelated state unchanged |
| Compatibility rollback | P8-written draft readable by preserved P7, P7 clear caught up on P8 re-upgrade | PASS on the same QA device without erase or uninstall |

The approved authority is
`rust-committed-draft-reads-with-native-transactional-ingress`.
Native journal/projection and codecs remain, while the current committed saved
draft read route uses Rust after verified acknowledgement. This does not claim
that every unsaved editor state is persisted, that history/outbox is switched,
that the app is fully independent, or that the server is connected.

## Completed source and host checks

- All 133 Python tests passed: 90 migration tests, 21 legacy-feed tests and
  22 TestFlight-configuration tests. The migration suite includes 54 boundary
  regressions, eight exact-source extraction cases and three own-source/hash cases.
  The full ledger passed with all 239 original IDs and no independence or
  source-retirement claim.

- `check_native_phase8.py --working-tree`: exact ten-path P7→P8 overlay,
  historical P5→P6→P7 replay, native bytes/modes and whitespace passed.
- `check_boundary.py`: full downloaded metadata for all 56 pinned packages,
  996 reviewed parent integration paths, original source protection and P0–P7
  immutable approvals passed. No new dependency or FFI source module.
- Canonical patch apply/reverse and source snapshot passed: 432 patch paths,
  96 mirrored files in eight modules, preserved native and all 13 nested pins.
  Patch SHA-256: `005166cac4b8e23c2c232bc6d61cec5971413949a66766edb350ba0186b949e4`.
  P8 approval SHA-256: `90f4e7da5c650d32d4dca9d93b7438825d77ed404d56212cc2b510ced01f0ab1`.
- Five authority protocol groups compile exact own source prefixes under Swift 6,
  complete concurrency and warnings as errors: independently hashed fixed
  snapshot, 22 invalid snapshot cases, key/cache and codec-error propagation,
  withheld/cancelled/reentrant publication, deterministic concurrent submission.
  Minimal platform doubles do not qualify the native codecs or table routes.
- Seven actual journal protocol groups and four exact directory-helper groups
  passed. The directory tests use the current `basePath` helper; existing
  file/symlink/privacy/reopen checks remain active.
- The optional exact native preference-view harness passed under Swift 6 complete
  concurrency and warnings as errors. It verifies fixed/prefix replay against a
  newer snapshot, nil/new keys and unchanged legacy/unscoped behavior. Its runner
  verifies final P8 source mode/hash and compiles a temporary exact copy; no
  retained implementation is copied into the independent repository. This is
  method-level evidence, not a live external-process concurrency test.
- Independent review resulted in a publication gate held through deferred views
  and successful completion. One native `BEGIN IMMEDIATE` spans Rust validation,
  snapshot installation and deferred/external view refresh, closing the external
  commit gap. Scoped preference replay reads the current verified value rather
  than an old captured operation. External master-client metadata is resolved
  under that same lock before notifying observers. Actual caller mutation is
  not re-executed on a failed acknowledgement or publication retry.
- Read-only transactions reuse the immutable snapshot only when the exact source
  cursor and retained receipt still match. This avoids a full Rust record scan
  and status-directory fsync on every view lookup. Bootstrap and actual draft
  mutations retain durable validation. Runtime timing and failure behavior
  require the separate app qualification below.

## Completed Rust checks

The core suite passed 194 tests with one intentionally ignored subprocess fixture
(the parent tests invoke it explicitly); the FFI suite passed all 10 tests.
All-target Clippy with warnings denied passed for both crates. Snapshot tests
cover complete current/initial/tombstone rows, full-width identity, reopen,
exact sequence/event/fingerprint witnesses, invalid or omitted nullable witness
fields, unchanged state on rejection and corrupt unrelated records. The whole
snapshot cap rejects without returning a subset. NXJ1 schema and dependencies
are unchanged. Shared FFI test-session access is now serialized in the test suite;
the actual production eight-session cap remains unchanged.
Both crates passed `cargo fmt --check`; both doc-test invocations passed with
zero doctests. The complete Swift bridge run with `--apple-targets` passed,
including the current production transport, snapshot parity, exact-source
authority groups and the configured Apple targets.

## Native runtime evidence

All runtime work used a separate disposable QA simulator with a copied local
preview account. The original device was not edited. No Send or Return action
was used. Private database backups, exports, XCTest results, screenshots and
runtime receipts remain under the ignored `.local/phase8-20261021` directory;
that directory name records the start date, not the final qualification date.

The final native build passed with the exact patch and approval hashes above
(`native-build-final.log`). An earlier build exposed a UI recovery-controller
type mismatch; the corrected final snapshot was rebuilt successfully. The
full-chat P7/P8 screenshots were inspected side by side: geometry, controls and
message layout matched. The clock and overnight day label changed; this was a
manual visual comparison, not a claim of identical screenshot bytes.

The initial DEBUG read-origin probe called the actual table accessors with their
native compatibility draft projections temporarily suppressed in one serialized,
unpublished transaction. The projections were restored before commit. It counted
three chat reads, three persistent-state reads, three key-list reads and three
enumeration reads, with `noNativeFallback=1`. The fixture contained no topic rows,
so the thread count was zero and proves no thread UI behavior. The active source
ACK, source last sequence and installed Rust cursor were all 26. A stopped export
matched all six current raw rows, 1,673 bytes and zero tombstones, while unrelated
history, pending messages and media were unchanged.

The native editor then reopened the exact synthetic Unicode/newline marker.
Replacement, clearing and recovery use ordinary native editing and exact text
comparison after navigation and a normal process restart. These checks establish
the tested saved text behavior; they do not qualify unsaved editor frames or every
native rich-state codec.

| Scenario | Independent durable observation | Recovery result |
| --- | --- | --- |
| Failure before Rust apply | Native ACK 28, native last 29, pending `[29]`; Rust durable clock 28 | Exact replacement draft after restart; cursor 30, six raw rows / 1,700 bytes; unrelated history/pending/media unchanged |
| Failure after Rust apply, before native acknowledgement/publication | Native ACK 30, native last 31, pending `[31]`; Rust durable clock 31 | Exact empty draft after restart; cursor 32, six raw rows / 1,065 bytes, zero tombstones; unrelated history/pending/media unchanged |
| Acknowledged store absent at startup | Original file preserved separately; native ACK/last 32 versus new empty Rust clock 0; `startup_retrying` with `journal_cursor_mismatch` | Explicit unavailable-drafts alert, main editor held; stopped empty test store quarantined and exact preserved file restored; cursor 32 and all six raw rows / 1,065 bytes match again |

The first two rows were observed through independent read-only SQLite inspection
while the runtime receipt reported retrying and withheld completion. Evidence is
recorded in `replace-before_apply-failure-window.json` and
`clear-after_apply-failure-window.json`. SQLite observation proves the durable
pending/clock relationship, not that a callback was directly observed. Callback
withholding is supported separately by the exact-source gate tests, reviewed
native publication path and the runtime gate receipt.

The missing-store check preserved and restored the same database file bytes
(SHA-256 prefix `4f0cdb0d`). It did not silently rebuild an acknowledged store from
an empty database. A recovery screenshot confirmed the visible unavailable-drafts
message. After exact restoration, the public UI restore scenario passed with the
original marker still exact after restart. This is a controlled recovery test,
not a power-loss or corruption test.

Two-way compatibility rollback passed on the same QA device without erase or
uninstall. P8 saved the replacement marker and reopened it after restart; its
coherent export at cursor 40 matched six raw rows / 1,700 bytes. The preserved P7
application then read that exact P8 replacement and cleared it through the normal
editor. After restart P7 reported the native-authority v1 receipt caught up at
cursor 44. The final P8 application was reinstalled and restored the original
marker, which remained exact after restart. Its active source ACK/last/Rust
cursors were all 48; the stopped export matched six current raw rows / 1,673
bytes and zero tombstones. History, pending messages and media remained unchanged
throughout. This proves the tested draft compatibility path; it is not a general
reverse export or a rollback of every domain and rich-state variant.

The final extra UI verification passed with the exact original marker and fresh
read-origin probe. The coherent stopped native/Rust export matched at cursor 49:
six current raw rows, 1,673 bytes and zero tombstones;
`messagePendingAndMediaUnchanged=true`. The final NXJ1 file SHA-256 was
`d6e0512c26de4dffdff00ac222d2746f2bcd383eef17c841b550127c487626e5`.
A normal launch then reported active with all source/Rust cursors equal to 49.
The QA Simulator was left visible. Boundary, native P8 working-tree replay and
canonical source-snapshot guards all passed again after runtime qualification.

## Limits of this qualification

- Native transactional ingress, compatibility projections and codecs remain.
  Rust supplies verified committed saved-draft reads; this is not a sole Rust
  writer, independent editor, or live history/outbox migration.
- Runtime coverage is the synthetic ordinary-chat text fixture. Topic/reply,
  unsaved IME, recording/media drafts and every preference payload are not covered
  by that UI test. The host protocol does cover full-width topic identities and
  opaque current/initial/tombstone rows.
- The optional native preference-view harness qualifies methods against a newer
  snapshot. A competing external process writing during a live publication retry
  has not been exercised in the app.
- Existing bounds remain: 8 MiB opaque values, 64 MiB batches and a 64 MiB complete
  account snapshot. Oversized data is retained on the native side and fences
  promotion/publication; this does not prove uninterrupted operation for every
  large or rich-media draft. Paged snapshots remain future work.
- Missing-store and the two controlled injection points were tested. Live
  corruption, low-storage and hardware power loss were not. Failure receipts
  alone are not evidence of a durable commit or direct callback observation.

A failure receipt's `rustLastSequence` is the last installed/confirmed cursor.
With an injected failure after Rust apply, durable SQLite may already contain the
new sequence while the receipt still shows the prior installed cache. This is an
intentional withheld-completion window; verifying the disk snapshot and the final
post-retry cursor is necessary, and the receipt alone does not prove callback
ordering or a failed Rust commit.

## Reproduction

```sh
python3 -m unittest discover -s nexus-migration -p 'test_*.py'
python3 nexus-migration/check_boundary.py
python3 nexus-migration/check_native_phase8.py --working-tree
python3 telegram-integration/scripts/verify_source_snapshot.py
python3 nexus-migration/render_independence_status.py --check
python3 nexus-migration/native-draft-authority/run.py
# Optional native-checkout method test:
python3 nexus-migration/native-draft-authority/run.py --native-preferences
python3 nexus-migration/native-draft-journal/run.py
python3 nexus-migration/swift-bridge/run.py --apple-targets
```

Native build and isolated Simulator qualification are separate. User databases,
keys, media, private screenshots/exports and generated archives remain outside
Git. A successful host test is not a claim of native transaction durability or
UI parity. The previous P7 checkpoint remains the source recovery point. The
tested draft P8→P7→P8 compatibility path passed; rollback of other domains or
untested rich-state variants still requires an explicit verified recovery/export
path, not deletion or automatic database replacement.
