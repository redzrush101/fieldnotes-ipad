#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/capture-ui.sh [--skip-build] [state ...]

Boot an available iPad simulator, build and install Fieldnotes, then capture one
screenshot per demo state into build/ui-screenshots/.

Demo states: shell list editor gallery trash locked
With no state arguments, every state is captured.

Options:
  --skip-build   Reuse the existing build in build/DerivedData
  -h, --help     Show this help

Environment:
  CAPTURE_RENDER_WAIT  Seconds to wait for the UI to render (default: 8)

This script requires macOS with Xcode, the iOS Simulator and python3.
EOF
}

die() {
  printf 'capture-ui: %s\n' "$*" >&2
  exit 1
}

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
project="$root/Fieldnotes.xcodeproj"
scheme="Fieldnotes"
bundle_id="com.redzrush101.fieldnotes"
derived_data="$root/build/DerivedData"
screenshots="$root/build/ui-screenshots"
render_wait="${CAPTURE_RENDER_WAIT:-8}"

all_states=(shell list editor gallery trash locked)
requested_states=()
skip_build=0

while (($#)); do
  case "$1" in
    --skip-build)
      skip_build=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      while (($#)); do
        requested_states+=("$1")
        shift
      done
      ;;
    -*)
      die "unknown option: $1 (see --help)"
      ;;
    *)
      requested_states+=("$1")
      shift
      ;;
  esac
done

if ((${#requested_states[@]} == 0)); then
  requested_states=("${all_states[@]}")
fi

for state in "${requested_states[@]}"; do
  known=0
  for candidate in "${all_states[@]}"; do
    if [[ "$state" == "$candidate" ]]; then
      known=1
      break
    fi
  done
  ((known)) || die "unknown demo state '$state' (choose from: ${all_states[*]})"
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  die 'this script requires macOS with Xcode and the iOS Simulator.'
fi

command -v xcrun >/dev/null 2>&1 || die 'xcrun was not found; install Xcode and its command line tools.'
command -v xcodebuild >/dev/null 2>&1 || die 'xcodebuild was not found; install Xcode.'
command -v python3 >/dev/null 2>&1 || die 'python3 is required to read the simctl device list.'
[[ -d "$project" ]] || die "project not found at $project"

mkdir -p "$screenshots"

sdk_major="$(
  xcodebuild -showsdks 2>/dev/null \
    | sed -n 's/.*iphonesimulator\([0-9][0-9.]*\).*/\1/p' \
    | tail -1 \
    | cut -d. -f1
)" || sdk_major=""

udid="$(
  xcrun simctl list devices available --json | SDK_MAJOR="$sdk_major" python3 -c '
import json
import os
import sys

try:
    devices = json.load(sys.stdin).get("devices", {})
except Exception as error:
    raise SystemExit(f"could not parse simctl device list: {error}")

# An installed runtime may be newer than the simulator SDK that Xcode ships,
# and xcodebuild cannot target those devices. Prefer the SDK major version,
# then fall back to any available runtime.
major = os.environ.get("SDK_MAJOR", "")
runtimes = sorted(devices, reverse=True)
if major:
    matching = [runtime for runtime in runtimes if f"iOS-{major}-" in runtime]
    if matching:
        runtimes = matching
for runtime in runtimes:
    for device in devices[runtime]:
        name = device.get("name", "")
        if device.get("isAvailable", True) and name.startswith("iPad"):
            print(device["udid"])
            raise SystemExit(0)

raise SystemExit("no available iPad simulator was found")
'
)" || die 'could not find an available iPad simulator.'

printf 'Using iPad simulator: %s\n' "$udid"

cleanup() {
  xcrun simctl terminate "$udid" "$bundle_id" >/dev/null 2>&1 || true
}
trap cleanup EXIT

xcrun simctl bootstatus "$udid" -b >/dev/null

if ((skip_build == 0)); then
  printf 'Building %s for the simulator...\n' "$scheme"
  xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Debug \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$derived_data" \
    build
fi

app_path="$derived_data/Build/Products/Debug-iphonesimulator/Fieldnotes.app"
[[ -d "$app_path" ]] || die "build product not found at $app_path (run without --skip-build)."

xcrun simctl install "$udid" "$app_path"

for state in "${requested_states[@]}"; do
  destination="$screenshots/$state.png"
  printf 'Capturing %s -> %s\n' "$state" "$destination"

  xcrun simctl terminate "$udid" "$bundle_id" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$bundle_id" -demoState "$state" >/dev/null
  # A cold debug launch on a shared runner can take several seconds. Wait
  # until the process is registered before the render wait starts, otherwise
  # the screenshot can capture the blank launch screen.
  launched=0
  for _ in $(seq 1 60); do
    services="$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null || true)"
    if grep -Fq "$bundle_id" <<<"$services"; then
      launched=1
      break
    fi
    sleep 0.5
  done
  if ((launched == 0)); then
    printf 'capture-ui: warning: %s did not register within 30s\n' "$bundle_id" >&2
  fi
  sleep "$render_wait"
  xcrun simctl io "$udid" screenshot "$destination" >/dev/null
  xcrun simctl terminate "$udid" "$bundle_id" >/dev/null 2>&1 || true
done

printf 'Screenshots written to %s\n' "$screenshots"
