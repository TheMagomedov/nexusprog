# VS-01 Conversation — exact Figma metrics

This document is the human-readable extraction for conversation screen `6802:19987`. The complete machine-readable values are in [CONVERSATION_METRICS.json](./CONVERSATION_METRICS.json).

## Evidence and rules

- Figma file key: `E5yMyGPxRxBSmCxSZ672kU`.
- Structured source: `/Users/amirmagomedov/Desktop/NexusFigmaHandoff/raw/file.json`.
- Source SHA-256: `821048f49db45f02316a44e4d506b70695586b597c88e65204a8273ff66da159`.
- Node ancestry was cross-checked against `index/nodes.json` and `index/children-by-parent.json`.
- All measurements below are Figma points from `absoluteBoundingBox` unless explicitly described as local.
- Local screen coordinates are `absolute - (-15, 1414)`.
- Component-set annotation backgrounds and dashed borders are documentation chrome, not production UI.
- No geometry, paint, effect, type metric, or state was inferred from a screenshot.

## Critical findings

1. `6802:19987` is the exact `Chats - Personal` frame on page `6016:11367` (`􀇶 General`), sized `402 × 874`.
2. The screen has one exact background instance: `6802:20408` → `1919:222`.
3. There is **no date-separator node** in this screen. All `1,009` descendants were checked: no node named `Date` and no instance of `6133:11652` exists under `6802:19987`.
4. The canonical reusable date component exists elsewhere as `6133:11652`; its exposed example instance is `6133:11908`. It is documented below for future states, but must not be claimed as present in this frame.
5. The exact toolbar instance is `6802:20320` → `6064:8769`. The spelling `Toobar` is preserved because it is the raw Figma name.
6. The exact idle composer is `6802:20291` → `6036:2594`.
7. The toolbar and composer share component `6022:1596` for the layered glass surface. Its fills, shadow, and `GLASS` effect are not generic material approximations.

## Screen shell

| Node | Role | Absolute bounds | Local bounds | Important metrics |
|---|---|---:|---:|---|
| `6802:19987` | Root `Chats - Personal` | `(-15, 1414, 402, 874)` | `(0, 0, 402, 874)` | Radius `44`; smoothing `0.6000000238418579`; black fill; `clipsContent=false` |
| `6802:19988` | Screen container | `(-15, 1414, 402, 874)` | `(0, 0, 402, 874)` | Vertical; top `116`; bottom `74`; gap `10`; radius `44`; clips |
| `6802:19989` | Content Area | `(-15, 1530, 402, 684)` | `(0, 116, 402, 684)` | Vertical scrolling; bottom aligned; L/R `4`; T/B `8`; gap `4`; does not clip |
| `6802:19998` | Top soft scroll edge | `(-15, 1414, 402, 116)` | `(0, 0, 402, 116)` | Progressive background blur `10` |
| `6802:19999` | Bottom-positioned soft edge | `(-15, 2214, 402, 74)` | `(0, 800, 402, 74)` | Bottom constraint; raw `Edge=Top`; progressive background blur `10` |
| `6802:20320` | Top toolbar | `(-15, 1476, 402, 54)` | `(0, 62, 402, 54)` | Component `6064:8769` |
| `6802:20291` | Write Bar | `(-15, 2214, 402, 74)` | `(0, 800, 402, 74)` | Component `6036:2594`; state `Idle` |
| `6802:20003` | Status bar | `(-15, 1414, 402, 62)` | `(0, 0, 402, 62)` | Time `9:41`; iPhone 16 Pro/Max size variant |
| `6802:20002` | Home Indicator | `(-15, 2254, 402, 34)` | `(0, 840, 402, 34)` | Raw node is hidden |
| `6802:20004` | Bezels | `(-15, 1414, 402, 874)` | `(0, 0, 402, 874)` | `Iphone 17 pro`; `Show Screen=false`; outside stroke `18` |

The root render bounds are `(-39, 1391, 450, 920)`. The screen container fill is solid white bound to `VariableID:6023:1903`; the background instance overlays it.

### Progressive scroll-edge effect

Both edge instances use component `6022:909` and this exact effect:

- Type: `BACKGROUND_BLUR`.
- Blur type: `PROGRESSIVE`.
- Start radius: `0`.
- Start offset: `(0.5, 1)`.
- End offset: `(0.5, 0)`.
- Radius: `10`.
- Radius variable: `VariableID:6022:916`.

Do not silently flip the bottom instance based on its placement: raw structured data still reports `Edge=Top` and contains no rotation transform.

## Conversation background

`6802:20408` is locked and absolutely positioned at `(-15, 1414, 402, 874)`. It is an instance of `1919:222`, with:

- `Theme=Light`.
- `Type=Default`.
- `Show Overlay=false`.
- `Show Blur=false`.
- Fill style `1985:11059`.
- Pattern instance `I6802:20408;6020:6762` → `1917:9813`, variant `Background=Toys`, bounds `(-68, 1414, 507, 873)`.

The background has four ordered fills:

| Order | Type / blend | Exact color or stops |
|---:|---|---|
| 1 | Solid / `NORMAL` | RGBA `(0.572549045085907, 0.7176470756530762, 0.5333333611488342, 1)` |
| 2 | Radial / `LIGHTEN` | `(0.8392156958580017, 0.8470588326454163, 0.5882353186607361, 1 → 0)` |
| 3 | Radial / `NORMAL` | `(0.8588235378265381, 0.8666666746139526, 0.7450980544090271, 1 → 0)` |
| 4 | Radial / `NORMAL` | `(0.47058823704719543, 0.6392157077789307, 0.5372549295425415, 1 → 0)` |

The exact gradient handles and stop positions are preserved in the JSON. The node has no stroke and no effect.

## Messages present in the screen

The content area contains eight outer rows. Every outer row is an instance of `6133:11715`, width `394`, x `-11`.

| Outer node | y / h | Inner message component | Sender | Type | Fixture text |
|---|---:|---|---|---|---|
| `6802:22026` | `1433 / 207` | `6772:32977` | Incoming | Map | `I hope you like it 🫣` |
| `6808:4557` | `1644 / 46` | `6786:8283` | Outgoing | Text | `Send a dice emoji to roll a die!` |
| `6807:21050` | `1694 / 112` | `6773:5197` | Incoming | Sticker - Emoji | `Advance to Illinois Ave. If you pass Go, collect coffee` |
| `6808:4158` | `1810 / 64` | `6786:8283` | Outgoing | Text | Same Monopoly fixture text |
| `6802:21897` | `1878 / 32` | `6771:7157` | Incoming | Text | `Passed! ` |
| `6802:20926` | `1914 / 220` | `6773:2836` | Incoming | Video | — |
| `6802:21289` | `2138 / 32` | `6786:8283` | Outgoing | Text | `Okay` |
| `6807:20630` | `2174 / 32` | `6786:8283` | Outgoing | Text | `Wait for me there.` |

The first message renders above the nominal content-area y because the bottom-aligned content frame has `clipsContent=false`. Preserve that behavior when comparing the reference state.

## Date separator

### Screen evidence

Date separator in `6802:19987`: **absent**.

The only nodes named `Separator` under this screen belong to the hidden `Under ToolBar` branch. They are `370 × 1` instances of `6023:2014`; they are not message-date separators. The toolbar property `Show Under ToolBar#6342:12=false` is authoritative.

### Canonical reusable component

For another conversation state that explicitly includes a date separator, use `6133:11652`:

| Metric | Exact value |
|---|---|
| Size | `47 × 24` |
| Layout | Horizontal hug, centered |
| Padding | L/R `6`, T/B `3` |
| Gap | `10` |
| Radius | `1000` |
| Background | `6784:4555` → `6782:13299`, `Mode=Light` |
| Background fill | Black, `OVERLAY`, opacity `0.30000001192092896` |
| Effect | `BACKGROUND_BLUR`, radius `150` |
| Label | `6133:11648`, `35 × 18` |
| Label type | SF Pro Semibold, weight `590`, `13`, line `18`, tracking `-0.07999999821186066` |
| Label color | White, `VariableID:6022:2237` |
| Text style | `6016:23464` |

The exposed example instance `6133:11908` is `47 × 24` at `(197.5, 80)` elsewhere in the kit.

## Toolbar: component `6064:8769`, instance `6802:20320`

The parent component set is `6064:8770`, exact name `Toobar - Top - Profile`. Its `Type` axis contains `Default`, `In Chat`, `Expanded`, `Scroll`, `Edit`, and `Profile Color`.

### Root geometry

| Source | Bounds | Render bounds | Layout |
|---|---:|---:|---|
| Component `6064:8769` | `(5260, 92, 402, 54)` | `(5240, 60, 442, 124)` | Vertical hug; center cross-axis; L/R `16`; bottom `10`; gap `10` |
| Instance `6802:20320` | `(-15, 1476, 402, 54)` | `(-39, 1444, 450, 124)` | Same metrics |

The component root itself has no fill, stroke, or effect. The glass is nested in control backgrounds.

### Instance state

- `Type=In Chat`.
- `Show Pinned Music=true`.
- `Show Trailing Button=true`.
- `Show Profile Symbols=true`.
- `Show Premium Status=true`.
- `Show Major Badge=false`.
- `Show Secret Chat=false`.
- `Show Rating=false`.
- `Show Under ToolBar=false`.
- `Show Verifed Badge=false` — spelling is exact.
- Profile symbol swap value: `6614:21737`.

### Visible control geometry

| Node | Bounds | Notes |
|---|---:|---|
| Title and Controls | `(1, 1476, 370, 44)` | Horizontal |
| Leading allocation | `(1, 1476, 147, 44)` | — |
| Back glass button | `(1, 1476, 44, 44)` | Component `6036:3519` |
| Center title glass | `(145, 1476, 82, 44)` | — |
| Trailing allocation | `(224, 1476, 147, 44)` | — |
| Trailing glass | `(327, 1476, 44, 44)` | — |
| Avatar | `(330, 1479, 38, 38)` | Component `6256:9574`; `Story=false`; `Size=38px` |

### Typography

| Role | Node / text | Exact type | Fill |
|---|---|---|---|
| Back glyph | `...;6036:3339`, `􀯶` | SF Pro Medium, weight `510`, size `17`, intrinsic line `20.287109375`, SS16 | `LINEAR_BURN`, RGB `0.10196078568696976`, variable `6787:34946` |
| Title | `...;6794:12750`, `Cat` | SF Pro Semibold, weight `590`, size `15`, line `18`, tracking `-0.23000000417232513` | RGB `0.2`, variable `6022:9349` |
| Subtitle | `...;6794:12760`, `last seen just now` | SF Pro Medium, weight `510`, size `12`, line `14` | RGB `0.6000000238418579`, variable `6022:9346` |

The exact text bounds are `17 × 20`, `26 × 18`, and `104 × 14`, respectively.

## Shared glass recipe

Nested component `6022:1596` supplies the visible toolbar and composer surfaces.

### Fill + Shadow layer

Ordered fills:

1. White `NORMAL`, opacity `0.6499999761581421`.
2. RGB `0.8666666746139526`, `COLOR_BURN`.
3. RGB `0.969970703125`, `DARKEN`.

Effect:

- `DROP_SHADOW`.
- Black alpha `0.11999999731779099`.
- Offset `(0, 8)`.
- Radius `40`.
- `showShadowBehindNode=false`.

### Glass Effect layer

- Fill: black `NORMAL`, opacity `0.004000000189989805`.
- Effect: `{ type: GLASS, visible: true }`.
- Corner smoothing: `0.6000000238418579`.

Radii are `296` for toolbar controls and round composer buttons. The center write-bar Fill + Shadow / Glass layers use radius `24`; the wrapping `_Write Bar` instance reports radius `21`.

## Write Bar: component `6036:2594`, instance `6802:20291`

The parent set is `6035:2423`. Its `Type` variants are `Idle`, `Typing`, `Video Message`, `Voice Message`, `Channels`, and `Button`; `Bot Button#6130:45` defaults to `false`.

### Root geometry

| Source | Bounds | Render bounds | Layout |
|---|---:|---:|---|
| Component `6036:2594` | `(1381, 20, 402, 74)` | `(1369, 0, 426, 114)` | Horizontal fixed; bottom aligned; L/R `28`; top `4`; bottom `28`; gap `6` |
| Instance `6802:20291` | `(-15, 2214, 402, 74)` | — | `Type=Idle`; bot button hidden |

### Children

| Element | Component bounds | Instance bounds | State |
|---|---:|---:|---|
| Bot Button | `(1409, 24, 82, 42)` | `(13, 2218, 82, 42)` | Hidden |
| Leading Button | `(1409, 24, 42, 42)` | `(13, 2218, 42, 42)` | Visible |
| `_Write Bar` | `(1457, 24, 250, 42)` | `(61, 2218, 250, 42)` | Visible |
| Trailing Button | `(1713, 24, 42, 42)` | `(317, 2218, 42, 42)` | Visible |

The inner `_Write Bar` instance has `Mode=Light`, `Message=Message`, and all of these optional branches disabled: reply, avatar, symbol 2, send button, left-destruct timer.

### Placeholder and glyphs

- Placeholder bounds: `(70, 2227, 202, 22)`.
- Placeholder type: SF Pro Regular, weight `400`, size `17`, line `22`, tracking `-0.4300000071525574`.
- Placeholder fill: RGB `0.6000000238418579`, variable `6022:9346`, node blend `LINEAR_BURN`.
- Leading/trailing symbol boxes: `36 × 36` at `(16, 2221)` and `(320, 2221)`.
- Symbol font: `iostgico`, size/line `30`.
- Symbol fill: RGB `0.10196078568696976`, `LINEAR_BURN`, variable `6787:34946`.

## Message component set `6771:7156`

### Set metrics

- Name: `Message`.
- Bounds: `(0, 826, 864, 2301)`.
- Grid: `2 × 12`.
- Column gap: `20`; row gap: `20`; padding: `20` on all sides.
- Annotation radius: `18`.
- Annotation fill: RGB `0.41826921701431274`, opacity `0.10000000149011612`, variable `6022:613`.
- Annotation stroke: `(0.08487425744533539, 0.34927886724472046, 0.6538461446762085, 1)`, opacity `0.25`, variable `6022:614`.
- Stroke: inside `1`, dash `[10, 5]`.
- No effect.

Axes:

- `Sender`: `False`, `True`.
- `Message Type`: `Voice`, `Text`, `File`, `Contact`, `Media`, `Message + Caption Above`, `Message + Caption Bottom`, `Map`, `Video`, `Sticker - Emoji`, `Poll`, `Call`.

Root geometry for every variant is width `402`, horizontal gap `6`. Incoming variants use L/R padding `8/24`; outgoing variants use `24/8` and trailing primary-axis alignment.

### Variant matrix

| Message type | Incoming node / h | Outgoing node / h | y |
|---|---:|---:|---:|
| Text | `6771:7157 / 32` | `6786:8283 / 32` | `846` |
| Call | `6973:31766 / 56` | `6973:31794 / 56` | `898` |
| Voice | `6770:4993 / 63` | `6786:8310 / 63` | `974` |
| File | `6772:11600 / 63` | `6786:8334 / 63` | `1057` |
| Contact | `6772:30825 / 125` | `6786:8358 / 125` | `1140` |
| Media | `6772:31435 / 259` | `6786:8382 / 259` | `1285` |
| Caption Above | `6772:32529 / 297` | `6786:8409 / 297` | `1564` |
| Caption Bottom | `6772:32666 / 297` | `6786:8438 / 297` | `1881` |
| Map | `6772:32977 / 154` | `6786:8469 / 154` | `2198` |
| Poll | `6775:16309 / 283` | `6786:8492 / 283` | `2372` |
| Video | `6773:2836 / 220` | `6786:8516 / 220` | `2675` |
| Sticker - Emoji | `6773:5197 / 192` | `6786:8546 / 192` | `2915` |

Incoming x is `20`; outgoing x is `442`. The JSON contains every exact `x/y/width/height` record.

### Text bubble sample

Incoming `6771:7157`:

- Message frame `6771:7159`: `161 × 32`.
- Bubble `6771:7160`: `161 × 32`, inset `1`.
- BG `6771:7161` → `6414:9664`: radius `18`, solid white, variable `6022:2237`.
- Content `6771:7162`: `159 × 30`, L/R `8`, T/B `4`, gap `4`, radius `17`, smoothing `0.6000000238418579`.

Outgoing `6786:8283`:

- Message frame `6786:8285`: `176 × 32`.
- Bubble `6786:8286`: `176 × 32`, inset `1`.
- BG `6786:8287` → `6414:6453`: radius `18`, RGBA `(0.9372549057006836, 0.9960784316062927, 0.8666666746139526, 1)`, variable `6784:4613`.
- Content `6786:8288`: `174 × 30`, L/R `8`, T/B `4`, gap `4`, radius `17`, smoothing `0.6000000238418579`.

Text uses SF Pro Regular `17`, line `22`, tracking `-0.4300000071525574`, text style `6016:23451`, fill style `5:405`. Time uses SF Pro Regular `11`, line `12`, node opacity `0.5`, fill style `6784:3182`. Delivery glyphs use `iostgico` `16/16`, text style `6342:6473`.

## Chat-preview component set `6026:2360`

This is the `_Message` preview used by list rows, not a conversation bubble renderer.

### Set metrics

- Bounds: `(758, 1200, 264, 300)`.
- Vertical layout; padding `20`; gap `20`.
- Radius `18`; clips content.
- Annotation fill: RGB `0.41826921701431274`, opacity `0.10000000149011612`, variable `6022:613`.
- Annotation stroke: `(0.3333333432674408, 0.6431372761726379, 1, 1)`, variable `6022:1944`, inside `1`, dash `[10, 5]`.
- No effect.

All seven variants are `200 × 20`:

| Type | Node | y | Item spacing |
|---|---|---:|---:|
| Default | `6026:2339` | `1220` | `6` |
| Photo | `6027:122` | `1260` | `-100` |
| Video | `6027:130` | `1300` | `-100` |
| Album | `6027:136` | `1340` | `-100` |
| Video Message | `6026:2361` | `1380` | `6` |
| Voice Message | `6027:152` | `1420` | `6` |
| Sticker | `6045:5933` | `1460` | `6` |

Preview text uses SF Pro Regular `15`, line `20`, tracking `-0.23000000417232513`, paragraph spacing `2`, truncation at end, and color `(0.23529411852359772, 0.23529411852359772, 0.26274511218070984, 1)` at opacity `0.6000000238418579`, variable `6023:1913`.

Media geometry:

- Photo/video thumbnail: `18 × 18`, radius `4`.
- Album: `58 × 18`, three `18 × 18` thumbnails, gap `2`.
- Video-message avatar: `18 × 18`, radius `1000`.
- Reply vector: `13 × 11`.

## Implementation guardrails

- Do not render component-set annotation fills or dashed borders in the app.
- Do not render the toolbar's retained `Under ToolBar` children while the controlling boolean is false.
- Do not add a date chip to this exact fixture and label the result 1:1.
- Preserve the four ordered background fills; a single approximate green color is not equivalent.
- Preserve the `GLASS` layer and its separate Fill + Shadow layer. A generic material blur without measurement is not the same effect.
- Keep the toolbar and composer geometry stable when substituting Nexus branding or localized copy.
- Tie snapshots and implementation metadata back to the exact node/component IDs above.

## Validation status

- Requested screen/component/instance nodes found: `7 / 7`.
- Screen descendants scanned: `1,009`.
- Message variants indexed: `24 / 24`.
- Chat-preview variants indexed: `7 / 7`.
- JSON syntax: validated with `jq empty`.
- Swift files modified: none.
