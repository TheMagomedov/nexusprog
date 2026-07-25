# Uncovered and Unknown Screen Inventory

This inventory is paired with the exact 49-screen matrix in [`FIGMA_SCREEN_MATRIX.md`](FIGMA_SCREEN_MATRIX.md) and the structured source [`FIGMA_UNCOVERED_SCREEN_INVENTORY_2026-07-19.json`](FIGMA_UNCOVERED_SCREEN_INVENTORY_2026-07-19.json).

## What the 49-screen export actually covers

Although the Figma file contains 33 pages, all 49 top-level 402×874 reference screens come from only four pages:

| Page | Reference screens |
|---|---:|
| General `6016:11367` | 15 |
| Chat List Examples `6420:5304` | 6 |
| Chat Examples `6421:5305` | 21 |
| Gifts Examples `6592:17837` | 7 |

The remaining pages are cover, documentation, assets, materials, emoji/source boards, or reusable component libraries. They must not be counted as additional production screens merely because they contain phone-sized nested layers.

## Reference screens without enabled production backend integration

There are **8**, and all are Bot/Mini App states:

- `6865:14622`, `6865:14645`, `6967:27162`, `6967:27243`, `6967:28977`, `6971:30793`, `6972:31055`, and `6967:28396`.

Typed native bot surfaces exist, but the missing server requirements are documented in `docs/backend/gaps/bot_conversations.md`; production must not fake bot identity, Start, commands, Web Apps, or Mini Apps. These rows are `PARTIAL`, not `NOT_IMPLEMENTED`.

The two in-app GIF/emoji selector states `6974:40673` and `6974:41463` now have dedicated native compact/full implementations. Unicode emoji insertion works; GIF/custom emoji and typed sticker sending remain backend-gated.

The seven gift/profile/crafting states now have a dedicated typed client
implementation in `Sources/NexusProfile/NexusGifts.swift`. Their production
service remains honestly unavailable because the gift economy/backend contract
is still missing; see `docs/backend/gaps/gifts.md`.

There are **8 partial** rows in total, all the bot states listed above. The other 41 rows have native semantic implementations. All 49 remain `VISUAL_REVIEW_REQUIRED` and none is parity `PASS`.

## Existing Nexus product surfaces with no dedicated 402×874 reference

The new folder does **not** include dedicated screen references for the following implemented or partially implemented Nexus surfaces:

- email login, registration, verification-code entry, and account restoration;
- call history;
- active audio/video call UI;
- incoming CallKit presentation;
- story viewer and story creator/editor;
- community creation, editing, invite, and member-management flows;
- profile editor;
- notification settings;
- privacy/visibility settings;
- active devices/sessions;
- appearance, language, and data/storage subpages;
- QR profile;
- subscriptions/billing;
- app lock and blocked users;
- two-step account deletion;
- app-lock startup gate and privacy shield.

These screens cannot honestly receive Figma parity status from this export. They require additional explicit Figma frames or a product-approved adaptation based on the nearest component sets.

## Semantic ambiguities still requiring design/product confirmation

- `Chats - Stories` appears twice (`6801:17401`, `6806:19022`) without a named variant axis.
- `Chats - Personal` appears three times (`6802:19987`, `6842:10336`, `6865:17384`) with content differences but no semantic top-level state names.
- `Chats - Personal - Info` appears twice (`6802:22938`, `6842:11109`) without a named profile/media variant axis.
- Gift screens do not define Nexus naming, ownership rules, economy, privacy, lifecycle, or error behavior.
- The 49-screen export does not itself establish all prototype transitions. Prototype/component interaction indexing is a separate pass from the screen list.

No ambiguity above is silently converted into an invented endpoint, production mock, or parity PASS.
