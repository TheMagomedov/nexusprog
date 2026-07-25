# Release blockers

Snapshot: 2026-07-19.

## P0 — stop ship

| ID | Blocker | Closure evidence |
|---|---|---|
| P0-SEC-01 | APNs private key discovered in a local handoff | revoke/rotate, remove copies, secret/history/artifact scan, push/VoIP reconfiguration |
| P0-SEC-02 | Design access credential crossed a chat boundary | revoke/rotate and prove no repository/artifact occurrence |
| P0-DATA-01 | Upgrade/downgrade and rollback from supported Flutter installs are not proven | signed-device migration/rollback matrix with integrity evidence |

## P1 — release blocking

| ID | Blocker | Closure evidence |
|---|---|---|
| P1-FIGMA-01 | 49/49 frames require visual review; parity PASS is 0 | deterministic screenshot/diff acceptance per frame |
| P1-UI-01 | Eight Bot/Mini App Figma states remain partial and backend-gated | accepted bot contract, production routing, tests and visual evidence |
| P1-TEST-01 | Final package tests, Debug/Release Simulator builds and chat-list smoke are green, but broader UI/staging integration coverage is incomplete and the smoke suite contains one explicit skip | close the skipped assertion and retain green end-to-end UI/contract result bundles |
| P1-ASSET-01 | 1,019 Community assets lack shipping provenance | per-asset license/owner approval or Nexus-owned replacement |
| P1-BE-01 | Bot/Mini App, Gifts/Wallet, folders and messaging contracts are missing/unknown | accepted versioned contracts and staging tests |
| P1-DEVICE-01 | Signed physical-device push, camera/microphone, Data Protection and background behavior are unverified | real-device qualification matrix |
| P1-CALL-01 | Android↔iPhone CallKit/WebRTC audio/video, lock-screen, timeout and network-switch matrix is unverified | backend record plus both-device test evidence |
| P1-E2EE-01 | E2EE production release gate is intentionally closed | security review, golden vectors and Android↔iOS interoperability |
| P1-PERF-01 | No final Instruments/performance baseline | accepted launch/scroll/memory/media/energy report |
| P1-A11Y-01 | No complete accessibility audit | VoiceOver/Dynamic Type/Reduce Motion/contrast/RTL report |
| P1-OPS-01 | No signed remote kill-switch provider or rehearsed staged rollback | signed config, cohort tests and rollback drill |
| P1-ENV-01 | Dedicated sanitized staging environment/fixtures are not supplied | versioned environment manifest and fixture pack |

This document intentionally does not use a “no blockers” placeholder.
