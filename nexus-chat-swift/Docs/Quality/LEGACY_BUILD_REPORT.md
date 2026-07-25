# Legacy Build and Verification Report

Status: `BASELINE NOT REPRODUCIBLE`  
Snapshot: 2026-07-15  
Repository audited: `../../../nexus-chat-flutter`

## Executive result

The current Flutter/iOS application cannot be treated as a reproducible green
baseline. No successful clean build, analyzer run, full test run, archive, or
CI result was established from the current workspace. This does not prove the
product is nonfunctional; it means parity and performance claims lack a stable
reference until the source/toolchain are frozen and rerun.

No source file was changed during the platform audit. The five discovery/quality
reports in the native project were the only requested outputs.

## Source-control baseline

At audit time, the nested Flutter Git worktree reported:

| State | Count |
|---|---:|
| Modified/staged/deleted entries | 89 |
| Untracked entries | 102 |
| Deletions included above | 5 |

Important build/runtime inputs are untracked, including the iOS Firebase plist,
Pod lockfile, SwiftPM resolution file, and several substantial native Swift
bridges. The Xcode project references some of them. Therefore a clean checkout
of the current commit cannot reproduce the audited application.

There is also a nested legacy duplicate application tree. The canonical source
root and ownership of modified/untracked files must be declared before a parity
snapshot is created. Preserve all user work; do not reset or overwrite the
legacy tree.

## Toolchain and project facts

- Xcode 26.5 (build 17F42) and Swift 6.3.2 are installed.
- The legacy iOS target declares iOS 13.0 and Swift 5.
- Bundle ID is `com.nexuscorp.chat`.
- Marketing/build version observed: `1.0.248` / `255`.
- The iOS workspace mixes CocoaPods and a Flutter-generated SwiftPM package.
- The Flutter package graph includes a Git override following a branch, which
  is not a reproducible release pin.
- No app-owned CI workflow, Fastlane configuration, Docker backend, Tuist,
  XcodeGen, or app-target `PrivacyInfo.xcprivacy` was found.
- No backend executable is present; server behavior cannot be integration-tested
  from this repository alone.

## Build/test evidence

| Check | Result | Evidence/limitation |
|---|---|---|
| Property-list syntax | PASS | `Info.plist`, debug/release entitlements, Firebase plist, and export options passed `plutil -lint` |
| Current Xcode simulator build | BLOCKED | Existing discovery attempt exits 65 because the scheme invokes a removed Flutter SDK script under `/private/tmp/flutter-sdk` |
| Flutter analyze | NOT RUN / BLOCKED | No usable pinned Flutter executable was available at project-recorded paths |
| Flutter full tests | NOT RUN / BLOCKED | Existing logs show `PathNotFoundException` around native-assets manifest before meaningful test execution |
| Flutter IPA/archive | NOT PROVEN | Existing logs show missing expected `build/ios/ipa` output |
| Native unit tests | NOT RUN in this read-only audit | Current suite is far below native bridge risk surface |
| CI | ABSENT | No repository-owned pipeline provides an independent result |

The Xcode/package-resolution observation is not equivalent to a compiled app.
Do not label the legacy baseline green until a clean snapshot passes the full
command set below.

## Test inventory

- 226 files are present below the Flutter `test/` directory. They cover broad
  domain, security, service, and widget behavior and should become acceptance
  specifications for Swift rather than being deleted.
- `ios/RunnerTests` contains one Swift test file with four PiP policy tests.
- The app-owned top-level native Swift sources total approximately 10,966 lines,
  including CallKit/PushKit/WebRTC, background transfers, protected media,
  AVPlayer/PiP, WebKit/documents, location/MapKit, Twitch, media session, and
  glass bridges.

Native coverage is therefore insufficient for the amount and risk of native
code. Priority additions are Keychain migration, Firebase/push payloads,
CallKit durable protocol, deep links, background URLSession restoration,
protected-media golden vectors and residue cleanup, file protection, media
session arbitration, and AppDelegate/scene lifecycle.

## Security and configuration findings affecting builds

- Stop-ship: an APNs private key file exists in a local ignored handoff
  directory. Its contents were not read. Rotate/revoke it, remove all copies,
  and use secret management before any build artifact or workspace is shared.
- An ignored archived application contains an embedded provisioning profile.
  Keep build artifacts out of source handoffs and inspect artifact retention.
- The local Firebase iOS configuration and older backend handoff documentation
  identify different Firebase projects. A build can succeed while push delivery
  silently fails; environment alignment is a release gate.
- Regular and VoIP push registration paths log token previews/backend fragments
  and can treat non-2xx responses as success because the shared HTTP client
  accepts all statuses below 600. The native implementation must require 2xx
  and fully redact tokens.
- WebSocket logging includes shortened raw payloads and parse failures; its
  persistent queue can place message text in UserDefaults. Do not run production
  parity telemetry until redaction/storage controls exist.
- No app-owned privacy manifest was found.

## Known functional compatibility defects

Read-only source inspection found these concrete iOS boundary defects:

1. App-lock Dart code invokes `setSecureScreen`; AppDelegate implements
   `setScreenSecurity`. The call is swallowed on error, so one screen shield path
   can fail silently.
2. Attachment preview invokes `openFile`; AppDelegate has no matching iOS
   method handler.
3. AppDelegate exposes consumers for pending notification tap and web-login
   data but no assignment to those pending slots was found.
4. AppDelegate handles invite/join links only, while the application generates
   profile/user and web-login links and documents chat/message routes.

These should be frozen as failing legacy acceptance tests and fixed in typed
native services. A successful compile would not prove them correct.

## Procedure to establish a trustworthy legacy baseline

Run only after the APNs-key incident is closed and an immutable, secret-free
snapshot/worktree is created.

### 1. Source and artifact inventory

```sh
git status --short
git ls-files --others --exclude-standard
git diff --check
git rev-parse HEAD
```

Record the commit, patch/snapshot identifier, Flutter/Dart/Xcode/CocoaPods
versions, selected Firebase environment name (not credentials), simulator/device
OS, and command exit codes. Ensure no build log or attachment contains secrets
or personal data.

### 2. Configuration validation

```sh
plutil -lint ios/Runner/Info.plist
plutil -lint ios/Runner/Runner.entitlements
plutil -lint ios/Runner/RunnerRelease.entitlements
plutil -lint ios/Runner/GoogleService-Info.plist
pod install --project-directory=ios
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -showBuildSettings
```

Compare Firebase project identity through a redacted environment report. Do not
print API keys, tokens, private keys, service-account data, or provisioning
profiles into CI logs.

### 3. Flutter reference checks

```sh
flutter --version
flutter doctor -v
flutter pub get
dart analyze
flutter test --concurrency=1
```

Then run targeted suites for auth refresh races, WebSocket reconnect/outbox,
replies/threads, scheduling, group read receipts, message editing/transfers,
one-time/ephemeral media, push payload routing, calls, and migration storage.
Archive JUnit/results and coverage, not content-bearing application logs.

### 4. Legacy iOS build/tests

Use an installed simulator name available on the build host rather than copying
this example blindly:

```sh
xcodebuild -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO test
```

Release/archive validation requires the approved signing environment and must
inspect, not expose, the archived entitlements and embedded configuration.

### 5. Physical-device gates

Simulator results are insufficient for:

- APNs/FCM and token refresh;
- PushKit/CallKit killed-state answer/end;
- camera, microphone, audio route, interruption, Bluetooth/AirPlay as scoped;
- background URLSession continuation after update/termination;
- Keychain access and complete file protection before first unlock/while locked;
- universal links and production AASA;
- PiP/system media session;
- capture/mirroring response and protected-media residue;
- memory/thermal/energy behavior on the oldest approved device.

## Native rewrite verification commands

Once the native project and schemes exist, CI should run equivalent commands
for every supported destination:

```sh
xcodebuild -resolvePackageDependencies -project NexusChat.xcodeproj
xcodebuild -project NexusChat.xcodeproj -scheme NexusChat \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild -project NexusChat.xcodeproj -scheme NexusChat \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO test-without-building
swift test
```

Adjust project/workspace and schemes to the final repository rather than
creating aliases solely to match this report. Add lint/format, strict-concurrency
warnings-as-errors, privacy-manifest validation, dependency/SBOM checks, secret
scan, archive entitlement inspection, and UI/accessibility/performance suites.

## Performance evidence still required

No defensible Flutter performance baseline was supplied. Before claiming the
native app is faster, measure both snapshots on the same devices/datasets:

- cold/warm launch and time to interactive;
- auth/chat-list tap/send-visible latency;
- 1k/10k/100k message scrolling, hitch rate, 60/120 Hz behavior;
- memory per chat/story/call/browser/document screen;
- media first frame, recorder start, upload/download throughput and recovery;
- database p50/p95/p99, disk growth, network, battery, thermal state;
- crash-free sessions and hang rate.

Use Instruments/XCTest signposts and `xcrun xctrace` for Time Profiler,
Allocations, Energy, and Core Animation. Test oldest supported iPhone, median
device, ProMotion device, iPad, Low Power Mode, Low Data Mode, offline/reconnect,
and adverse network profiles.

## Exit criteria

The legacy baseline becomes `REPRODUCIBLE` only when:

1. source and generated/config inputs are captured without secrets;
2. a clean machine resolves the pinned Flutter/CocoaPods/SPM graph;
3. analyze, full tests, simulator build/tests, and signed device archive pass;
4. critical real-device push/call/background/protected-data flows pass;
5. Firebase/backend/signing identity is authoritative and documented;
6. logs/artifacts pass privacy and secret scans;
7. performance metrics and test results are versioned and repeatable.

Until then, the legacy source/tests are valuable behavioral evidence, but not a
green build or quantitative performance oracle.
