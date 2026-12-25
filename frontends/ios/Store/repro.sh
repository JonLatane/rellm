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
  xcrun simctl io "$udid" screenshot --display=1 "$out/$dev-$name.png" >/dev/null 2>&1
  a="$(cpu "$pid")"
  xcrun simctl launch "$udid" com.apple.Preferences >/dev/null
  sleep 5; b="$(cpu "$pid")"
  if awk "BEGIN{exit !(${b:-0}-${a:-0} > 2.5)}"; then sample "$pid" 3 -file "$out/$dev-$name.sample.txt" >/dev/null 2>&1; fi
  sleep 7
  echo "RESULT $dev $name: cpu before=$a +5s=$b +12s=$(cpu "$pid") alive=$(kill -0 "$pid" 2>/dev/null && echo yes || echo NO) silent=$(grep -o 'main-silent=[0-9.]*' "$log" | sort -t= -k2 -n | tail -1)" | tee -a "$out/results.txt"
  xcrun simctl launch "$udid" "$bundle" >/dev/null; sleep 3
  xcrun simctl io "$udid" screenshot --display=1 "$out/$dev-$name-back.png" >/dev/null 2>&1
}

device() { # label jq-name-regex
  local pick; pick="$(jq -c --arg re "$2" '[.runtimes[]|select((.platform // .name)|test("^iOS"))|. as $r|.supportedDeviceTypes[]?|select(.name|test($re))|{r:$r.identifier,v:$r.version,t:.identifier,n:.name}]|sort_by(.v|split(".")|map(tonumber))|last' <<<"$types")"
  echo "== $1 $pick" | tee -a "$out/results.txt"
  [ "$pick" != null ] || return
  udid="$(xcrun simctl create "Repro $1" "$(jq -r .t <<<"$pick")" "$(jq -r .r <<<"$pick")")"
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$app"
  xcrun simctl launch "$udid" com.apple.Preferences >/dev/null; sleep 15
  if [ "$PART" = freeze ]; then
  for r in 1 2 3; do scenario "$1" "fixed-$r" 60 thread ""; scenario "$1" "old-$r" 60 thread fix; done
  scenario "$1" fixed-3msgs 3 thread ""
  else
  # The same page left and come back to several times.
  for r in "${PART#push}"; do for v in base:thread: sessions:sessions: base3:thread: no-room:thread:room no-field:thread:field no-anchor:thread:anchor no-lazy:thread:lazy no-pin:thread:pin no-scroll:thread:scroll; do
    IFS=: read -r name page off <<<"$v"; n=60; [ "$name" = base3 ] && n=3
    log="$out/$1-push-$name-$r.log"
    xcrun simctl launch --terminate-running-process --stdout="$log" --stderr="$log.err" "$udid" "$bundle" -RellmScreenshotDemo 1 -ReproMessages "$n" -ReproPage "$page" -ReproOff "$off" -ReproHitches 8 >/dev/null
    for _ in $(seq 40); do sleep 2; grep -q hitches-done "$log" && break; done
    echo "PUSH $1 $name $r: $(grep 'REPRO push' "$log" | sed 's/REPRO push //; s/ top.*//' | tr '\n' ';')" | tee -a "$out/results.txt"
  done; done
  fi
  xcrun simctl shutdown "$udid"; xcrun simctl delete "$udid"
}
device duo '^iPhone Duo$'
cat "$out/results.txt"
