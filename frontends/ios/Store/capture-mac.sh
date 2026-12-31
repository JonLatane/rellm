#!/usr/bin/env bash
# Opens a built Mac Catalyst app on each of the brand's screens, in a window of a fixed size, and saves a screenshot of
# the window.
#
#   capture-mac.sh <brand> <path to the brand's .app built for Mac Catalyst> <output dir>
#
# Writes <output dir>/mac/NN-<id>.png: the window alone (no desktop, no shadow), at the display's own resolution (a
# 1440x900 pt window is 1440x900 px on a 1x display, 2880x1800 on a Retina one). `compose.mjs` renders either into the one
# Mac listing size it makes, 2880x1800 (a 1x capture is scaled up). The window
# size is `-RellmScreenshotWindow` (`ScreenshotMode`). Needs macOS, an active GUI session, screen-recording permission
# for `screencapture`, and jq. The app must be one that can start unsigned/ad-hoc (see the workflow's build step).
set -euo pipefail

brand="${1:?usage: capture-mac.sh <brand> <app> <out>}"
app="${2:?usage: capture-mac.sh <brand> <app> <out>}"
out="${3:?usage: capture-mac.sh <brand> <app> <out>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
settle="${STORE_SETTLE_SECONDS:-15}"
window_size="${STORE_MAC_WINDOW:-1440x900}"

[ -d "$app" ] || { echo "error: no app at $app" >&2; exit 1; }
executable="$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")"
screens="$("$here/screens.sh" "$brand")"
[ -n "$screens" ] || { echo "error: no screens configured for $brand" >&2; exit 1; }

work="$(mktemp -d)"
pid=""
cleanup() {
  [ -z "$pid" ] || kill "$pid" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

swiftc -O "$here/window-id.swift" -o "$work/window-id"
mkdir -p "$out/mac"
captured=0
while IFS=$'\t' read -r name tab panel demo; do
  "$executable" -RellmScreenshotTab "$tab" -RellmScreenshotPanel "$panel" -RellmScreenshotDemo "$demo" -RellmScreenshotWindow "$window_size" >"$work/app.log" 2>&1 &
  pid=$!
  window=""
  for _ in $(seq 1 60); do
    kill -0 "$pid" 2>/dev/null || break
    window="$("$work/window-id" "$pid" || true)"
    [ -z "$window" ] || break
    sleep 1
  done
  if [ -z "$window" ]; then
    echo "::warning title=No window ($brand)::$name: the Mac app showed no window (it may have exited). Last log lines:"
    tail -n 20 "$work/app.log" || true
    kill "$pid" >/dev/null 2>&1 || true
    wait "$pid" 2>/dev/null || true
    pid=""
    continue
  fi
  sleep "$settle"
  # The window can be replaced while the app starts: ask again once it has settled.
  window="$("$work/window-id" "$pid" || echo "$window")"
  # -o: no shadow; -x: no sound; -l: this window only (whatever else is on screen).
  if screencapture -x -o -l "$window" "$out/mac/$name.png" && [ -s "$out/mac/$name.png" ]; then
    echo "   $name.png $(sips -g pixelWidth -g pixelHeight "$out/mac/$name.png" | awk '/pixel/ {printf "%s ", $2}')"
    captured=$((captured + 1))
  else
    echo "::warning title=Capture failed ($brand)::$name: screencapture produced nothing (is screen recording allowed on this runner?)"
  fi
  kill "$pid" >/dev/null 2>&1 || true
  wait "$pid" 2>/dev/null || true
  pid=""
done <<<"$screens"
[ "$captured" -gt 0 ] || { echo "error: no Mac screenshot was captured" >&2; exit 1; }
