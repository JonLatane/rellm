#!/usr/bin/env bash
# Updates a namespace's Rellm deployments to the latest release, however they were set up (external,
# internal, central storage, ...): like set_backend_version.sh, it changes only image tags. Run as
# `rellm deploy update_backend_version -n <namespace>` (-n rellm-storage: the embedding service).
# A deployment already running a newer build than the latest release is left alone.
#
# Usage: update_backend_version.sh <namespace> [storage namespace]
set -euo pipefail

NAMESPACE="${1:?Usage: rellm deploy update_backend_version -n <namespace>}"
REPO="${RELLM_RELEASES_REPO:-JonLatane/rellm}"

version="$(curl -sSf --max-time 30 "https://api.github.com/repos/$REPO/releases/latest" \
  | grep -Eo '"tag_name": *"[^"]*"' | sed -nE 's/.*"v?([0-9][^"]*)"$/\1/p')" || version=""
[ -n "$version" ] || { echo "Couldn't find the latest release of $REPO on GitHub. To name a version: rellm deploy set_backend_version <version> -n $NAMESPACE" >&2; exit 1; }
echo "Latest release: $version"

ONLY_NEWER=1 exec bash "$(dirname "$0")/set_backend_version.sh" "$NAMESPACE" "$version" "${2:-rellm-storage}"
