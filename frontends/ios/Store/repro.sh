#!/usr/bin/env bash
# DIAGNOSTIC, NOT FOR main. repro.sh <app> <out>
set -uo pipefail
app="$1"; out="$2"; mkdir -p "$out"
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
pick="$(xcrun simctl list runtimes available -j | jq -c '[.runtimes[]|. as $r|.supportedDeviceTypes[]?|select(.name=="iPhone Duo")|{r:$r.identifier,v:$r.version,t:.identifier}]|sort_by(.v|split(".")|map(tonumber))|last')"
echo "$pick"
udid="$(xcrun simctl create Repro "$(jq -r .t <<<"$pick")" "$(jq -r .r <<<"$pick")")"
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"; sleep 45
log="$out/push.log"
xcrun simctl launch --terminate-running-process --stdout="$log" --stderr="$log.err" "$udid" "$bundle" -RellmScreenshotDemo 1 -ReproMessages 60 -ReproHitches 6 >/dev/null
for i in $(seq 150); do sleep 2; [ "$i" = 20 ] && xcrun simctl io "$udid" screenshot --display=1 "$out/mid.png"; grep -q hitches-done "$log" && break; done
grep "REPRO push" "$log"
