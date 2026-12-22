#!/usr/bin/env bash
# Sets the Rellm version a namespace's deployments run -- and changes NOTHING else (manifests,
# settings, Secrets and replica counts stay as they are). Run as
# `rellm deploy set_backend_version <version> -n <namespace>`.
#
# Usage: set_backend_version.sh <namespace> <version> [storage namespace]
#   <version> is a release tag, with or without its "v", e.g. 0.5.554-20261222134451-d479708.
#
# In the central storage namespace (rellm-storage) it sets the cluster's embedding service; anywhere
# else, the server (which must exist), background jobs, preview generator and vector service (each
# skipped if the namespace doesn't have it). Each keeps its image repository; only the tag changes.
# Database migrations a newer version already applied are not undone.
set -euo pipefail

USAGE="Usage: rellm deploy set_backend_version <version> -n <namespace>"
NAMESPACE="${1:?$USAGE}"
VERSION="${2:-}"
STORAGE_NAMESPACE="${3:-rellm-storage}"
VERSION="${VERSION#v}"

[ -n "$VERSION" ] || { echo "A version is required. $USAGE" >&2; exit 1; }
printf '%s' "$VERSION" | grep -Eq '^[0-9][A-Za-z0-9._-]{0,127}$' || { echo "Invalid version '$VERSION'. $USAGE" >&2; exit 1; }

# <deployment>:<container> entries.
REQUIRED=""
if [ "$NAMESPACE" = "$STORAGE_NAMESPACE" ]; then
  REQUIRED="rellm-central-embedding:embedding"
  ENTRIES="$REQUIRED"
else
  REQUIRED="rellm:rellm"
  ENTRIES="$REQUIRED rellm-jobs:rellm-jobs rellm-preview-generator:rellm-preview-generator rellm-vector:rellm-vector"
fi

# With ONLY_NEWER=1 (update_backend_version.sh), a deployment running a later build is left alone.
# Release and CI image tags carry their commit time: <version>-<YYYYMMDDHHMMSS>-<sha>. A plain <version> tag moves
# with every build, so there each running pod's image digest is looked up among Docker Hub's dated tags, which share
# it. Every pod of every deployment counts; what can't be told is left alone.
tag_time() { printf '%s' "$1" | sed -nE 's/.*-([0-9]{14})-[0-9a-f]+$/\1/p'; }

# The latest build time among a deployment's pods; fails if there are none or any is unknown and none is later than $5.
# Usage: running_time <deployment> <container> <repository> <tag> <release time>
running_time() {
  local repo="${3#docker.io/}" ids id digest time latest="" unknown="" tags
  case "${repo%%/*}" in *.*|*:*|localhost) return 1 ;; esac # not Docker Hub
  ids="$(kubectl get pods -n "$NAMESPACE" -l "app=$1" -o "jsonpath={range .items[*]}{.metadata.name}{\" \"}{.status.containerStatuses[?(@.name==\"$2\")].imageID}{\"\\n\"}{end}")" || return 1
  [ -n "$ids" ] || return 1
  tags="$(curl -sSf --max-time 30 "https://hub.docker.com/v2/repositories/$repo/tags?name=$4&page_size=100" | awk '{ gsub(/[{]"creator":/, "\n&"); print }')" || return 1 # one result per line (awk: macOS sed has no \n)
  while read -r id; do
    digest="$(printf '%s' "$id" | grep -Eo 'sha256:[0-9a-f]+' | tail -n 1)" || digest=""
    time=""
    # Only a line that is a single result (one tag name) may speak for the digest.
    [ -z "$digest" ] || time="$(printf '%s\n' "$tags" | grep -F "\"$digest\"" | awk 'gsub(/"name":/, "&") == 1' \
      | grep -Eo '"name": *"[^"]*-[0-9]{14}-[0-9a-f]+"' | sed -E 's/.*-([0-9]{14})-[0-9a-f]+"$/\1/' | sort | tail -n 1)" || time=""
    if [ -z "$time" ]; then unknown=1; elif [ -z "$latest" ] || [ "$time" -gt "$latest" ]; then latest="$time"; fi
  done <<< "$ids"
  [ -n "$latest" ] || return 1
  [ -z "$unknown" ] || [ "$latest" -gt "$5" ] || return 1
  printf '%s' "$latest"
}
UNVERIFIED=""

# Look everything up before changing anything.
CHANGES=()
for entry in $ENTRIES; do
  d="${entry%%:*}"; c="${entry#*:}"
  image="$(kubectl get deployment "$d" -n "$NAMESPACE" --ignore-not-found -o "jsonpath={.spec.template.spec.containers[?(@.name==\"$c\")].image}")"
  if [ -z "$image" ]; then
    if [ "$entry" = "$REQUIRED" ]; then
      echo "ERROR: no deployment/$d with a container named '$c' in $NAMESPACE." >&2; exit 1
    fi
    echo "$NAMESPACE/$d: not deployed -- skipping"
    continue
  fi
  repository="${image%@*}"
  case "${repository##*/}" in *:*) repository="${repository%:*}" ;; esac
  if [ -n "${ONLY_NEWER:-}" ]; then
    ours="$(tag_time "$VERSION")"; theirs="$(tag_time "${image%@*}")"
    if [ -z "$theirs" ] && [ -n "$ours" ]; then
      tag="${image%@*}"; tag="${tag##*/}"; tag="${tag#*:}"
      theirs="$(running_time "$d" "$c" "$repository" "$tag" "$ours")" || theirs=""
    fi
    if [ -z "$ours" ] || [ -z "$theirs" ]; then
      echo "$NAMESPACE/$d: can't tell whether $image is newer than $VERSION -- leaving it. To set it anyway: rellm deploy set_backend_version $VERSION -n $NAMESPACE" >&2
      UNVERIFIED=1
      continue
    fi
    if [ "$theirs" -gt "$ours" ]; then
      echo "$NAMESPACE/$d: already runs a newer build than $VERSION -- leaving it"
      continue
    fi
  fi
  CHANGES+=("$d $c $image $repository:$VERSION")
done

[ "${#CHANGES[@]}" -gt 0 ] || { [ -z "$UNVERIFIED" ] || exit 1; exit 0; }

for change in "${CHANGES[@]}"; do
  read -r d c previous image <<< "$change"
  echo "$NAMESPACE/$d: $previous -> $image"
  kubectl set image "deployment/$d" "$c=$image" -n "$NAMESPACE"
done

for change in "${CHANGES[@]}"; do
  read -r d _ <<< "$change"
  kubectl rollout status "deployment/$d" -n "$NAMESPACE" --timeout 10m
done
[ -z "$UNVERIFIED" ] || exit 1
