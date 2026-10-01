#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/run_local_simulator.zsh [UDID] [--skip-build] [--screen SCREEN]
       scripts/run_local_simulator.zsh [--udid UDID] [--skip-build] [--screen SCREEN]

Build and launch the isolated Debug UI preview in an available simulator.
Without a UDID, choose an available iPhone 17 Pro (prefer an already booted one).

Options:
  --udid UDID      Select an available iOS simulator explicitly.
  --skip-build     Install the existing Debug app from .build/ci-derived-data.
  --screen SCREEN  Open chats (default), chat, long-chat, settings, feed, status,
                   calls, or search.
  --local-session UUID
                   Use a persistent, isolated local chat session (reuse UUID to
                   test a process restart; text, replies and files stay local).
  --network MODE  With --local-session: online (default), offline, slow,
                   reconnect (offline for 6 seconds), or lost-response.
  -h, --help       Show this help without building or launching anything.

Without --local-session each launch uses fresh visual fixtures.
The local lab uses the real SQLite cache/outbox with a simulated transport;
it does not verify server behavior or iOS background execution.
USAGE
}

fail() {
  print -u2 -- "Error: $*"
  exit 1
}

argument_error() {
  print -u2 -- "Error: $*"
  usage >&2
  exit 2
}

requested_udid=""
skip_build=0
preview_screen="chats"
preview_screen_selected=0
local_session=""
network_mode="online"
while (( $# > 0 )); do
  case "$1" in
    --skip-build)
      skip_build=1
      shift
      ;;
    --local-session)
      (( $# >= 2 )) || argument_error "Missing UUID for --local-session"
      [[ -z "$local_session" ]] || argument_error "Specify one local session"
      local_session="$2"
      [[ "$local_session" =~ '^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$' ]] \
        || argument_error "Invalid local session UUID"
      shift 2
      ;;
    --network)
      (( $# >= 2 )) || argument_error "Missing mode for --network"
      network_mode="$2"
      case "$network_mode" in
        online|offline|slow|reconnect|lost-response) ;;
        *) argument_error "Invalid network mode: $network_mode" ;;
      esac
      shift 2
      ;;
    --udid)
      (( $# >= 2 )) || argument_error "Missing value for --udid"
      [[ -z "$requested_udid" ]] || argument_error "Specify one simulator UDID"
      requested_udid="$2"
      [[ -n "$requested_udid" ]] || argument_error "Simulator UDID cannot be empty"
      shift 2
      ;;
    --screen)
      (( $# >= 2 )) || argument_error "Missing value for --screen"
      (( ! preview_screen_selected )) || argument_error "Specify one preview screen"
      preview_screen="$2"
      preview_screen_selected=1
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      argument_error "Unknown option: $1"
      ;;
    *)
      [[ -z "$requested_udid" ]] || argument_error "Specify one simulator UDID"
      requested_udid="$1"
      [[ -n "$requested_udid" ]] || argument_error "Simulator UDID cannot be empty"
      shift
      ;;
  esac
done

if [[ -z "$local_session" && "$network_mode" != "online" ]]; then
  argument_error "--network requires --local-session"
fi
preview_destination_arguments=()
case "$preview_screen" in
  chats) ;;
  chat)
    preview_destination_arguments=(--nexus-ui-preview-chat)
    ;;
  long-chat)
    preview_destination_arguments=(--nexus-ui-preview-chat --nexus-ui-preview-long-chat)
    ;;
  settings|feed|status|calls|search)
    preview_destination_arguments=("--nexus-ui-preview-$preview_screen")
    ;;
  *)
    argument_error "Invalid preview screen: $preview_screen"
    ;;
esac

if [[ -n "$requested_udid" ]]; then
  [[ "$requested_udid" =~ '^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$' ]] \
    || argument_error "Invalid simulator UDID: $requested_udid"
fi

for required_command in xcrun python3 uuidgen codesign; do
  command -v "$required_command" >/dev/null 2>&1 \
    || fail "Missing required command: $required_command"
done

project_root="${0:A:h:h}"
derived_data="$project_root/.build/ci-derived-data"
source_packages="$project_root/.build/ci-source-packages"
app_bundle="$derived_data/Build/Products/Debug-iphonesimulator/Nexus.app"
resolved_packages="$project_root/Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

simulator_record="$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
requested = sys.argv[1].upper()
available = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" not in runtime:
        continue
    version = tuple(int(part) for part in re.findall(r"\d+", runtime.rsplit(".iOS-", 1)[1]))
    for device in devices:
        if not device.get("isAvailable", False):
            continue
        matches = device["udid"].upper() == requested if requested else device["name"] == "iPhone 17 Pro"
        if matches:
            available.append((device["state"] == "Booted", version, device["udid"], device))
if not available:
    target = requested or "iPhone 17 Pro"
    sys.exit("No available iOS simulator found for " + target + ". Create one in Xcode or pass an available UDID.")
device = max(available, key=lambda item: item[:3])[3]
print(device["udid"] + "|" + device["state"] + "|" + device["name"])
' "$requested_udid")" || fail "Could not select a simulator"
IFS='|' read -r simulator_udid simulator_state simulator_name <<< "$simulator_record"
print -- "Simulator: $simulator_name ($simulator_udid)"

if (( ! skip_build )); then
  [[ -f "$resolved_packages" ]] || fail "Missing frozen Package.resolved: $resolved_packages"
  mkdir -p "$derived_data" "$source_packages"
  xcrun xcodebuild -quiet \
    -project "$project_root/Nexus.xcodeproj" \
    -scheme Nexus \
    -configuration Debug \
    -destination "platform=iOS Simulator,id=$simulator_udid" \
    -derivedDataPath "$derived_data" \
    -clonedSourcePackagesDirPath "$source_packages" \
    -onlyUsePackageVersionsFromResolvedFile \
    -disableAutomaticPackageResolution \
    -skipPackageUpdates \
    CODE_SIGN_IDENTITY=- \
    CODE_SIGNING_ALLOWED=YES \
    COMPILER_INDEX_STORE_ENABLE=NO \
    build
fi

[[ -d "$app_bundle" ]] || fail "Debug app is missing; rerun without --skip-build: $app_bundle"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_bundle/Info.plist")"
[[ "$bundle_id" == "com.nexuscorp.chat" ]] \
  || fail "Unexpected app bundle identifier: $bundle_id"
codesign --verify --deep --strict "$app_bundle"

if [[ "$simulator_state" == "Shutdown" ]]; then
  xcrun simctl boot "$simulator_udid"
fi
xcrun simctl bootstatus "$simulator_udid" -b
xcrun simctl install "$simulator_udid" "$app_bundle"

run_id="${local_session:-$(uuidgen)}"
if [[ -n "$local_session" ]]; then
  preview_destination_arguments+=(--nexus-local-lab)
fi
env \
  SIMCTL_CHILD_NEXUS_LOCAL_NETWORK="$network_mode" \
  SIMCTL_CHILD_NEXUS_UI_TEST_PREVIEW=1 \
  SIMCTL_CHILD_NEXUS_UI_TEST_AUTH_MODE=signed-out \
  SIMCTL_CHILD_NEXUS_UI_TEST_AUTH_RUN_ID="$run_id" \
  SIMCTL_CHILD_NEXUS_UI_TEST_AUTH_LANGUAGE=ru \
  xcrun simctl launch --terminate-running-process \
    "$simulator_udid" "$bundle_id" \
    --nexus-ui-preview \
    --nexus-ui-preview-light \
    --nexus-ui-auth-signed-out \
    --nexus-ui-auth-language-ru \
    "${preview_destination_arguments[@]}" \
    -AppleLanguages '(ru)' \
    -AppleLocale ru_RU

if [[ -n "$local_session" ]]; then
  print -- "Launched persistent local chat session $run_id (network: $network_mode)."
else
  print -- "Launched isolated $preview_screen UI preview (run $run_id). Open Simulator to inspect it."
fi
