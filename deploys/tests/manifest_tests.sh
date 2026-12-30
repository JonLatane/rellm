#!/bin/bash
# `rellm deploy update_backend_manifest` (update_backend_manifest.sh): which manifests it picks for a namespace, and that
# it keeps the running images and replica counts.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "update_backend_manifest"

# A namespace described by $STUB_DB (the DATABASE_URL secret), $STUB_SERVICE, $STUB_TLS and $STUB_VECTOR.
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
echo "kubectl $*" >> "$STUB_LOG"
if [ -n "${STUB_FAIL:-}" ]; then case "$*" in *"$STUB_FAIL"*) exit 1 ;; esac; fi
if [ "$1" = apply ]; then cat >> "$STUB_LOG.applied"; fi
if [ "$1" = get ] && [ "$2" = service ]; then echo "$STUB_SERVICE"; fi
if [ "$1" = get ] && [ "$2" = deployment ]; then
  [ "$3" = rellm-vector ] && [ -z "${STUB_VECTOR:-}" ] && exit 0
  [ "$3" = rellm ] && [ -n "${STUB_MISSING:-}" ] && exit 0
  case "$*" in
    *DATABASE_URL*) echo "$STUB_DB" ;;
    *OBJECT_STORAGE_ENDPOINT*) echo "http://rellm-central-object-storage.${STUB_STORAGE:-rellm-storage}.svc.cluster.local:9000" ;;
    *TLS_KEY*) echo "${STUB_TLS:-}" ;;
    *'.image}'*) echo "docker.io/u/$3:live" ;;
    *'.spec.replicas}'*) echo 7 ;;
    *) echo "$3" ;;
  esac
fi
exit 0
STUB
chmod +x "$SANDBOX/bin/kubectl"

update() { : > "$STUB_LOG"; : > "$STUB_LOG.applied"; mk update_backend_manifest NAMESPACE=my-site "$@"; applied="$(cat "$STUB_LOG.applied")"; }

export STUB_DB=rellm-central-data STUB_SERVICE=ClusterIP STUB_TLS=TLS_KEY
update
check_status "central storage" 0 "$STATUS"
check_contains "... is detected" "$OUT" "applying the central manifests"
check_contains "... with the namespace filled in" "$applied" "value: my-site"
check_not_contains "... everywhere" "$applied" '${NAMESPACE}'
check_contains "... keeping the server's image" "$applied" "image: docker.io/u/rellm:live"
check_contains "... the jobs'" "$applied" "image: docker.io/u/rellm-jobs:live"
check_contains "... and the preview generator's" "$applied" "image: docker.io/u/rellm-preview-generator:live"
check_not_contains "... and no manifest image" "$applied" "image: docker.io/jonlatane/"
check_contains "... and replicas" "$applied" "  replicas: 7"
check_not_contains "... all of them" "$applied" "  replicas: 2"
check_not_contains "no vector service unless one runs" "$applied" "name: rellm-vector"

export STUB_STORAGE=shared-data
update
check_contains "the site's own storage namespace is kept" "$applied" "rellm-central-object-storage.shared-data.svc"
check_not_contains "... not the default" "$applied" "rellm-central-object-storage.rellm-storage"
update STORAGE_NAMESPACE=other-data
check_contains "STORAGE_NAMESPACE= overrides it" "$applied" "rellm-central-object-storage.other-data.svc"
export STUB_STORAGE=""

export STUB_DB="" STUB_SERVICE=LoadBalancer STUB_VECTOR=1
update
check_contains "a LoadBalancer is external" "$OUT" "applying the external manifests"
check_contains "... applying its Service" "$applied" "type: LoadBalancer"
check_contains "a running vector service is updated too" "$applied" "image: docker.io/u/rellm-vector:live"

export STUB_SERVICE=ClusterIP STUB_VECTOR=""
update
check_contains "ClusterIP with a TLS key is internal" "$OUT" "applying the internal manifests"
export STUB_TLS=""
update
check_contains "without one, insecure" "$OUT" "applying the insecure manifests"
for d in rellm rellm-jobs rellm-preview-generator; do
  check_contains "waits for $d" "$(stub_calls)" "rollout status deployment/$d -n my-site"
done
export STUB_TLS=TLS_KEY
for failing in TLS_KEY "deployment rellm-vector"; do
  export STUB_FAIL="$failing"
  update
  check_nonzero "a failed lookup ($failing) stops the update" "$STATUS"
  check_not_contains "... applying nothing" "$(stub_calls)" "apply"
done
export STUB_FAIL="rollout status deployment/rellm-jobs"
update
check_nonzero "a deployment that fails to roll out fails the command" "$STATUS"
export STUB_FAIL="" STUB_TLS=""
update MANIFEST=internal
check_contains "MANIFEST= overrides" "$OUT" "applying the internal manifests"
update MANIFEST=nope
check_nonzero "an unknown kind is refused" "$STATUS"
check_not_contains "... before touching the cluster" "$(stub_calls)" "kubectl"
export STUB_MISSING=1
update
check_nonzero "a namespace without a server is refused" "$STATUS"
check_not_contains "... applying nothing" "$(stub_calls)" "apply"
export STUB_MISSING=""

mk_dry update_backend NAMESPACE=my-site
check_contains "update_backend does the manifests" "$OUT" "update_backend_manifest"
check_contains "... then the version" "$OUT" "update_backend_version"

# A server pod gets traffic only once it is listening, on the one port every server always has.
for manifest in "$DEPLOYS_SRC"/k8s/server_*.yaml; do
  probe="$(awk '/^---/ { server = 0 } /^  name: rellm$/ { server = 1 } server && /readinessProbe:/ { n = 4 } n-- > 0' "$manifest")"
  check_contains "$(basename "$manifest") has a readiness probe" "$probe" "tcpSocket:"
  check_contains "... on port 80" "$probe" "port: 80"
done

# Pods with a block storage volume must belong to a StatefulSet (DigitalOcean's pre-upgrade check warns otherwise).
offenders="$(find "$DEPLOYS_SRC" -name '*.yaml' ! -name '*.generated.yaml' -exec awk '
  FNR == 1 || /^---/ { deployment = 0 }
  /^kind: Deployment/ { deployment = 1 }
  deployment && /^ +(- )?persistentVolumeClaim:/ { print FILENAME }' {} +)"
check_eq "no Deployment mounts a PersistentVolumeClaim" "" "$offenders"

finish
