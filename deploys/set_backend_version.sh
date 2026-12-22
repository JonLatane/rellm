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
# with every build, so there the running server is asked which build it is (the preview generator and vector
# service are built and deployed with it). What can't be told is left alone.
tag_time() { printf '%s' "$1" | sed -nE 's/.*-([0-9]{14})-[0-9a-f]+$/\1/p'; }

RUNNING_TIME=""
if [ -n "${ONLY_NEWER:-}" ] && [ "$NAMESPACE" != "$STORAGE_NAMESPACE" ]; then
  running="$(kubectl exec deployment/rellm -n "$NAMESPACE" -c rellm -- /opt/rellm --version 2>/dev/null | tail -n 1)" || running=""
  RUNNING_TIME="$(tag_time "$running")"
fi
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
    [ -n "$theirs" ] || theirs="$RUNNING_TIME"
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
