# Settings / Profile Figma slice — 2026-07-19

## Result

The three Settings/Profile production frames from the structured local handoff
map to one native SwiftUI surface in
`Sources/NexusProfile/NexusFigmaSettingsHome.swift`. It uses real Nexus profile,
privacy, session, notification, data, appearance, language, QR and entitlement
stores. No Figma screenshot is used as runtime UI.

| Figma node | State | Native behavior | Parity |
|---|---|---|---|
| `6802:4522` | Settings / Profile Color | 268 pt branded hero, profile identity, QR/edit controls, eight grouped settings cards | `VISUAL_REVIEW_REQUIRED` |
| `6802:6261` | Settings / Expanded | Avatar tap expands the hero to 464 pt and retains real profile identity | `VISUAL_REVIEW_REQUIRED` |
| `6802:6870` | Settings / Scroll | Scroll offset morphs to a 116 pt compact header with a 54 pt toolbar | `VISUAL_REVIEW_REQUIRED` |

References and honest machine-readable status are stored at:

- `artifacts/visual/settings/6802-4522/light/`;
- `artifacts/visual/settings-expanded/6802-6261/light/`;
- `artifacts/visual/settings-scroll/6802-6870/light/`.

No state is marked `PASS`: accepted post-change simulator captures and pixel
diffs do not yet exist. The older files under the Expanded directory are marked
stale in its `report.json` and are not parity evidence.

## Structured geometry retained in code

- reference canvas `402 × 874`;
- regular hero `268` pt, expanded hero `464` pt;
- compact header `116` pt with a `54` pt toolbar;
- content inset `16` pt, card width `370` pt and radius `26` pt;
- row height `52` pt, section gap `24` pt and first-section inset `16` pt;
- eight groups with row counts `2, 1, 1, 1, 4, 6, 3, 3`.

The geometry is centralized in `ProfileSettingsFigmaMetrics`; invalid negative
row counts fail closed to zero.

## Functional integration

- Profile display, avatar upload/history, profile edit, QR, sessions/devices,
  privacy, cache ownership, appearance, language and entitlements use existing
  typed stores and confirmed contracts.
- Recent Calls routes to the existing Calls tab through the app shell.
- The Gifts row now routes to `NexusGiftsView` with a state-owned
  `NexusGiftsStore(service: ProductionGiftService())` and the stable server
  `UserID` (username is used only as a defensive fallback for malformed empty
  IDs).
- `ProductionGiftService` remains fail-closed because the gifts/economy backend
  contract is missing. It shows an explicit unavailable state and never enables
  the DEBUG fixture automatically.
- Emoji status is fail-closed: it remains visible in the Figma position but no
  unrelated plain-text status endpoint is presented as an emoji-status API.
- Other unverified actions surface an explicit unavailable explanation instead
  of returning fake production success.

The Gifts destination and settings rows preserve 44 pt or larger hit targets,
combined VoiceOver labels, an explicit navigation hint, Dynamic Type handling,
Reduce Motion behavior and hidden hit testing for decorative overlays.

## Verification

- `swift build --target NexusProfile`: **PASS**.
- `swift test --skip-build --filter ProfileWireAndRequestTests`: **PASS**, 29/29.
- `swift test --skip-build --filter 'ProfileSettingsFigmaMetricsTests|NexusGiftsTests'`:
  **PASS**, 8/8 (3 Settings geometry + 5 Gifts safety/geometry).
- Slice total: **37/37 tests passed**.

A fresh unscoped `swift test` was attempted, but the shared working tree was in
the middle of parallel edits in `NexusCommunities` and `NexusMessaging`; their
missing symbols stopped the package-wide build before tests. The independently
compiled `NexusProfile` target is green, and the already-built selected test
product is green. This report does not misattribute those external errors to
Settings/Profile.

## Deterministic recapture

Base launch arguments:

`--nexus-ui-preview --nexus-ui-preview-settings --nexus-ui-preview-light`

After launch:

1. Capture node `6802:4522` without interaction.
2. Tap the central avatar and capture node `6802:6261`.
3. Relaunch, scroll past the regular hero until the compact toolbar is fully
   visible, and capture node `6802:6870`.
4. Generate unmasked `actual.png`, `diff.png`, `overlay.png` and measured
   `report.json`; only measured results may promote parity to `PASS`.

## Remaining server capability gaps

- emoji/custom status model and mutations;
- multi-account lifecycle and account switching contract;
- wallet/economy and Nexus Stars ledger;
- gifts catalog, ownership, transfer, visibility and crafting contracts;
- canonical Saved Messages route and chat-folder CRUD/sync;
- server-managed help/FAQ/product-feature content, if those are not bundled.

These remain explicit gaps; none is hidden behind a production mock.
