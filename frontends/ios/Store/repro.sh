#!/usr/bin/env bash
# DIAGNOSTIC, NOT FOR main. repro.sh <app> <out>
set -uo pipefail
app="$1"; out="$2"; mkdir -p "$out"
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
if [ "$PART" = phone ]; then export DEVICE="^iPhone 1[0-9] Pro$"; speeds=0; else export DEVICE="^iPhone Duo$"; speeds="8 0"; fi
pick="$(xcrun simctl list runtimes available -j | jq -c '[.runtimes[]|. as $r|.supportedDeviceTypes[]?|select(.name|test(env.DEVICE))|{r:$r.identifier,v:$r.version,t:.identifier}]|sort_by([(.v|split(".")|map(tonumber)),.t])|last')"
udid="$(xcrun simctl create Repro "$(jq -r .t <<<"$pick")" "$(jq -r .r <<<"$pick")")"
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"; sleep 40
xcrun simctl spawn "$udid" defaults write "$bundle" rellm.prefs.inAppBrowser.v1 -bool true
for speed in $speeds; do for page in home messages; do
  log="$out/$page-$speed.log"
  xcrun simctl launch --terminate-running-process --stdout="$log" --stderr="$log.err" "$udid" "$bundle" -RellmScreenshotDemo 1 -ReproMessages 60 -ReproPage "$page" -ReproStrip "$PART" -ReproSlow "$speed" >/dev/null
  for _ in $(seq 60); do grep -q "REPRO soon" "$log" && break; sleep 0.5; done
  xcrun simctl io "$udid" recordVideo $([ "$PART" = phone ] || echo --display=1) --codec=h264 --force "$out/$page-$speed.mp4" > "$out/$page-$speed.rec" 2>&1 & rec=$!
  for _ in $(seq 90); do grep -q "REPRO end" "$log" && break; sleep 1; done
  kill -INT "$rec"; wait "$rec"
done; done
ls -la "$out"
