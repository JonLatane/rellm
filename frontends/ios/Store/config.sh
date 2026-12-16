#!/usr/bin/env bash
# Prints one brand's merged store config (JSON): Store/store.default.json with Brands/<brand>/store.json laid over it
# (a shallow merge: a brand's `screens` replaces the default list, its `primary`/`tagline` replace those).
#   config.sh <brand>
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
brand="${1:?usage: config.sh <brand>}"
[[ "$brand" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "bad brand name: $brand" >&2; exit 2; }
override="$here/../Brands/$brand/store.json"
[[ -f "$override" ]] || override=/dev/null
jq -n --slurpfile base "$here/store.default.json" --slurpfile over "$override" '$base[0] + $over[0]'
