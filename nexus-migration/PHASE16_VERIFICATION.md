# P16: Simulator qualification and remaining accessibility findings

Verified 9 November 2026, after source checkpoint `27e46ff`. This is a scoped
native UI and data-preservation result, not full app or release qualification.
The exact source changes and immutable replay are described in
[P16_BOUNDARY.md](P16_BOUNDARY.md).

## Artifact and fixture

The 6 November Simulator build contains 891 regular files and no symlinks.
Strict codesign and installed-content checks pass. Content SHA-256:
`8b92b0b84a4a399a5042d99dee8cb0082299d7851269b9873cadefbab7594ed7`;
main executable:
`912590d2fd35b6e3a2a909a0e1cc0799c23610d998aede2d0419244336d9794f`.

The dedicated device is `33CFB64E-D0B2-45A0-B0D1-BF05B3F85AD8`, named
`Nexus Rust P14 Corrupt QA 20261105`. Despite its historical name, it was seeded
with the verified pre-P13 baseline: 325 copied files, all copied bytes exact.
Original devices and the P14/P15 fixtures were not reseeded. The first boot
attempt on 6 November failed because the host process limit was exhausted,
before installation; that evidence is retained. The subsequent install passed.
On 9 November the stopped fixture's messages, editor states and media were
verified again before the first UI test.

The app ran with `--local-demo` and native dispatch held. No send, recipient
selection, call, caption entry or server authentication was performed. Photos
permission was pre-granted; one synthetic image was imported, preserving the six
existing Simulator sample assets. This does not qualify permission prompts.

The installed bundle predates the separate 9 November own-core enrollment-expiry
correction. Durable auth is not activated by the native composition root. Its
fresh host ABI tests are independent evidence; this Simulator result must not be
used as runtime proof of that later Rust correction.

## Actual runs

Every failure stopped its run. Logs, xcresult, attachments and complete stopped
app/group snapshots remain unchanged in the private evidence directory
`nexus-migration/.local/phase16-runtime-20261106/`.

| Run / case | Result | What it proves |
| --- | --- | --- |
| Initial Calls case | FAIL | All/Missed text and named Start New Call work. The picker opens, but its visible close X has no accessible Cancel label. No recipient was selected. |
| Corrected touch-only Calls case | PASS, 26.547 s | Exact observed close-X touch returns to Calls; leaving the tab removes the empty-state AX nodes. It does not prove accessible picker dismissal. |
| Group open/back without editor | PASS, 14.325 s | Saved `ru-RU` remains byte-exact; only the expected target timestamp changes. |
| First gallery case | FAIL | The selector resolved an offscreen landscape toolbar's Send element. A separate visible portrait Send existed. The full synthetic image and Nexus arrow were visible. |
| Visible-gallery case | PASS, 36.606 s | Exactly one hittable named Send, label `Send`, frame `{{330,805},{46,44}}`; actual synthetic preview; back to picker, dim-background dismissal and return to chats without sending. |

The gallery retry selected the single hittable element rather than the first
matching identifier. Its previous failure is not reclassified as PASS. The
glass picker also has an unlabelled close X; the test used its existing
dim-background dismissal, after confirming the imported image was back in the
lower grid. It did not activate Send or manufacture a delivery receipt.

## Preservation and visual review

After every case, including failures, the app was stopped and copied DB/WAL
snapshots were inspected read-only:

- All 16 original history rows in each of `t4` and `t7` remained byte-exact.
- Pending/thread tables `t11` and `t68` remained empty.
- All three interface rows remained present. The two untouched rows were
  byte-exact. Only the target's monotonic timestamp could change; its language,
  input, reply, selection, forward/edit/media and other payload fields stayed
  byte-exact. The P15 language reset did not recur.
- All seven original local media files, 183,017 bytes in total, remained exact.
- Commands, preparations, members and resources remained zero.

Screenshots were visually inspected for Calls All/Missed, the New Call picker,
the synthetic image with the upward arrow, the returned media picker and the
final chat list. No unexpected layout change was observed in these states.
This is not a full-screen pixel-parity assertion or coverage of all themes,
devices, layouts and dynamic states.

Private qualification-review SHA-256:
`254c30c83c12fae6538e1d6dcd662b4755cf6d70910296f3ce0aa8077b107525`.
Initial failed outcome:
`a735fa06c3a7ad8e69a6e460575344a2c6c56f23f4a0e8ab5d858eded04eb34b`.
Calls/language retry outcome, retaining its gallery failure:
`a71e79b3dc55bac32425974fa3a8b821f1aaab63df06272f3089e54f709c8f44`.
Final scoped gallery outcome:
`e60b4b069651e4f32696a78795ed8a4ab98e1bc6b079de61531b71f11c0228d2`.

## Fresh own-core build and installation, 9 November

After the enrollment-expiry and storage-ownership fixes, the exact 47 Rust source
files were frozen and verified again against their SHA-256 inventory. The native
P16 patch and approval above are unchanged. The new build passes: Rust simulator
archive 33.15 seconds, Bazel 1,339.510 seconds. Strict recursive codesign passes;
the bundle still contains 891 regular files and no symlinks.

- Bundle content: `9405c5c64bf80fe155193165e6122250e9ed28732e5cdc06230990fdd3f2351f`.
- Main executable: `1d1b6ccf5f5c6a633d3c168de992a542bccd489a295ca4eba83d442665396b0b`.
- Simulator Rust archive: `f3d74cb3a042c7fe4bb2aa3f17a00ee9ec8e302c9b9f72c57e7b68dab8474e79`.
- Source freeze: `1de4d399466f1ec39c2209cb71636a672071e426a11cca7061b4658c53a8d54a`.

The complete old app bundle and pre-upgrade app/group snapshots were preserved.
Installation replaced only the app package; no data was reseeded. The first
post-install check failed because the installer relocated the application data
container and the checker still read its old path. No UI case ran on that failed
check, and its FAIL receipt remains unchanged.

Read-only inspection rebound the path through `simctl get_app_container` for the
exact device and bundle. All 65 group files are byte-exact. The 264 app files
match the pre-upgrade snapshot except five observed SplashBoard cache entries:
one old launch snapshot was removed and four appeared, one retaining the old
image hash. All other app files, including Feed SQLite/source data and migration
exports, remain byte-exact. This is **not** all-file equality. The complete new
snapshot, exact five-entry delta, stopped-process check and separate preservation
receipt are retained under `fresh-core-20261109/`; no restore or second install
was used to obtain this result.

The source inventory and new artifact remove the old-build gap. They do not
activate durable auth in the native composition root or qualify a server login.

The same three cases passed on this installed artifact: Calls 26.348 seconds,
language 14.315 seconds and gallery cancellation 34.392 seconds. Each case has
a complete stopped snapshot and the exact preservation checks listed above.
Screenshots were reviewed for Calls, New Call, the group, gallery arrow, returned
picker and final chat list; no unexpected layout change was observed.

The gallery xcresult also attached a delayed **SpringBoard** crash report from
18:04:47.4929 local time, 0.1559 seconds after the Calls tests finished. Its
faulting stack is in `XCTAutomationSession` initialization, before the language
and gallery cases began. This is a real system automation-process failure, not
evidence of a Nexus crash. The precise underlying cause is not established;
the original IPS, logs and independent classification remain preserved.

A fresh single XCTest session then repeated all three unchanged cases on the
same installation, without reseeding or reinstalling: **3 PASS, zero failures,
skips or expected failures**. Calls took 25.542 seconds, gallery 34.150 seconds,
language 13.705 seconds. The SpringBoard PID stayed unchanged; this result has
no crash attachment. Before/after snapshots contain 329 files; history, editor
payloads, `ru-RU`, media and zero-command checks pass again. The gallery and final
chat screenshots were also reviewed. All earlier failures remain in evidence.

Fresh qualification-review SHA-256:
`102a651e1f241251cdd6498c1bd107a6e835ee0241d0a805eb77457d94481dec`.
Single-session outcome SHA-256:
`1e1aa94e43b38eb50ce1d849ae64d73c4ea09c88bce7208661066df1aeb0b109`.
These are scoped touch/installation/preservation checks, not a VoiceOver session,
full visual parity, a send/receive test or connected-release qualification.

## Required follow-up

1. Expose localized close actions in the call and media pickers, preserving
   existing callbacks, geometry and touch behavior.
2. Exclude the offscreen orientation toolbar from accessibility traversal.
   Verify portrait/landscape transitions and genuine VoiceOver activation;
   XCTest label lookup/tap is not that proof.
3. Check an actual keyboard-language change, populated call-list hiding,
   Schedule/Done/disabled toolbar modes and the older gallery fallback.
4. Continue remaining attachment/send routes, iPad and physical-device checks,
   full visual parity and backend interoperability. None is implied by this run.
