# P7 verification: live persisted draft capture

Base commit: `2346bf1164fe62cfbe930d8074df3330e6c87578`.
Status: final source, Rust, FFI, native build, platform bridge and isolated
simulator qualification passed for the recorded snapshot below. Persisted local
preview drafts reach the Rust mirror, survive pause/restart/replay and match the
native raw values. Missing-mirror fencing and recovery were exercised in the
app. This qualifies the P7 mirror; it does not complete the messenger migration.

The native composer/database/sender remain authoritative. P7 adds a durable
native journal and a separate ordered Rust sink for local preview drafts; it
neither switches the sender nor claims that every live editor state is captured.
See [P7 boundary](PHASE7_BOUNDARY.md).

## Completed source-guard checks

- All 81 migration Python tests passed, including 49 boundary regressions after
  adding exact P7 overlay validation.
- New regressions reject neighbouring native files, expanded runtime authority,
  unreviewed bytes/modes/deletions, dependency expansion, old approved-state
  reversion and unsafe or ambient effects inside the FFI journal module.
- All P0–P6 approval records remain unchanged. Historical P5→P6 replay and the
  exact six-path P6→P7 source delta passed, including actual working-tree equality
  and source whitespace checks. Full parent boundary validation passed, including
  the downloaded metadata of all 56 pinned dependency packages and exactly 996
  reviewed parent integration paths.
- Canonical patch apply/reverse and shared-source snapshot checks passed:
  426 patch paths, 96 mirrored files across eight modules, preserved native pin
  and all 13 nested Git pins. Patch SHA-256:
  `f84cf941db45c89e3ae8d336abdd3b2f1ae46943cb40c1bec53f5a4893dc9d9c`.
- All 239 catalogue IDs remain; ledger rendering and its regression checks pass.
  Two draft IDs now record partial live journal capture, four retain isolated
  messaging qualification. No ID is declared fully independently migrated.

## Completed storage and protocol checks

- 191 Rust tests and all 9 FFI tests passed, including 15 new journal storage
  tests. One pre-existing subprocess fixture remains intentionally ignored as a
  direct test; its parent tests invoke it explicitly. Rustfmt and all-target
  Clippy with warnings denied passed. The journal tests cover exact binary/base64 values,
  immutable first values, peer/topic/preference scope, nullable framing,
  replay-after-reopen, stale clear prevention, batch rollback, malformed fields,
  sequence gaps, source/owner/foreign database rejection, corrupted records and
  receipts, path replacement, SQLite failure/reload fencing and file privacy.
- Rust parent-directory synchronization runs on every successful open, including
  retries after an incomplete initialization. Native directory creation also
  synchronizes its parent before a Rust cursor can be acknowledged.
- The separate NXJ1 store uses SQLite DELETE journaling with `synchronous=EXTRA`.
  Configuration readback must match before an acknowledgement; a regression on
  the actual writer connection confirms that lowering it to FULL fences writes.
  EXTRA synchronizes rollback-journal deletion as part of each commit; the
  earlier open-time parent sync alone did not establish that guarantee.
- Seven protocol groups compile the actual native journal source with Swift 6
  and warnings as errors. They check native event null serialization, retained
  unacknowledged rows, exact acknowledgement, reopening, batch limits and fault
  fences with an in-memory storage double. This is not a SQLite crash test.
- Four directory regressions compile the exact production helper and check
  initial creation, repeated reopen preserving existing bytes, private mode,
  canonical parent aliases and rejection of a leaf file or symlink. The helper
  now creates only absent directories and revalidates the inode after an EEXIST
  race; this fixes the observed bootstrap/worker reopen failure.
- Host bridge/protocol harnesses compile the exact reviewed native additions.
  Without an initialized native checkout they extract those new files from the
  digest-pinned canonical patch into a temporary directory. With a checkout they
  require the working files to match. The directory checks also extract the
  reviewed Mirror source rather than require a native checkout. This permits
  submodule-free core CI without substituting handwritten serializer, transport
  or directory-helper copies. Seven focused tests
  passed for extraction without a native checkout, exact source bytes/modes,
  mismatching or deleted native files, dangling symlinks, changed patch bytes and
  rejection of a nonempty or linked output directory.
- The production Swift transport and real native Codable DTOs passed host C ABI
  parity: unknown binary values, Unicode/newlines/combining characters, full-width
  integer IDs, topic scope, exact receipts, reopen/replay, batch rollback, durable
  clear, gap/stale rejection and owner/source isolation. Existing Feed, rich
  draft and NXM1 parity probes also passed.
- Swift 6 complete strict concurrency and warnings-as-errors builds linked the
  production transport with the Rust archives for arm64 iOS device and simulator.
- Sixteen verifier tests passed for signed native IDs, topic/preference mapping,
  empty/cleared/missing/duplicate state, owner/manifest/checksum integrity,
  unchanged history/pending/media evidence and file identity/sidecar rejection.
  P6 `native-account:`/`peer:` ownership maps only to exact canonical signed
  64-bit NXJ owner strings; wrong or repeated prefixes, Unicode digits, leading
  zeros, sign coercion, overflow and mismatched owners are rejected.

## Native app qualification

The first full native build passed (1063.819 seconds, 1095 actions). Its runtime
check exposed a failed mirror startup: the six-event baseline remained at native
acknowledgement zero with no Rust database. The exact directory helper regression
and fix above address the cause. The final native build passed in 83.561 seconds
with 10 actions, and the final Apple-target bridge checks passed with the reviewed
native source and final Rust code. The isolated QA app was installed and reached
matching native/Rust cursor 8 with state `caught_up`.

The initial stopped-snapshot comparison passed at Rust cursor 8: all six
persisted raw draft rows (1673 bytes) matched their native values exactly.
Message history, pending messages, resource metadata and media bytes matched the
pre-test export. The verifier's owner-prefix mapping was corrected and tested;
this changed only qualification tooling, with no production or user-data rewrite.

A paused native edit/restart check passed: native last sequence advanced to 12,
native acknowledgement stayed at 8, pending events 9–12 remained available and
the Rust cursor stayed at 8. This confirms the intended paused-capture state;
normal replay then reached matching cursor 12 with state `caught_up`. All six
raw rows (1700 bytes) matched the new native snapshot exactly. History, pending
messages, resource metadata and media bytes remained equal to the pre-test export.

The clear-and-restart UI check passed and reached matching cursor 16. All six
current raw rows (1065 bytes) matched native state exactly; the same history,
pending, resource and media baseline remained unchanged. This proves an empty
composer and preservation of its encoded native state, not secure deletion of
old text from opaque records or historical receipts.

The original draft was restored and survived another UI restart. The mirror
reached cursor 20; all six rows (1673 bytes) again matched native state exactly,
with the same history, pending messages, resource metadata and media unchanged.

The stopped Rust database was moved to a safety backup for a fault scenario.
Starting with the missing mirror produced an explicit `journal_cursor_mismatch`
fence instead of silently adopting an empty replacement. The real native UI
still displayed the restored draft while the mirror was unavailable. After the
original Rust database was restored with its exact file hash and the app
restarted, the mirror reached cursor 22. Final stopped-snapshot verification
passed for all six rows (1673 bytes), with history/pending/resources/media still
equal to the pre-test baseline. No message was sent by these scenarios.

All app mutations occurred on the dedicated QA simulator. The original simulator
was not modified. The final database copy, redacted cursor receipts, UI results
and export comparisons remain in private local evidence; repository publication
is verified separately from these runtime results.

## Remaining migration gates

The native composer, draft previews, history and sender still own active state.
Uncommitted editor/IME/recording state, independent codecs/media ownership,
history/outbox integration, read/write cutover and rollback remain unfinished.
The existing native SQLite WAL/NORMAL policy also means these process-level
checks must not be described as proof against sudden hardware power loss.

Private simulator backups, database copies, credentials, test text and result
bundles stay in ignored local evidence folders and are not part of Git.
