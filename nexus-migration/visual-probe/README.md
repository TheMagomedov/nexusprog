# Independent discussion geometry probe

This QA-only XCTest target observes the **already installed**
`com.nexuscorp.chat.telegram-preview` app on the disposable baseline simulator.
It does not import app code or Rust code, rebuild/install the app, or modify the
protected `telegram-integration/UITests` suite. The standalone project structure
uses the existing integration test harness as its structural reference.

The original `testDiscussionMatchesNativeThemeAndControls` result remains **FAIL**:
its inner `feed-comment-field` accessibility frame was 22 points high versus a
36-point assertion. Source layout separately specifies a 44-point minimum for
the padded container. This probe independently measures
`feed-comment-input-capsule`; it does not reinterpret, replace or make the
original test pass.

The single test explicitly selects dark and light mode. In each mode it saves
labelled screenshots and accessibility trees of Feed, Chats, Calls, Settings, a
native conversation, and a Feed discussion before/after opening the keyboard.
JSON text attachments record inner field, capsule, composer and keyboard bounds.
It asserts the actual capsule accessibility height is at least 44 points, taps
near the capsule's lower edge, checks keyboard positioning, inserts a unique
ASCII token without pressing Send, deletes exactly the inserted token, and
checks the original draft after closing/reopening. An unexpected text change
fails the test rather than blindly deleting unrelated draft content. The
teardown restores light mode; no authentication or server-send action is used.
If the lower-edge tap fails, the probe records a failure and then taps the inner
editor to collect the remaining evidence; this fallback cannot turn the failed
hit check into a pass.

This measures accessibility geometry plus one real hit point and typing path;
it does not prove every pixel in the capsule is interactive or validate all
devices, text sizes, languages or keyboard configurations.

## Recorded result, 21 October 2026

The [isolated English run](../visual-baseline/2026-10-20/README.md) is **Failed**.
It records capsule/composer height 44 pt and inner field height 22 pt in both
themes. Both lower-edge taps fail; direct-field fallback opens the normal
keyboard, and the temporary token is inserted/deleted with exact draft
restoration in both themes. Closing/reopening is confirmed only for dark.
The late light reopen query timeout overlaps host Software Sleep, so that
step is unverified. All 20 PNG and four numeric geometry attachments are
retained, without changing the original protected test or app.

An earlier run on a profile left in Russian failed before reaching any geometry;
it is retained separately. Neither run is relabelled Passed.

## Build only

Run from the repository root. Set `NEXUS_QA_DEVICE_ID` to the UUID of a dedicated
English QA device, not the user's preview simulator. The isolated run recorded
in this baseline used `0A26D042-FBBA-4156-8B82-206BF1166351`; the earlier
`9DE10D6F-AD57-4BCF-9807-849F2D634D8D` profile retained Russian and must not be
reused as an English fixture. Building for testing must not overlap with
source changes to the probe, but it does not launch the app or UI tests.

```sh
export NEXUS_QA_DEVICE_ID='REPLACE_WITH_FRESH_EN_QA_UUID'
xcodebuild build-for-testing \
  -project nexus-migration/visual-probe/NexusDiscussionGeometryProbe.xcodeproj \
  -scheme NexusDiscussionGeometryProbe \
  -destination "platform=iOS Simulator,id=$NEXUS_QA_DEVICE_ID" \
  -derivedDataPath nexus-migration/.local/visual-probe/DerivedData \
  CODE_SIGNING_ALLOWED=NO
```

## Run only after the baseline suite has finished

Do not run this command while another test or operator uses the QA simulator.
The target supplies English/`en_US` launch arguments, but these **do not override
the app's persisted native language**. This probe uses English navigation labels;
run it on a fresh English QA profile, independently of a language-switch test.
A failure to locate `Settings` after a language test is a probe precondition
failure and provides no capsule or keyboard evidence. It needs the native
local-preview app and its original `local-post-001` fixture already installed.
Use this only on disposable QA data: settings, draft revisions and
navigation state can change, although the original draft text is restored and
no comment is sent.

```sh
xcodebuild test-without-building \
  -project nexus-migration/visual-probe/NexusDiscussionGeometryProbe.xcodeproj \
  -scheme NexusDiscussionGeometryProbe \
  -destination "platform=iOS Simulator,id=$NEXUS_QA_DEVICE_ID" \
  -derivedDataPath nexus-migration/.local/visual-probe/DerivedData \
  -resultBundlePath nexus-migration/.local/visual-probe/DiscussionGeometry.xcresult \
  -parallel-testing-enabled NO \
  -maximum-concurrent-test-simulator-destinations 1 \
  -only-testing:NexusDiscussionGeometryProbe/NexusDiscussionGeometryProbe/testDiscussionCapsuleAndKeyboardInBothThemes \
  CODE_SIGNING_ALLOWED=NO
```

Use a fresh result-bundle filename for a rerun. Keep both this result and the
original failed baseline result in the report; a pass here would establish a
different metric, not erase the original failure.
