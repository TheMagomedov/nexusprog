# P14 verification — startup queue preservation

Report assembled 2026-11-06. **The narrow P14 correction passes its fresh
Simulator qualification:** all ten real composer modes, aged healthy restart,
missing/corrupt command-store fences and both exact-store restorations pass.
This is not full application parity, complete sender migration, server delivery
or release qualification. [P14 scope](P14_BOUNDARY.md) and the
[remaining release work](RELEASE_GOAL_2026-11-05_RU.md) retain those distinctions.

## Source and installed artifact

| Identity | Verified value |
| --- | --- |
| P14 parent commit | `dfe5176c098acf463f42953c79e573712dcb0234` |
| Parent tree | `34eb43012f2efa263bbaf3aaaa84a42d5a1d15d3` |
| Preserved native pin | `6ad963e5b62d354da79040f388ae2b9132fb17b8` |
| Preserved P13 approval SHA-256 | `b3a639c9ec40c7346f7f56adc94daaa85a21be8dcd8cd8f3b005c7eafe6afb33` |
| P14 approval SHA-256 | `d19fd6b1064db1b0fc4ceb75760f0341969521a190669fba9d911b3883bca1e0` |
| Canonical native patch SHA-256 | `8eb1d3c908350a1ab90ffc79ab66f2d759af90a3b5cfa1862c1f978c784ea3ca` |
| Full installed app content SHA-256 | `f985d9b2bf80abb4b73826a6e8b9a1ede2b5b27e14e74d41e02823ceb01dd1f8` |
| Primary executable SHA-256 | `629a6265fff7a4c8b1e7ee2d30d1d4fd8dd5d49882e50ce2876f8bce11923bc2` |

The full native Simulator build completed with exit 0. Strict recursive code
signature checks pass before and after hashing. All **891 regular files** match
the built app's contents; there are **zero symlinks**. Installation permission
changes are distinguished from file-content equality. This is not an App Store
archive or TestFlight delivery.

Independent source review confirms that only `Postbox.swift` changes in the
native delta: five comment lines and the startup condition
`!isTemporary && !self.nexusProducerReceipts.isInitialized`. Reverting that
exact block produces the complete approved P13 file hash. Historical approval
files and pins remain byte-exact. The guard protects the initialized account's
whole queue, including imported entries, without opening the Rust store or
changing any dispatch grant, generation or execution fence. Never-initialized
accounts retain the previous branch.

Source gates: **86 boundary + 23 source-extraction tests pass**, independently
repeated; full historical P6–P13 replay plus P14 and `--working-tree` comparison
pass. These are source checks, separate from the runtime evidence below.

## Fresh fixture and preservation

The only runtime device is `8AF2719B-5C68-4B24-8423-231D5F78FC30`,
`Nexus Rust P14 Healthy QA 20261105`, iPhone 17 Pro / iOS 26.5 Simulator.
It was seeded from the immutable **pre-P13** backup, not from a failed fixture:
325 copied files, 324 matching original durable hashes and one previously
reviewed rebuildable SQLite SHM difference. The original backup manifest SHA-256
is `d7fd9abd040bea40d39b2f675a4201c1edea2cd6e55c96a81c25b095cf1ea1e5`.
Original devices and failed snapshots were not modified.

The new messages and image were created through the real UI in this device's
own container. One synthetic gallery photo was imported, preserving the six
existing Simulator sample assets. The image entry point is **Gallery**;
no Paste qualification is inferred. The selected image, exact caption and
selection count are asserted before Send; owned lease bytes and typed image
references are checked after enqueue and restart. The restarted image and
caption were also inspected visually.

The stable chat-list screenshot below y=150 is pixel-identical to the preserved
P12 reference at 1206×2622. Differences are confined to the system status area.
This establishes one matching UI state, not every screen or animation.

| Final committed state | Count / preservation |
| --- | --- |
| Producer commands / preparations / members | 6 / 6 / 6; all exact applied receipts, zero unacknowledged commands |
| Producer draft revisions / current heads | 303 / 1 |
| Owned image resources | 1; 3,776 bytes, SHA-256 checked in this exact container |
| Native history index and message rows | t4=22, t7=22: 16 original + 6 intentional QA projections |
| Native pending index | t11=6, retained through all aged startup/fault/restore cases |
| Native interface rows | t67=3; t68 absent as before |
| Native producer receipts and anchor | 6 receipts + 1 anchor; revision=303, sequence=6, preparationCount=6 |
| Existing durable dispatch admissions | 2; count and complete row digest unchanged during every probe |
| Original local media | 7 files / 183,017 bytes, all byte-exact |

All 16 original message rows and the two untouched interface rows remain
byte-exact. The originally empty target editor retains its meaning under the
[reviewed P13 preservation rules](PHASE13_VERIFICATION.md#remaining-qualification):
only individually reported timestamp/input-language metadata and the exact
own-receipt-bound empty consumption projection are permitted. This is not a
claim that all three interface rows are byte-identical to the original seed.
After the ten-mode chain, **all** native table rows and original/owned media
bytes are unchanged across healthy, missing, corrupt and restoration checks.

The stopped post-chain backup includes both app and group containers: **336
regular files / 22,310,440 bytes**, including all existing SQLite companions.
Its manifest SHA-256 is
`72c1196b70aef5987a18306451f2fda77c331b83f3c937989253f834328051cc`.
Each fault also retains its own stopped account snapshots, DB/WAL-family backup,
held originals and before/after table digests. No raw account data is published.

## Ten real composer modes

Every row below passes XCTest, all required durable checkpoints and the scoped
preservation verifier. The chain runs serially with one UI owner, local demo
mode and the explicit native observer hold. Stable operation/client/random/native
identities, A→B→A generations, duplicate taps, exact editor consumption and both
post-admission crash windows are checked by the
[native producer harness](native-producer-ui/README.md).

| Mode | Result | Private run identity |
| --- | --- | --- |
| `edit-held` | PASS | `06d7cbfc-bb42-4311-878a-ff70ab876b70` |
| `recover-held` | PASS | `112ee37d-edac-47cf-9455-2a73b4b50893` |
| `send-current` | PASS | `060a1978-c3d2-4706-a505-b9bccaa6e3d2` |
| `gallery` | PASS | `d9d4a51e-e394-43c9-ba95-965493fb5adc` |
| `admit-held` | PASS | `1edfc8d4-7eab-40f4-8629-5fdb1f6636f4` |
| `admit-recover` | PASS | `3d658b41-624e-4b27-ab6e-508e4592771d` |
| `commit-held` | PASS | `39a19801-a115-4a72-9bd2-3dc4b39bf9e0` |
| `commit-recover` | PASS | `8a401392-0dde-4d92-a06c-aa8eb98eedb6` |
| `unchanged-held` | PASS | `33f3a834-ec2c-4d23-83a9-aad6caa4182c` |
| `unchanged-recover` | PASS | `a3f24540-de2c-4320-b7ed-cda79e1fd14a` |

## Aged startup and store faults

All six actual native pending timestamps are read without changing stored dates
or host/device clocks. Each case requires **every** pending message to be older
than 600 seconds and binds all six IDs to this scenario's exact operation IDs
and full receipts. Duplicate native identities, missing/foreign commands,
changed receipts and failed flags are rejected. Ten independent pure synthetic
negative/boundary tests pass; the helper and wrapper received separate review.

The following are **recorded host UTC launch times**, not the earlier planned
age threshold or an inferred test duration. Age ranges are measured immediately
before the corresponding case, rounded to milliseconds.

| Case | Actual launch UTC | Pending age range at case preparation | Observer hold | Result |
| --- | --- | --- | --- | --- |
| Healthy aged restart | 2026-11-05 22:54:08.969431Z | 16,068.819–16,374.819 s | Enabled | PASS |
| Missing command store | 2026-11-05 23:12:03.354985Z | 17,143.260–17,449.260 s | **Disabled** | PASS |
| Restore after missing | 2026-11-05 23:54:48.287386Z | Still aged; no timestamp rewrite | Enabled | PASS |
| Corrupt command store | 2026-11-05 23:55:07.493923Z | 19,727.189–20,033.189 s | **Disabled** | PASS |
| Restore after corrupt | 2026-11-05 23:55:18.795298Z | Still aged; no timestamp rewrite | Enabled | PASS |

Healthy and restoration launches explicitly set
`NEXUS_OUTBOX_QA_HOLD_NATIVE_DISPATCH=1` to isolate startup preservation from a
legitimate new execution decision. They restore active history authority with
matching native/Rust/acknowledged sequences, no producer-readiness-withheld
signal, no new durable admission and no initial dispatch log. They do **not**
qualify normal healthy sending without that hold.

Both fault launches clear the hold and use the real readiness barrier:

- The missing case moves only the exact copied command-store family into a
  held directory after byte-verified backup. No empty replacement database or
  companion appears.
- The corrupt case modifies only a disposable copy of that same database,
  retaining exact originals separately. Corrupt bytes remain unchanged; no
  replacement or unexpected SQLite companion appears.
- Fresh producer-readiness-withheld evidence is observed. All t4/t7/t11/t67/t68
  and native receipt/anchor rows remain exact; media hashes match. Committed
  outbox admissions and fresh logs independently show no new initial dispatch.
- Each restoration returns the held original DB and any companions byte-for-byte
  **before launch**, then verifies unchanged command identities, native rows,
  owned media and dispatch admissions after the explicitly held restart.
  Whole-file equality after a normal SQLite reopen is not substituted for these
  logical-state checks.

The sequence stops at its first failure and captures stopped evidence before
any permitted restoration. All seven actions passed in this fresh sequence;
the application is stopped at completion. The previously failed runs remain
failures, including the
[P13 missing-store startup-aging failure](PHASE13_VERIFICATION.md#separate-missing-store-failure-after-the-complete-chain).
Its native flags are not repaired or retroactively relabelled by this report.

## Private evidence identities and remaining work

Evidence remains ignored under `.local/phase14-producer-20261105/`,
`.local/phase14-startup-20261105/` and the listed `native-producer-ui/` runs.
The public report contains outcomes and synthetic QA identities, not databases,
message text, credentials or screenshots of preserved account contents.

- Final runtime report SHA-256:
  `3368e17940608dfe1153886faf1f776ffec6babfef4de350e21cf11cb9c2ec4d`.
- Reviewed private probe helper SHA-256:
  `93606cf88b8170e6a0df6246ec8acf6146ef24d8ac1b09f9d35cf8e895e71c52`.
- Reviewed stop-on-first-failure wrapper SHA-256:
  `627274aeec31385e031def538830ba90d74d2106e16e12229569e862ee4e7692`.

A separate migration issue remains: absolute owned-media lease paths cannot
simply be copied from one app container to another. The rejected post-chain
copy plan remains diagnostic evidence; no leases, receipts or hashes were
rewritten to manufacture a healthy result. This P14 fixture instead created
its image through the UI in its own container. Relocation needs its own design,
source approval and recovery tests.

Never-initialized **aged** legacy runtime remains pending: its retained baseline
has no pending rows, and no producer marker was deleted to fabricate that state.
Also pending are Paste, additional real attachment types, reply/forward/options,
explicit retry/cancel, topics, multiple accounts, broader visual/accessibility,
iPad and physical-device coverage. Server delivery and full replacement of the
retained codecs, executors and UI remain separate milestones. This result does
not activate a server or justify deleting the retained implementation.
