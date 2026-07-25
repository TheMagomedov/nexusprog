# Messaging, media viewer and context-menu parity

Date: 2026-07-19

Implementation status: `IMPLEMENTED`

Visual status: `VISUAL_REVIEW_REQUIRED`

This slice uses the structured export at
`Telegram-iOS-UI-Kit-Figma-Export-2026-07-19`. Reference images are copied
under `artifacts/visual/messaging/<node>/reference.png`. No node is marked
`PASS` until a deterministic simulator capture, normalized diff and overlay
have been produced.

| Figma node | State | Implemented behavior | Status |
| --- | --- | --- | --- |
| `6967:17466` | Secret chat | Secret lock in the identity capsule; existing secret-chat plaintext/reaction/search/capture restrictions remain fail-closed. | `IMPLEMENTED / VISUAL_REVIEW_REQUIRED` |
| `6971:29611` | Native video viewer | Full-screen native player, shared single `AVPlayer`, 64/92/64 playback controls, scrubber, thumbnail rail, local-file share/save/delete actions. | `IMPLEMENTED / VISUAL_REVIEW_REQUIRED` |
| `6971:30148` | Native photo viewer | Full-screen native viewer, pinch/pan/double-tap zoom, thumbnail rail, local-file share/save/delete actions. | `IMPLEMENTED / VISUAL_REVIEW_REQUIRED` |
| `6967:23320` | Incoming context menu | 354 x 46 reaction bar and 238 pt typed menu with Reply, Copy, Pin, Forward, Delete, separator and Select. | `IMPLEMENTED / VISUAL_REVIEW_REQUIRED` |
| `6967:23898` | Outgoing context menu | Sender variant adds Edit in the exact Figma action order. | `IMPLEMENTED / VISUAL_REVIEW_REQUIRED` |
| `6967:21884` | Multi-select mode | Stable client-ID selection, 54 pt edit header, selected count, visible selection controls, bulk copy/delete and cancellation. | `IMPLEMENTED / VISUAL_REVIEW_REQUIRED` |

## Verified geometry

- Context reaction bar: `354 x 46`.
- Context action menu: `238 pt` wide; `40 pt` action rows; `10 pt` top and
  bottom insets; `21 pt` separator slot.
- Multi-select toolbar: `54 pt` high starting below the `62 pt` status area;
  content ends at `y = 800`; bottom action area is `74 pt` high.
- Video viewer controls: `64 / 92 / 64 pt`; thumbnail rail `46 pt` high;
  slider region `58 pt` high; bottom action area `74 pt` high.
- Photo viewer thumbnail rail: `46 pt`; bottom action area `74 pt`.

## Security and backend behavior

- Protected and view-once media cannot open, save or share through the ordinary
  viewer policy.
- Remote media URLs, including signed capability URLs, are never copied as
  message export text.
- Share/save first use the existing media preparation service and accept only
  an app-owned validated local file.
- Save requests Photos add-only authorization; the app already declares
  `NSPhotoLibraryAddUsageDescription`.
- Delete/edit/reply/pin/forward keep the existing verified `MessagingStore`
  paths. Production actions are not replaced by mock success.
- Selection is keyed by immutable `ClientMessageID`, not row index.

## Honest remaining gaps

- Node `6967:17466` depicts a ready E2EE/self-destruct session. The current
  native contract exposes only the fail-closed `secretRequiresE2EE` state; no
  verified client readiness or self-destruct timer contract is available in
  this module, so plaintext sending and a fabricated `1m` control were not
  enabled.
- The Figma viewer carousel shows adjacent assets. Current backend/domain input
  provides a single message attachment to this surface; the rail therefore
  represents the current asset only.
- Multi-message forwarding has no verified batch contract. Bulk forwarding is
  not presented as a false production success.
- Exact visual parity remains pending simulator reference/actual/diff capture.

## Verification

- `swift build --target NexusMessaging`: PASS.
- `swift test --filter MessageInteractionModelsTests`: 4/4 PASS.
- `swift test --filter NexusMessagingTests`: 97/97 PASS.

Primary implementation:

- `Sources/NexusMessaging/NexusConversationView.swift`
- `Sources/NexusMessaging/MessageInteractionModels.swift`
- `Sources/NexusMessaging/MessagingContracts.swift`
- `Tests/NexusMessagingTests/MessageInteractionModelsTests.swift`
