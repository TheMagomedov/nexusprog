# Gifts Figma slice — 2026-07-19

## Result

The seven production frames on the `Gifts Examples` page now map to one typed
SwiftUI feature in `Sources/NexusProfile/NexusGifts.swift`. The implementation
contains gallery, standard detail, collectible detail, owned actions, crafting
and four-item crafting-selection states. It does not ship the unlicensed gift
raster artwork from the Community file; the same composition is represented by
Nexus-owned gradients and SF Symbols.

| Figma node | State | Swift state | Reference | Parity |
|---|---|---|---|---|
| `6974:42603` | another profile / gallery | `strangerGallery` | `artifacts/visual/gifts/6974-42603/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |
| `6975:43555` | standard gift detail | `strangerDefaultDetails` | `artifacts/visual/gifts/6975-43555/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |
| `6975:43813` | collectible gift detail | `strangerCollectibleDetails` | `artifacts/visual/gifts/6975-43813/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |
| `6975:44522` | own profile / gallery | `ownGallery` | `artifacts/visual/gifts/6975-44522/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |
| `6975:45744` | owned gift / actions | `ownedDetails` | `artifacts/visual/gifts/6975-45744/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |
| `6975:46653` | crafting / one item | `craftDefault` | `artifacts/visual/gifts/6975-46653/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |
| `6975:47293` | crafting / four items | `craftSelection` | `artifacts/visual/gifts/6975-47293/light/reference.png` | `VISUAL_REVIEW_REQUIRED` |

## Structured geometry retained in code

- canvas `402 × 874`;
- toolbar `y=62`, `h=54`;
- folder control `x=16`, `y=116`, `w=370`, `h=41`;
- filters `y=167`, `h=29`;
- grid `y=212`, inset `16`, three cards `116.666664`, spacing `10`;
- bottom CTA `x=28`, `y=794`, `w=346`, `h=52`;
- detail sheets `x=6`, `w=390`;
- sheet heights: standard `502`, collectible `606`, owned `670`, craft `618`.

## Architecture and safety

- Stable server IDs back every row and craft selection; array indices are not IDs.
- `GiftService` owns all remote capabilities.
- `ProductionGiftService` is fail-closed and always returns explicit
  `GiftServiceError.unavailable` because no Nexus contract was found.
- `MockGiftService` and `GiftFixtures` compile only under `DEBUG`.
- Craft selection deduplicates IDs and caps the destructive operation at four.
- Mutating service methods require an idempotency key.
- Loading, empty, unavailable and generic failure states are rendered.
- Buttons have labels, minimum hit targets and Reduce Motion behavior.
- No Community gift bitmap is linked into the app target.

## Verification

- `swift build --target NexusProfile`: PASS.
- `swift test --filter NexusGiftsTests`: PASS, 5/5 tests.
- Simulator capture/diff: pending integration into an app route; status remains
  `VISUAL_REVIEW_REQUIRED`, never manually promoted to PASS.

## Backend blocker

There is no verified gifts/economy/crafting contract in the supplied backend
handoff. Production UI therefore shows a truthful unavailable state. The exact
capability request is in `docs/backend/gaps/gifts.md`.
