# Nexus Visual Diff

This small Swift tool normalizes a Figma reference to the Simulator screenshot
size, writes `reference.png`, `actual.png`, `diff.png`, `overlay.png`, and emits
an objective JSON report. It intentionally does not mark parity `PASS`; release
gating applies the approved screen-specific thresholds after fixture and mask
review.

Compile and run on macOS:

```sh
xcrun swiftc Tools/VisualDiff/main.swift -o /private/tmp/nexus-visual-diff
/private/tmp/nexus-visual-diff reference.png actual.png artifacts/visual/screen/state
```

Crop device-frame export effects before invoking the tool when the Figma PNG
contains pixels outside the frame bounds. Allowed dynamic system masks are
recorded explicitly in `report.json`; they must never cover product layout.
