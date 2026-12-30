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

# From here on, a stub cluster whose Stalwart is in the namespaces of $STUB_STALWART_IN. What `-f -` is fed is kept.
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
echo "kubectl $*" >> "$STUB_LOG"
case "$*" in *" -f -"*) cat > "$STUB_LOG.fed" ;; esac
[ -z "${STUB_FAIL:-}" ] || case "$*" in *"$STUB_FAIL"*) exit 1 ;; esac
case "$*" in
  "get deployment,statefulset -A -l app=stalwart"*) for n in ${STUB_STALWART_IN:-}; do echo "$n"; done ;;
  "get deployment,statefulset,daemonset,cronjob,job,pvc -n"*) for n in ${STUB_HOLDS:-}; do echo "$n"; done ;;
  "get pod -l app!=stalwart -n"*) for n in ${STUB_PODS:-}; do echo "$n"; done ;;
esac
exit 0
STUB
writes() { stub_calls | grep -v '^kubectl get'; }
email() { reset_stub_log; : > "$STUB_LOG.fed"; mk "$@"; FED="$(cat "$STUB_LOG.fed")"; }

# update_email moves a cluster from the old stalwart Deployment to the StatefulSet: the old one is gone (its pod too)
# before the new one is applied, and nothing is deleted if the cluster would refuse the manifest.
updated_in() {
  printf '%s\n' "kubectl apply -f - -n $1 --dry-run=server" \
    "kubectl delete deployment stalwart -n $1 --ignore-not-found --cascade=foreground" "kubectl apply -f - -n $1"
}
export STUB_STALWART_IN=rellm-email
email update_email
check_status "update_email" 0 "$STATUS"
check_eq "update_email checks the manifest, deletes the old Deployment and waits for its pod, then applies" "$(updated_in rellm-email)" "$(writes)"
check_eq "... the manifest as it is" "$(cat "$DEPLOYS_SRC/email/k8s/stalwart.yaml")" "$FED"
STUB_FAIL=--dry-run=server email update_email
check_nonzero "update_email fails when the cluster refuses the manifest" "$STATUS"
check_not_contains "... without deleting the running mail server" "$(stub_calls)" "kubectl delete"

# Stalwart in another namespace: -n (NAMESPACE) or EMAIL_NAMESPACE, which wins.
export STUB_STALWART_IN=jonline-email
for args in "NAMESPACE=jonline-email" "EMAIL_NAMESPACE=jonline-email" "NAMESPACE=x EMAIL_NAMESPACE=jonline-email"; do
  # shellcheck disable=SC2086
  email update_email $args
  check_eq "update_email $args" "$(updated_in jonline-email)" "$(writes)"
  check_contains "... with the manifest's namespace replaced" "$FED" "  namespace: jonline-email"
  check_not_contains "... everywhere" "$FED" "rellm-email"
done
for wrong in "" "NAMESPACE=my-site"; do
  # shellcheck disable=SC2086
  email update_email $wrong
  check_nonzero "update_email ${wrong:-without -n} refuses when Stalwart is in another namespace" "$STATUS"
  check_contains "... and names it" "$OUT" "update_email -n jonline-email"
  check_eq "... changing nothing" "" "$(writes)"
done
STUB_STALWART_IN="" email update_email
check_status "update_email goes ahead with no Stalwart (an update that was interrupted)" 0 "$STATUS"
email update_email EMAIL_NAMESPACE='a/b'
check_nonzero "an invalid EMAIL_NAMESPACE is refused" "$STATUS"
check_eq "... before touching the cluster" "" "$(stub_calls)"

# create_email never adds a second Stalwart to a cluster.
STUB_STALWART_IN="" email create_email NAMESPACE=my-mail
check_status "create_email -n on a new cluster" 0 "$STATUS"
check_eq "... installs Stalwart there" "kubectl create -f - --save-config -n my-mail" "$(writes)"
check_contains "... Namespace included" "$FED" "  name: my-mail"
email create_email
check_nonzero "create_email refuses when there is a Stalwart in any namespace" "$STATUS"
check_contains "... and names it" "$OUT" "update_email -n jonline-email"
check_eq "... creating nothing" "" "$(writes)"
for target in create_email update_email; do
  STUB_FAIL="get deployment" email $target
  check_nonzero "$target stops if the cluster can't be asked" "$STATUS"
  check_eq "... changing nothing" "" "$(writes)"
done

# remove_email deletes the whole namespace, so never one that holds anything else, whatever CONFIRM says.
email remove_email NAMESPACE=jonline-email CONFIRM=rellm-email
check_nonzero "remove_email -n wants that namespace as CONFIRM" "$STATUS"
STUB_HOLDS="statefulset.apps/stalwart persistentvolumeclaim/stalwart-data" email remove_email NAMESPACE=jonline-email CONFIRM=jonline-email
check_eq "remove_email -n --confirm deletes from that namespace" "kubectl delete -f - -n jonline-email" "$(writes)"
for other in deployment.apps/rellm job.batch/migrate; do
  STUB_HOLDS="$other deployment.apps/stalwart" email remove_email NAMESPACE=my-site CONFIRM=my-site
  check_nonzero "remove_email refuses a namespace that also holds $other" "$STATUS"
  check_contains "... and says so" "$OUT" "$other"
  check_eq "... deleting nothing" "" "$(writes)"
done
STUB_HOLDS="statefulset.apps/stalwart" STUB_PODS="pod/debug" email remove_email NAMESPACE=my-site CONFIRM=my-site
check_nonzero "remove_email refuses a namespace with a pod that isn't Stalwart's" "$STATUS"
check_contains "... and says so" "$OUT" "pod/debug"
check_eq "... deleting nothing" "" "$(writes)"
STUB_HOLDS="" email remove_email NAMESPACE=my-site CONFIRM=my-site
check_nonzero "remove_email refuses a namespace without Stalwart" "$STATUS"
check_contains "... and says so" "$OUT" "Stalwart isn't in it"
check_eq "... deleting nothing" "" "$(writes)"
for failing in "get deployment" "get pod"; do
  STUB_HOLDS="statefulset.apps/stalwart" STUB_FAIL="$failing" email remove_email NAMESPACE=my-site CONFIRM=my-site
  check_nonzero "remove_email stops if '$failing' fails" "$STATUS"
  check_eq "... deleting nothing" "" "$(writes)"
done

# The rest just act there.
for target in restart_email deploy_email_restart deploy_email_monitor_rollout deploy_email_admin_port_forward; do
  email $target NAMESPACE=jonline-email
  check_contains "$target -n" "$(stub_calls)" " -n jonline-email"
done
email create_email_admin_secret NAMESPACE=jonline-email ADMIN_PASSWORD=s3cret
check_contains "create_email_admin_secret -n" "$(stub_calls)" "secret generic stalwart-admin -n jonline-email"

# add_/remove_email_domain's NAMESPACE is the site: only EMAIL_NAMESPACE says where Stalwart is, and it reaches the
# port-forward they start. The stub curl finds nothing on localhost:8080 until that port-forward was asked for.
cat > "$SANDBOX/bin/curl" <<'STUB'
#!/bin/bash
grep -q port-forward "$STUB_LOG" || exit 7
case "$*" in *@-*) cat > /dev/null; echo '{"methodResponses":[["x:Domain/get",{"list":[]},"c1"],["x:MtaHook/get",{"list":[]},"c2"],["x:DkimSignature/get",{"list":[]},"c3"]]}' ;; esac
STUB
chmod +x "$SANDBOX/bin/curl"
for target in add_email_domain remove_email_domain; do
  email $target NAMESPACE=my-site DOMAIN=a.example.com
  check_contains "$target -n <site> looks for Stalwart in rellm-email" "$(stub_calls)" "port-forward service/stalwart-admin -n rellm-email"
  check_not_contains "... not the site's namespace" "$(stub_calls)" "-n my-site"
  email $target NAMESPACE=my-site DOMAIN=a.example.com EMAIL_NAMESPACE=jonline-email
  check_contains "$target with EMAIL_NAMESPACE forwards from there" "$(stub_calls)" "port-forward service/stalwart-admin -n jonline-email"
  check_contains "... reads the credentials there" "$(stub_calls)" "get secret stalwart-admin -n jonline-email"
  check_not_contains "... and nowhere else" "$(stub_calls)" "-n rellm-email"
done
email list_email_domains NAMESPACE=jonline-email
check_contains "list_email_domains -n" "$(stub_calls)" "port-forward service/stalwart-admin -n jonline-email"

finish
