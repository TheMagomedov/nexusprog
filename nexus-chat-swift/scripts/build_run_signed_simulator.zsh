#!/bin/zsh

set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  print -u2 "usage: $0 <simulator-udid> [derived-data-path]"
  exit 2
fi

nexus_simulator_id="$1"
nexus_script_directory="${0:A:h}"
nexus_repository_root="${nexus_script_directory:h}"
nexus_derived_data="${2:-/private/tmp/nexus-signed-simulator}"
nexus_app_path="${nexus_derived_data}/Build/Products/Debug-iphonesimulator/Nexus.app"

xcodebuild \
  -project "${nexus_repository_root}/Nexus.xcodeproj" \
  -scheme Nexus \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=${nexus_simulator_id}" \
  -derivedDataPath "${nexus_derived_data}" \
  CODE_SIGNING_ALLOWED=YES \
  build

nexus_simulated_entitlements="$(
  rg --files "${nexus_derived_data}/Build/Intermediates.noindex" \
    | rg '/Nexus\.app-Simulated\.xcent$' \
    | head -n 1
)"

if [[ -z "${nexus_simulated_entitlements}" ]]; then
  print -u2 "Simulator entitlements were not generated; refusing to install."
  exit 3
fi

nexus_application_identifier="$(
  plutil -extract application-identifier raw \
    "${nexus_simulated_entitlements}"
)"
nexus_keychain_group="$(
  plutil -extract keychain-access-groups.0 raw \
    "${nexus_simulated_entitlements}"
)"
nexus_bundle_identifier="$(
  plutil -extract CFBundleIdentifier raw "${nexus_app_path}/Info.plist"
)"

if [[ "${nexus_bundle_identifier}" != "com.nexuscorp.chat" \
  || "${nexus_application_identifier}" != *".com.nexuscorp.chat" \
  || "${nexus_keychain_group}" != "${nexus_application_identifier}" ]]; then
  print -u2 "Required application/keychain identifiers are missing."
  exit 4
fi

if ! otool -l "${nexus_app_path}/Nexus" | rg -q '__entitlements'; then
  print -u2 "Executable has no simulated entitlements; refusing to install."
  exit 5
fi

codesign --verify --deep --strict "${nexus_app_path}"
xcrun simctl install "${nexus_simulator_id}" "${nexus_app_path}"
xcrun simctl launch "${nexus_simulator_id}" "${nexus_bundle_identifier}"
