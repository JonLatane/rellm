#!/usr/bin/env bash
# DIAGNOSTIC, NOT FOR main. repro.sh <app> <out>
set -uo pipefail
app="$1"; out="$2"; mkdir -p "$out"
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
pick="$(xcrun simctl list runtimes available -j | jq -c '[.runtimes[]|. as $r|.supportedDeviceTypes[]?|select(.name=="iPhone Duo")|{r:$r.identifier,v:$r.version,t:.identifier}]|sort_by(.v|split(".")|map(tonumber))|last')"
udid="$(xcrun simctl create Repro "$(jq -r .t <<<"$pick")" "$(jq -r .r <<<"$pick")")"
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"; sleep 40
for speed in 8 0; do for page in home messages; do
  log="$out/$page-$speed.log"
  xcrun simctl launch --terminate-running-process --stdout="$log" --stderr="$log.err" "$udid" "$bundle" -RellmScreenshotDemo 1 -ReproMessages 60 -ReproPage "$page" -ReproStrip "$PART" -ReproSlow "$speed" >/dev/null
  for _ in $(seq 60); do grep -q "REPRO soon" "$log" && break; sleep 0.5; done
  xcrun simctl io "$udid" recordVideo --display=1 --codec=h264 --force "$out/$page-$speed.mp4" > "$out/$page-$speed.rec" 2>&1 & rec=$!
  if [ "$speed" = 8 ]; then
    for _ in $(seq 60); do grep -q "REPRO go" "$log" && break; sleep 0.1; done
    for i in $(seq -w 1 30); do xcrun simctl io "$udid" screenshot --display=1 "$out/$page-$speed-$i.png" >/dev/null 2>&1; echo "$i $(date +%s)" >> "$out/$page-$speed.times"; done
  else sleep 18; fi
  kill -INT "$rec"; wait "$rec"
done; done
ls -la "$out"
