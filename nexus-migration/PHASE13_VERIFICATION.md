# P13 verification — 2026-11-05

**Not fully qualified. P12 remains the last qualified native checkpoint.**
The native Simulator build, approved-source checks and the complete ten-mode
real composer chain with Gallery pass. Other attachment entry points, corruption
recovery and broader visual qualification are still required. A local projection
receipt is not evidence of server delivery or full runtime independence.

## Source and artifact identity

- Parent commit: `ec675e3bbf9f4b5936c9f88d83fb894c5b5c0974`.
- Preserved native pin: `6ad963e5b62d354da79040f388ae2b9132fb17b8`.
- Current P13 approval SHA-256:
  `b3a639c9ec40c7346f7f56adc94daaa85a21be8dcd8cd8f3b005c7eafe6afb33`.
- Full native build completed successfully in 889.788 seconds. Strict recursive
  code-signature verification passed. This is a Simulator app, not a new signed
  App Store release archive.
- All 891 regular files of the installed app match the build contents; there
  are no symlinks. Complete content SHA-256:
  `9ce14b288760acf4ea90689f380d936e2616c234678aaa1777d8f5d0f1e6d887`.
  Simulator installation changes file permissions, so the complete metadata
  manifest is not identical. Content and permission results are kept separate.
- Later, unintegrated Rust server-auth changes are not claimed to be present in
  this app. Rebuilding and checking the resulting artifact are required before
  qualifying runtime integration of those changes.

## Completed checks

| Check | Result and limits |
| --- | --- |
| Historical approvals and exact current native patch | PASS; P6–P12 approvals preserved; 29 current native files reviewed; working tree matches patch replay |
| Root migration Python tests | 147 PASS |
| Own Rust core / FFI all-target tests | 307 PASS + one pre-existing ignored core test; 19 FFI tests PASS; both Clippy gates PASS |
| Combined production Swift → C → Rust harness | PASS for feed, drafts, history, outbox, producer and isolated auth executors; includes 202 history transport cases / 897 released responses and 65 producer transport cases / 192 released handles |
| Production Swift DTO through actual C/Rust ABI | PASS for explicit nullable thread ID, prepared-draft recovery and topic-aware cancel/resend grouping |
| Native producer helper checks | PASS for receipts, editor context, streaming lease validation, recovery scheduling, deferred work, cancellation and late callbacks |
| Fresh installed chat-list comparison | Content below y=150 matches the P12 image exactly; differences are confined to the system status area; one state only |
| Fresh `edit-held` on the keyboard QA clone | XCTest and all five durable checkpoints PASS; A→B→A creates distinct generations; duplicate Send retains one preparation |
| Fresh `recover-held` on that clone | PASS; one original message projected, newer draft preserved; repeated restart retains client/random/native IDs |
| `send-current` on that clone | XCTest and all three durable checkpoints PASS, but the overall mode FAILS its original preservation assertion; see below |
| Fresh scoped gallery chain | First five modes PASS: `edit-held`, `recover-held`, `send-current`, `gallery`, `admit-held`; `admit-recover` remains FAIL at final preservation, described below; remaining four modes not run |
| Fresh canonical gallery chain | All ten modes PASS, including both post-admission crash windows and unchanged-editor recovery; source manifest matches the independently reviewed harness |

The combined host harness links own archive SHA-256
`ac322bdeb3fa118d4a726d99937da40714cd79181b55875ba4abe123825311e5`.
It is a separate artifact from the installed native Simulator app above.

## Preserved failures and findings

Earlier failures remain failures and their stopped database families, media,
manifests and XCTest evidence are retained privately. No original user or P12
reference container is used as a writable fixture.

1. The first edit test timed out in the system Paste/selection menu. A later
   failure in Select All was replaced with real Cmd+A/Delete keyboard input,
   while retaining exact expected-text and empty-field assertions.
2. Recovery exposed an actual native DTO defect: synthesized Swift encoding
   omitted required `threadID: null`. Explicit encoding fixes the defect and the
   corrected binary passes the real recovery scenario.
3. Independent topic review found that cancel/resend defaulted to a nil thread.
   Target commands now use their original scope, and resend retains the message
   thread. Scope validation was not weakened.
4. The current `send-current` overall failure concerns the target chat's t67
   interface row. Strict decoding shows that its original composer was empty:
   no text, reply, forward, edit, media or selection was lost. Only its timestamp
   and input-language metadata changed during deliberate editing of that chat.
   The other two original interface rows, all 16 original history rows and all
   seven local media files remain intact. The original raw-row assertion did
   not distinguish this permitted editor activity from data loss. A narrowly
   scoped verifier correction and negative tests subsequently passed, as did a
   fresh `send-current` scenario; the existing failed run is not retroactively
   promoted to PASS.
5. Fresh gallery-chain `admit-recover` run
   `f3f1af7e-a92a-4909-b6bb-7798d63ca896` passes XCTest and both durable restart
   checkpoints but FAILS its final empty-editor schema assertion. The target
   composer changes an empty plain paragraph to the canonical empty `blocks: []`.
   Its current input state exactly matches that command's saved consumption
   projection; all other original content remains intact. The stopped snapshot,
   native rows, projection and decoded comparison are retained. This is not a
   passed mode. Any verifier extension requires independently reviewed exact
   scope/projection binding, negative fixtures and another fresh complete chain.

Private evidence is under `nexus-migration/.local/phase13-20261028/`,
`phase13-final-20261029/`, `phase13-keyboard-20261105/`,
`phase13-gallery-20261105/` and
`native-producer-ui/`. These directories contain copied application data and
remain ignored. Public qualification records contain results and identities,
not private databases or credentials.

## Remaining qualification

The subsequent scoped verifier and gallery harness have passed 48 regression tests.
It requires an explicitly bound account/peer/nil-thread and an initially empty
target composer, checks all other rows byte-for-byte, and permits only the
target's timestamp/input-language metadata changes. A new copied scenario passes
`edit-held`, `recover-held` and `send-current`, including the complete preservation
check. This does not reclassify the earlier failed scenario.

Independent review also accepted the further narrowly bounded empty-document
normalization check. It requires this scenario's exact prepared/admitted send,
editor witness, account/source context, fingerprint, native receipt and history;
it does not select an arbitrary command for the same peer. The current input
must match the owned consumption projection byte-for-byte, and the original
must be the fully decoded known-empty schema. Unknown schemas, nonempty content,
foreign commands, reordered fields and forged receipts are rejected. The fresh
ten-mode run now passes independently of the preceding failed runs.

## Fresh complete runtime chain

The fresh copied fixture uses the exact app content identity above, a hash-bound
synthetic gallery image and the frozen eight-file harness manifest. Each mode
passes both XCTest and every required committed-state checkpoint, followed by
the scoped preservation check. No live server is authorized by these tests.

| Mode | Result | Private run identity |
| --- | --- | --- |
| `edit-held` | PASS | `c269e054-b2a4-4dc4-9161-57ae72a489dd` |
| `recover-held` | PASS | `b5d4c048-5749-4a14-a1be-39ecf31fa5a8` |
| `send-current` | PASS | `4423d16f-a5e1-411d-b9a0-cfcc8c2048fb` |
| `gallery` | PASS | `57bb1546-acaa-4f36-96c8-ad62c6a46eb9` |
| `admit-held` | PASS | `23cf5791-5093-45a1-b94c-9dc9e0bc26e9` |
| `admit-recover` | PASS | `b0451f68-279a-4f8a-8cc6-a53d4952f135` |
| `commit-held` | PASS | `5a733c4b-838f-4f3e-ad4f-173ae7af97c3` |
| `commit-recover` | PASS | `ea4d3fb5-8e44-479b-aaa0-932bd89b0583` |
| `unchanged-held` | PASS | `84b53556-1dd0-42d7-9afd-d83b46940783` |
| `unchanged-recover` | PASS | `e108a20a-65ac-4bff-95aa-6df7323c9b14` |

All 16 original history rows, two untouched draft rows and seven original local
media files remain byte-exact. The initially empty target draft retains its
meaning; only the individually reported metadata and own, receipt-bound empty
input projection change. The A→B→A generation, duplicate tap, image ownership,
stable client/random/native IDs and clearing of exactly the sent editor are
checked explicitly. A native commit before Rust ACK recovers the existing
message identity rather than projecting a second message.

Evidence remains private under `.local/phase13-canonical-20261105/` and the
listed `native-producer-ui/` run directories. The application is stopped before
the separate store-fault probes; successful Send is still a local projection,
not proof of server delivery.

## Separate missing-store failure after the complete chain

The subsequent missing-command-store probe FAILS and remains distinct from the
ten-mode PASS. A full stopped backup was taken before the probe (336 files,
including SQLite DB/WAL families). Removing the copied command-store family
correctly withheld producer readiness, created no empty replacement and caused
no new initial dispatch admission. However, unrelated startup housekeeping in
the retained native store converted all six aged QA messages from `Unsent` to
`Failed` and removed their six pending-index entries before producer readiness.

The exact diff is confined to each QA message's stable version (0 → 1) and flags
(1 → 2); its other bytes, all 16 original messages, all draft rows and the native
producer anchor remain unchanged. The messages were 1187–1494 seconds old, so
they matched the retained ten-minute startup timeout. This is a real queue
ownership defect, not a verifier relaxation. Native/Rust dispatch logs and the
durable admission set confirm that no new send was started.

The failure snapshot and classification are preserved privately. Exact held
NXC DB/WAL bytes were restored, but the restore qualification still FAILS because
the native flags had already changed. The corrupt-store case was not started on
that fixture. [P14](P14_BOUNDARY.md) adds a separately reviewed startup guard;
its fresh build and runtime probes must pass before claiming this defect fixed.

## Other remaining qualification

Image qualification remains open. Paste automation encountered the system
spelling menu; a separate no-Send probe confirms that keeping the existing caret
can open the real synthetic image preview. A later complete scenario did not
open that preview, and the newly added preview gate correctly stopped before
Send. No caption-only send counts as image evidence. Actual gallery selection
now passes independently in run `d81be8a4-bd22-47e7-8572-33ab7df67bdf`: image and
caption persist after relaunch, the owned image bytes/lease and stable message
identifiers match, and the original 16 history rows, two untouched draft rows
and seven media files remain byte-exact. Only the explicitly bound initially
empty target editor's metadata is allowed to change. Paste remains unqualified;
no native image-handling fix has been inferred from these automation failures.

Qualify missing/corrupt command-store handling,
reply/forward/options, real attachment variants, cancellation and explicit retry,
topic navigation, account isolation and broader visual behavior. Re-run the
affected Rust/FFI/source checks after final changes and record a checked commit.
Server delivery, physical-device behavior and independent replacement of retained
codecs/executors remain separate requirements of the full release goal.
