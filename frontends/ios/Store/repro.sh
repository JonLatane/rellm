#!/usr/bin/env bash
# DIAGNOSTIC, NOT FOR main. repro.sh <app> <out>
set -uo pipefail
app="$1"; out="$2"; mkdir -p "$out"; here="$(dirname "$0")"
swiftc -O "$here/scroll.swift" -o "$out/scroll" && swiftc -O "$here/window-id.swift" -o "$out/window-id" || exit 1
exe="$app/Contents/MacOS/Rellm"
launch() { "$exe" -Repro 1 -RellmScreenshotTab events -RellmScreenshotWindow 1400x900 "$@" >"$log" 2>&1 & pid=$!; }
shot() { screencapture -x -o -l "$("$out/window-id" "$pid")" "$out/$1.png"; }
last() { grep "REPRO S" "$log" | tail -1; }
system_profiler SPDisplaysDataType | head -30

log="$out/swipes.log"; launch; sleep 22; shot week; echo "start: $(last)"
"$out/scroll" $pid .28 .75 0 0 0 0 click; sleep 1.5; echo "after click: $(last)"; shot preview; "$out/scroll" $pid .62 .30 0 0 0 0 click; sleep 1.5; echo "after click away: $(last)"; shot away
"$out/scroll" $pid .6 .75 0 -20 25 1; sleep 1; echo "after vertical: $(last)"
"$out/scroll" $pid .6 .75 -22 0 25 1; sleep 2; echo "after calendar left: $(last)"; shot week-after
"$out/scroll" $pid .6 .75 22 0 6 1; sleep 2; echo "after small calendar right: $(last)"
"$out/scroll" $pid .5 .30 -22 0 25 1; sleep 2; echo "after swipe on page above grid: $(last)"; shot tab-after
kill $pid
log="$out/month.log"; launch -ReproSpan month; sleep 20; shot month; echo "month: $(last)"
"$out/scroll" $pid .6 .75 -22 0 25 1; sleep 2; echo "month left: $(last)"; shot month-after; kill $pid

log="$out/cycle.log"; launch -ReproCycle 1; sleep 12
"$out/scroll" $pid .6 .75 0 -14 40 400 & s=$!
sleep 1; sample $pid 3 -file "$out/sample.txt" >/dev/null 2>&1
for _ in $(seq 150); do grep -q "REPRO DONE" "$log" && break; sleep 1; done
kill $s $pid
grep "REPRO V" "$log" | sort -k3,3
