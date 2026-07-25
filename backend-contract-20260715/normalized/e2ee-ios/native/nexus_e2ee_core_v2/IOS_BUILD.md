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

The last command creates `ios/NexusE2EECore.xcframework` with arm64 device and
arm64/x86_64 simulator slices. Commit/source-control the Rust source, lockfile,
header and build script; treat the generated XCFramework as a release artifact
whose SHA-256 must be recorded with the Android `.so` hashes.

Add this local pod inside the existing `target 'Runner' do` block in
`ios/Podfile`, before `flutter_install_all_ios_pods`:

```ruby
pod 'NexusE2EECore', :path => '.'
```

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
