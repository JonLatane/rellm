#!/usr/bin/env bash
# DIAGNOSTIC, NOT FOR main. repro.sh <app> <out>
set -uo pipefail
app="$1"; out="$2"; mkdir -p "$out"
bundle="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
types="$(xcrun simctl list runtimes available -j)"
xcrun simctl list runtimes available
cpu() { ps -o time= -p "$1" 2>/dev/null | awk -F: '{s=0; for(i=1;i<=NF;i++) s=s*60+$i; print s}'; }

scenario() { # device name messages page off
  local dev="$1" name="$2" n="$3" page="$4" off="$5" log="$out/$1-$2.log" pid a b
  pid="$(xcrun simctl launch --terminate-running-process --stdout="$log" --stderr="$log.err" "$udid" "$bundle" \
    -RellmScreenshotDemo 1 -ReproMessages "$n" -ReproPage "$page" -ReproOff "$off" | awk '{print $NF}')"
  sleep 20
  xcrun simctl io "$udid" screenshot "$out/$dev-$name.png" >/dev/null 2>&1
  a="$(cpu "$pid")"
  xcrun simctl launch "$udid" com.apple.Preferences >/dev/null
  sleep 5; b="$(cpu "$pid")"
  if awk "BEGIN{exit !(${b:-0}-${a:-0} > 2.5)}"; then sample "$pid" 3 -file "$out/$dev-$name.sample.txt" >/dev/null 2>&1; fi
  sleep 7
  echo "RESULT $dev $name: cpu before=$a +5s=$b +12s=$(cpu "$pid") alive=$(kill -0 "$pid" 2>/dev/null && echo yes || echo NO) silent=$(grep -o 'main-silent=[0-9.]*' "$log" | sort -t= -k2 -n | tail -1)" | tee -a "$out/results.txt"
  xcrun simctl launch "$udid" "$bundle" >/dev/null; sleep 3
  xcrun simctl io "$udid" screenshot "$out/$dev-$name-back.png" >/dev/null 2>&1
}

device() { # label jq-name-regex
  local pick; pick="$(jq -c --arg re "$2" '[.runtimes[]|select((.platform // .name)|test("^iOS"))|. as $r|.supportedDeviceTypes[]?|select(.name|test($re))|{r:$r.identifier,v:$r.version,t:.identifier,n:.name}]|sort_by(.v|split(".")|map(tonumber))|last' <<<"$types")"
  echo "== $1 $pick" | tee -a "$out/results.txt"
  [ "$pick" != null ] || return
  udid="$(xcrun simctl create "Repro $1" "$(jq -r .t <<<"$pick")" "$(jq -r .r <<<"$pick")")"
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$app"
  xcrun simctl launch "$udid" com.apple.Preferences >/dev/null; sleep 15
  scenario "$1" thread60 60 thread ""
  scenario "$1" thread60-again 60 thread ""
  scenario "$1" thread3 3 thread ""
  scenario "$1" list 60 list ""
  scenario "$1" sessions 60 sessions ""
  scenario "$1" home 60 home ""
  for off in anchor lazy room scroll pin field; do scenario "$1" "no-$off" 60 thread "$off"; done
  scenario "$1" no-all 60 thread anchor,lazy,room,scroll,pin,field
  xcrun simctl shutdown "$udid"; xcrun simctl delete "$udid"
}
device duo '^iPhone Duo$'
device phone '^iPhone [0-9]+ Pro$'
cat "$out/results.txt"
