# Composer Figma slice — 2026-07-19

## Structured references

Source: `/Users/amirmagomedov/Desktop/Telegram-iOS-UI-Kit-Figma-Export-2026-07-19/source/file-full.json`.

| Node | State | Verified geometry |
|---|---|---|
| `6973:36421` | Idle | 402×874 screen; `6036:2594` write bar 402×74; 28 pt horizontal inset; 4/28 pt vertical insets; 42 pt controls; 6 pt gaps |
| `6974:37155` | Typing | `6036:2606`; 42 pt field/control base and 44×36 send capsule; reference frame includes the native keyboard |
| `7016:16003` | Attachment inspector | `7016:15910`; visible sheet begins at y=279 and is 595 pt high |
| `7016:16345` | Attachment stacked | `7016:15822`; 402×802 sheet over the 402×874 screen |
| `6974:40673` | Emoji compact | `6438:20837` selector clipped to 346 pt below the 54 pt write bar |
| `6974:41463` | Emoji full | selector 401×758 below the 54 pt write bar; chat toolbar/timeline are replaced |
| `6974:40077` | Video message | `6036:2631` 402×128 recording write bar and full-screen circular capture surface |

## Implemented production behavior

- `ComposerAccessoryStateMachine` owns mutually exclusive transient attachment/emoji presentation.
- A single tap morphs between the emoji button and the native-keyboard button; it never starts capture or mutates the persisted domain model.
- Compact and full emoji surfaces use the Figma dimensions, local category/search state, Unicode-safe insertion/backspace, vertical-dominance gesture policy, Reduce Motion, and explicit accessibility actions.
- GIF/sticker labels remain visibly unavailable. They do not return fake success because typed GIF/sticker send contracts have not been verified.
- Attachment presentation uses the 595 pt Figma inspector detent and a full detent, while preserving the real PhotosPicker, document importer, AVFoundation voice recorder, video-note recorder, staging, upload, and optimistic send path.
- The attachment sheet deliberately does not draw fake recent-media thumbnails. A real thumbnail rail requires a permission-aware `PHPhotoLibrary` projection and multi-selection/album domain model.
- Video-note capture now uses a full-screen material backdrop, a large circular native camera preview, bounded progress, cancel/lock guidance and the existing real finish/upload path.
- Unsupported pause/resume, camera switching and flash actions are not displayed as working controls.

## Regression coverage

- short tap still toggles microphone ↔ video-note mode;
- hold/cancel/finish remains capability- and send-policy-gated;
- emoji compact/full/keyboard transitions are deterministic;
- attachment presentation dismisses emoji state;
- horizontal category scrolling cannot expand/dismiss the panel;
- deliberate vertical drags expand, collapse or dismiss with matching VoiceOver custom actions.

## Verification

- `swift build --target NexusMessaging`: PASS.
- `swift test --filter Composer`: PASS, 10 tests across 2 suites, 0 failures.
- iPhone 17 Pro Simulator Debug build (`Nexus`, iOS 26.5): `BUILD SUCCEEDED` using `/private/tmp/nexus-composer-figma`.
- Deterministic iPhone 17 Pro captures and unmasked pixel diffs were generated for the compact emoji, full emoji and attachment states:
  - `artifacts/visual/composer-emoji/6974-40673/light/report.json`: perceptual similarity `0.6906`, differing-pixel ratio `0.9840`;
  - `artifacts/visual/composer-emoji-full/6974-41463/light/report.json`: perceptual similarity `0.7276`, differing-pixel ratio `0.9831`;
  - `artifacts/visual/composer-attachment/7016-16003/light/report.json`: perceptual similarity `0.6224`, differing-pixel ratio `0.9712`.
- Every artifact directory contains `reference.png`, `actual.png`, `diff.png`, `overlay.png`, and `report.json`.
- Pixel parity remains `VISUAL_REVIEW_REQUIRED`. The comparison is intentionally strict and unmasked; reference fixtures, wallpaper, keyboard/system chrome and the current Nexus chat fixture differ, so these measurements do not justify a `PASS` claim.

## Confirmed missing contracts/capabilities

- typed GIF message send/search contract;
- typed sticker/custom-emoji asset contract;
- atomic multi-item album/stack send and edit contract;
- resumable/background media upload;
- video-note segment pause/resume policy;
- safe camera-switch/flash recording product requirements.
