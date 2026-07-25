# Risk Register

| ID | Severity | Risk | Mitigation / gate |
|---|---|---|---|
| R-001 | P0 | APNs private signing key exists in the project handoff tree | Revoke/rotate immediately; purge from VCS/artifacts; secret-scan CI |
| R-002 | P0 | Big-bang replacement loses working behavior/data | Side-by-side native project, feature flags, parity fixtures, rollback |
| R-003 | P0 | Client-only one-time media can be replayed across devices | Keep disabled until atomic backend lease and multi-device chaos tests pass |
| R-004 | P1 | Permissive/duplicated DTO parsing hides backend drift | Typed DTOs, captured fixtures, contract tests, explicit versions |
| R-005 | P1 | Existing dirty worktree makes source ownership ambiguous | Never overwrite legacy files; document canonical tree; isolate native work |
| R-006 | P1 | Flutter build baseline is broken by a stale SDK path | Restore pinned Flutter SDK and regenerate ephemeral packages before parity |
| R-007 | P1 | Dropping iOS 13 without product approval strands users | Decide minimum OS using installed-base data; publish eligibility/upgrade plan |
| R-008 | P1 | Multiple media coordinators duplicate AVPlayer/camera/audio sessions | One app-wide resource arbiter with typed leases and diagnostics |
| R-009 | P1 | Push/VoIP background modes and entitlements are over-broad or misconfigured | Capability review, real-device tests, per-mode justification |
| R-010 | P1 | “All Swift” encourages rebuilding proven codecs/RTC/crypto | Swift ownership layer over audited Apple/third-party primitives; no custom crypto |
| R-011 | P2 | Excess Liquid Glass harms clarity, GPU and accessibility | Glass budget, control-layer-only policy, native container grouping, fallbacks |
| R-012 | P2 | 100k-message SwiftUI-only list may miss 60/120 Hz gates | Benchmark SwiftUI vs UICollectionView hybrid before renderer choice |
| R-013 | P2 | JSON/UserDefaults caches cannot support durable high-volume sync | Versioned SQLite actor, migrations, WAL, integrity/chaos tests |
| R-014 | P2 | Website-only subscription flow may conflict with store policy/region | Product/legal review; backend entitlements remain sole rights source |

