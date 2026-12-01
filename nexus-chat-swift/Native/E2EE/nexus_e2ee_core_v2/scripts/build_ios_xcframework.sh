#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This script must run on macOS with Xcode installed." >&2
  exit 1
fi

for command in cargo rustup xcrun xcodebuild lipo shasum find sort awk python3; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "Missing required command: $command" >&2
    exit 1
  }
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_DIR="$(cd "$CORE_DIR/../../.." && pwd)"
BUILD_DIR="$CORE_DIR/target/ios-xcframework"
VENDOR_DIR="$PROJECT_DIR/Vendor"
OUTPUT="$VENDOR_DIR/NexusE2EECore.xcframework"
STAGED_OUTPUT="$VENDOR_DIR/.NexusE2EECore.staged.$$.xcframework"
BACKUP_OUTPUT="$VENDOR_DIR/.NexusE2EECore.xcframework.backup.$$"
HASH_MANIFEST="$CORE_DIR/IOS_RELEASE_SHA256.txt"
HASH_MANIFEST_TMP="$CORE_DIR/.IOS_RELEASE_SHA256.txt.tmp.$$"
HEADER_DIR="$CORE_DIR/include"
PUBLISHED=0

cleanup() {
  rm -rf "$STAGED_OUTPUT"
  rm -f "$HASH_MANIFEST_TMP"
  if [[ -e "$BACKUP_OUTPUT" && "$PUBLISHED" -ne 1 ]]; then
    rm -rf "$OUTPUT"
    mv "$BACKUP_OUTPUT" "$OUTPUT"
  elif [[ -e "$BACKUP_OUTPUT" ]]; then
    rm -rf "$BACKUP_OUTPUT"
  fi
}
trap cleanup EXIT

mkdir -p "$VENDOR_DIR"

# Never publish an artifact unless its host protocol and C-ABI tests pass.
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

# Apple nm can lag behind the LLVM version used by current stable Rust and
# reject otherwise linkable object attributes. A tiny C executable is a
# stronger ABI check: each target must resolve and link both public functions.
ABI_PROBE_SOURCE="$BUILD_DIR/nexus_e2ee_abi_probe.c"
printf '%s\n' \
  '#include "nexus_e2ee.h"' \
  'int main(void) {' \
  '    const uint8_t request[] = "{\"op\":\"version\"}";' \
  '    const uint8_t key[32] = {0};' \
  '    char *result = nexus_e2ee_call(request, sizeof(request) - 1, key, 32);' \
  '    nexus_e2ee_string_free(result);' \
  '    return result == 0;' \
  '}' > "$ABI_PROBE_SOURCE"

xcrun --sdk iphoneos clang \
  -arch arm64 \
  -miphoneos-version-min="$IPHONEOS_DEPLOYMENT_TARGET" \
  -I "$HEADER_DIR" \
  "$ABI_PROBE_SOURCE" "$DEVICE_LIBRARY" \
  -o "$BUILD_DIR/nexus_e2ee_abi_probe_device"
xcrun --sdk iphonesimulator clang \
  -arch arm64 \
  -mios-simulator-version-min="$IPHONEOS_DEPLOYMENT_TARGET" \
  -I "$HEADER_DIR" \
  "$ABI_PROBE_SOURCE" "$UNIVERSAL_SIMULATOR_LIBRARY" \
  -o "$BUILD_DIR/nexus_e2ee_abi_probe_simulator_arm64"
xcrun --sdk iphonesimulator clang \
  -arch x86_64 \
  -mios-simulator-version-min="$IPHONEOS_DEPLOYMENT_TARGET" \
  -I "$HEADER_DIR" \
  "$ABI_PROBE_SOURCE" "$UNIVERSAL_SIMULATOR_LIBRARY" \
  -o "$BUILD_DIR/nexus_e2ee_abi_probe_simulator_x86_64"

xcodebuild -create-xcframework \
  -library "$DEVICE_LIBRARY" \
  -headers "$HEADER_DIR" \
  -library "$UNIVERSAL_SIMULATOR_LIBRARY" \
  -headers "$HEADER_DIR" \
  -output "$STAGED_OUTPUT"

# Xcode may emit the same slices in either order. Canonicalize the array
# before pinning the packaging manifest so identical builds have stable hashes.
python3 - "$STAGED_OUTPUT/Info.plist" <<'PYTHON'
import plistlib
import sys
from pathlib import Path

path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
info["AvailableLibraries"].sort(key=lambda entry: entry["LibraryIdentifier"])
path.write_bytes(plistlib.dumps(info))
PYTHON

# SwiftPM binary targets require an explicit Clang module name matching
# Package.swift; xcodebuild only copies the public header by itself.
while IFS= read -r headers; do
  printf '%s\n' \
    'module NexusE2EECoreC {' \
    '    header "nexus_e2ee.h"' \
    '    export *' \
    '}' > "$headers/module.modulemap"
done < <(find "$STAGED_OUTPUT" -type d -name Headers | LC_ALL=C sort)

: > "$HASH_MANIFEST_TMP"
while IFS= read -r artifact; do
  hash="$(shasum -a 256 "$artifact" | awk '{print toupper($1)}')"
  relative_path="${artifact#"$STAGED_OUTPUT"/}"
  printf '%s  %s\n' \
    "$hash" \
    "Vendor/NexusE2EECore.xcframework/$relative_path" \
    >> "$HASH_MANIFEST_TMP"
done < <(find "$STAGED_OUTPUT" -type f | LC_ALL=C sort)

# The old verified binary remains in place until the replacement is fully
# built, inspected and hashed. A failed move is rolled back by the EXIT trap.
if [[ -e "$OUTPUT" ]]; then
  mv "$OUTPUT" "$BACKUP_OUTPUT"
fi
mv "$STAGED_OUTPUT" "$OUTPUT"
mv "$HASH_MANIFEST_TMP" "$HASH_MANIFEST"
PUBLISHED=1
rm -rf "$BACKUP_OUTPUT"

echo "Built $OUTPUT"
echo "Pinned artifact hashes in $HASH_MANIFEST"
