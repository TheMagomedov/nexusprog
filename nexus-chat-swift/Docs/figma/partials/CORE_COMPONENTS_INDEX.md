# Core Components Figma Index (partial)

Generated: 2026-07-18  
Figma file key: `E5yMyGPxRxBSmCxSZ672kU`  
Scope: `2944:26349` Buttons, `2944:26351` Folders, `2944:26345` Lists, `2944:26353` Messages  
Overall status: `PARTIAL_BLOCKED_BY_FIGMA_RATE_LIMIT`

## Evidence boundary

This partial index contains only data actually returned by the OAuth-connected remote Figma MCP. The `Buttons` canvas returned structured `get_metadata` XML. Before a read-only `use_figma` inspection, design-context call, or screenshot call could complete, Figma returned the Starter-plan tool-call limit. No further MCP calls were made after that limit was reported.

Consequently:

- `frame`, `symbol`, `instance`, coordinates, dimensions, names, and hierarchy below are direct metadata evidence;
- component-set status is **not** claimed from XML tags: the six frames are recorded as component-set/showcase candidates only;
- axes such as `Mode`, `State`, and `Tinted` are parsed directly from returned child names;
- variables, styles, prototype reactions, component-property definitions, screenshots, and design context remain unresolved;
- the other three target pages are `BLOCKED_BY_FIGMA_RATE_LIMIT`, not empty.

No Figma nodes and no Swift/UI files were changed during this audit.

## Page status

| Page ID | Assigned name | MCP-confirmed name | Status | Evidence |
|---|---|---|---|---|
| `2944:26349` | Buttons | `􁸞 Buttons` | `METADATA_ONLY` | Canvas metadata with 7 top-level nodes and 20 nested symbols |
| `2944:26351` | Folders | Not revalidated | `BLOCKED_BY_FIGMA_RATE_LIMIT` | Page ID/name supplied by audit scope only |
| `2944:26345` | Lists | Not revalidated | `BLOCKED_BY_FIGMA_RATE_LIMIT` | Page ID/name supplied by audit scope only |
| `2944:26353` | Messages | Not revalidated | `BLOCKED_BY_FIGMA_RATE_LIMIT` | Page ID/name supplied by audit scope only |

## Buttons (`2944:26349`)

The MCP represented the page as `<canvas id="2944:26349" name="􁸞 Buttons" width="0" height="0">`. A zero canvas size is normal page metadata and is not a production component dimension.

### Top-level metadata nodes

| ID | Metadata tag | Name | X | Y | W | H | Child symbols | Classification |
|---|---|---|---:|---:|---:|---:|---:|---|
| `6022:2837` | `frame` | `_Label - Text - Default` | 0 | 216 | 150 | 132 | 4 | Component-set/showcase candidate |
| `6022:2860` | `frame` | `_Label - Text - Preferred` | 210 | 216 | 150 | 132 | 4 | Component-set/showcase candidate |
| `6022:2872` | `frame` | `_Label - Symbol - Default` | 560 | 216 | 110 | 132 | 4 | Component-set/showcase candidate |
| `6022:2882` | `frame` | `_Label - Symbol - Preferred` | 730 | 216 | 110 | 132 | 4 | Component-set/showcase candidate |
| `6023:1580` | `frame` | `Button - Liquid Glass - Text` | ~0 | 0 | 125 | 156 | 2 | Component-set/showcase candidate |
| `6023:1765` | `frame` | `Button - Liquid Glass - Symbol` | 560 | 0 | 88 | 156 | 2 | Component-set/showcase candidate |
| `6135:29559` | `instance` | `_Component Header` | 0 | -172 | 312 | 172 | 0 | Documentation/header instance |

The `~0` X coordinate above was returned as `3.552713678800501e-15`.

### Returned symbol variants

| Parent | Child ID | Returned name | X | Y | W | H |
|---|---|---|---:|---:|---:|---:|
| `_Label - Text - Default` | `6022:2836` | `Mode=Light, State=Default` | 20 | 20 | 45 | 36 |
| `_Label - Text - Default` | `6781:30558` | `Mode=Dark, State=Default` | 85 | 20 | 45 | 36 |
| `_Label - Text - Default` | `6022:2843` | `Mode=Light, State=Disabled` | 20 | 76 | 45 | 36 |
| `_Label - Text - Default` | `6781:30561` | `Mode=Dark, State=Disabled` | 85 | 76 | 45 | 36 |
| `_Label - Text - Preferred` | `6022:2861` | `Mode=Light, State=Default` | 20 | 20 | 45 | 36 |
| `_Label - Text - Preferred` | `6781:30582` | `Mode=Dark, State=Default` | 85 | 20 | 45 | 36 |
| `_Label - Text - Preferred` | `6022:2863` | `Mode=Light, State=Disabled` | 20 | 76 | 45 | 36 |
| `_Label - Text - Preferred` | `6781:30585` | `Mode=Dark, State=Disabled` | 85 | 76 | 45 | 36 |
| `_Label - Symbol - Default` | `6022:2873` | `Mode=Light, State=Default` | 20 | 20 | 25 | 36 |
| `_Label - Symbol - Default` | `6781:30625` | `Mode=Dark, State=Default` | 65 | 20 | 25 | 36 |
| `_Label - Symbol - Default` | `6022:2875` | `Mode=Light, State=Disabled` | 20 | 76 | 25 | 36 |
| `_Label - Symbol - Default` | `6781:30627` | `Mode=Dark, State=Disabled` | 65 | 76 | 25 | 36 |
| `_Label - Symbol - Preferred` | `6022:2883` | `Mode=Light, State=Default` | 20 | 20 | 25 | 36 |
| `_Label - Symbol - Preferred` | `6781:30630` | `Mode=Dark, State=Default` | 65 | 20 | 25 | 36 |
| `_Label - Symbol - Preferred` | `6022:2885` | `Mode=Light, State=Disabled` | 20 | 76 | 25 | 36 |
| `_Label - Symbol - Preferred` | `6781:30632` | `Mode=Dark, State=Disabled` | 65 | 76 | 25 | 36 |
| `Button - Liquid Glass - Text` | `6023:1590` | `Tinted=False` | 20 | 20 | 85 | 48 |
| `Button - Liquid Glass - Text` | `6023:1587` | `Tinted=True` | 20 | 88 | 85 | 48 |
| `Button - Liquid Glass - Symbol` | `6023:1775` | `Tinted=False` | 20 | 20 | 48 | 48 |
| `Button - Liquid Glass - Symbol` | `6023:1772` | `Tinted=True` | 20 | 88 | 48 | 48 |

### Discoverable variant axes and values

These axes are derived only from the returned symbol names:

| Candidate families | Axis | Values | State coverage |
|---|---|---|---|
| `_Label - Text - Default`, `_Label - Text - Preferred`, `_Label - Symbol - Default`, `_Label - Symbol - Preferred` | `Mode` | `Light`, `Dark` | Full 2×2 cross-product with `State` in each family |
| Same four `_Label` families | `State` | `Default`, `Disabled` | Full 2×2 cross-product with `Mode` in each family |
| `Button - Liquid Glass - Text`, `Button - Liquid Glass - Symbol` | `Tinted` | `False`, `True` | Two variants in each family |

Not discoverable before the limit: pressed, selected, loading, destructive, size, role, text-property, boolean-property, instance-swap, or nested component-property definitions. Their absence here must not be interpreted as absence in the Figma file.

### Variables, styles, tokens, and prototypes

| Category | Confirmed count | Status |
|---|---:|---|
| Local variables/collections | 0 | `UNRESOLVED_RATE_LIMIT` |
| Referenced variables/tokens | 0 | `UNRESOLVED_RATE_LIMIT` |
| Paint styles | 0 | `UNRESOLVED_RATE_LIMIT` |
| Text styles | 0 | `UNRESOLVED_RATE_LIMIT` |
| Effect styles | 0 | `UNRESOLVED_RATE_LIMIT` |
| Grid styles | 0 | `UNRESOLVED_RATE_LIMIT` |
| Prototype reactions/destinations | 0 | `UNRESOLVED_RATE_LIMIT` |

The zeroes mean “none confirmed”, not “none exist”.

### Design context and screenshot verification

| Requested inspection | Result |
|---|---|
| `_Label` component candidates | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| Liquid Glass text button candidate | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| Liquid Glass symbol button candidate | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| Page/component screenshots | `BLOCKED_BY_FIGMA_RATE_LIMIT` |

No node received a successful `get_design_context` or `get_screenshot` result in this partial audit, so no visual parity conclusions are made.

## Remaining pages

### Folders (`2944:26351`)

Status: `BLOCKED_BY_FIGMA_RATE_LIMIT`. Top-level frames, sections, component sets, dimensions, variants/properties/states, variables/tokens, prototype hints, design context, and screenshots are unresolved.

### Lists (`2944:26345`)

Status: `BLOCKED_BY_FIGMA_RATE_LIMIT`. Top-level frames, sections, component sets, dimensions, variants/properties/states, variables/tokens, prototype hints, design context, and screenshots are unresolved.

### Messages (`2944:26353`)

Status: `BLOCKED_BY_FIGMA_RATE_LIMIT`. Top-level frames, sections, component sets, dimensions, variants/properties/states, variables/tokens, prototype hints, design context, and screenshots are unresolved.

## Counts

- Target pages: 4
- Pages with structured metadata: 1
- Pages blocked before metadata: 3
- Buttons top-level metadata nodes: 7
- Buttons top-level `frame` tags: 6
- Buttons top-level `instance` tags: 1
- Buttons nested `symbol` tags: 20
- Parsed variant axes: 3 (`Mode`, `State`, `Tinted`)
- Confirmed Figma `COMPONENT_SET` nodes: 0 (structural type unresolved)
- Successful design-context inspections: 0
- Successful screenshots: 0
- Confirmed variables/styles/prototypes: 0

Machine-readable source: `CORE_COMPONENTS_INDEX.json`.
