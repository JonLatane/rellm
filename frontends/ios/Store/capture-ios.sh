#!/usr/bin/env bash
# Boots the biggest iPhone, an iPad and an iPhone Duo simulator, installs a built simulator app, opens it on each of the brand's screens
# (Store/store.default.json, Brands/<brand>/store.json) and saves a screenshot of each.
#
#   capture-ios.sh <brand> <path to the brand's .app built for the iOS Simulator> <output dir>
#
# Writes <output dir>/iphone/NN-<id>.png, <output dir>/ipad/NN-<id>.png and <output dir>/duo/NN-<id>.png at the
# simulators' native resolution. The devices are the newest "iPhone N Pro Max" (6.9") and "iPad Pro 13-inch" the newest
# installed iOS runtime offers that has both, and "iPhone Duo" from whichever runtime offers it (a device-specific runtime
# variant, e.g. "iOS-27-2-iPhone19-4"): the sizes App Store Connect asks for. The Duo is captured on its closed display
# (1398x2034); its open, inner one (2007x2853) comes out black in CI (see STORE_DUO_OPEN below). The Duo capture is best effort -- a runner
# without that runtime still gets the iPhone and iPad images, and a warning. Needs macOS with Xcode, and jq.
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

# Only the iPhone and iPad captures need this lookup; STORE_DUO_ONLY=true (the workflow's `duo_only` input) skips both, and
# must not fail for want of a runtime that offers them.
if [ "${STORE_DUO_ONLY:-}" != "true" ]; then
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
fi

udid=""
cleanup() {
  if [ -n "$udid" ]; then
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl delete "$udid" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

capture_device() { # capture_device <iphone|ipad> <device type identifier>
  local kind="$1" type="$2" dir="$out/$1" name tab panel demo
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
  while IFS=$'\t' read -r name tab panel demo; do
    xcrun simctl launch --terminate-running-process "$udid" "$bundle_id" -RellmScreenshotTab "$tab" -RellmScreenshotPanel "$panel" -RellmScreenshotDemo "$demo" >/dev/null
    sleep "$settle"
    xcrun simctl io "$udid" screenshot --type=png "$dir/$name.png" >/dev/null
    echo "   $name.png $(sips -g pixelWidth -g pixelHeight "$dir/$name.png" | awk '/pixel/ {printf "%s ", $2}')"
  done <<<"$screens"
  xcrun simctl shutdown "$udid"
  xcrun simctl delete "$udid"
  udid=""
}

# STORE_DUO_ONLY=true (the workflow's `duo_only` input) skips these two, to try a change to the Duo capture quickly.
if [ "${STORE_DUO_ONLY:-}" != "true" ]; then
  capture_device iphone "$phone_type"
  capture_device ipad "$ipad_type"
fi

# The iPhone Duo comes only with its own runtime variant, so it is looked up across every installed iOS runtime. It is
# captured in a subshell with its own cleanup, so that a runner without it, or a Duo that won't boot, costs only the Duo
# images (the Listing images job warns about them) and never the iPhone and iPad ones above.
duo="$(xcrun simctl list runtimes available -j \
  | jq -c '[.runtimes[] | select((.platform // .name) | test("^iOS"))
      | . as $r | .supportedDeviceTypes[]? | select(.name == "iPhone Duo")
      | {runtime: $r.identifier, version: $r.version, type: .identifier}]
    | sort_by(.version | split(".") | map(tonumber)) | last // empty')"
if [ -z "$duo" ]; then
  echo "::warning title=No iPhone Duo simulator (${brand})::no installed iOS runtime offers an 'iPhone Duo', so no Duo screenshots were captured."
else
  runtime="$(jq -r .runtime <<<"$duo")"
  echo "Simulator runtime for the iPhone Duo: $runtime"
  # Start from nothing, so a screen whose launch fails below can't leave an earlier run's screenshot of it to be listed.
  rm -rf "$out/duo"
  set +e # a failing command inside `if`/`||` would ignore the subshell's own `set -e`, so take the status by hand
  (
    set -e
    capture_device() { # as above, but the device is deleted by this subshell's own trap
      local kind="$1" type="$2" dir="$out/$1" name tab panel demo
      mkdir -p "$dir"
      duo_udid="$(xcrun simctl create "Store $kind" "$type" "$runtime")"
      trap 'xcrun simctl shutdown "$duo_udid" >/dev/null 2>&1 || true; xcrun simctl delete "$duo_udid" >/dev/null 2>&1 || true' EXIT
      echo "== $kind: $type ($duo_udid)"
      xcrun simctl boot "$duo_udid"
      xcrun simctl bootstatus "$duo_udid" -b >/dev/null
      xcrun simctl ui "$duo_udid" appearance light
      xcrun simctl status_bar "$duo_udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
      xcrun simctl install "$duo_udid" "$app"
      # The Duo's displays, in the log.
      echo "::group::the Duo's displays"
      xcrun simctl io "$duo_udid" enumerate 2>&1 | grep -E 'Screen ID|Name:|Pixel Size|Power state' || true
      echo "::endgroup::"
      # The Duo has two displays and simctl will not pick one by name: its error for a bad `--display` lists the ids it has
      # ("--display=1  LCD (primary) 1398x2034", "--display=3  LCD-1 (primary-1) 2007x2853"), which are not an ordinal. Every
      # screen is taken from the closed one. The open (inner) display cannot be captured in CI: its screenshot is a black
      # image even with the display powered on (`simctl io screenConfig power on`), which also crashes the system shell now and
      # then, and `simctl` has no way to unfold the device. STORE_DUO_OPEN=true is the way to try it again (e.g. on a newer
      # Xcode): the 1st, 3rd... screens are then taken from the closed display and the 2nd, 4th... from the open one,
      # powered on first, and compose.mjs puts each size in a folder of its own and leaves a blank capture out.
      closed_display="${STORE_DUO_CLOSED_DISPLAY:-1}"
      open_display="${STORE_DUO_OPEN_DISPLAY:-3}"
      n=0
      while IFS=$'\t' read -r name tab panel demo; do
        n=$((n + 1))
        if [ "${STORE_DUO_OPEN:-}" = "true" ] && [ $((n % 2)) -eq 0 ]; then mode=open; display="$open_display"; expected=2007x2853; else mode=closed; display="$closed_display"; expected=1398x2034; fi
        if [ "${STORE_DUO_OPEN:-}" = "true" ]; then
          # The other display is never powered off: doing that took the system shell down.
          xcrun simctl io "$duo_udid" screenConfig --display="$display" power on || echo "::warning title=iPhone Duo display $display could not be powered on (${brand})::the $mode screenshots may be blank."
          sleep 3
        fi
        # SpringBoard has crashed under a launch right after a display was powered on ("failed to launch ... the system shell
        # probably crashed"); it comes back by itself, so wait for it and launch again.
        launched=false
        for attempt in 1 2 3; do
          if xcrun simctl launch --terminate-running-process "$duo_udid" "$bundle_id" -RellmScreenshotTab "$tab" -RellmScreenshotPanel "$panel" -RellmScreenshotDemo "$demo" >/dev/null; then
            launched=true
            break
          fi
          echo "   launch $attempt of $name failed; waiting for the simulator"
          sleep 20
          xcrun simctl bootstatus "$duo_udid" -b >/dev/null 2>&1 || true
        done
        if [ "$launched" != true ]; then
          echo "::warning title=iPhone Duo launch failed (${brand})::$name was not captured: the app would not launch."
          continue
        fi
        sleep "$settle"
        if xcrun simctl io "$duo_udid" screenshot --display="$display" --type=png "$dir/$name.png" >/dev/null; then
          size="$(sips -g pixelWidth -g pixelHeight "$dir/$name.png" | awk '/pixel/ {printf "%s%s", sep, $2; sep="x"}')"
          echo "   $name.png ($mode, display $display) $size"
          # A display the simulator has switched off (a folded Duo's inner one) can still be "captured" -- as a black image
          # of the right size, which compose.mjs leaves out when it is blank -- but a wrong size means the display id is
          # not the panel it was taken for: drop it rather than list it under the wrong size.
          if [ "$size" != "$expected" ]; then
            echo "::warning title=iPhone Duo $mode screenshot is $size, not $expected (${brand})::$name was taken from display $display and is left out."
            rm -f "$dir/$name.png"
          fi
        else
          # one display failing costs that screen, not the rest of the Duo's
          echo "::warning title=iPhone Duo $mode screenshot failed (${brand})::$name was not captured from display $display."
          rm -f "$dir/$name.png"
        fi
      done <<<"$screens"
    }
    capture_device duo "$(jq -r .type <<<"$duo")"
  )
  duo_status=$?
  set -e
  if [ "$duo_status" -ne 0 ]; then
    echo "::warning title=iPhone Duo capture failed (${brand})::the iPhone Duo screenshots could not be captured; the iPhone and iPad ones are unaffected."
    rmdir "$out/duo" 2>/dev/null || true # what was captured before the failure is kept; compose.mjs lists what is there
  fi
fi
