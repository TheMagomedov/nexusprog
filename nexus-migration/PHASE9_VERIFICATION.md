# P9 verification: live history and unsent mirror

Parent: `9b1b1ba3d57f2aff9d3bb0e65915c40317919246`.
Status: source, host, full Simulator app and bounded live-history mirror
qualification passed on 22 October 2026. P8's completed bounded draft
qualification remains historical. No P9 active history/send cutover is claimed.

| Layer | Current result |
| --- | --- |
| Exact source guard regressions | PASS: 59 boundary cases, including five P9 scope/rewind/mode/FFI/replay cases |
| Current own-source extraction | PASS: 13 cases, including real history sources without a native checkout, old approved state rejection, mismatch rejection, optional native source hash/mode/symlink gates |
| Historical and current replay | PASS: immutable P5→P6→P7→P8 followed by exact seven-path P8→P9 delta and native working-tree check; canonical source snapshot and boundary guards passed |
| Python qualification | PASS: 112 main migration tests, 21 legacy-feed tests, 22 TestFlight configuration tests; 155 total. Main suite includes 12 new read-only history verifier rejection cases |
| Rust NXH1 protocol/storage | PASS: full core 205 tests plus one intentionally ignored subprocess fixture; FFI 11 tests. Both crates pass formatting and all-target Clippy with warnings denied. Existing NXM1/NXJ1 schema and 56-package graph remain unchanged |
| Native capture exact-source host harness | PASS: canonical pinned-source runner, 9 journal and 8 SQLite helper groups; covers inclusive binary/int64 ranges, logical FTS NULL/duplicate identity and bulk mutations |
| Production Swift transport adversarial harness | PASS: 139 boundary cases, all 558 C responses released and session lifecycle checked; this is separate from actual Rust persistence and native parity |
| Full Swift bridge / Apple targets | PASS: final stable `swift-bridge/run.py --apple-targets` exited 0, including native-generated two-chunk baseline + two-chunk delta through production Swift → Rust, page/hash parity, resume/replay/stale/wrong-owner/missing-acknowledged-store rejection and both Apple targets |
| Full native app build | PASS: Debug Simulator app rebuilt after the final missing-store fix, strict signature verification, installed and launched on the isolated P9 device. Existing compiler warnings remain; this is not a release/device or TestFlight qualification |
| Actual history/unsent mutation, failure and restart | PASS: real composer enqueue, queued message after restart, deletion of only the synthetic message and restart; retained pre-apply and post-apply failure receipts recover to matching native/Rust cursors. Offline queue insertion/removal was observed; no network delivery is claimed |
| Missing acknowledged Rust store | PASS: temporary removal produces Conflict without creating a replacement file; original native history stays byte-identical and visible in the app. Restoring the original Rust file replays the retained journal and restores coherent parity |
| Coherent baseline/current raw parity and unrelated-data preservation | PASS: 48 scoped tables, baseline 488 raw rows; after enqueue 545 and after missing-store recovery 561 matching rows. All 15 pre-existing history rows remain byte-identical and all seven original local media files retain their hashes |
| Bounded visual comparison | PASS: P8/P9 demo-group screenshots retain message, composer and background geometry; status clock differs. This is one checked screen, not all-screen equivalence |
| P8 draft regression on final P9 app | PASS: original Unicode/multiline draft remains in the actual composer; final Rust-read probe reports chat/enumerated/keys/persistent = 3, noNativeFallback = 1, thread = 0. This adds no thread/reply/media/IME qualification |
| Feature ledger | PASS: all 239 feature rows, statuses, evidence and catalogue hashes identical to P8; full independence and source-retirement flags remain false |

Current canonical patch SHA256:
`04eab8a3d26cebd9eee77dda02a53701a68a36f0136c64b734db9c85598b7870`.
P9 approval SHA256:
`7e7d88d4ede5a8288748dd539f31008a43ba0b31237fba27cc9d6a7e4f872476`.
The exact seven native states and three parent integration exceptions are pinned.
All historical P0–P8 approval bytes remain unchanged. Source guards verify exact
bytes and scope; they do not establish runtime parity by themselves.

Private logs are under ignored `.local/phase9/`: `python-tests.log`,
`legacy-feed-tests.log`, `testflight-configuration-tests.log`,
`native-phase9-guard.log`, `boundary-guard.log`, `source-snapshot-guard.log`,
`rust-core-tests.log` and `rust-ffi-tests.log`. Final post-fix Rust results and the
complete bridge log are under `nexus-migration/.local/phase9-20261022/`:
`rust-core-final.log`, `rust-ffi-final.log` and `swift-bridge-post-fix.log`.
An earlier bridge run
was interrupted by the coordinated CI approval repin after module import; it is
superseded by the stable final run. Raw QA data is not published.

Runtime evidence uses only the copied offline preview on Simulator
`51039F49-A208-41D5-AC16-69A190F3D9AF`; the P8 device and original data were retained.
Before installation, 295 copied files were hash-checked against the source.
Private artifacts include `native-build-final.log`, `p9-baseline/`,
`p9-enqueued-final/`, `p9-restored-final/`, `before-apply-failure.json`,
`after-apply-failure.json`, `missing-store-fence.json` and
`missing-store-preservation.json`. The read-only verifier checks clean SQLite
backup snapshots, exact raw keys/values, scope, source epoch, ACK and linked draft
witnesses; the running app separately computes the coherent source/page digest.
After final synthetic-message cleanup and the draft regression, the clean
`p9-complete-final/` snapshot matches 573 rows at sequence 96. No synthetic marker
remains in native history; all 15 original rows and seven media files are still
unchanged. The final UI logs are `p9-enqueue-before-final-ui.log`,
`p9-delete-cleanup-ui.log`, `missing-store-ui.log` and `p9-draft-final-ui.log`.
The post-build draft authority receipt is `final-draft-probe.json`.

The first enqueue UI check used an incorrect accessibility label selector and
was replaced with the native bubble's value selector. The delete harness was
corrected to recognize the actual context action/confirmation and wait through
the Undo grace period. Final enqueue and delete checks pass. These were harness
corrections, not evidence of application deletion or enqueue regressions.
Fault injection is once per process and can run on a startup transaction; its
receipt proves mirror recovery, not a fault at a particular UI action. Native
deletion may retain an empty/tombstone history record, so success is established
by disappearance of the synthetic content and preserved original bytes, not by
requiring the physical row count to return to its initial value.

The authorized runtime authority is
`native-history-outbox-with-durable-rust-mirror`. P8 draft reads remain active;
history queries and sender remain native. The 48-table scope excludes contacts,
general settings, stories and other unlisted domains; external media ownership
has not switched. No source retirement, server activation, full independence or
UI equivalence is inferred from source/host tests.
