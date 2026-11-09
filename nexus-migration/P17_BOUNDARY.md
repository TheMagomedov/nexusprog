# P17: navigation and gallery accessibility

Parent checkpoint: `d7be17edb57cf452fb6d9afca6004954b017c8b7`.
Its seven remote checks passed, including the patched E2EE legacy-session test.
The exact P17 approval is [phase17-approval.json](phase17-approval.json), SHA256
`44f8787ee5831a28cb2b6b8cc483c7529d7295fe78eaa53db6536d273637b4e7`.

This changes accessibility metadata and activation of existing controls in five
native files. It does not switch authentication, account storage, message
authority, E2EE or backend routes. Frames, icons, visual styles, touch callbacks
and animation parameters are unchanged in the reviewed source delta.

| Source | Change |
| --- | --- |
| `NavigationBarImpl.swift` | Pass the current localized Close label to the existing close item |
| `NavigationButtonNode.swift` | Set metadata on the actual UIKit backing view, preserve disabled traits and baseline metadata, activate the existing callback only while enabled and visible |
| `MediaPickerScreen.swift` | Label the existing root Close and selected-media Back controls |
| `TGMediaPickerGalleryInterfaceView.m` | Exclude the inactive portrait/landscape toolbar from accessibility traversal |
| `MediaPickerPhotoToolbarView.swift` | Localize Cancel/Back and separate inner transition visibility from outer orientation visibility |

The canonical patch SHA256 is
`571c2a1345490d1b609db1c50f27b77e0c987b24e7a757ec84d5e00d7a7dd49b`.
Only that patch and the native replay workflow are new protected-root exceptions.
The native gitlink, earlier approvals, dependency graph, E2EE update and shared
Swift/Rust source snapshot remain pinned. HEAD, index and working-tree states
are checked independently; each snapshot must contain one coherent generation
of the patch/workflow pair.

## Evidence completed before app runtime qualification

- Exact P6–P17 historical replay, current native worktree and shared source
  snapshot: PASS.
- Historical boundary tests: 98 PASS; security boundary: 18 PASS; P17 boundary:
  18 PASS; source extraction: 25 PASS.
- Actual UIKit component tests: the original version ran nine cases with seven
  failures and two passes; the replacement ran the same nine cases with nine
  passes, zero failures and zero skips.
- The component tests call `UIView.accessibilityActivate()` through the real
  backing-view bridge and verify the owner callback, initialization, disabled
  state, ancestor visibility, detachment, item reuse and localized metadata.

Initial component runs compiled but executed zero tests because test-bundle
loading deadlocked during framework initialization. Those failed attempts and
thread samples remain private evidence. The successful synthetic host links the
unchanged UI framework normally, and its test bundle imports the host's symbols.
No component implementation or assertion was weakened. The successful harness
contains no private-framework preload or constructor shim and is not shipped.

Private evidence lives under `.local/phase17-accessibility-20261109/` and
`.local/phase17-integration-20261109/`. The previous P16 app was copied and all
891 files verified before the next build; its content SHA256 is
`9405c5c64bf80fe155193165e6122250e9ed28732e5cdc06230990fdd3f2351f`.

## Remaining qualification

The full native build and existing-installation upgrade passed. Actual app
testing passed media root Close and the portrait preview's unique exposed pair,
but failed Calls Close and the landscape expectation. The visible Calls close
icon remains unnamed in the full container path; the preview stayed portrait.
History, drafts, queue, attachments and Feed files were preserved. Exact results
and the separate Simulator automation crash are recorded in
[PHASE17_VERIFICATION.md](PHASE17_VERIFICATION.md).

Selected-media entry requires an observed control; missing automation selectors
cannot be treated as a passed scenario. The full navigation-container fix,
orientation/transition coverage and selection continuity remain required.

Component tests do not establish full-app layout parity, VoiceOver traversal,
transient animation behavior or physical-device/iPad coverage. No full P17
runtime, TestFlight or release completion is claimed by this source approval.
