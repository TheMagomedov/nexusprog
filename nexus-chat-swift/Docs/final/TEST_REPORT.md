# Test report

Historical snapshot: 2026-07-19. Index updated: 2026-08-31.

The first section below is the current final-tree evidence. Older dated
sections are retained as historical evidence and must not be read as the
current suite inventory.

## Current final-tree verification — 2026-08-31

| Verification | Result |
|---|---|
| Swift package | **PASS — 1,109 tests / 111 suites / 0 failures**; `swift test` |
| Native release verifier | **PASS** — `bash scripts/verify_native_release.sh --scope swift --allow-untracked-inputs`; includes boundary/security gates, pinned artifacts, the same 1,109-test suite, Release iOS Simulator build, Flutter-runtime exclusion, privacy manifests and RU/EN catalogs |
| Signed-out Auth XCUI, RU + EN | **PASS — 2/2, 0 failed, 0 skipped** on iPhone 17 Pro / iOS 26.5; final-tree result bundle `/private/tmp/nexus-perfect-ui-final.xcresult` |
| Source whitespace validation | **PASS** — `git diff --check` |
| Strict canonical-input verifier without exception | **BLOCKED before build/test**, not a product-test failure: 74 canonical-boundary files are untracked, including 9 mandatory release inputs |
| Production health reachability from this development host | **NOT PROVEN** — TCP connected in about 0.246 s, but the TLS handshake hit the 3 s probe timeout and returned HTTP `000`; this is host/route evidence, not proof of a universal outage |

The two Auth UI runs use a UUID-scoped Debug+iOS-Simulator Keychain service
and SQLite root, then execute the ordinary AuthStore/AuthRepository signed-out
bootstrap. They do not purge the installed user vault, bypass authentication,
or contact the auth endpoint. The release verifier confirms that Debug UI-test
markers are absent from the Release artifact.

The nine mandatory untracked inputs are the Flutter-retirement readiness
document, two release-gate libraries, two gate self-test scripts, and four
normalized backend snapshot files (`openapi.json`, `README_RU.md`,
`SOURCE_PACKAGE_MANIFEST.json`, `SOURCE_SNAPSHOT_SHA256SUMS.txt`). A release
candidate must provenance-pin/commit all 74 canonical inputs and rerun the
verifier without `--allow-untracked-inputs`.

## Dated canonical verifier — 2026-08-11

`bash scripts/verify_native_release.sh --scope all --allow-untracked-inputs`
completed successfully on that dated integration tree:

The table also cites separately executed focused localization and Figma
exporter suites; their labels distinguish them from verifier-script gates.

| Verification | Result |
|---|---|
| Swift package | **PASS — 1,004 tests / 102 suites / 0 failures** |
| Generic iOS Simulator Release build | **PASS** — universal arm64/x86_64 executable |
| Native/legacy boundary, pinned artifacts and Flutter-free Release | **PASS**; frozen Flutter source remains retained for Gate G7 |
| RU/EN Release localization resources and Debug UI-marker exclusion | **PASS** — exactly 80 compiled English + 80 Russian entries |
| Focused Auth/localization regressions (separate targeted runs) | **PASS** — Auth 58/58; Localization 12/12; locale-session integration 2/2 |
| Privacy manifests | **PASS** — 16 bundled manifests linted |
| Remote rollout isolation | **PASS** — 2 positive / 41 negative mutation cases; CB-003 remains open |
| Rust fmt, Clippy and locked tests | **PASS** — 10/10 tests |
| Rust advisory scan | **PASS** — 83 locked dependencies, 1,207 advisories loaded, no vulnerability failure |
| Figma handoff exporter (separate Python suite) | **PASS — 7/7** |

`--allow-untracked-inputs` was valid only for that reviewed local integration
tree. A release candidate must provenance-pin/commit all canonical inputs and
rerun without that exception. These results do not prove authenticated staging,
signed-device behavior, full XCUI/snapshot/parity, production E2EE or backend
contracts.

## Targeted RU/EN Auth XCUI evidence — 2026-08-11

These result bundles are separate from the canonical verifier above:

| Locale / method | Result bundle | Result |
|---|---|---|
| EN — `testSignedOutEnglishAuthSurfaceValidatesLocallyWithoutAdvancing()` | `/private/tmp/nexus-wave8a-auth-en-lproj.xcresult` | **PASS — 1/1**, 0 failed, 0 skipped |
| RU — `testSignedOutAuthSurfaceValidatesLocallyWithoutAdvancing()` | `/private/tmp/nexus-wave8a-auth-ru-post-policy.xcresult` | **PASS — 1/1**, 0 failed, 0 skipped |

Both checks validate signed-out local copy without advancing the flow or
issuing an auth request. The EN bundle predates the final P1 source freeze; a
later post-freeze EN attempt did not complete and produced no result bundle,
so it is not counted. This is targeted locale evidence, not a complete
final-tree XCUI matrix.

## Dated integrated core verification — 2026-07-19

The working tree at that snapshot completed the package-wide Swift test suite,
integrated Debug and Release iOS Simulator builds, and the dated chat-list
XCUITest smoke after those screen slices were merged.

| Verification | Command / destination | Result |
|---|---|---|
| Swift package tests | `swift test --no-parallel` at 2026-07-19 20:44 Europe/Moscow | 61 XCTest + 380 Swift Testing = **441 passed**, 0 failures |
| Debug app build | `xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug -destination 'platform=iOS Simulator,id=295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48' -derivedDataPath /private/tmp/nexus-search-message-polish-debug build -quiet` | **BUILD SUCCEEDED** |
| Release app build | Nexus / Release / iOS Simulator, DerivedData `/private/tmp/nexus-search-message-polish-release` | **BUILD SUCCEEDED** |
| Final chat-list/search UI smoke | `NexusChatListSmokeUITests` | **TEST SUCCEEDED**; 5 executed, 4 passed, 1 explicit skip, 0 failures. Covered stable chat-row routing, server-backed new-message presentation, reversible detached search, and destructive-confirmed local recent-history clearing. Result: `/private/tmp/nexus-final-message-profile-ui/Logs/Test/Test-Nexus-2026.07.19_21-04-15-+0300.xcresult` |

This is not a blanket release-test `PASS`: the smoke suite has one explicit skip, and unsigned-device, signed-device, broader UI, staging-integration, performance and accessibility qualification remain outstanding. No physical-device or backend-staging result is inferred from Simulator success.

The final smoke initially exposed two automation/product regressions during the earlier polish pass: the compact story title could be selected instead of the identically named chat row, and detached search hid its own return control. This pass added a third regression contract for confirmed recent-search clearing. The first run exposed duplicated nested SwiftUI alert semantics on iOS 26; the UI query was scoped to the alert while the product action remained unchanged. The full smoke then passed.

## Historical/slice evidence only

| Scope | Recorded result | Limitation |
|---|---|---|
| Earlier integrated package regression | 425/425 pass, 0 failures | historical; superseded by the dated package run above |
| Chat-list package suite | 59 pass, 0 failures | feature-scoped |
| Earlier chat-list XCUITest smoke | 2 executed: 1 pass, 1 explicit skip, 0 failures | historical run; native swipe-disclosure close state lacks a stable XCUI query |
| Composer filtered suites | 10 pass, 0 failures | feature-scoped |
| Composer iOS Simulator build | `BUILD SUCCEEDED` | historical slice build; superseded by the final integrated Debug build above |
| Settings/Profile selected suites | 37/37 pass | feature-scoped; unscoped run overlapped other edits |
| Gifts suite | 5/5 pass | production backend remains unavailable |
| Bot experience suite | 7 pass, 0 failures | bot target only; production backend remains unavailable |
| Communities profile/channel suite | 37/37 pass | feature-scoped; visual capture remains pending |
| Messaging media/context model tests | 4/4 pass | targeted interaction model suite |
| Messaging presentation/motion slice | 18/18 pass | bubble grouping, composer capture states, context interaction models and fail-closed compact media-grid policy |
| NexusMessaging feature suite | 97/97 pass | historical feature-scoped run; later package membership must be read from CI |
| Older native build report | 260 total pass, 0 failures plus Debug/Release Simulator and unsigned device builds | dated evidence; superseded by later code changes |

## Visual test evidence

Strict unmasked diffs exist for Contacts, Settings Expanded, personal chat, group chat, group profile, primary chat list and three composer states. Every result remains `VISUAL_REVIEW_REQUIRED`; zero snapshots are parity PASS. See [FIGMA_PARITY_REPORT.md](FIGMA_PARITY_REPORT.md).

## Final commands/gates required

1. Unsigned arm64 device compile, followed by an approved signed archive/device build.
2. Broader `NexusUITests` flows beyond the green chat-list smoke, including replacing or closing the explicit skipped assertion.
3. Contract tests against sanitized staging fixtures.
4. Snapshot tests for all 49 frames and component variants.
5. Physical-device call/push/media/security/migration matrix.
6. Instruments performance run and accessibility audit.

The package tests, Debug/Release Simulator builds and chat-list/search UI smoke
were green on the 2026-07-19 tree. Do not infer current-tree totals or the
outstanding device, staging, broader UI or acceptance results from those dated
gates.
