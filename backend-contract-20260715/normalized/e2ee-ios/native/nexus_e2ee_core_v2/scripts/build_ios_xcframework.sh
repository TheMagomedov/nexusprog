#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This script must run on macOS with Xcode installed." >&2
  exit 1
fi

for command in cargo rustup xcrun xcodebuild lipo; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "Missing required command: $command" >&2
    exit 1
  }
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$(cd "$CORE_DIR/../.." && pwd)"
BUILD_DIR="$CORE_DIR/target/ios-xcframework"
OUTPUT="$APP_DIR/ios/NexusE2EECore.xcframework"
HEADER_DIR="$CORE_DIR/include"

rustup target add \
  aarch64-apple-ios \
  aarch64-apple-ios-sim \
  x86_64-apple-ios

export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-13.0}"
export CARGO_TARGET_DIR="$BUILD_DIR"

for target in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
  cargo build \
    --manifest-path "$CORE_DIR/Cargo.toml" \
    --release \
    --locked \
    --target "$target"
done

DEVICE_LIBRARY="$BUILD_DIR/aarch64-apple-ios/release/libnexus_e2ee_core.a"
SIMULATOR_ARM_LIBRARY="$BUILD_DIR/aarch64-apple-ios-sim/release/libnexus_e2ee_core.a"
SIMULATOR_X64_LIBRARY="$BUILD_DIR/x86_64-apple-ios/release/libnexus_e2ee_core.a"
UNIVERSAL_SIMULATOR_LIBRARY="$BUILD_DIR/libnexus_e2ee_core_simulator.a"

for library in \
  "$DEVICE_LIBRARY" \
  "$SIMULATOR_ARM_LIBRARY" \
  "$SIMULATOR_X64_LIBRARY"; do
  [[ -f "$library" ]] || {
    echo "Expected Rust archive was not produced: $library" >&2
    exit 1
  }
done

lipo -create \
  "$SIMULATOR_ARM_LIBRARY" \
  "$SIMULATOR_X64_LIBRARY" \
  -output "$UNIVERSAL_SIMULATOR_LIBRARY"

rm -rf "$OUTPUT"
xcodebuild -create-xcframework \
  -library "$DEVICE_LIBRARY" \
  -headers "$HEADER_DIR" \
  -library "$UNIVERSAL_SIMULATOR_LIBRARY" \
  -headers "$HEADER_DIR" \
  -output "$OUTPUT"

echo "Built $OUTPUT"
shasum -a 256 \
  "$DEVICE_LIBRARY" \
  "$UNIVERSAL_SIMULATOR_LIBRARY"
