# P15 verification — auth dependency seam and navigation

Report assembled 2026-11-06. **Targeted four-tab/group navigation passes, and
scoped message/draft-content/media preservation passes. Whole-interface-row
byte equality remains FAIL**, with the exact metadata differences below. This
checks the unchanged native presentation after introducing
`AuthRepositoryProtocol`. It does not activate
Rust authentication or qualify remote authentication, delivery, calls, release
readiness or complete UI/accessibility parity. [P15 boundary](P15_BOUNDARY.md)
defines the exact source delta; [P14 verification](PHASE14_VERIFICATION.md)
retains the separate composer/queue qualification.

## Source and artifact

| Identity | Value |
| --- | --- |
| Parent commit | `b5d6d6c3035380a5b24ed9fb398eeb7f18e04e60` |
| P15 approval SHA-256 | `04d085331e5379332b55610b759d6d64664bdf1c602fc36c1d5ca2ffa60b483a` |
| Canonical patch SHA-256 | `eefc56004f4bb1b60c6f0ece7fda57b183c32dc90fbcc985fe9d1c59e4a11aca` |
| Full installed app content SHA-256 | `c4f9815acdc373bb9db248387cbfbabf40d360e615a7c41008bf5d24f6b8891b` |
| Main executable SHA-256 | `293d44067ee641e8bf4654134592f17c6698142e8888e15e07d1711eb865deac` |

The native Simulator build passed. Strict recursive code-signature checks pass
before and after hashing. The installed bundle matches all 891 regular files
of the built bundle, with zero symlinks. This is not an App Store archive or a
TestFlight upload. The own-source manifest has 97 entries; the P14 startup guard,
producer implementation and UI views remain unchanged.

## Isolated fixture

The test uses only `E97CAFA9-4FB6-4186-9371-121FEBF6961C`, an iPhone 17 Pro /
iOS 26.5 Simulator originally created as `Nexus Rust P14 Missing QA 20261105`.
It had never received an app or seed before this P15 test. Its original creation
receipt and unused P14 plan are preserved separately. The actual seed is the
immutable **pre-P13** backup from original device `8EB1AA80-7151-4D93-9A91-2264C469A443`,
not the failed P13 fixture or the qualified P14 fixture.

All 325 files were copied exactly from that validated source: 324 original
manifest matches plus one previously reviewed rebuildable SQLite SHM difference.
The source manifest SHA-256 is
`d7fd9abd040bea40d39b2f675a4201c1edea2cd6e55c96a81c25b095cf1ea1e5`.
Only the new empty app's bootstrap data was replaced. Original devices and the
qualified P14 `8AF2719B…` fixture were not touched.

Every launch uses `--local-demo` and the explicit native-dispatch observer hold.
No OTP, server login, message send, composer input, media import or network
admission is part of this test. The full P14 ten-mode producer chain is not
rerun or relabelled as P15 evidence.

## Preserved failed attempts

- `ui/Result.xcresult`: **FAIL**. The test expected the category introduction
  immediately on entering Feed, although the copied feed correctly restored its
  saved position around `local-post-009`. The screen and source establish this
  invalid test assumption. The unchanged introduction is inside scroll content;
  the next test uses the normal Feed reselect action before checking visibility.
- `ui-v2/Result.xcresult`: **FAIL**. Feed reselect and the original strict
  category-control gate pass. Calls opens visibly, with All/Missed, its empty
  state and Start New Call. Those existing native text/action nodes have no
  accessibility labels, so the automated `Start New Call` lookup fails. This is
  recorded as an accessibility gap, not an absent Calls screen. No call action
  is attempted. The app is stopped and both full snapshots are preserved.

After each failed attempt, independent read-only checks confirm all 16 original
history rows, all three native editor/interface rows and all seven local media
files are byte-exact. There are no metadata allowances in those checks. Native
counts remain `t4=16`, `t7=16`, `t11=0`, `t67=3`.

## Final navigation run and preservation assessment

`ui-v3/Result.xcresult` contains **one passing XCTest, zero failed, skipped or
expected-failure tests**. The UI test takes 48.219 seconds. Its host run starts
at **2026-11-06 04:50:25.253 UTC** and ends at **04:51:30.827 UTC**. The exact
receipt-bound device is checked by both the host and XCTest.

The real UI sequence is Chats → Feed → Feed reselect → Calls → Settings → Chats
→ the authorized synthetic group → interactive edge-back. Feed's original
category-control gate passes after the normal scroll-to-top transition. Calls
uses its actually exposed selected-tab state and absence of the Feed header;
its complete body is separately inspected in the retained screenshot. Settings,
the group header, unfocused composer and restored chat list are checked through
the UI. All six screenshots were visually reviewed. No test claims that Calls'
missing accessibility labels pass; no call is initiated.

The original v3 aggregate run remains **FAIL** because the raw preservation
check required every interface byte to remain unchanged. Its separate read-only
assessment uses the existing strict known-empty-schema verifier and the exact
receipt-bound account / synthetic group / nil-thread scope. It proves:

| Data | Result |
| --- | --- |
| Native history tables `t4` and `t7` | All 16 original rows byte-exact; no added or missing rows |
| Queue `t11` | Still empty |
| Native editor tables | Three `t67` rows retained; `t68` still absent |
| Two untouched native interfaces | Byte-exact |
| Opened group's initially empty interface | Exact input state and all non-allowlisted fields/order unchanged |
| Original local media | All seven files, 183,017 bytes, byte-exact |
| Rust producer store | Zero commands, preparations, members or resources; one captured draft/head |

The opened group's interface changes from 346 to 337 bytes. **Only two fields
differ:** `ts` advances from `1793203422` to `1793940684`, and `inputLanguage`
changes from `ru-RU` to `nil`. The complete `is` input bytes, text, attributes,
selection, reply, forward, edit, media, associated IDs and scroll state remain
unchanged. The parser rejects unknown/missing/duplicate fields and schema/type
changes; no generic exclusion of the group row is used. There is no canonical
input projection or send consumption in this run.

The exact provenance is the unchanged native lifecycle:
`ChatController.swift:8155–8167` calls `saveInterfaceState` on leaving the chat;
`:8221–8227` updates the timestamp and `currentTextInputLanguage`, even though
this test never focuses the editor. The content-preservation assessment is
**PASS**, independently of the retained whole-row-equality **FAIL**. The nil
language update is still a real preference-preservation gap: a later correction
must retain the saved keyboard language when no current editor language exists.
It is not fixed or declared harmless by this P15 report.

The app is stopped. The final full app/group snapshot contains 330 files and
20,639,458 bytes, including SQLite WAL companions. Read-only inspection changes
only the rebuildable native SQLite SHM index in that inspection snapshot; the
before/after SHM hashes are recorded separately. Original backup bytes and all
copied durable files are retained. No further UI run follows this assessment.

## Visual observations and limits

The P15 chat list retains the observed layout, spacing, typography and controls.
The entire region `y=505..<2335` in the 1206×2622 screenshots is pixel-identical
to the P12/P14 golden. **A full comparison below the status bar does not pass:**
the old golden contains a transient stories tooltip; header animation frames
and screenshot hardware-overlay handling also differ. The lower tab area has
48 pixels with maximum channel delta 1. These limits are retained in the report,
not removed by claiming whole-screen pixel equality.

The Feed compose button's accessibility frame is `{{330,722},{52,52}}` points
both before reselect in the first attempt and after reselect in the second.
This is a two-run observation, not a full repeated-tap, keyboard, rotation or
safe-area regression test for the earlier plus-button offset issue.

Private screenshots, accessibility trees, manifests, exact bundle inventories,
XCTest results and snapshots are retained under `.local/phase15-smoke-20261106/`.
Raw chat data and screenshots containing retained draft text are not published
in the repository.

Remaining work includes the Calls accessibility labels and keyboard-language
fallback described above, wider device/iPad/theme/text-size/VoiceOver coverage,
performance and release checks, and the separately planned Rust auth driver,
durable recovery and server integration. P15 does not authorize removal of the
remaining native implementation or imply complete Rust ownership.
