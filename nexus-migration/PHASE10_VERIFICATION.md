# P10 verification: actual committed history reads from Rust

Parent: `39409bbc4d04c991e3d32dbc05bc663d2e53c873`.
Date: 22 October 2026. Scope: eligible offline preview only; t4 message index
and t7 history bytes are read from a complete verified Rust-derived snapshot.
Native transactional ingress, codecs, remaining indices, media files and sender
remain in place. No network sending or complete application independence is claimed.

## Source and host verification

| Layer | Evidence |
| --- | --- |
| Preserved source boundary | 65 boundary rejection/regression cases pass; all P0–P9 approvals and the 56-package dependency graph retained |
| Migration Python suite | 118 tests pass, including exact-source extraction, catalogue/ledger and read-only snapshot rejection checks |
| Rust storage/provider | 210 core tests pass, one existing subprocess fixture intentionally ignored; FFI 11 tests pass; both crates pass formatting and all-target Clippy with warnings denied |
| Production Swift transport | 170 adversarial cases pass; all 702 C responses released; wide tokens, canonical raw keys, malformed/duplicate replies, stale scope/cursor, failure/end handling |
| Real native→Swift→Rust parity | Native-generated 1215→1213-row fixture; both t4/t7 exceed 512 rows, binary boundaries/rekeys/deletes/empty values and three 8 MiB values; 32 MiB response continuation, pinned read lifecycle and close/reopen pass |
| Exact native authority | Nine host groups pass, Swift 6 strict concurrency and warnings-as-errors, including DEBUG proof restoration on success/failure, complete-cache cap/failure and overlay ordering |
| External-write publication | Exact production coalescer modeled with captured insert subsequently edited/deleted/rekeyed: one final lazy snapshot per pipe, no intermediate history/message/chat/unsent state. Real concurrent-process UI execution remains unqualified |
| Apple bridge | Full host bridge plus device/simulator linkage passes; runner now also invokes the final nine-group authority harness |

The publication review found and fixed an actual ordering defect: a retained
transaction could replay a captured old message before refreshing a newer external
commit. P10 coalesces that replay and refresh, resolves final point/combined-history
views and derived holes, and publishes only final values. This is distinct from
merely hiding a transient error or repeating the caller's mutation.

## Simulator qualification

The final Debug Simulator app built successfully, passed strict signature
verification and was installed on the isolated copied account. Existing compiler
warnings remain; no device/Release/TestFlight qualification is inferred.

| Runtime scenario | Final result |
| --- | --- |
| Actual Rust read source | PASS: physical t4/t7 temporarily suppressed/restored; 32 point/key reads, 4 ranges, 2 counts and 16 actual decoded messages; noNativeFallback=1 |
| Composer enqueue + process restart | PASS: exactly one synthetic Unicode message survived restart and composer cleared. Native sender/failed-offline state remains; no network delivery claimed |
| Delete + Undo grace + restart | PASS: only synthetic message removed, with no marker in final raw history |
| Before/after Rust apply faults | PASS: retained receipts qa_history_before_apply and qa_history_after_apply, completionWithheld=true, recovery to equal native/Rust cursors; faults are once per process and can occur on startup, not necessarily at the UI tap |
| Missing acknowledged Rust database | PASS: startup withheld with explicit recovery alert; no empty replacement file; all native history unchanged; restoring the original file restored active Rust reads |
| Prior draft regression | PASS: original Unicode/multiline composer value preserved; draft projection proof chat/enumerated/keys/persistent=3, noNativeFallback=1, thread=0 |
| Raw parity + preservation | PASS: 48 tables; 585 initial candidate rows, 609 after enqueue, 625 final rows at sequence 159; all 16 pre-P10 history rows and seven original media hashes unchanged; final synthetic content absent |
| Visual comparison | PASS: final P9/P10 group screenshots at 1206×2622 differ only in status-clock bounds `(161,79)–(285,117)`; all other pixels identical for this screen |

These results qualify the bounded copied local fixture, not all accounts, screens,
thread/reply/media/IME paths, large scroll windows or external multi-process UI races.
The latter publication fix has exact-source host/model evidence and real app build
coverage; a concurrent external writer was not run against the app in this session.

Private QA artifacts live under ignored
`nexus-migration/.local/phase10-20261022/`; raw databases, messages, media, binaries,
credentials and simulator containers are not committed. The isolated device is
`5F866EE2-16EB-457D-9F37-8056B3387170`; 306 copied source files were hash-verified
before migration. The original and earlier QA containers remain preserved.

## Limits and next ownership transition

The complete t4/t7 cache has a 128 MiB decoded key/value and 1,000,000-row cap.
This is neither an RSS cap nor a latency guarantee. An exceeded cap fences
publication; it never truncates history or silently falls back to native reads.
Current draft-only cursor advances also trigger full hydration/parity scanning,
so large-account autosave/scroll performance still needs a scoped-content witness
and separate qualification. The synthetic stress harness used about 359 MB maximum
RSS and 472 MB peak footprint across repeated large scans; those are host-harness
figures, not measured app memory or an iPhone budget.

P10 preserves unknown raw bytes but retains native decoding, search/tag/thread/hole
indices and history window logic. It does not qualify every album, thread, hole,
rekey, large account, corruption path, device or background extension. Lower-level
native-corruption handling before normal initialization is unchanged.

Actual t11 membership and dispatcher ownership remain native. Initial unsent-view
subscriptions can activate the existing pending-message manager; copying that
membership into Rust alone would not create an independent queue. The next phase
must establish an atomic live draft/history/outbox command, durable projection
receipts and exactly one dispatcher owner before enabling a new sender. Local
queue insertion is not server delivery.

All 239 feature IDs and their existing statuses/evidence are retained. Source
retirement and full application independence remain false. Backend requirements
are delivered separately in [the full server handoff](NEXUS_BACKEND_HANDOFF_RU.md).

Final private logs include `native-build-final.log`, `swift-bridge-final.log`,
`native-guard-final.log`, `source-snapshot-final.log`, `p10-baseline-final-ui.log`,
`p10-enqueue-final-ui.log`, `p10-delete-final-ui.log`, `missing-store-final.log`,
`p10-draft-final-ui.log`, `final-history-probe.json`, `final-draft-probe.json` and
`p10-complete-final/`. Only aggregate public results are committed.

The final canonical native patch SHA256 is `fa206085234be0c68589cc3aaf094936388aa0e51d59c99ba5f473cb8384079b`. Seven native paths and three parent integration/documentation paths are pinned; the native gitlink is unchanged.
