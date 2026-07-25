# Figma Unresolved Items — 2026-07-19 Export

Source: `/Users/amirmagomedov/Desktop/Telegram-iOS-UI-Kit-Figma-Export-2026-07-19`.

The previous handoff limitations of “8 rendered screens” and “missing image bytes” are resolved by this export: it contains 49 rendered screen references and 1,019 raster archive files. The following issues remain open.

| Priority | Item | Evidence | Required resolution | Status |
|---|---|---|---|---|
| P0 | Exact visual parity has not been measured for the new reference set | 49 new 582×1274 PNGs exist; none has a current PASS against deterministic Simulator output | Capture, normalize, diff, review, and record each exact node | `VISUAL_REVIEW_REQUIRED` |
| P0 | Product reference coverage is incomplete | Calls, auth, settings detail pages, story viewer/editor and multiple Nexus-specific flows have no dedicated top-level 402×874 reference | Export explicit production frames or approve a component-system adaptation | `REFERENCE_REQUIRED` |
| P0 | Bot production contract is missing | Eight bot screens are present; backend inventory has no bot identity/Start/commands/Web App/Mini App contract | Implement `docs/backend/gaps/bot_conversations.md` before enabling production actions | `BLOCKED_BY_BACKEND` |
| P0 | Gifts product/backend contract is unknown | Seven gift screens exist, but no Nexus gift models, economy rules, endpoints or events are confirmed | Product decision plus complete backend contract; production mock forbidden | `UNKNOWN_BACKEND` |
| P1 | Per-asset license/provenance is absent | 1,019 binary media files have hashes/MIME/bytes but no author, source or usage grant | Complete the shipping records required by `ASSET_LICENSES.md` | `UNVERIFIED` |
| P1 | Variable definitions are absent from REST JSON | `source/file-full.json` has variable references but no `variables` or `variableCollections` payload | Export variable collections, modes, types, names and resolved values | `UNRESOLVED` |
| P1 | Standalone SVG binaries are absent | 719 SVG export settings exist; README records Figma 429 during additional renders | Export approved vectors later or reconstruct generic UI from structured geometry | `PENDING_EXPORT` |
| P1 | Custom icon font is not supplied | `reports/fonts.txt` lists `iostgico`; no TTF/OTF/WOFF file exists | Use supported SF Symbols/owned vectors, or provide source and redistributable license | `UNRESOLVED` |
| P1 | Duplicate screen names lack semantic variant labels | Two story-list, three personal-chat and two personal-info frames share names | Preserve node-specific implementations and obtain the intended variant axes | `DESIGN_CLARIFICATION_REQUIRED` |
| P2 | Component/prototype mapping is not complete | Full JSON includes component sets and interactions; this pass classifies only the exact 49 top-level screens | Complete component-to-code and interaction-route matrices separately | `IN_PROGRESS` |
| P2 | Raster archive contains more files than active REST image refs | 1,019 archive images versus 634 unique REST `imageRef` values | Trace selected assets node-by-node; do not bulk-import the archive | `REVIEW_REQUIRED` |

See [`FIGMA_UNCOVERED_SCREEN_INVENTORY.md`](FIGMA_UNCOVERED_SCREEN_INVENTORY.md) for the exact uncovered-screen lists.
