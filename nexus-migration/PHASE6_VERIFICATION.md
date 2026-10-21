# P6 verification: export/import qualification

Status: the scoped P6 checks passed: independent storage, native build, normal
startup, original persisted-data import and a separate controlled native text
draft import/reopen. Current native writers and UI remain authoritative;
independent full-app completion is **not** claimed.
Reference: `29e7d76e574dbffcdb1a3551d4aeee527cd1610b`.

| Gate | Current evidence |
| --- | --- |
| Exact P6 boundary regressions | PASS: 53 migration Python tests. Exact overlay rejects neighbours, source/mode changes, hidden native index flags and newly added native whitespace even with reviewed hashes. |
| P0–P5 immutable approvals and dependency graph | PASS: all seven historical approval/inventory records byte-equal to the P5 checkpoint; full offline metadata guard preserves the 56-package graph. |
| Native canonical replay and exact four-path delta | PASS: 423 patch paths, 96 shared files, apply/reverse, exact four-path delta, actual native working tree and actual Swift source whitespace. Canonical patch SHA-256 `211f1be4c0c7c75bc2d63687234d91a988dd81b6387b3a3756062b91d245b1a0`; recheck after any compiler fixes. |
| Native app build | PASS: full Debug simulator compile/link (558 actions, 1004.577 seconds), then final Rust incremental relink (8 actions, 8.870 seconds). Native source/patch bytes unchanged. |
| Normal startup and visible UI smoke | PASS without the export environment: native chat list and existing tab bar rendered, process remained alive. No navigation/data entry was performed. No UI/layout source changes; this smoke is not a full old/new screen parity matrix. |
| Isolated QA input preservation | PASS: before launch, fresh verified app/group containers received exact copies of 25 app files and 45 group files; original sources remained unchanged. Registration metadata excluded. Normal installation changed the QA app-container GUID and system SplashBoard content; the 45-file message-group contents and aggregate hash stayed exact after install. A simulator clone alone was rejected as insufficient isolation. |
| Coherent real native persisted data export | PASS on the isolated existing local account: 15 messages, 3 persisted draft states, 0 pending sends, 61 raw table rows, 8 resource records and 8 media payload files (183,037 bytes); 0 reported issues, native projection-encoder preflight passed. Live editor capture and exhaustive resource-codec coverage remain false. |
| Original QA dataset: independent import and raw retention | PASS through actual Swift → C → Rust: all JSON fields/numbers, 15 messages, 3 saved draft states, 5 history scopes, reopen and unchanged source files. All 87 source records are byte-identical; all 13 manifest files SHA-verified, including 8 media files/183,037 bytes. SQLite `quick_check` = `ok`. |
| Resource completeness | Seven resource records were `available`, one `partial`; all original bytes/statuses retained. Preserving a partial payload does not make it complete or prove every media codec. |
| Controlled nonempty native draft | Native UI test PASS: 1 test, 0 failures, 28.301 seconds. An explicit Unicode/newline QA marker (43 UTF-16 units) was pasted, persisted by navigating back and matched exactly after app restart; neither Send nor Return was pressed. Second export contains exactly one marked draft state and still 15 messages/3 draft states/0 pending/61 raw rows/8 resources, with 0 issues. Separate Swift → C → Rust import/reopen/all-fields audit PASS: exact marker in one draft slot and its receipt, all 87 raw records byte-identical and all 13 retained file hashes verified. Message/pending/resource/media stream hashes are unchanged from the original export. This is a controlled test seed, not a pre-existing user draft. |
| Pure rich history/outbox domain | PASS: 16 domain tests; exact identities, bounded windows, unknown payloads and explicit outbox reconciliation. Native rendering and actual sending remain unqualified. |
| Independent atomic draft/history/outbox, failures/reopen | PASS: 13 NXM1 storage tests, including raw origin/media retention, failed-import/queue rollback, indexed pagination, owner/future-format rejection, uncertainty fencing and reopen. Full core suite: 175 passed, 1 historical ignored subprocess helper; all-target Clippy with warnings denied passed. |
| FFI/Swift/Apple target qualification | PASS on final Rust source (including reload fencing and origin directory fsync fixes): 8 FFI tests, Clippy with warnings denied; actual host ABI 8 groups + Feed 13 + P5 draft 3 + P6 store 3; strict Swift 6 device/simulator arm64 crosslinks. The original native dataset also passed the separate import/reopen/raw-byte audit above. |
| Reproducible native UI harness | [Parameterized XCTest harness](native-messaging-ui/README.md) verify PASS after export: 1 test, 0 failures/skips, 9.175 seconds, exact approved device. It validates host/runtime QA identity and both private containers; seed mode refuses nonempty text and is restricted to a baseline-preserved disposable QA copy. Empty text alone does not prove an empty rich state. |
| Native writer cutover or server activation | Not part of P6; remains disabled. |
| Full messaging or independent app completion | Not demonstrated by this phase. |

Actual pending-send count was zero. The synthetic queue/restart/reconciliation
scenarios exercise the independent outbox, but do not prove migration of a real
in-flight send. All three saved draft states had empty projected text, no detected native raw
media wrapper and no observed recording state; other fields are not declared
empty. Each projection is labelled `native_decoded_unverified`.
Real nonempty/rich/media-draft restoration from that original dataset is therefore
**unverified**. The separate UI-seeded dataset qualifies one persisted Unicode/
newline text draft through native save/restart and independent import, without
qualifying rich media, recording, unsaved live editor state or every draft format.
The synthetic native wrapper preflight is separate evidence. No send, retry or
backend was activated.

Source provenance: the independent message domain/storage/FFI is authored from
explicit behavioral contracts. Native snapshot/export code is a temporary
compatibility adapter that necessarily uses inherited native APIs; it does not
make those APIs independently owned. Native raw objects/media keep their original
provenance, and retaining them in an export does not relicense them. P6 changes no
dependency/license notices and removes no native implementation or resources.

Private export packages and runtime records belong under ignored local evidence
directories. Commit synthetic tests and aggregate results only, with no real
account database, credentials, keys or private media.

Remaining production gates: capture unsaved live editor state, independently decode
and render retained raw fields/resources, prove a controlled single-writer native
read/write handoff with rollback, then qualify the separate messaging transport
and server acknowledgements. Persisting or retaining source bytes alone is not
proof that every native feature is independently implemented.

Reproducible checks from the repository root:

```sh
python3 -m unittest discover -s nexus-migration -p 'test_*.py'
python3 nexus-migration/check_boundary.py
python3 telegram-integration/scripts/verify_source_snapshot.py
python3 nexus-migration/check_native_phase6.py --working-tree
python3 nexus-migration/render_independence_status.py --check
python3 nexus-migration/swift-bridge/run.py --apple-targets
```

The [P6 boundary](PHASE6_BOUNDARY.md) defines the remaining activation gates.
