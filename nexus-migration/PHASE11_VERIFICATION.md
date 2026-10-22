# P11 verification: queue reads and durable outbox commands

Parent: `7859da4ca08b72a46af5907a623e0928d3b955f3`.
Date: 22 October 2026. Scope: dedicated copied offline-preview account.
[Authority and limits](PHASE11_BOUNDARY.md).

## Source and host checks

| Layer | Result |
| --- | --- |
| Rust core | 222 tests passed; one existing subprocess fixture intentionally ignored; includes 12 new NXO1 tests |
| Rust FFI | 12 tests passed, including the real NXH→NXO lifecycle and rejection of fabricated acceptance |
| Quality checks | Both crates passed rustfmt and all-target Clippy with warnings denied |
| Python migration checks | 129 tests passed after the P11 acknowledgement verifier update; 21 integration-helper tests also passed |
| Exact Swift transport | 184 adversarial cases passed; all 771 C responses released; strict receipt shapes, duplicate keys, account/cursor/state/continuation/count checks |
| Production queue bridge | Exact native capture→NXH→NXO→Swift passed with nonempty queue, durable preparation restart, immutable edited version, commit-before-marker recovery, removal, missing acknowledged store and wrong account |
| History regression | Native-produced 1215→1213-row fixture, both t4/t7 >512 rows, binary/empty/rekey/delete and three 8 MiB values; 32 MiB response continuation and reopen passed |
| Authority/gate | Exact t4/t7/t11 cache, overlay, bounded hydration, publication coalescing and DEBUG physical suppression/restoration passed; non-DEBUG strict Swift compilation also passed |
| Apple bridge | Full host checks and iOS device/simulator linkage passed using the final canonical sources |
| Source replay | Final P11 exact seven-file native delta and clean forward/reverse source snapshot passed; P0–P10 approvals, dependency graph and native gitlink preserved |
| Independent review | Reviewed crash gaps, immutable provenance, stale claims/callbacks, source replacement/removal, pending replay, file/schema/owner validation and retained native sender; no blocking defect remained in this bounded scope |

The review caught a strict Swift/Rust commit-response schema mismatch and missing
checks on immutable provenance. Both were corrected before app qualification.
An earlier bridge run stopped after its approval hash was changed during the last
Account fixture-only cleanup; the complete bridge was rerun successfully after
freezing the final sources. No guard was bypassed.

## Simulator qualification

The final Debug Simulator app built successfully and was installed on the copied
account. Existing native compiler warnings remain; no Release or TestFlight claim
is inferred.

| Runtime scenario | Result |
| --- | --- |
| Empty bootstrap | PASS: NXO1 receipt persisted even with zero candidates; native acknowledgement matched the committed Rust receipt |
| Actual pending queue | PASS: real composer enqueue and restart left exactly one pending message; physical t4/t7/t11 suppression produced 35 point/key reads, six ranges, three counts, 17 decoded messages and one decoded unsent ID, with noNativeFallback=1 |
| Pending payload | PASS: active NXO1 t11 identity and t4/t7 payload bytes matched the stopped native snapshot exactly; the empty t11 native SQLite NULL is compared as the canonical empty ValueBox bytes |
| Before/after NXO commit faults | PASS: retained qa_outbox_before_commit and qa_outbox_after_commit receipts had completionWithheld=true; recovery reached matching source cursors and durable acknowledgement |
| Missing acknowledged NXO1 | PASS with a nonempty queue: startup fenced, no empty replacement file was created, native history stayed unchanged; restoring the original file recovered the same pending message |
| Cancel pending send + restart | PASS: actual Cancel Sending action removed only the synthetic message; active queue became empty, immutable payload remained and source removal was recorded as sourceAbsent, never accepted |
| Ordinary native sender regression | PASS without the fixture dispatch hold: real enqueue/restart retained the established failed-offline behavior; ordinary Delete and restart removed only the synthetic message |
| Existing draft | PASS: the original Unicode/multiline draft was preserved; actual Rust draft getter proof chat/enumerated/keys/persistent=3, thread=0, noNativeFallback=1 |
| Data preservation | PASS: 633 pre-P11 → 689 final raw rows across 48 tables, final history sequence 239; all 16 original t7 rows and all seven original media hashes unchanged; no synthetic message remains in current t7 |
| Durable queue history | PASS: final NXO sequence 39, zero active candidates, two retained sourceAbsent candidates; the earlier immutable candidate payload is byte-identical after cancellation and subsequent activity |
| Visual comparison | PASS: both first and final P11 group screenshots match the P10 baseline outside the status clock. Final difference bounds `(157,79)–(289,117)` at 1206×2622; every other pixel is identical for this screen |

The failure flags run once per process after promotion. The observed faults can
occur during startup/background commits before the explicit Send/Delete tap;
they do not establish an atomic live composer send/clear command. That remains
outside P11. The no-hold send path stays offline and is not server delivery.

The initial cancellation test expected the menu label Delete, but a genuinely
pending message exposes Cancel Sending. It stopped before mutation, was corrected
to choose the existing action for the explicit fixture state, then passed. No
application UI change was needed. Final tests also passed the ordinary Delete path.

Private logs include `dev-check.log`, `python-final.log`, `swift-bridge-final.log`,
`native-build.log`, `native-replay-final.log`, `source-snapshot-final.log`,
`p11-enqueue-before-ui.log`, `p11-cancel-after-ui.log`, `missing-store-arm.log`,
`missing-store-restore.log`, `p11-native-send-enqueue-ui.log`,
`p11-native-send-delete-ui.log`, `p11-draft-ui.log`, `p11-baseline-final-ui.log`,
`final-visual-parity.json` and `p11-final/`.

## Remaining limits

NXO1 controls are durable bookkeeping and do not invoke the native sender.
`accepted` has no public or production transition; no verified backend adapter or
network delivery is claimed. Atomic live composer consumption, the producer
handoff, media leases, scheduled/secret/ephemeral sending and complete dispatcher
ownership remain later work. The original sender and UI are retained.

Qualification is limited to the copied preview fixture. It does not establish all
239 scenarios, all screens, external multi-process UI races, large accounts,
physical devices, Release/TestFlight or server functionality. Cache and candidate
bounds, full-snapshot cost and unqualified retention/compaction are documented in
the boundary. All 239 feature records keep their previous statuses/evidence;
source retirement and full application independence remain false.

Private artifacts are under ignored `nexus-migration/.local/phase11-20261022/`.
No database, message body, media file, signing material or simulator container is
committed. The QA device is `E09B94AC-DA6A-4C0F-979C-DF5712144E31`; 308 copied source
files were hash-verified before P11. Earlier devices and the original account remain
preserved. The expanded backend handoff from the preceding task is included in
this commit; no server configuration is activated.

Canonical native patch SHA256:
`81f0f3482f49944e4632407b1234970bb965af2e70e2277dcd7d301533c3e445`.
P11 approval SHA256:
`3ccc59472a2501caae054d6a31ecd0a0661774307341451096bc7c000fd90dcd`.
