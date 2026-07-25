# Chrome Components Partial Index

## Scope

- Figma file key: `E5yMyGPxRxBSmCxSZ672kU`
- Requested nodes:
  - `6211:4842` — supplied label: `Menus`
  - `6211:4913` — supplied label: `Sheets`
  - `2944:26350` — supplied label: `Tab Bars`
  - `2944:26347` — supplied label: `Toolbars`
- Target translation context: Swift / SwiftUI
- Indexing mode: read-only
- Generated: `2026-07-18` (`Europe/Moscow`)

## Status

`BLOCKED_BY_FIGMA_RATE_LIMIT`

The first read-only metadata request, for node `6211:4842`, was rejected by
the authenticated Figma MCP endpoint because the Starter-plan MCP call limit
had been reached. No retry was made and no alternate MCP route was used after
the coordinator instructed the agent to stop new Figma MCP calls.

Consequently, this partial does **not** claim any unobserved hierarchy,
dimensions, component properties, variants, variables, prototype reactions,
or visual details. The four human-readable labels above are request inputs,
not metadata verified from the Figma document.

## Requested Node Matrix

| Node ID | Supplied label | Metadata | Design context | Variables | Prototype data | Screenshot | Classification |
|---|---|---:|---:|---:|---:|---:|---|
| `6211:4842` | Menus | blocked | not requested after block | unresolved | unresolved | unresolved | unresolved |
| `6211:4913` | Sheets | not attempted | not attempted | unresolved | unresolved | unresolved | unresolved |
| `2944:26350` | Tab Bars | not attempted | not attempted | unresolved | unresolved | unresolved | unresolved |
| `2944:26347` | Toolbars | not attempted | not attempted | unresolved | unresolved | unresolved | unresolved |

## Unresolved Fields

For every requested node, all of the following remain unresolved:

- actual node type and verified node name;
- top-level frames, sections, components, and component sets;
- node and child dimensions;
- component property definitions;
- variant axes, values, and state combinations;
- local and bound variables, modes, aliases, and resolved token values;
- text, paint, effect, and grid styles;
- prototype triggers, actions, destinations, overlays, and transitions;
- Code Connect data and semantic SwiftUI classification;
- screenshots and design-context excerpts.

## Retrieval Record

1. Loaded the mandatory `figma-use` prerequisite and its Plugin API/design
   system guidance.
2. Loaded `figma-swiftui` and its design-to-code guidance, including the
   requirement to request Swift/SwiftUI context.
3. Issued one read-only `get_metadata` request with:
   - `fileKey = E5yMyGPxRxBSmCxSZ672kU`
   - `nodeId = 6211:4842`
   - `clientLanguages = swift`
   - `clientFrameworks = swiftui`
4. Received the Starter-plan MCP rate-limit response.
5. Stopped all further Figma MCP calls as instructed.

No Figma nodes, variables, styles, files, Swift sources, or application UI were
created or modified by this indexing task.

## Counts

| Metric | Count |
|---|---:|
| Requested nodes | 4 |
| Successfully indexed nodes | 0 |
| Verified top-level frames | 0 |
| Verified sections | 0 |
| Verified components | 0 |
| Verified component sets | 0 |
| Verified variants/states | 0 |
| Verified variables/tokens | 0 |
| Verified prototype reactions | 0 |
| Captured screenshots | 0 |
| Unresolved requested nodes | 4 |
| Figma MCP calls attempted | 1 |
| Figma MCP calls succeeded | 0 |

Machine-readable companion:
[`CHROME_COMPONENTS_INDEX.json`](./CHROME_COMPONENTS_INDEX.json)

