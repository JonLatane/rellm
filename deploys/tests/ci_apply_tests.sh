#!/bin/bash
# .github/workflows/scripts/apply_backend_manifests.sh (what CI runs to deploy): what it applies,
# the image rewrite and templating, and the safety rails (missing Deployments, and that replicas are
# never written, so scaled-down sites stay down and a concurrent scale can't be undone).
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "CI manifest apply"

SCRIPT="$DEPLOYS_SRC/../.github/workflows/scripts/apply_backend_manifests.sh"

# Stub kubectl: `get deployment <name>` answers from $STUB_DEPLOYMENTS (space-separated
# <deployment>:<container>:<replicas>); `apply ... -f -` stores the manifest it was fed; the rest is recorded.
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
echo "kubectl $*" >> "$STUB_LOG"
if [ "$1" = apply ]; then cat > "$STUB_LOG.applied"; exit 0; fi
if [ "$1" = get ] && [ "$2" = deployment ]; then
  for e in $STUB_DEPLOYMENTS; do
    IFS=: read -r d c r <<< "$e"
    if [ "$d" = "$3" ]; then
      case "$*" in *containers\[\*\].name*) echo "$c" ;; *spec.replicas*) echo "$r" ;; *metadata.name*) echo "$d" ;; *) echo "${STUB_IMAGE:-old-image}" ;; esac
    fi
  done
fi
exit 0
STUB
chmod +x "$SANDBOX/bin/kubectl"

run_script() { : > "$STUB_LOG"; rm -f "$STUB_LOG.applied"; OUT="$(bash "$SCRIPT" "$@" 2>&1)"; STATUS=$?; LOG="$(cat "$STUB_LOG")"; APPLIED="$(cat "$STUB_LOG.applied" 2>/dev/null)"; }
no_apply() { case "$LOG" in *"kubectl apply"*) fail "$1 -- but it applied" ;; *) pass "$1" ;; esac; }

export STUB_DEPLOYMENTS="rellm:rellm:2 rellm-jobs:rellm-jobs:1"
run_script server my-site 0.5.554-x u
check_status "server apply succeeds" 0 "$STATUS"
check_contains "applies into the namespace" "$LOG" "-f - -n my-site"
check_contains "uses server-side apply under its own field manager" "$LOG" "kubectl apply --server-side --force-conflicts --field-manager=rellm-ci"
case "$APPLIED" in *"  replicas:"*) fail "replicas must not be in the applied manifest" ;; *) pass "replicas are never written (stripped from the applied manifest)" ;; esac
check_contains "rewrites the server image (both Deployments) to the CI tag" "$(printf '%s' "$APPLIED" | grep -c 'image: docker.io/u/rellm:0.5.554-x')" "2"
check_contains "templates \${STORAGE_NAMESPACE}" "$APPLIED" "rellm-central-object-storage.rellm-storage.svc.cluster.local"
case "$APPLIED" in *'${NAMESPACE}'*|*'${STORAGE_NAMESPACE}'*) fail "no template placeholders should remain" ;; *) pass "no template placeholders remain" ;; esac

export STUB_DEPLOYMENTS="rellm-preview-generator:rellm-preview-generator:1"
run_script preview my-site 0.5.554-x u
check_contains "preview image rewritten" "$APPLIED" "image: docker.io/u/rellm_preview_generator:0.5.554-x"

export STUB_DEPLOYMENTS="rellm-central-embedding:embedding:1"
run_script embedding rellm-storage 0.5.554-x u
check_contains "embedding applies into the storage namespace" "$LOG" "-f - -n rellm-storage"
check_contains "embedding image rewritten" "$APPLIED" "image: docker.io/u/rellm_embeddings:0.5.554-x"
check_contains "embedding manifest does a surge rollout" "$APPLIED" "maxUnavailable: 0"

export STUB_DEPLOYMENTS=""
run_script embedding rellm-storage 0.5.554-x u
check_status "embedding skipped when not deployed" 0 "$STATUS"; check_contains "...and says so" "$OUT" "not deployed (optional)"; no_apply "nothing applied for a missing optional Deployment"
run_script vector my-site 0.5.554-x u
check_status "vector skipped when not deployed" 0 "$STATUS"; no_apply "nothing applied for a missing vector service"
run_script server my-site 0.5.554-x u
check_nonzero "server fails when its Deployments are missing" "$STATUS"; no_apply "nothing applied when a required Deployment is missing"

# A site parked at 0 replicas (storage transition, or `stop_backend` mid-deploy) is still updated, but
# its replica count must stay out of what's applied -- that's what keeps it parked.
export STUB_DEPLOYMENTS="rellm:rellm:0 rellm-jobs:rellm-jobs:0"
run_script server my-site 0.5.554-x u
check_status "a scaled-down site still succeeds" 0 "$STATUS"
check_contains "...and gets the manifest at the new image" "$APPLIED" "image: docker.io/u/rellm:0.5.554-x"
case "$APPLIED" in *"  replicas:"*) fail "a scaled-down site's manifest must not carry replicas" ;; *) pass "...without any replicas (so it stays at 0)" ;; esac
case "$LOG" in *"set image"*) fail "no image-only fallback should be needed" ;; *) pass "no kubectl set image fallback" ;; esac

for c in preview embedding vector; do
  export STUB_DEPLOYMENTS="rellm-preview-generator:rellm-preview-generator:0 rellm-central-embedding:embedding:0 rellm-vector:rellm-vector:0"
  run_script $c rellm-storage 0.5.554-x u
  case "$APPLIED" in *"  replicas:"*) fail "$c: replicas must not be applied" ;; *) pass "$c: replicas never applied" ;; esac
done

export STUB_DEPLOYMENTS="rellm:rellm:2 rellm-jobs:rellm-jobs:1"
export STUB_IMAGE="docker.io/u/rellm:0.5.554-20261222000000-bbbbbbb"
export GITHUB_OUTPUT="$SANDBOX/github_output"; : > "$GITHUB_OUTPUT"
run_script server my-site 0.5.554-20261221000000-aaaaaaa u
check_eq "...and tells the workflow, to skip its later steps" "superseded=true" "$(cat "$GITHUB_OUTPUT")"
check_status "an older build over a newer one succeeds" 0 "$STATUS"; no_apply "...without applying"
check_contains "...and says how to do it by hand" "$OUT" "rellm deploy set_backend_version 0.5.554-20261221000000-aaaaaaa -n my-site"
run_script server my-site 0.5.554-20261222000000-bbbbbbb u
: > "$GITHUB_OUTPUT"; run_script server my-site 0.5.554-20261222000000-bbbbbbb u
check_eq "an apply reports no skip" "" "$(cat "$GITHUB_OUTPUT")"
check_contains "the running build can be re-applied" "$APPLIED" "0.5.554-20261222000000-bbbbbbb"
run_script server my-site 0.5.554-20261223000000-ccccccc u
check_contains "a newer build applies" "$APPLIED" "0.5.554-20261223000000-ccccccc"
unset STUB_IMAGE GITHUB_OUTPUT

run_script bogus my-site 0.5.554-x u
check_nonzero "unknown component is rejected" "$STATUS"
run_script server 'Bad_NS' 0.5.554-x u
check_nonzero "bad namespace is rejected" "$STATUS"

finish
