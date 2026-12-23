#!/usr/bin/env bash
# Applies the current manifests to a namespace's Rellm deployments, working out which set it was created from. Run as
# `rellm deploy update_backend_manifest -n <namespace>` (`update_backend` does this, then update_backend_version).
#
# Usage: update_backend_manifest.sh <namespace> [storage namespace] [central|external|internal|insecure]
#
# The kind, unless given (MANIFEST=<kind>):
#   central   DATABASE_URL comes from the rellm-central-data Secret (server_internal_central_data.yaml)
#   external  otherwise, the `rellm` Service is a LoadBalancer (server_external.yaml)
#   internal  otherwise, the server is given a TLS key (server_internal.yaml)
#   insecure  otherwise (server_internal_insecure.yaml)
# Unlike the update_*_backend targets, it keeps each deployment's running image and replica count.
set -euo pipefail

USAGE="Usage: rellm deploy update_backend_manifest -n <namespace> [MANIFEST=central|external|internal|insecure]"
NAMESPACE="${1:?$USAGE}"
GIVEN_STORAGE_NAMESPACE="${2:-}" # empty: read it off a central-storage server
STORAGE_NAMESPACE="${2:-rellm-storage}"
KIND="${3:-}"
K8S="$(cd "$(dirname "$0")" && pwd)/k8s"

case "$KIND" in
  "" | central | external | internal | insecure) ;;
  *) echo "Unknown manifest kind '$KIND'. $USAGE" >&2; exit 1 ;;
esac

[ "$NAMESPACE" != "$STORAGE_NAMESPACE" ] || { echo "$NAMESPACE is the storage namespace: use update_central_embedding or update_central_storage." >&2; exit 1; }

live() {  # live <deployment> <jsonpath>
  kubectl get deployment "$1" -n "$NAMESPACE" --ignore-not-found -o "jsonpath=$2"
}
server_env() {  # server_env <variable> <field>
  live rellm "{.spec.template.spec.containers[?(@.name==\"rellm\")].env[?(@.name==\"$1\")]$2}"
}

name="$(live rellm '{.metadata.name}')"
[ -n "$name" ] || { echo "ERROR: there's no deployment/rellm in $NAMESPACE to update (see deploys/README.md to create one)." >&2; exit 1; }

if [ -z "$KIND" ]; then
  database="$(server_env DATABASE_URL .valueFrom.secretKeyRef.name)"
  service="$(kubectl get service rellm -n "$NAMESPACE" --ignore-not-found -o 'jsonpath={.spec.type}')"
  # Each lookup is assigned before it's tested, so a failed read stops the update instead of passing for "absent".
  tls="$(server_env TLS_KEY .name)"
  if [ "$database" = rellm-central-data ]; then KIND=central
  elif [ "$service" = LoadBalancer ]; then KIND=external
  elif [ -n "$tls" ]; then KIND=internal
  else KIND=insecure
  fi
fi

# A central-storage site may use another storage namespace than the default: keep the one it's on.
if [ "$KIND" = central ] && [ -z "$GIVEN_STORAGE_NAMESPACE" ]; then
  endpoint="$(server_env OBJECT_STORAGE_ENDPOINT .value)"
  STORAGE_NAMESPACE="$(printf '%s' "$endpoint" | sed -nE 's#^http://rellm-central-object-storage\.([a-z0-9-]+)\.svc\.cluster\.local:9000$#\1#p')"
  [ -n "$STORAGE_NAMESPACE" ] || { echo "ERROR: can't tell $NAMESPACE's storage namespace from OBJECT_STORAGE_ENDPOINT ('$endpoint'). Name it: STORAGE_NAMESPACE=<namespace>" >&2; exit 1; }
fi

suffix=""
case "$KIND" in
  central) server=server_internal_central_data.yaml; suffix=_central_data ;;
  external) server=server_external.yaml ;;
  internal) server=server_internal.yaml ;;
  insecure) server=server_internal_insecure.yaml ;;
esac
files="$server preview_generator$suffix.yaml"
deployments="rellm rellm-jobs rellm-preview-generator"
vector="$(live rellm-vector '{.metadata.name}')"
if [ -n "$vector" ]; then
  files="$files vector_search_service$suffix.yaml"
  deployments="$deployments rellm-vector"
fi

# `<deployment>|<image>|<replicas>;` for everything that's running.
running=""
for d in $deployments; do
  image="$(live "$d" '{.spec.template.spec.containers[0].image}')"
  replicas="$(live "$d" '{.spec.replicas}')"
  running="$running$d|$image|$replicas;"
done

# Puts the running image and replica count into each Deployment of a manifest.
keep_live() {
  awk -v running="$running" '
    BEGIN {
      n = split(running, entries, ";")
      for (i = 1; i <= n; i++) if (split(entries[i], f, "[|]") == 3) { image[f[1]] = f[2]; replicas[f[1]] = f[3] }
    }
    function flush(  i, deployment, name, line) {
      for (i = 1; i <= count; i++) {
        if (doc[i] == "kind: Deployment") deployment = 1
        if (name == "" && doc[i] ~ /^  name: /) { name = doc[i]; sub(/^  name: */, "", name) }
      }
      for (i = 1; i <= count; i++) {
        line = doc[i]
        if (deployment && replicas[name] != "" && line ~ /^  replicas: /) line = "  replicas: " replicas[name]
        if (deployment && image[name] != "" && line ~ /^ +(- )?image: /) sub(/image: .*/, "image: " image[name], line)
        print line
      }
      count = 0
    }
    /^---/ { flush(); print; next }
    { doc[++count] = $0 }
    END { flush() }
  '
}

echo "$NAMESPACE: applying the $KIND manifests, keeping the running images and replicas"
for file in $files; do
  # ${NAMESPACE} and ${STORAGE_NAMESPACE} appear in the central-data templates only.
  sed -e 's/${NAMESPACE}/'"$NAMESPACE"'/g' -e 's/${STORAGE_NAMESPACE}/'"$STORAGE_NAMESPACE"'/g' "$K8S/$file" \
    | keep_live | kubectl apply -f - -n "$NAMESPACE"
done
for d in $deployments; do
  kubectl rollout status "deployment/$d" -n "$NAMESPACE" --timeout 10m
done
