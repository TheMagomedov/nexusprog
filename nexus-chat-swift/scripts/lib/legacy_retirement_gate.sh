#!/usr/bin/env bash

# Sourced by verify_native_release.sh and mutation-tested independently. The
# frozen source may remain until Gate G7, but it cannot become release input.

legacy_retirement_boundary_error() {
  printf 'ERROR: %s\n' "$1" >&2
  return 1
}

verify_legacy_retirement_boundary() {
  local repo_root="$1"
  local swift_root="$2"
  local legacy_relative="nexus-chat-flutter"
  local legacy_root="$repo_root/$legacy_relative"

  [[ ! -L "$legacy_root" ]] || {
    legacy_retirement_boundary_error \
      "Retained Flutter evidence must not be redirected through a symlink"
    return 1
  }
  [[ ! -e "$legacy_root" || -d "$legacy_root" ]] || {
    legacy_retirement_boundary_error \
      "Retained Flutter evidence path must be an ordinary directory"
    return 1
  }

  local gitlink
  gitlink="$(
    git -C "$repo_root" ls-files --stage -- "$legacy_relative" 2>/dev/null |
      awk '$1 == "160000" { print; exit }'
  )"
  [[ -z "$gitlink" ]] || {
    legacy_retirement_boundary_error \
      "Flutter source must not be reintroduced as a Git submodule"
    return 1
  }
  if [[ -f "$repo_root/.gitmodules" ]] &&
     grep -Eq \
       '^[[:space:]]*path[[:space:]]*=[[:space:]]*nexus-chat-flutter/?[[:space:]]*$' \
       "$repo_root/.gitmodules"
  then
    legacy_retirement_boundary_error \
      "Flutter source must not be declared as a Git submodule"
    return 1
  fi

  local graph_reference
  graph_reference="$(
    git -C "$repo_root" grep -n -Ei \
      'nexus-chat-flutter|Runner\.(xcodeproj|xcworkspace)|GeneratedPluginRegistrant|Flutter\.framework|App\.framework|package:flutter|flutter_export_environment|xcode_backend\.sh|(^|[^[:alnum:]_])(flutter|dart)([^[:alnum:]_]|$)' \
      -- \
      nexus-chat-swift/Package.swift \
      nexus-chat-swift/Nexus.xcodeproj/project.pbxproj \
      nexus-chat-swift/Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme \
      nexus-chat-swift/Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved \
      2>/dev/null || true
  )"
  if [[ -n "$graph_reference" ]]; then
    printf 'Forbidden Flutter release-graph references:\n%s\n' \
      "$graph_reference" >&2
    legacy_retirement_boundary_error \
      "Native Package/Xcode graph reintroduced a Flutter dependency"
    return 1
  fi

  local automation_reference
  automation_reference="$(
    git -C "$repo_root" grep -n -Ei \
      '(^|[^[:alnum:]_])(flutter|dart)[[:space:]]+(build|run|test|analyze|pub|compile)([^[:alnum:]_]|$)|nexus-chat-flutter(/|[^[:alnum:]_-]|$)' \
      -- \
      .github/workflows \
      nexus-chat-swift/scripts/build_run_signed_simulator.zsh \
      2>/dev/null || true
  )"
  if [[ -n "$automation_reference" ]]; then
    printf 'Forbidden Flutter automation references:\n%s\n' \
      "$automation_reference" >&2
    legacy_retirement_boundary_error \
      "Native CI must not build or execute the retained Flutter source"
    return 1
  fi

  [[ "$swift_root" == "$repo_root/nexus-chat-swift" ]] || {
    legacy_retirement_boundary_error \
      "Legacy boundary check received a non-canonical Swift root"
    return 1
  }

  return 0
}
