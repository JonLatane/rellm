#!/bin/bash
# `rellm deploy set_backend_version` (set_backend_version.sh): which deployments it re-tags, that it
# keeps each image's repository, and that it changes nothing when it shouldn't.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "set_backend_version"

# `get deployment <name>` answers from $STUB_DEPLOYMENTS (space-separated <deployment>=<image>).
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
echo "kubectl $*" >> "$STUB_LOG"
if [ "$1" = get ] && [ "$2" = pods ]; then
  app="${6#app=}"
  for pod in $STUB_PODS; do [ "${pod%%=*}" = "$app" ] && image="${pod#*=}"; echo "$app-pod ${image:+docker.io/u/x@sha256:$image}"; done
fi
if [ "$1" = get ] && [ "$2" = deployment ]; then
  for e in $STUB_DEPLOYMENTS; do
    if [ "${e%%=*}" = "$3" ]; then echo "${e#*=}"; fi
  done
fi
exit 0
STUB
chmod +x "$SANDBOX/bin/kubectl"

export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554 rellm-jobs=docker.io/u/rellm:0.5.554 rellm-preview-generator=registry:5000/u/rellm_preview_generator"
: > "$STUB_LOG"; mk set_backend_version NAMESPACE=my-site VERSION=v0.5.553-x
check_status "sets a version" 0 "$STATUS"
check_contains "server" "$(stub_calls)" "kubectl set image deployment/rellm rellm=docker.io/u/rellm:0.5.553-x -n my-site"
check_contains "jobs" "$(stub_calls)" "kubectl set image deployment/rellm-jobs rellm-jobs=docker.io/u/rellm:0.5.553-x -n my-site"
check_contains "an untagged image on a registry with a port" "$(stub_calls)" "rellm-preview-generator=registry:5000/u/rellm_preview_generator:0.5.553-x -n my-site"
check_contains "a missing vector service is skipped" "$OUT" "my-site/rellm-vector: not deployed -- skipping"
check_contains "waits for the rollout" "$(stub_calls)" "kubectl rollout status deployment/rellm -n my-site"

export STUB_DEPLOYMENTS="rellm-central-embedding=docker.io/u/rellm_embeddings:0.5.554"
: > "$STUB_LOG"; mk set_backend_version NAMESPACE=rellm-storage VERSION=0.5.553-x
check_contains "the storage namespace sets the embedding service" "$(stub_calls)" "kubectl set image deployment/rellm-central-embedding embedding=docker.io/u/rellm_embeddings:0.5.553-x -n rellm-storage"

export STUB_DEPLOYMENTS=""
for args in "NAMESPACE=my-site VERSION=0.5.553" "NAMESPACE=my-site" "NAMESPACE=my-site VERSION=latest"; do
  : > "$STUB_LOG"; mk set_backend_version $args
  check_nonzero "refuses: $args" "$STATUS"
  check_not_contains "... changing nothing" "$(stub_calls)" "set image"
done

begin "update_backend_version"
# Digests stand for builds: a1 older than the release, c3 newer; the release itself is b2.
hub_tag() { printf '{"creator":1,"images":[{"digest":"sha256:ff"}],"name":"%s","media_type":"x","digest":"sha256:%s"}' "$1" "$2"; }
TAGS="{\"results\":[$(hub_tag 0.5.554-20261221000000-aaaaaaa a1),$(hub_tag 0.5.554 c3),$(hub_tag 0.5.554-20261223000000-ccccccc c3),$(hub_tag 0.5.554-20261222000000-bbbbbbb b2)]}"
stub_latest() {
  cat > "$SANDBOX/bin/curl" <<CURL
#!/bin/bash
case "\$*" in
  *hub.docker.com*) printf '%s' '$TAGS' ;;
  *) printf '%s' '{"tag_name": "$1"}' ;;
esac
CURL
  chmod +x "$SANDBOX/bin/curl"
}
LATEST=0.5.554-20261222000000-bbbbbbb
stub_latest v$LATEST
update() { : > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site; }

export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554 rellm-jobs=docker.io/u/rellm:0.5.554-20261223000000-ccccccc"
export STUB_PODS="rellm=a1 rellm=a1"
update
check_status "updates to the latest release" 0 "$STATUS"
check_contains "server" "$(stub_calls)" "rellm=docker.io/u/rellm:$LATEST -n my-site"
check_not_contains "a newer dated tag is left alone" "$(stub_calls)" "set image deployment/rellm-jobs"

export STUB_PODS="rellm=a1 rellm=c3"
update
check_status "one newer replica is enough" 0 "$STATUS"
check_not_contains "... to leave the deployment alone" "$(stub_calls)" "set image"

export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554 rellm-preview-generator=docker.io/u/rellm_preview_generator:0.5.554"
export STUB_PODS="rellm=a1 rellm-preview-generator=c3"
update
check_contains "each deployment is judged by its own pods: older server" "$(stub_calls)" "rellm=docker.io/u/rellm:$LATEST"
check_not_contains "... newer preview generator" "$(stub_calls)" "set image deployment/rellm-preview-generator"

export STUB_PODS="rellm=a1 rellm=d4 rellm-preview-generator=a1"
update
check_nonzero "an unknown replica fails" "$STATUS"
check_not_contains "... leaving its deployment" "$(stub_calls)" "set image deployment/rellm "
check_contains "... and says how to set it anyway" "$OUT" "rellm deploy set_backend_version $LATEST -n my-site"

export STUB_PODS="rellm=a1 rellm= rellm-preview-generator=c3"
update
check_nonzero "a starting replica listed last is unknown" "$STATUS"
check_not_contains "... leaving its deployment" "$(stub_calls)" "set image"

export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554-20261223000000-ccccccc@sha256:abc"
update
check_not_contains "a newer tag pinned by digest is left alone" "$(stub_calls)" "set image"

printf '#!/bin/bash\nexit 22\n' > "$SANDBOX/bin/curl"
update
check_nonzero "fails without the latest release" "$STATUS"
check_not_contains "... changing nothing" "$(stub_calls)" "set image"

finish
