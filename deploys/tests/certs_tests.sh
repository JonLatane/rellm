#!/bin/bash
# The cert-manager renewal-recovery targets (generated_certs/Makefile, reached through deploys/Makefile), against
# stub kubectl: the DigitalOcean API token Secret is created *or replaced* (so a rotation doesn't fail on the
# existing Secret), and a retry clears stuck ACME orders/challenges.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "cert-manager renewal recovery"

# --- retry_certificate_renewal ---
reset_stub_log
mk NAMESPACE=my-ns retry_certificate_renewal
check_status "retry_certificate_renewal: exit status" 0 "$STATUS"
check_contains "retry_certificate_renewal: deletes stuck orders and challenges in the namespace" "$(stub_calls)" \
  "kubectl delete challenges.acme.cert-manager.io,orders.acme.cert-manager.io --all -n my-ns --ignore-not-found"

check_contains "retry_certificate_renewal: also asks cert-manager to renew (cmctl is stubbed; never a real one)" "$(stub_calls)" \
  "cmctl renew --all -n my-ns"

# --- storing the token: create-or-replace ---
reset_stub_log
run bash -c 'cd "$1" && printf "s3cret-token\n" | make --no-print-directory NAMESPACE=my-ns deploy_certmanager_credential_digitalocean_store_apitoken' _ "$SANDBOX/deploys"
check_status "store_apitoken: exit status" 0 "$STATUS"
check_contains "store_apitoken: renders the Secret client-side (so an existing one doesn't make 'create' fail)" "$(stub_calls)" \
  "kubectl create secret generic digitalocean-dns --from-literal=access-token=s3cret-token -n my-ns --dry-run=client -o yaml"
check_contains "store_apitoken: applies it" "$(stub_calls)" "kubectl apply -f -"
check_not_contains "store_apitoken: never echoes the token" "$OUT" "s3cret-token"

# An empty entry must not replace a working token with nothing.
reset_stub_log
run bash -c 'cd "$1" && printf "\n" | make --no-print-directory NAMESPACE=my-ns deploy_certmanager_credential_digitalocean_store_apitoken' _ "$SANDBOX/deploys"
check_contains "store_apitoken: an empty token is refused" "$OUT" "No token entered"
check_not_contains "store_apitoken: an empty token changes nothing" "$(stub_calls)" "kubectl apply"

# The combined setup target must stop at a failed token store, not go on to apply an Issuer with no Secret behind it.
reset_stub_log
run bash -c 'cd "$1" && printf "\n\n" | make --no-print-directory NAMESPACE=my-ns deploy_certmanager_credential' _ "$SANDBOX/deploys"
check_contains "deploy_certmanager_credential: an empty token is refused" "$OUT" "No token entered"
check_not_contains "deploy_certmanager_credential: stops there (applies nothing)" "$(stub_calls)" "kubectl apply"
[ "$STATUS" -ne 0 ] && pass "deploy_certmanager_credential: exits non-zero" || fail "deploy_certmanager_credential: should exit non-zero when the token wasn't stored"

# --- reachable through `rellm deploy` ---
for target in check_certmanager_credential retry_certificate_renewal rotate_certmanager_credential; do
  mk_dry NAMESPACE=x "$target"
  check_contains "$target is reachable from deploys/Makefile" "$OUT" "-C generated_certs $target"
done

finish
