# Test report

Snapshot: 2026-07-19.

## Final integrated core verification

The final working tree completed the package-wide Swift test suite, integrated Debug and Release iOS Simulator builds, and the final chat-list XCUITest smoke after the active screen slices were merged.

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
| Earlier integrated package regression | 425/425 pass, 0 failures | historical; superseded by the final 433-test run above |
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
| NexusMessaging feature suite | 97/97 pass | historical feature-scoped run; current messaging changes are included in the green 441-test package run |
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

The package tests, Debug/Release Simulator builds and final chat-list/search UI smoke are green on the final working tree. Do not infer the outstanding device, staging, broader UI or acceptance results from those verified gates.
