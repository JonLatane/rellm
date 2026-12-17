#!/usr/bin/env bash
# One line per screen to capture, tab-separated: "<NN>-<id>", "<tab>". (NN = the screen's position, so files sort in
# the order the App Store should show them.)
#   screens.sh <brand>
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$here/config.sh" "${1:?usage: screens.sh <brand>}" \
  | jq -r '.screens | to_entries[] | [((.key + 1) | tostring | if length < 2 then "0" + . else . end) + "-" + .value.id, .value.tab] | @tsv'
