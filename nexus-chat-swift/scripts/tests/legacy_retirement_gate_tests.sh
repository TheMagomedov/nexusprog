#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$script_dir/../lib/legacy_retirement_gate.sh"

fixture_root="$(mktemp -d "${TMPDIR:-/tmp}/nexus-legacy-gate.XXXXXX")"
trap 'rm -rf "$fixture_root"' EXIT

make_fixture() {
  local name="$1"
  local root="$fixture_root/$name"
  mkdir -p \
    "$root/.github/workflows" \
    "$root/nexus-chat-flutter" \
    "$root/nexus-chat-swift/scripts" \
    "$root/nexus-chat-swift/Nexus.xcodeproj/xcshareddata/xcschemes" \
    "$root/nexus-chat-swift/Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
  : >"$root/nexus-chat-flutter/README.md"
  : >"$root/nexus-chat-swift/Package.swift"
  : >"$root/nexus-chat-swift/Nexus.xcodeproj/project.pbxproj"
  : >"$root/nexus-chat-swift/Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme"
  : >"$root/nexus-chat-swift/Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  : >"$root/.github/workflows/native.yml"
  : >"$root/nexus-chat-swift/scripts/build_run_signed_simulator.zsh"
  git -C "$root" init -q
  git -C "$root" add .
  printf '%s\n' "$root"
}

expect_pass() {
  local name="$1"
  local root="$2"
  verify_legacy_retirement_boundary \
    "$root" "$root/nexus-chat-swift" || {
      printf 'FAIL: expected pass: %s\n' "$name" >&2
      exit 1
    }
}

expect_fail() {
  local name="$1"
  local root="$2"
  if verify_legacy_retirement_boundary \
      "$root" "$root/nexus-chat-swift" >/dev/null 2>&1
  then
    printf 'FAIL: expected rejection: %s\n' "$name" >&2
    exit 1
  fi
}

retained="$(make_fixture retained-directory)"
expect_pass "retained ordinary source directory" "$retained"

absent="$(make_fixture future-absent-directory)"
rm -rf "$absent/nexus-chat-flutter"
expect_pass "future post-G7 absence" "$absent"

symlinked="$(make_fixture symlinked-directory)"
rm -rf "$symlinked/nexus-chat-flutter"
ln -s "$fixture_root" "$symlinked/nexus-chat-flutter"
expect_fail "symlinked legacy source" "$symlinked"

submodule="$(make_fixture submodule-declaration)"
printf '[submodule "legacy"]\n\tpath = nexus-chat-flutter\n\turl = fixture.invalid/legacy\n' \
  >"$submodule/.gitmodules"
git -C "$submodule" add .gitmodules
expect_fail "legacy submodule declaration" "$submodule"

gitlink="$(make_fixture gitlink-index-entry)"
git -C "$gitlink" rm -r --cached nexus-chat-flutter >/dev/null
git -C "$gitlink" update-index --add --cacheinfo \
  160000,1111111111111111111111111111111111111111,nexus-chat-flutter
expect_fail "legacy Gitlink index entry" "$gitlink"

package_dependency="$(make_fixture package-dependency)"
printf 'let legacy = "../nexus-chat-flutter"\n' \
  >"$package_dependency/nexus-chat-swift/Package.swift"
expect_fail "Swift package dependency" "$package_dependency"

xcode_dependency="$(make_fixture xcode-dependency)"
printf 'path = ios/Runner.xcworkspace;\n' \
  >"$xcode_dependency/nexus-chat-swift/Nexus.xcodeproj/project.pbxproj"
expect_fail "Xcode Runner dependency" "$xcode_dependency"

xcode_command="$(make_fixture xcode-command)"
printf 'shellScript = "flutter build ios";\n' \
  >"$xcode_command/nexus-chat-swift/Nexus.xcodeproj/project.pbxproj"
expect_fail "Xcode Flutter build phase" "$xcode_command"

ci_build="$(make_fixture ci-build)"
printf 'jobs:\n  legacy:\n    steps:\n      - run: flutter build ios\n' \
  >"$ci_build/.github/workflows/native.yml"
expect_fail "Flutter CI build" "$ci_build"

ci_path="$(make_fixture ci-source-path)"
printf 'jobs:\n  legacy:\n    steps:\n      - run: test -f nexus-chat-flutter/pubspec.yaml\n' \
  >"$ci_path/.github/workflows/native.yml"
expect_fail "legacy source as CI input" "$ci_path"

shipping_script="$(make_fixture shipping-script)"
printf 'dart run nexus-chat-flutter/tool/release.dart\n' \
  >"$shipping_script/nexus-chat-swift/scripts/build_run_signed_simulator.zsh"
expect_fail "Flutter source in shipping automation" "$shipping_script"

printf 'Legacy retirement boundary mutation tests passed.\n'
