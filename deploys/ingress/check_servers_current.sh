#!/bin/bash
# Usage: check_servers_current.sh [namespace]
#
# Refuses to go on while a site is still running a Rellm server from before gRPC moved to port 443 (0.5.555):
# removing that site's route for the old gRPC-only port would cut its apps off. Only sites that still have that
# route are looked at (in every namespace, or just the one named), so once they are all updated this does nothing.
# SKIP_SERVER_CHECK=1 skips it.
set -euo pipefail

REQUIRED=0.5.555
[ "${SKIP_SERVER_CHECK:-}" != 1 ] || exit 0

namespaces="$(kubectl get ingressroutetcp -A --field-selector metadata.name=rellm-grpc \
  -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}')"

failed=""
for namespace in $namespaces; do
  [ -z "${1:-}" ] || [ "$namespace" = "$1" ] || continue
  image="$(kubectl get deployment rellm -n "$namespace" --ignore-not-found \
    -o jsonpath='{.spec.template.spec.containers[0].image}')"
  [ -n "$image" ] || continue # No server here: nothing to cut off.
  version="${image##*:}"
  if ! printf '%s\n' "$version" | awk -F '[.-]' -v required="$REQUIRED" '
      !/^[0-9]+\.[0-9]+\.[0-9]+(-|$)/ { exit 1 }
      { split(required, r, "."); for (i = 1; i <= 3; i++) if ($i + 0 != r[i] + 0) exit ($i + 0 < r[i] + 0) }'; then
    echo "$namespace runs $image, but the ingress now needs version $REQUIRED or later." >&2
    echo "  Update it first: rellm deploy update_backend -n $namespace" >&2
    failed=1
  elif ! kubectl rollout status deployment/rellm -n "$namespace" --timeout 5m >&2; then
    echo "$namespace hasn't finished updating to $version." >&2
    failed=1
  fi
done

[ -z "$failed" ] || { echo "Nothing was changed. Run this again once the servers above are updated." >&2; exit 1; }
