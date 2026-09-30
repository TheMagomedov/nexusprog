# Release blockers

Snapshot: 2026-07-19. Updated: 2026-08-31.

## P0 — stop ship

| ID | Blocker | Closure evidence |
|---|---|---|
| P0-SEC-01 | APNs private key discovered in a local handoff | revoke/rotate, remove copies, secret/history/artifact scan, push/VoIP reconfiguration |
| P0-SEC-02 | Design access credential crossed a chat boundary | revoke/rotate and prove no repository/artifact occurrence |
| P0-DATA-01 | Upgrade/downgrade and rollback from supported Flutter installs are not proven | signed-device migration/rollback matrix with integrity evidence |

## P1 — release blocking

| ID | Blocker | Closure evidence |
|---|---|---|
| P1-REL-01 | The strict canonical-input gate is blocked by 74 untracked boundary files, including 9 mandatory release inputs; the green local verifier required `--allow-untracked-inputs` | provenance-pin/commit every canonical input, review the 9 mandatory files, then rerun the verifier without the exception |
| P1-FIGMA-01 | 49/49 frames require visual review; parity PASS is 0 | deterministic screenshot/diff acceptance per frame |
| P1-UI-01 | Eight Bot/Mini App Figma states remain partial and backend-gated | accepted bot contract, production routing, tests and visual evidence |
| P1-TEST-01 | Current native verifier/package/Release artifact and targeted product/Auth Simulator evidence are green, but no single complete authenticated staging, signed-device, full XCUI/snapshot/performance matrix exists | retain final-tree result bundles and add authenticated staging plus signed-device UI/contract/performance gates |
| P1-ASSET-01 | 1,019 Community assets lack shipping provenance | per-asset license/owner approval or Nexus-owned replacement |
| P1-BE-01 | Bot/Mini App, Gifts/Wallet, folders and messaging contracts are missing/unknown | accepted versioned contracts and staging tests |
| P1-DEVICE-01 | Signed physical-device push, camera/microphone, Data Protection and background behavior are unverified | real-device qualification matrix |
| P1-CALL-01 | Android↔iPhone CallKit/WebRTC audio/video, lock-screen, timeout and network-switch matrix is unverified | backend record plus both-device test evidence |
| P1-E2EE-01 | E2EE production release gate is intentionally closed | security review, golden vectors and Android↔iOS interoperability |
| P1-PERF-01 | 10k timeline algorithm regressions exist, but no final signed-device Instruments/frame/memory/media/energy baseline | accepted launch/scroll/memory/media/energy report |
| P1-A11Y-01 | VoiceOver semantics, target-size, Dynamic Type geometry and Reduce Motion regressions exist, but no complete device accessibility audit | VoiceOver/Dynamic Type/Reduce Motion/contrast/RTL report |
| P1-L10N-01 | Auth has a complete 80-key RU/EN catalog and exact locale session, but the remaining product surfaces and RTL/plural/date behavior are not fully catalogued/qualified | product-wide RU/EN catalog coverage plus RTL/plural/date and UI/snapshot acceptance |
| P1-OPS-01 | No signed remote kill-switch provider or rehearsed staged rollback | signed config, cohort tests and rollback drill |
| P1-ENV-01 | Dedicated sanitized staging environment/fixtures are not supplied | versioned environment manifest and fixture pack |
| P1-BE-0061 | Handoff 0061 is source-verified but explicitly `implemented_not_deployed`; commit, OCI, migration and environment identities are absent | immutable staging/production deployment manifest plus smoke/contract evidence |
| P1-PUSH-0061 | Production APNs/FCM and PushKit enrollment is intentionally gated off; older server bindings and payload privacy/owner semantics are unqualified | server-side disable/purge evidence, versioned private payload contract and signed-device matrix before changing either source gate |
| P1-MEDIA-0061 | Upload has no durable idempotency receipt/status or resumable protocol, so lost ACK recovery cannot support an exactly-once claim | account-bound upload operation receipt/lookup and relaunch/lost-ACK staging matrix |
| P1-AUTH-OTP | OTP confirmation has no server idempotency key/status lookup, so a transport loss after an unknown commit cannot be resolved authoritatively by the client | account/challenge-bound idempotent confirmation receipt or status endpoint plus lost-ACK staging tests |
| P1-DELETE-0061 | Account deletion can commit before a later post-commit failure, while repeat confirmation has no durable terminal receipt | idempotent deletion operation/status available after credential revocation |

This document intentionally does not use a “no blockers” placeholder.
