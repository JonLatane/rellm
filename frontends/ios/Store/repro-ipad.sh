#!/usr/bin/env bash
# DIAGNOSTIC, NOT FOR main. repro-ipad.sh <app> <out>
app="$1"; out="$2"; mkdir -p "$out"
b="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
for d in "iPad Pro 13-inch" "iPhone [0-9]+ Pro"; do
  u="$(xcrun simctl list devices available -j | jq -r --arg d "^$d" '[.devices|to_entries[]|select(.key|test("iOS-2[67]"))|.value[]|select(.name|test($d))]|last|.udid')"
  echo "device $d $u"; xcrun simctl boot "$u"; xcrun simctl bootstatus "$u" -b >/dev/null; xcrun simctl install "$u" "$app"
  for s in week month; do xcrun simctl launch --terminate-running-process "$u" "$b" -Repro 1 -ReproSpan $s -RellmScreenshotTab events; sleep 30; xcrun simctl io "$u" screenshot "$out/${d%% *}-$s.png"; done
  xcrun simctl shutdown "$u"
done
