# P16 — accessible controls and preserved keyboard language

Parent: `27e46ff49e420789c91133af220461a40045bd9e`, tree
`7aa39f42fda2ce72a3fea66791a93ae1e6806e68`. Previous approvals, source baseline,
dependency graph and native gitlink remain unchanged. P16 addresses the concrete
Calls/accessibility and editor-language findings in [P15](PHASE15_VERIFICATION.md),
plus the modern photo toolbar's remaining send symbol.

## Exact native changes

- `CallListControllerNode.swift`: expose the existing localized All/Missed empty
  text and Start New Call action as named static text/button elements. Hidden
  empty states are excluded; decorative text/icon nodes do not duplicate the
  action. Existing layout and call callbacks are unchanged.
- `ChatController.swift`: update the stored keyboard language only when the
  current input mode supplies a value. Opening and leaving a chat without an
  active editor must retain its saved language. Timestamp and scroll persistence
  retain their existing lifecycle.
- `MediaPickerPhotoToolbarView.swift`: use the existing Nexus upward arrow asset
  for Send and localized Send/Schedule/Done accessibility labels. Disabled and
  hidden states are represented. Control frames, actions and animations remain.
- `GlassBarButtonComponent.swift`: a named wrapper explicitly forwards
  `accessibilityActivate()` to its existing action only while attached, visible
  and enabled. Hidden ancestors and disabled traits prevent activation. Normal
  touch handlers are unchanged.

Only the canonical patch and native-source CI workflow are reviewed root-path
exceptions. No assets, BUILD files, source manifest, composition roots or
storage/queue rules are changed. The legacy Objective-C gallery fallback remains
outside this correction; qualification of the modern path does not cover it.

## Exact source verification

Approval SHA-256:
`0859b70b812f2acb41439056a118fe411b215e88c0b822ed033fbdf8d225bc6f`.
Canonical patch SHA-256:
`365b7789b68773bb05c18fd97423b4a058244a9fac7fb0ebe1767f1cfc10ba56`.
P15 baseline patch:
`eefc56004f4bb1b60c6f0ece7fda57b183c32dc90fbcc985fe9d1c59e4a11aca`.

The root validator requires the exact parent, two root paths, four native paths,
distinct old/new states and regular non-executable files. It rejects deletion,
new neighbouring paths, extra dependencies and runtime/server authority changes.
Committed, staged and working bytes remain independently checked. Historical
approvals are not amended to authorize the new bytes.

The complete P6–P16 replay passes and its current delta contains exactly the four
files above. The global source boundary passes. All 98 adversarial boundary
tests and 25 exact-source extraction tests pass. Current extraction rejects the
old P15 patch; all producer/journal source identities outside the explicit
ChatController correction remain unchanged.
Source snapshot verification also passes: 97 mirrored files in eight modules,
unchanged nested pins, and clean application/reversal of all 463 patch paths.

The additional own Rust durable-auth FFI module has a separate literal allowance,
`src/server_durable_auth.rs`, alongside the existing auth module. Both remain
subject to the same no-network, no-filesystem, no-unsafe-outside-ABI rules;
negative fixtures exercise both paths and reject neighbouring FFI modules.
This independent core addition does not activate a native auth repository.

## Scoped runtime qualification

The native Simulator build passes: Bazel 555.533 seconds, Rust simulator static
library 34.52 seconds. The resulting 891 regular files contain no symlinks;
strict codesign checks before and after fingerprinting pass. Bundle content
SHA-256 is `8b92b0b84a4a399a5042d99dee8cb0082299d7851269b9873cadefbab7594ed7`,
main executable SHA-256 is
`912590d2fd35b6e3a2a909a0e1cc0799c23610d998aede2d0419244336d9794f`.

The 9 November isolated fixture check is documented in
[PHASE16_VERIFICATION.md](PHASE16_VERIFICATION.md). Calls All/Missed and ordinary
picker return, group open/back retaining `ru-RU`, and the modern gallery's named
arrow/preview/cancel route pass within their recorded touch-only scope. Original
history, editor payloads and media remain intact. The earlier failed runs remain
failed: picker close actions lack AX labels, and an offscreen landscape toolbar
remains exposed. These are follow-up work, not waived accessibility criteria.

Actual input-mode changes, iPad/device/VoiceOver, populated-call hiding, all toolbar
modes, server interoperability and release readiness remain separate checks.
The original bundle predates the separate own-core enrollment-expiry correction.
The fresh 9 November build includes the frozen own-core fixes: content SHA-256
`9405c5c64bf80fe155193165e6122250e9ed28732e5cdc06230990fdd3f2351f`,
891 regular files, strict codesign PASS. Installation preserved data after the
installer relocated its app container; only the five documented SplashBoard cache
changes differed. Three scoped UI cases and a single-session repeat pass, with
history, editor payloads and media preserved. The earlier SpringBoard automation
crash and failed old-path checker are retained and explained in the P16 report.
This does not activate or qualify the new auth path in native UI.


The shared Rust storage ownership guard additionally permits only the exact
argument-free `std::process::id()` identity read in `src/storage.rs`. This avoids
unlocking a parent's inherited lock from a forked child's destructor. Imports,
process spawning/termination, environment/thread effects, and PID reads in domain
or neighbouring storage modules remain rejected. A dedicated negative test covers
those boundaries. The core still forbids unsafe code and adds no dependencies.
