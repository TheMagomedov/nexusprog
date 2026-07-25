#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This script must run on macOS with Xcode installed." >&2
  exit 1
fi

for command in cargo rustup xcrun xcodebuild lipo shasum grep find sort awk; do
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
STAGED_OUTPUT="$APP_DIR/ios/NexusE2EECore.xcframework.tmp.$$"
HASH_MANIFEST="$CORE_DIR/IOS_RELEASE_SHA256.txt"
HASH_MANIFEST_TMP="$HASH_MANIFEST.tmp.$$"
HEADER_DIR="$CORE_DIR/include"

cleanup() {
  rm -rf "$STAGED_OUTPUT"
  rm -f "$HASH_MANIFEST_TMP"
}
trap cleanup EXIT

cargo test \
  --manifest-path "$CORE_DIR/Cargo.toml" \
  --locked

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

[[ "$(lipo -archs "$DEVICE_LIBRARY")" == "arm64" ]] || {
  echo "Unexpected iOS device architecture" >&2
  exit 1
}
SIMULATOR_ARCHS="$(lipo -archs "$UNIVERSAL_SIMULATOR_LIBRARY")"
[[ "$SIMULATOR_ARCHS" == *"arm64"* && "$SIMULATOR_ARCHS" == *"x86_64"* ]] || {
  echo "Simulator archive must contain arm64 and x86_64" >&2
  exit 1
}

for symbol in _nexus_e2ee_call _nexus_e2ee_string_free; do
  xcrun nm -gU "$DEVICE_LIBRARY" | grep -q " $symbol$" || {
    echo "Missing exported device symbol: $symbol" >&2
    exit 1
  }
  xcrun nm -gU "$UNIVERSAL_SIMULATOR_LIBRARY" | grep -q " $symbol$" || {
    echo "Missing exported simulator symbol: $symbol" >&2
    exit 1
  }
done

rm -rf "$STAGED_OUTPUT"
xcodebuild -create-xcframework \
  -library "$DEVICE_LIBRARY" \
  -headers "$HEADER_DIR" \
  -library "$UNIVERSAL_SIMULATOR_LIBRARY" \
  -headers "$HEADER_DIR" \
  -output "$STAGED_OUTPUT"

rm -rf "$OUTPUT"
mv "$STAGED_OUTPUT" "$OUTPUT"

: > "$HASH_MANIFEST_TMP"
find "$OUTPUT" -type f | LC_ALL=C sort | while IFS= read -r artifact; do
  hash="$(shasum -a 256 "$artifact" | awk '{print toupper($1)}')"
  relative_path="${artifact#"$APP_DIR"/}"
  printf '%s  %s\n' "$hash" "$relative_path" >> "$HASH_MANIFEST_TMP"
done
mv "$HASH_MANIFEST_TMP" "$HASH_MANIFEST"

echo "Built $OUTPUT"
echo "Pinned artifact hashes in $HASH_MANIFEST"
