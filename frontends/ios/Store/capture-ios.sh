#!/usr/bin/env bash
# Boots the biggest iPhone and iPad simulators, installs a built simulator app, opens it on each of the brand's screens
# (Store/store.default.json, Brands/<brand>/store.json) and saves a screenshot of each.
#
#   capture-ios.sh <brand> <path to Rellm.app built for the iOS Simulator> <output dir>
#
# Writes <output dir>/iphone/NN-<id>.png and <output dir>/ipad/NN-<id>.png at the simulators' native resolution. The
# devices are the newest "iPhone N Pro Max" (6.9") and "iPad Pro 13-inch" the newest installed iOS runtime offers: the
# sizes App Store Connect asks for. Needs macOS with Xcode, and jq.
set -euo pipefail

brand="${1:?usage: capture-ios.sh <brand> <app> <out>}"
app="${2:?usage: capture-ios.sh <brand> <app> <out>}"
out="${3:?usage: capture-ios.sh <brand> <app> <out>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Long enough for the splash, the server's branding and the first page of its content to arrive.
settle="${STORE_SETTLE_SECONDS:-15}"

[ -d "$app" ] || { echo "error: no app at $app" >&2; exit 1; }
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
screens="$("$here/screens.sh" "$brand")"
[ -n "$screens" ] || { echo "error: no screens configured for $brand" >&2; exit 1; }

# The newest iOS runtime that can run both devices. Not simply the newest: a runner can carry several runtimes of one
# version, and some are device-specific variants (e.g. "iOS-27-2-iPhone19-4", which offers only "iPhone Duo") that tie
# with the full one on version and used to be picked.
runtime_json="$(xcrun simctl list runtimes available -j \
  | jq -c '[.runtimes[]
      | select((.platform // .name) | test("^iOS"))
      | select(any(.supportedDeviceTypes[]?; .name | test("^iPhone [0-9]+ Pro Max$")))
      | select(any(.supportedDeviceTypes[]?; .name | test("^iPad Pro 13-inch")))]
    | sort_by(.version | split(".") | map(tonumber)) | last')"
[ "$runtime_json" != "null" ] || {
  echo "error: no installed iOS simulator runtime offers both an 'iPhone N Pro Max' and an 'iPad Pro 13-inch'; installed:" >&2
  xcrun simctl list runtimes available >&2
  exit 1
}
runtime="$(jq -r .identifier <<<"$runtime_json")"
echo "Simulator runtime: $runtime"

# The newest device type of a family that the runtime supports: phones by generation number, iPads by name.
phone_type="$(jq -r '[.supportedDeviceTypes[] | select(.name | test("^iPhone [0-9]+ Pro Max$"))]
  | sort_by(.name | capture("iPhone (?<n>[0-9]+)").n | tonumber) | last | .identifier // empty' <<<"$runtime_json")"
ipad_type="$(jq -r '[.supportedDeviceTypes[] | select(.name | test("^iPad Pro 13-inch"))] | sort_by(.name) | last | .identifier // empty' <<<"$runtime_json")"
[ -n "$phone_type" ] || { echo "error: the runtime has no 'iPhone N Pro Max'; it offers:" >&2; jq -r '.supportedDeviceTypes[].name' <<<"$runtime_json" >&2; exit 1; }
[ -n "$ipad_type" ] || { echo "error: the runtime has no 'iPad Pro 13-inch'; it offers:" >&2; jq -r '.supportedDeviceTypes[].name' <<<"$runtime_json" >&2; exit 1; }

udid=""
cleanup() {
  if [ -n "$udid" ]; then
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

capture_device() { # capture_device <iphone|ipad> <device type identifier>
  local kind="$1" type="$2" dir="$out/$1" name tab
  mkdir -p "$dir"
  udid="$(xcrun simctl create "Store $kind" "$type" "$runtime")"
  echo "== $kind: $type ($udid)"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl ui "$udid" appearance light
  # The App Store's usual clean status bar: 9:41, full battery and signal.
  xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  xcrun simctl install "$udid" "$app"
  while IFS=$'\t' read -r name tab; do
    xcrun simctl launch --terminate-running-process "$udid" "$bundle_id" -RellmScreenshotTab "$tab" >/dev/null
    sleep "$settle"
    xcrun simctl io "$udid" screenshot --type=png "$dir/$name.png" >/dev/null
    echo "   $name.png $(sips -g pixelWidth -g pixelHeight "$dir/$name.png" | awk '/pixel/ {printf "%s ", $2}')"
  done <<<"$screens"
  xcrun simctl shutdown "$udid"
  xcrun simctl delete "$udid"
  udid=""
}

capture_device iphone "$phone_type"
capture_device ipad "$ipad_type"
