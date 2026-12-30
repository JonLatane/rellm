#!/bin/bash
# deploys/email targets, run through deploys/Makefile's passthroughs (as `rellm deploy` does), against
# stub kubectl.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "email"

# create_email_admin_secret: no default password, on purpose.
reset_stub_log
mk create_email_admin_secret
check_nonzero "create_email_admin_secret without ADMIN_PASSWORD fails" "$STATUS"
check_contains "create_email_admin_secret without ADMIN_PASSWORD says so" "$OUT" "ADMIN_PASSWORD is required"
check_not_contains "create_email_admin_secret without ADMIN_PASSWORD doesn't touch the cluster" "$(stub_calls)" "secret"

reset_stub_log
mk create_email_admin_secret ADMIN_PASSWORD=s3cret
check_status "create_email_admin_secret ADMIN_PASSWORD=s3cret (no NAMESPACE needed)" 0 "$STATUS"
check_contains "stores admin:<password> in the stalwart-admin Secret" "$(stub_calls)" "kubectl create secret generic stalwart-admin -n rellm-email --from-literal=credentials=admin:s3cret"
reset_stub_log
mk create_email_admin_secret ADMIN_PASSWORD=s3cret ADMIN_USER=root
check_contains "ADMIN_USER is honored" "$(stub_calls)" "credentials=root:s3cret"

# Composable output: just the IP.
mk deploy_email_get_ip
check_eq "deploy_email_get_ip prints only the ingress IP" "203.0.113.7" "$OUT"

# Domain management needs both NAMESPACE and DOMAIN, and checks before starting any port-forward.
mk add_email_domain
check_nonzero "add_email_domain without NAMESPACE fails" "$STATUS"
check_contains "add_email_domain without NAMESPACE says so" "$OUT" "NAMESPACE is required"
reset_stub_log
mk add_email_domain NAMESPACE=my-site
check_nonzero "add_email_domain without DOMAIN fails" "$STATUS"
check_contains "add_email_domain without DOMAIN says so" "$OUT" "DOMAIN is required"
check_not_contains "add_email_domain without DOMAIN doesn't start a port-forward" "$(stub_calls)" "port-forward"
mk remove_email_domain NAMESPACE=my-site
check_contains "remove_email_domain without DOMAIN says so" "$OUT" "DOMAIN is required"

# Rollouts/port-forward target the shared rellm-email namespace.
run bash -c 'cd "$1" && make -n -C email deploy_email_restart deploy_email_admin_port_forward' _ "$SANDBOX/deploys"
check_contains "deploy_email_restart restarts stalwart in rellm-email" "$OUT" "kubectl rollout restart statefulset stalwart -n rellm-email"
check_contains "deploy_email_admin_port_forward forwards the admin UI to localhost:8080" "$OUT" "kubectl port-forward service/stalwart-admin -n rellm-email 8080:8080"

# update_email moves a cluster from the old stalwart Deployment to the StatefulSet: the old one is gone (its pod too)
# before the new one is applied, and nothing is deleted if the cluster would refuse the manifest.
reset_stub_log
mk update_email
check_status "update_email" 0 "$STATUS"
check_eq "update_email checks the manifest, deletes the old Deployment and waits for its pod, then applies" \
"kubectl apply -f k8s/stalwart.yaml -n rellm-email --dry-run=server
kubectl delete deployment stalwart -n rellm-email --ignore-not-found --cascade=foreground
kubectl apply -f k8s/stalwart.yaml -n rellm-email" "$(stub_calls)"
printf '#!/bin/bash\necho "kubectl $*" >> "$STUB_LOG"\ncase "$*" in *--dry-run=server*) exit 1 ;; esac\n' > "$SANDBOX/bin/kubectl"
reset_stub_log
mk update_email
check_nonzero "update_email fails when the cluster refuses the manifest" "$STATUS"
check_not_contains "... without deleting the running mail server" "$(stub_calls)" "kubectl delete"

# create_email would put a second Stalwart on the volume of one that is still a Deployment.
stub_kubectl
reset_stub_log
mk create_email
check_status "create_email on a new cluster" 0 "$STATUS"
check_contains "... installs Stalwart" "$(stub_calls)" "kubectl create -f k8s/stalwart.yaml"
for answer in "echo deployment.apps/stalwart" "exit 1"; do
  printf '#!/bin/bash\necho "kubectl $*" >> "$STUB_LOG"\ncase "$*" in "get deployment stalwart"*) %s ;; esac\n' "$answer" > "$SANDBOX/bin/kubectl"
  reset_stub_log
  mk create_email
  check_nonzero "create_email refuses if the old Deployment exists or can't be looked up ($answer)" "$STATUS"
  check_not_contains "... creating nothing" "$(stub_calls)" "kubectl create"
done

finish
