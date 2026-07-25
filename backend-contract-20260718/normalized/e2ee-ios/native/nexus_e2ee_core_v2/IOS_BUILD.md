# Nexus E2EE core for iOS

The iOS binary must be built from the same locked Rust source and Cargo.lock as
Android. Do not copy an archive from an untrusted machine and do not switch on
`SecretChatPipeline.clientBuildReady` merely because CocoaPods installed.

## Build on the iOS developer's Mac

Requirements: current stable Rust 1.88 or newer, Xcode command-line tools,
CocoaPods, and the Nexus Chat Flutter checkout.

```bash
cd nexus_chat
cargo test --manifest-path native/nexus_e2ee_core_v2/Cargo.toml --locked
cargo audit --file native/nexus_e2ee_core_v2/Cargo.lock
bash native/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh
```

The last command runs the full Rust protocol suite, verifies both exported C
symbols and creates `ios/NexusE2EECore.xcframework` with arm64 device and
arm64/x86_64 simulator slices. It atomically replaces the prior artifact and
writes a per-file release manifest to
`native/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt`. The Podfile automatically
adds the local pod only when the XCFramework exists, so builds without the
audited artifact remain usable but closed chats fail closed.

Commit/source-control the Rust source, lockfile, header, build script, interop
vectors and the release hash manifest. Distribute the generated XCFramework as
a pinned release artifact; never rebuild it implicitly during an Xcode build.

Then run:

```bash
cd ios
pod install --repo-update
cd ..
flutter clean
flutter pub get
flutter build ios --release --no-codesign
```

Confirm both exported symbols are retained in the final Runner binary:

```bash
nm -gU build/ios/iphoneos/Runner.app/Runner | \
  grep -E '_nexus_e2ee_(call|string_free)$'
```

Run a real-device Android-to-iOS exchange, process restart/recovery, tampered
signature, identity change, metadata/commitment mismatch, replay, logout wipe,
account deletion wipe, and selected-message report disclosure test. The E2EE
flag stays false if any test fails or if the report action can expose plaintext
before verification and ratchet persistence.

The same `android_ios_v2.json` protocol vectors run in Rust on every host and
in `RunnerTests` against the final iOS C ABI. Run the iOS suite before release:

```bash
xcodebuild test \
  -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```
