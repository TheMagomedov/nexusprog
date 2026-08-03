# Nexi layered rig sources

These files are design-time chroma sources for the native `NexusMascot`
renderer. They stay outside `Sources/` so Swift Package Manager does not copy
them into the application bundle.

The production runtime uses only the transparent RGBA atlases in
`Sources/NexusMascot/Resources/RigV2/`:

- `NexiCharacterAtlas.png` — body, ears, tail, arms and facial alternates.
- `NexiFaceAtlas.png` — eyes, lids, brows and mouths.
- `NexiHeadBase.png` — the seamless orange head, cream cheeks and nose.

The artwork was generated from the approved Nexi reference, split into
independent puppet parts on a chroma background, then converted to transparent
RGBA assets. `NexiCharacterAtlas.manifest.json` records the crop coordinates,
processing thresholds and checksums used by the rig.
