#!/usr/bin/env bash
# Runs an xcodebuild archive or upload, trying again when it failed for a reason that passes by itself: Apple's
# signing and upload services time out or answer 5xx now and then (which xcodebuild can go on to report as
# "No profiles for '<bundle id>' were found"). Any other failure is returned at once.
#
#   xcodebuild_retry.sh xcodebuild archive ...
#
# XCODEBUILD_ATTEMPTS (default 3) and XCODEBUILD_RETRY_DELAY (seconds, default 60; it grows with each attempt).
set -uo pipefail

attempts="${XCODEBUILD_ATTEMPTS:-3}"
delay="${XCODEBUILD_RETRY_DELAY:-60}"
transient='request timed out|operation timed out|network connection was lost|connection appears to be offline'
transient+='|could not connect to the server|hostname could not be found|an ssl error has occurred'
transient+='|internal server error|bad gateway|service unavailable|gateway time-?out|status code:? 5[0-9][0-9]'
# What App Store Connect says of a build number it already has. Not "must be higher than the previously uploaded
# version": it says that of a number that is too low, too, which was never delivered.
duplicate='redundant binary upload|bundle version has already been used'

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

attempt=1
while true; do
  "$@" 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  [ "$status" -eq 0 ] && exit 0

  # An upload can reach Apple and still lose the reply: the next try is then refused as a duplicate. Only after a
  # try of our own -- on the first one, a duplicate is a real failure.
  if [ "$attempt" -gt 1 ] && [[ " $* " == *" -exportArchive "* ]] && grep -qiE "$duplicate" "$log"; then
    echo "::notice title=Already uploaded::An earlier attempt delivered this build; App Store Connect has it."
    exit 0
  fi

  # 134: xcodebuild itself aborted (a CoreSimulator crash).
  if [ "$attempt" -ge "$attempts" ] || { [ "$status" -ne 134 ] && ! grep -qiE "$transient" "$log"; }; then
    exit "$status"
  fi
  wait=$((delay * attempt))
  echo "::warning title=Retrying xcodebuild::Attempt $attempt of $attempts failed (exit $status) with what looks like a temporary error; trying again in ${wait}s."
  sleep "$wait"
  attempt=$((attempt + 1))
done
