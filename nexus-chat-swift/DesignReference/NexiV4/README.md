# Nexi V4 art direction

Nexi V4 is an original NexusChat mascot system built around a compact,
high-contrast orange fox silhouette, oversized expressive ears, a turquoise
tail accent and warm cream facial planes. `Concept C — Kinetic` is the primary
identity and motion anchor. The Telegram duck was used only as a benchmark for
silhouette readability, clear anticipation/action/reaction poses and smooth
secondary motion; its character design and artwork were not copied.

## Source roles

- `Concepts/NexiV4-Concept-C-Kinetic.png` — selected identity, proportions and
  motion language.
- `Concepts/NexiV4-Concept-A-Flat.png` and
  `Concepts/NexiV4-Concept-B-Soft2D.png` — rejected explorations retained for
  traceability.
- `RigSources/NexiV4-NeutralAnchor-Chroma.png` — neutral-model consistency
  anchor.
- `RigSources/NexiV4-BodyAtlas-Chroma.png` — body, limb, foot and tail source.
- `RigSources/NexiV4-HeadAtlas-Chroma.png` — head, ear, eye, lid and brow source.
- `RigSources/NexiV4-ExpressionPawAtlas-Chroma.png` — mouth and paw variants.
- `RigSources/NexiV4-PropFXAtlas-Chroma.png` — story props and effects.

The local `Nexi_Avatar_Pack_v3 2` wave and paper-plane images were used as
personality/action references, not as runtime rig layers.

## Runtime output

The chroma sources were converted to soft-matted transparent RGBA PNG files in
`Sources/NexusMascot/Resources/RigV4`. Runtime artwork is assembled as a native
Core Animation puppet; the neutral PNG is only the static non-UIKit fallback.

Each atlas keeps a stable 4×4 semantic grid. Tight runtime crops, pivot points
and attachment frames are defined by the mascot runtime and validated by the
asset-catalog test suite. Transparent source sheets are kept out of the runtime
bundle so iteration remains reproducible without shipping duplicate chroma
artwork.

## Motion principles

1. Attention, anticipation, action, reaction and settle are always readable.
2. Head, ears, eyes, brows, mouth, arms, feet, tail, hair and contact shadow
   overlap in time instead of moving as one rigid sticker.
3. Autonomous performances never react to taps or gestures and never compete
   with conversation controls.
4. Nexi appears only in empty and no-results states.
5. Reduce Motion, animated-image preference, Low Power Mode, thermal pressure,
   offscreen state and app lifecycle can switch the puppet to a calm static
   bind pose.
