# Figma foundations index — partial blocker report

Status: `BLOCKED_BY_FIGMA_RATE_LIMIT`  
File key: `E5yMyGPxRxBSmCxSZ672kU`  
Generated: 2026-07-18  
Scope: `2944:26607`, `65:2478`, `62:2425`, `2:3`, `6016:23662`

This report intentionally contains no inferred Figma structure. The remote Figma MCP is configured and OAuth-authenticated, but the authenticated account reported a Starter plan with a View seat and the server rejected the first metadata request because its tool-call quota had been reached. No Figma nodes were mutated and no Swift/UI files were changed.

## Access evidence

| Check | Result |
|---|---|
| Remote MCP configuration | `figma` at `https://mcp.figma.com/mcp`, enabled, OAuth |
| Authenticated plan | Starter; View seat |
| `get_design_context(2944:26607)` | Failed with the explicit nothing-selected/non-renderable response; no context returned |
| `get_metadata(2944:26607)` | Failed: Figma MCP Starter tool-call limit reached |
| Read-only `use_figma(2944:26607)` | Cancelled before execution after the quota blocker was confirmed; no data returned |
| Figma mutations | 0 |
| Swift/UI mutations | 0 |

The `get_design_context` result does **not** prove the requested node's type. It is consistent with a page/canvas or another non-renderable target, but metadata is required before that can be recorded as fact.

## Requested foundation nodes

Names in this table come from the task assignment and have not yet been verified by MCP.

| Requested ID | Expected name | Verified type | Verified dimensions | Verified children/components | Status |
|---|---|---:|---:|---:|---|
| `2944:26607` | System | — | — | — | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| `65:2478` | Backgrounds | — | — | — | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| `62:2425` | Emoji | — | — | — | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| `2:3` | Sources | — | — | — | `BLOCKED_BY_FIGMA_RATE_LIMIT` |
| `6016:23662` | Materials | — | — | — | `BLOCKED_BY_FIGMA_RATE_LIMIT` |

## Verified counts

These are counts of records actually returned by MCP, not claims that the Figma pages contain zero objects.

| Metric | Count |
|---|---:|
| Requested foundation nodes | 5 |
| MCP-verified pages | 0 |
| MCP-verified top-level nodes | 0 |
| MCP-verified sections | 0 |
| MCP-verified frames | 0 |
| MCP-verified component sets | 0 |
| MCP-verified components | 0 |
| MCP-verified variable collections / variables | 0 / 0 |
| MCP-verified prototype hints | 0 |
| MCP-verified screenshots | 0 |
| MCP-verified design contexts | 0 |
| Blocked requested nodes | 5 |

## Unresolved fields

For every requested node, the following remain unresolved:

- MCP-verified page name and node type;
- top-level frames and sections;
- component sets, component properties, variant axes and variants;
- exact x/y/width/height values;
- variables, collections, modes and token values;
- text, paint, effect and grid styles;
- prototype reactions and destinations;
- production-screen vs showcase/docs/deprecated classification;
- representative screenshots and renderable design contexts.

For `2944:26607`, a renderable child frame must first be discovered through metadata or the Plugin API before retrying `get_design_context`.

## Resume procedure

1. Wait for the Starter quota to reset or upgrade the authenticated Figma plan.
2. Issue five read-only `use_figma` calls in one parallel fan-out, one per requested node/page, each with `skillNames: "resource:figma-use"` and at most one page switch.
3. Enumerate top-level nodes, indexed `COMPONENT`/`COMPONENT_SET` descendants, local variables/styles and prototype reactions without mutation.
4. Call `get_design_context` with `skillNames: "resource:figma-design-to-code"` only for discovered renderable representative child frames.
5. Capture representative screenshots and replace unresolved entries with verified values.

The machine-readable companion is `FOUNDATIONS_INDEX.json` in this directory.
