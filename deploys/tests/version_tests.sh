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
if [ "$1" = exec ]; then
  [ -n "$STUB_RUNNING" ] || exit 1
  echo "$STUB_RUNNING"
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
stub_latest() { printf '#!/bin/bash\nprintf %s\n' "'{\"tag_name\": \"$1\"}'" > "$SANDBOX/bin/curl"; chmod +x "$SANDBOX/bin/curl"; }
stub_latest v0.5.554-20261222000000-bbbbbbb
export STUB_RUNNING="0.5.554-20261221000000-aaaaaaa"
export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554 rellm-jobs=docker.io/u/rellm:0.5.554-20261223000000-ccccccc"
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_status "updates to the latest release" 0 "$STATUS"
check_contains "server" "$(stub_calls)" "rellm=docker.io/u/rellm:0.5.554-20261222000000-bbbbbbb -n my-site"
check_not_contains "a newer build is left alone" "$(stub_calls)" "set image deployment/rellm-jobs"
export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554-20261223000000-ccccccc"
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_status "nothing to do is fine" 0 "$STATUS"
check_not_contains "... changing nothing" "$(stub_calls)" "set image"
export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554 rellm-preview-generator=docker.io/u/rellm_preview_generator:0.5.554"
export STUB_RUNNING="0.5.554-20261223000000-ccccccc"
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_status "a moving tag running a newer build" 0 "$STATUS"
check_not_contains "... is left alone" "$(stub_calls)" "set image"
export STUB_RUNNING="0.5.554-20261221000000-aaaaaaa"
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_contains "a moving tag running an older build is updated" "$(stub_calls)" "rellm-preview-generator=docker.io/u/rellm_preview_generator:0.5.554-20261222000000-bbbbbbb"
export STUB_RUNNING=""
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_nonzero "an unknown running build fails" "$STATUS"
check_not_contains "... changing nothing" "$(stub_calls)" "set image"
check_contains "... and says how to set it anyway" "$OUT" "rellm deploy set_backend_version 0.5.554-20261222000000-bbbbbbb -n my-site"
export STUB_DEPLOYMENTS="rellm=docker.io/u/rellm:0.5.554-20261223000000-ccccccc@sha256:abc"
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_not_contains "a newer tag pinned by digest is left alone" "$(stub_calls)" "set image"
printf '#!/bin/bash\nexit 22\n' > "$SANDBOX/bin/curl"
: > "$STUB_LOG"; mk update_backend_version NAMESPACE=my-site
check_nonzero "fails without the latest release" "$STATUS"
check_not_contains "... changing nothing" "$(stub_calls)" "set image"

finish
