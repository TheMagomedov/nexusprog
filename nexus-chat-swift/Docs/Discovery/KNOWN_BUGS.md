# Known Bugs and Baseline Defects

| ID | Severity | Finding | Evidence/status |
|---|---|---|---|
| B-001 | P0 security | APNs `.p8` private key exposure; local ignored copy removed 2026-07-26, external revocation/history scan still open | Original presence was verified by filename only; content intentionally not read |
| B-002 | P1 build | Legacy iOS build invokes a missing Flutter SDK script | Reproduced with `xcodebuild`, exit 65 |
| B-003 | P1 architecture | Two state systems (Provider and Riverpod) coexist, plus global mutable coordinators/singletons | Explicitly documented in `lib/main.dart` and service structure |
| B-004 | P1 source control | Canonical Flutter repo contains extensive modified and untracked work | Verified with nested git status; do not overwrite |
| B-005 | P1 reproducibility | No pinned, currently executable Flutter toolchain is discoverable | Analyze/tests blocked |
| B-006 | P1 contracts | Multiple features accept many alternate JSON field spellings and inferred capabilities | Source audit; contract drift risk |
| B-007 | P1 chat list | Prompt pack reports swipe actions initially visible, shared row state, blocked taps and hangs | Root cause still requires code-level parity test; do not mark fixed by rewrite alone |
| B-008 | P2 storage | Legacy state is fragmented across Keychain, UserDefaults, JSON and file caches | Verified service inventory; migration ownership is unclear |
