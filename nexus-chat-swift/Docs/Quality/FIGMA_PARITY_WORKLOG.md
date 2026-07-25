# Figma Parity Worklog

## 2026-07-18 — conversation vertical slice `6802:19987`

Status: `VISUAL_REVIEW_REQUIRED`.

Implemented from structured Figma metadata:

- 402×874 reference geometry;
- toolbar `6064:8769`: 54 pt total height, 16 pt horizontal controls,
  44 pt glass controls and centered typed identity surface;
- write bar `6036:2594`: 74 pt total height, 28 pt horizontal inset,
  42 pt controls and 6 pt spacing;
- text bubbles `6771:7157` / `6786:8283`: SF Pro-compatible 17 pt
  message type and 8×4 pt content padding;
- background instance `6802:20408`: exact solid color and three affine
  radial paint bases, including the Figma `LIGHTEN` layer;
- Debug-only deterministic route and light color-scheme argument. Neither
  bypasses production authentication or networking in Release.

Evidence:

- [normalized Figma reference](../../artifacts/visual/conversation-personal/6802-19987/light/reference.png)
- [Simulator actual](../../artifacts/visual/conversation-personal/6802-19987/light/actual.png)
- [pixel diff](../../artifacts/visual/conversation-personal/6802-19987/light/diff.png)
- [50/50 overlay](../../artifacts/visual/conversation-personal/6802-19987/light/overlay.png)
- [metrics](../../artifacts/visual/conversation-personal/6802-19987/light/report.json)

Measured without masks:

- differing pixel ratio: `0.634910`;
- mean absolute error: `45.931955`;
- RMSE: `71.376884`;
- similarity proxy: `0.720091`.

This result is not a parity pass. The reference uses different deterministic
message/media fixtures and the exact `Toys` pattern asset is unavailable. Raw
component `1917:9813` has a vector child but no geometry-path payload or binary
export, so recreating it from bounds would fabricate the design. The current
SF Symbols pattern is an explicitly temporary, non-production-parity surrogate.

Verification after the implementation:

- Swift package build: PASS;
- iOS Simulator Debug build: PASS;
- tests: `372/372` PASS (`41` XCTest + `331` Swift Testing);
- `Tools/VisualDiff/main.swift`: compiled and produced all four images plus
  `report.json`.

## 2026-07-19 — group conversation vertical slice `6965:20347`

Status: `VISUAL_REVIEW_REQUIRED`.

The group conversation now reuses the measured 402×874 conversation shell,
toolbar and composer geometry instead of maintaining a visually divergent
screen. Tapping the group identity routes to the server-backed community
profile through the authoritative chat/community identifier. The route does
not synthesize a community, member count or permission when the backend has not
provided one.

Evidence:

- [normalized Figma reference](../../artifacts/visual/conversation-group/6965-20347/light/reference.png)
- [Simulator actual](../../artifacts/visual/conversation-group/6965-20347/light/actual.png)
- [pixel diff](../../artifacts/visual/conversation-group/6965-20347/light/diff.png)
- [50/50 overlay](../../artifacts/visual/conversation-group/6965-20347/light/overlay.png)
- [metrics](../../artifacts/visual/conversation-group/6965-20347/light/report.json)

Measured without masks:

- differing pixel ratio: `0.517818`;
- mean absolute error: `33.811460`;
- RMSE: `61.141199`;
- similarity proxy: `0.760231`.

This is not a parity pass. Group authors now render from a single coalesced,
chat-scoped `GET /chats/{id}/members` projection; the current member directory
wins over optional bounded sender name/avatar snapshots preserved with each
message. A member-directory outage is additive and never hides the timeline,
and no per-message `/users/{id}` fan-out was introduced. Poll, sticker and media
fixtures still differ, and the exact `Toys` vector is absent from the handoff.
Those remaining gaps stay explicit instead of being hidden with hardcoded
production values.

Verification:

- Swift package build: PASS;
- iOS Simulator Debug build: PASS;
- tests: `393/393` PASS (`49` XCTest + `344` Swift Testing);
- measured visual evidence generated with zero masked regions.

## 2026-07-19 — group profile vertical slice `6965:20376`

Status: `VISUAL_REVIEW_REQUIRED`.

Implemented from the rendered frame and structural metadata:

- the 328 pt Figma expanded toolbar split into the system 62 pt status region
  and a native 266 pt content header;
- 104 pt avatar, 28/34 title and 15/20 subtitle metrics;
- 370×60 four-slot action rail and a 370×41 segmented content control;
- 26 pt grouped member surface, 52 pt member rows and 42 pt avatars;
- custom back control, member search, accessibility targets and Reduce Motion;
- authoritative community/member loading and existing permission-gated
  chat/join/edit/invite/add/leave/delete operations remain connected.

Evidence:

- [normalized Figma reference](../../artifacts/visual/community-group-profile/6965-20376/light/reference.png)
- [Simulator actual](../../artifacts/visual/community-group-profile/6965-20376/light/actual.png)
- [pixel diff](../../artifacts/visual/community-group-profile/6965-20376/light/diff.png)
- [50/50 overlay](../../artifacts/visual/community-group-profile/6965-20376/light/overlay.png)
- [metrics](../../artifacts/visual/community-group-profile/6965-20376/light/report.json)

Measured without masks:

- differing pixel ratio: `0.204213`;
- mean absolute error: `13.927892`;
- RMSE: `45.815132`;
- similarity proxy: `0.820333`.

The screen is not marked PASS. The Figma reference contains unlicensed/missing
sticker avatars, a server aggregate online count, video-chat/mute actions and
Media/Files/Music/Voice datasets that are not present in the verified backend
contract. Production displays only confirmed operations and data; the
deterministic screenshot fixture is compiled under `DEBUG` and all its mutation
methods fail explicitly instead of returning fake success.

Verification:

- Swift package build: PASS;
- iOS Simulator Debug build: PASS;
- `NexusCommunitiesTests`: `35/35` PASS during the implementation slice;
- full package regression: `393/393` PASS (`49` XCTest + `344` Swift
  Testing), including fail-closed community/sender-directory tests.

## 2026-07-19 — chat list vertical slice `6806:19022`

Status: `VISUAL_REVIEW_REQUIRED`; the 2026-07-19 full export supplied the
previously missing rendered reference for this node.

Implemented from structural metadata:

- unified 52 pt title, optional 101 pt expanded-story slot and 51 pt folder
  region instead of placing stories/folders inside independently scrolling list
  rows;
- visible compact story slot backed by the real stories store;
- 370×41 folder rail, 35 pt items and 14 pt labels;
- 78 pt chat rows, 62 pt avatar region, x=82 content/separator origin and
  17/15/14 typography;
- light pinned surface `#F2F2F7`;
- inline Archive row only when the bounded real archive projection contains
  data, with rollback after a rejected archive mutation;
- native swipe actions retained, stable row IDs and hit targets preserved.

Evidence:

- [Figma reference](../../artifacts/visual/chat-list/6806-19022/light/reference.png)
- [Simulator actual](../../artifacts/visual/chat-list/6806-19022/light/actual.png)
- [pixel diff](../../artifacts/visual/chat-list/6806-19022/light/diff.png)
- [50/50 overlay](../../artifacts/visual/chat-list/6806-19022/light/overlay.png)
- [evidence report](../../artifacts/visual/chat-list/6806-19022/light/report.json)
- [interaction test report](CHAT_LIST_REGRESSION_TEST_REPORT.md)

Measured without masked regions at the Simulator's 1206×2622 output:

- differing-pixel ratio at threshold 12: `0.382784`;
- mean absolute error: `23.791526`;
- RMSE: `58.345075`;
- normalized perceptual similarity: `0.771196`.

The remaining delta includes intentionally different Nexus fixtures/branding,
the reference's exported device bezel and real content-density differences;
it is not a parity PASS. The real `NexusUITests` target reports one smoke PASS,
one explicit SKIP for an unqueryable physical native-swipe disclosure state
and zero failures.
