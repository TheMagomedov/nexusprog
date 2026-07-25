# Nexus E2EE core: native Swift iOS build

The checked-in Rust source is the `0.2.0` / ABI `2` core from backend handoff
0035. This repository is a native Swift Package/Xcode application, not the
Flutter layout referenced by the upstream handoff. The build script therefore
publishes the verified artifact directly to:

`Vendor/NexusE2EECore.xcframework`

SwiftPM imports that artifact as the `NexusE2EECoreC` binary target. CocoaPods,
`Runner.xcworkspace`, and a generated `ios/` folder are not used here.

## Prerequisites

- macOS with the selected Xcode command-line tools;
- stable Rust and `rustup`;
- installed or downloadable `aarch64-apple-ios`,
  `aarch64-apple-ios-sim`, and `x86_64-apple-ios` targets.

From the `nexus-chat-swift` root:

```bash
rustc --version
cargo --version
cargo test \
  --manifest-path Native/E2EE/nexus_e2ee_core_v2/Cargo.toml \
  --locked
bash Native/E2EE/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh
```

The script runs the host protocol/C-ABI suite first, builds all three Apple
targets with the locked dependency graph, verifies the device/simulator
architectures and both exported symbols, creates a SwiftPM module map, and
stages the complete XCFramework before replacing the old verified artifact.
If publication fails after the old artifact is moved aside, the EXIT handler
restores it.

Per-file artifact hashes are written to
`Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt`. Keep that manifest
with release evidence and compare it in CI before signing an app.

Expected public symbols:

- `nexus_e2ee_call`
- `nexus_e2ee_string_free`

After rebuilding, verify the Swift boundary and an unsigned device build:

```bash
swift test --filter NexusE2EETests
xcodebuild \
  -project Nexus.xcodeproj \
  -scheme Nexus \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

Building and linking the core is not authority to enable secret chats.
`E2EEProtocolPolicy.clientBuildReady` remains false until independent real
Android ↔ iPhone interoperability, restart/replay/tamper, identity-change,
crypto-erasure, and security-review evidence is complete.
