# Figma parity report

Snapshot: 2026-07-19.

## Result

The structured export is indexed, but visual 1:1 is **not yet proven**.

| Metric | Result |
|---|---:|
| Indexed Figma pages | 33 |
| Indexed production frames | 49 |
| Rendered references | 49 |
| Swift states marked `IMPLEMENTED` | 41 |
| Swift states marked `PARTIAL` | 8 |
| Parity `PASS` | 0 |
| `VISUAL_REVIEW_REQUIRED` | 49 |

`IMPLEMENTED` means that a native, routed Swift surface exists for the state. It does not mean pixel parity, full backend readiness, or release readiness. The authoritative per-node status is in [FIGMA_SCREEN_MATRIX.md](../figma/FIGMA_SCREEN_MATRIX.md) and its [JSON form](../figma/FIGMA_SCREEN_MATRIX_2026-07-19.json).

## Structured source

- Export: `Telegram-iOS-UI-Kit-Figma-Export-2026-07-19`.
- Document tree: `source/file-full.json`.
- Exact screen set: 49 unique top-level frames at 402×874.
- Rendered source set: 49 PNG files at 582×1274.
- Inventory: 49,770 nodes, 2,067 component records, 398 component-set records, 236 style records and 1,019 raster files.
- Remote Figma MCP was authenticated earlier, but the Starter quota blocked further calls. The complete local structured export is the current reproducible source.
- Figma variables/collections are not present in the export, so full variable-library provenance remains unresolved.

See [FIGMA_ACCESS_REPORT.md](../figma/FIGMA_ACCESS_REPORT.md) and [ASSET_LICENSES.md](../figma/ASSET_LICENSES.md).

## Measured evidence currently available

All measurements below are unmasked and remain `VISUAL_REVIEW_REQUIRED`.

| Figma node/state | Differing-pixel ratio | Similarity | Result |
|---|---:|---:|---|
| `6801:13696` contacts root | 0.100527 | 0.838201 | review required |
| `6802:6261` settings expanded | 0.705765 | 0.563155 | review required |
| `6802:19987` personal conversation | 0.634910 | 0.720091 | review required |
| `6965:20347` group conversation | 0.517818 | 0.760231 | review required |
| `6965:20376` group profile | 0.204213 | 0.820333 | review required |
| `6806:19022` primary chat list | 0.382784 | 0.771196 | review required |
| `6974:40673` compact emoji | 0.9840 | 0.6906 | review required |
| `6974:41463` full emoji | 0.9831 | 0.7276 | review required |
| `7016:16003` attachment sheet | 0.9712 | 0.6224 | review required |

The composer comparisons include intentionally different chat fixtures, wallpaper, keyboard/system chrome and media. Those differences are not masked and therefore cannot be converted into a parity pass.

## Implemented visual slices

- Contacts root: `6801:13696`.
- Settings root, expanded and scrolled states: `6802:4522`, `6802:6261`, `6802:6870`.
- Chat list and its six example states: `6801:17401`, `6806:19022`, `6896:22425`, `6929:28569`, `6916:25064`, `6929:26749`, `6929:29043`, `6929:29611`.
- Personal/group conversation baseline: `6802:19987`, `6842:10336`, `6865:17384`, `6965:20347`.
- Group profile: `6965:20376`.
- Personal/channel information and channel join/subscribed states: `6802:22938`, `6842:11109`, `6972:31153`, `6972:31561`.
- Secret chat, photo/video viewers, message context menus and multi-select: `6967:17466`, `6971:29611`, `6971:30148`, `6967:23320`, `6967:23898`, `6967:21884`.
- Composer states: `6973:36421`, `7016:16003`, `7016:16345`, `6974:40673`, `6974:41463`, `6974:40077`, `6974:37155`.
- Gifts states: all seven nodes `6974:42603` through `6975:47293`; production actions fail closed because the server contract is missing.

The remaining eight `PARTIAL` rows are the Bot/Mini App states. Native typed surfaces exist, but production routing stays backend-gated and no routed visual diff is claimed.

## Required work before any parity PASS

For every node: route deterministic fixtures, capture the matching iPhone Simulator state, normalize only geometry, generate `actual.png`, `diff.png`, `overlay.png` and `report.json`, inspect typography/spacing/icon/material differences, and record an acceptance threshold. System-time or animated-cursor masking may be documented; layout, icons, typography, blur and missing controls may not be masked.

No screen in this report is described as 1:1.
