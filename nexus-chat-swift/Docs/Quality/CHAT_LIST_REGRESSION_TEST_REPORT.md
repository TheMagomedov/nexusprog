# Chat List Regression Test Report

Updated: 2026-07-19

## Automated coverage added

`Tests/NexusChatListTests/ChatListInteractionRegressionTests.swift` protects
the deterministic part of the release-blocking chat-list contract:

- a fresh `ChatListStore` has no restored rows, refresh, search, or in-progress
  mutation that could represent an already active row action;
- `ChatSummary.id` remains the authoritative server `ChatID` after row content
  and ordering change, and the visible route payload retains that exact ID;
- the verified native-swipe capability set is archive, pin, mute, and unread;
  unverified contracts fail closed and Saved Messages cannot be archived;
- selecting Archive loads a separate projection and returning to Inbox restores
  the original inbox model without applying a mutation;
- the Communities folder projects both groups and channels and excludes
  personal/secret chats.
- native disclosure state starts closed, keeps at most one stable `ChatID`,
  and clears on the deterministic vertical-scroll boundary;
- stories and the archive entry cannot acquire chat-row swipe actions;
- tap routing is emitted only for a real chat row and preserves its server ID;
- contextual actions retain the structured Figma order;
- search scopes without a verified API contract fail closed;
- all geometry extracted for the six chat-list frames is locked by tests.

Verified package command (2026-07-19):

```text
swift test --filter NexusChatListTests
```

Result: **59 tests passed, 0 failures** (55 XCTest cases plus 4 Swift Testing
cache/privacy cases).

## XCUITest smoke coverage

`Nexus.xcodeproj` now contains a real `NexusUITests` UI-test bundle, linked to
the existing app target and included in the shared `Nexus` scheme.
`NexusUITests/NexusChatListSmokeUITests.swift` launches the deterministic Debug
preview and verifies without fixed screen coordinates that:

- no archive/mute/read/pin swipe-action button is exposed on fresh launch;
- tapping the `Александра` fixture opens a conversation toolbar with a Back
  control and matching chat identity;
- after a semantic `swipeUp()`, the Saved Messages row remains hittable and
  routes to its matching conversation toolbar.

Verified command:

```text
xcodebuild test -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
  -destination 'platform=iOS Simulator,id=295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48' \
  -derivedDataPath /private/tmp/nexus-figma-vs01 \
  -only-testing:NexusUITests/NexusChatListSmokeUITests
```

Result: `TEST SUCCEEDED`; 2 executed, 1 passed, 1 skipped, 0 failures. Result
bundle:
`/private/tmp/nexus-figma-vs01/Logs/Test/Test-Nexus-2026.07.19_12-31-34-+0300.xcresult`.

## Remaining physical gesture boundary

The production list uses native SwiftUI `swipeActions`, whose physical open/
closed disclosure state has no stable public XCUI query. The dedicated
`testPhysicalSwipeDisclosureClosesOnVerticalScroll` therefore reports
`XCTSkip` instead of using fixed-coordinate heuristics. A future stable system
accessibility hook or Apple-supported assertion is still required to mark that
single physical closure check PASS.
