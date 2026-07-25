# Telegram iOS UI Kit reference subset for Nexus

This directory contains the immutable binary reference subset imported from the
local handoff at `/Users/amirmagomedov/Desktop/NexusFigmaHandoff` on
2026-07-19. It is design evidence, not application runtime content: no image in
this directory may be used as a rendered screen background or as a replacement
for an interactive Swift component.

Requested upstream file key: `E5yMyGPxRxBSmCxSZ672kU`.

The offline payload does not embed a file key, so identity with that upstream
file is recorded as requested context rather than independently proven payload
metadata. The remote MCP OAuth is valid, but Figma currently rejects reads
after the Starter-plan tool-call quota was exhausted.

## Contents

- `screens/png`: all eight PNGs present in the export (five UI frames and
  three Sources boards);
- `manifests/screens.json`: node IDs, dimensions, paths and SHA-256 hashes;
- `manifests/export-manifest.json`: completeness boundary and normalized-index
  locations.

The 371 MB raw REST response is intentionally not duplicated. Its normalized,
reviewable inventories live in `docs/figma`, including
`FIGMA_NODE_INDEX.json`, `FIGMA_SCREEN_MATRIX.md`,
`FIGMA_COMPONENT_MATRIX.md`, and `FIGMA_UNRESOLVED_ITEMS.md`.

Only `8/246` heuristic screen candidates have binary renders. Missing variable
collections, image fills, component exports, and vector paths remain explicit
blockers; these references do not justify a `PASS` parity status by themselves.

