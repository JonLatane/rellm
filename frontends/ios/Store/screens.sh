#!/usr/bin/env bash
# One line per screen to capture, tab-separated: "<NN>-<id>", "<tab>", "<panel>", "<demo>". (NN = the screen's position, so
# files sort in the order the App Store should show them.) `panel` is the app-wide panel to open over the tab ("accounts") or "-"
# for none, and `demo` is "1" when the screen is shot with the made-up demo accounts (`DemoAccounts`; a panel screen's default) else
# "0" -- never empty, since `read` with a tab separator would swallow an empty field.
#   screens.sh <brand>
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$here/config.sh" "${1:?usage: screens.sh <brand>}" \
  | jq -r '.screens | to_entries[] | [((.key + 1) | tostring | if length < 2 then "0" + . else . end) + "-" + .value.id, .value.tab, (.value.panel // "-"), (if (.value.demo // (.value.panel != null)) then "1" else "0" end)] | @tsv'
