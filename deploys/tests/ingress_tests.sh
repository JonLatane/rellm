#!/bin/bash
# deploys/ingress targets, run through deploys/Makefile's passthroughs (as `rellm deploy` does), against
# stub kubectl.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "ingress"

routes="$SANDBOX/deploys/ingress/k8s/rellm-routes.my-site.generated.yaml"

# The shared controller is cluster-wide: no namespace, lives in INGRESS_NAMESPACE.
run bash -c 'cd "$1" && make -n -C ingress create_ingress' _ "$SANDBOX/deploys"
check_contains "create_ingress installs the controller into traefik-ingress" "$OUT" "kubectl create -f k8s/traefik.yaml --save-config -n traefik-ingress"
run bash -c 'cd "$1" && make -n -C ingress create_ingress INGRESS_NAMESPACE=elsewhere' _ "$SANDBOX/deploys"
check_contains "INGRESS_NAMESPACE is honored" "$OUT" "-n elsewhere"

# Traefik gets traffic only once it has read the routes: the probe asks for a path that is itself a route.
run bash -c 'cd "$1" && make -n -C ingress deploy_ingress_crds' _ "$SANDBOX/deploys"
check_contains "the CRDs are in use before the controller's own route is created" "$OUT" "kubectl wait --for condition=established --timeout=60s crd/ingressroutes.traefik.io"
controller="$(cat "$SANDBOX/deploys/ingress/k8s/traefik.yaml")"
check_contains "the controller has a readiness probe" "$controller" "path: /ready"
check_contains "... answered by a route" "$controller" 'match: Path(`/ready`)'
check_contains "... and not by the built-in /ping, which is up before the routes are" "$controller" "--ping.manualrouting=true"

# Composable output (what `$(rellm deploy get_ingress_external_ip)` relies on): just the IP.
mk get_ingress_external_ip
check_eq "get_ingress_external_ip prints only the IP" "203.0.113.7" "$OUT"

# update_ingress: the controller, then every namespace's leftover routes -- no namespace or domain needed.
reset_stub_log
mk update_ingress
check_status "update_ingress" 0 "$STATUS"
calls="$(stub_calls)"
check_contains "update_ingress applies the controller" "$calls" "kubectl apply -f k8s/traefik.yaml -n traefik-ingress"
check_contains "update_ingress deletes port 8000's route in one site" "$calls" "kubectl delete ingressroute/rellm-http-alt -n site-a --ignore-not-found"
check_contains "... and in the next" "$calls" "kubectl delete ingressroute/rellm-http-alt -n site-b --ignore-not-found"
check_contains "update_ingress deletes the old gRPC port's route" "$calls" "kubectl delete ingressroutetcp/rellm-grpc -n site-b --ignore-not-found"
check_eq "update_ingress deletes nothing else" "3" "$(printf '%s\n' "$calls" | grep -c "kubectl delete")"

# ... but changes nothing while a site's server is too old to serve gRPC on 443.
for version in 0.5.554-20261222134451-d479708 0.4.900 latest; do
  reset_stub_log
  export STUB_SITE_B_VERSION="$version"
  mk update_ingress
  check_nonzero "update_ingress refuses with a server on $version" "$STATUS"
  check_contains "... names the command that updates it" "$OUT" "rellm deploy update_backend -n site-b"
  check_not_contains "... applies nothing" "$(stub_calls)" "kubectl apply"
  check_not_contains "... deletes nothing" "$(stub_calls)" "kubectl delete"
done
mk update_ingress SKIP_SERVER_CHECK=1
check_status "SKIP_SERVER_CHECK=1 overrides that" 0 "$STATUS"
reset_stub_log
mk add_ingress_domain NAMESPACE=site-b DOMAIN=b.example.com
check_nonzero "add_ingress_domain refuses for that site too" "$STATUS"
check_not_contains "... applies nothing" "$(stub_calls)" "kubectl apply"
reset_stub_log
mk add_ingress_domain NAMESPACE=site-c DOMAIN=c.example.com
check_nonzero "add_ingress_domain refuses for an old server the ingress doesn't route to yet" "$STATUS"
check_contains "... names the command that updates it" "$OUT" "rellm deploy update_backend -n site-c"
check_not_contains "... applies nothing" "$(stub_calls)" "kubectl apply"
for version in 0.5.556 0.6.0-1-a 1.0.0; do
  export STUB_SITE_B_VERSION="$version"
  mk update_ingress
  check_status "update_ingress accepts a server on $version" 0 "$STATUS"
done
unset STUB_SITE_B_VERSION

# port_forward_backend: port 8000, which the ingress doesn't expose.
reset_stub_log
mk port_forward_backend NAMESPACE=my-site
check_contains "port_forward_backend reaches port 8000" "$(stub_calls)" "kubectl port-forward service/rellm -n my-site 8000:8000"

# add_ingress_domain
reset_stub_log
mk add_ingress_domain NAMESPACE=my-site
check_nonzero "add_ingress_domain without DOMAIN fails" "$STATUS"
check_contains "add_ingress_domain without DOMAIN says so" "$OUT" "DOMAIN is required"
check_not_contains "add_ingress_domain without DOMAIN doesn't touch the cluster" "$(stub_calls)" "apply"

reset_stub_log
mk add_ingress_domain NAMESPACE=my-site DOMAIN=a.example.com
check_status "add_ingress_domain NAMESPACE=my-site DOMAIN=a.example.com" 0 "$STATUS"
check_contains "applies the generated routes into the site's namespace" "$(stub_calls)" "kubectl apply -f k8s/rellm-routes.my-site.generated.yaml -n my-site"
check_contains "removes the routes earlier versions made" "$(stub_calls)" "kubectl delete ingressroute/rellm-http-alt ingressroutetcp/rellm-grpc -n my-site --ignore-not-found"
check_not_contains "the controller doesn't listen on 8000" "$(cat "$SANDBOX/deploys/ingress/k8s/traefik.yaml")" ":8000"
if [ -f "$routes" ]; then
  yaml="$(cat "$routes")"
  check_contains "routes match the domain by Host" "$yaml" 'Host(`a.example.com`)'
  check_contains "routes match the domain by SNI" "$yaml" 'HostSNI(`a.example.com`)'
  check_not_contains "no leftover placeholders" "$yaml" '${'
  check_not_contains "port 8000 (always unencrypted) isn't routed" "$yaml" 'port: 8000'
else
  fail "add_ingress_domain should generate $routes"
fi

mk add_ingress_domain NAMESPACE=my-site DOMAIN=a.example.com EXTRA_DOMAINS="b.example.com c.example.com"
check_contains "EXTRA_DOMAINS are ORed into the Host match" "$(cat "$routes")" 'Host(`a.example.com`) || Host(`b.example.com`) || Host(`c.example.com`)'

# remove_ingress_domain
reset_stub_log
mk remove_ingress_domain NAMESPACE=my-site DOMAIN=a.example.com
check_status "remove_ingress_domain" 0 "$STATUS"
check_contains "deletes the routes from the site's namespace" "$(stub_calls)" "kubectl delete -f k8s/rellm-routes.my-site.generated.yaml -n my-site"
if [ ! -f "$routes" ]; then pass "remove_ingress_domain removes the generated file"; else fail "remove_ingress_domain should remove the generated file"; fi

# list_ingress_domains reads from the cluster (needs jq)
if command -v jq > /dev/null 2>&1; then
  mk list_ingress_domains
  check_eq "list_ingress_domains lists only rellm-http routes, as namespace: domain" "site-a: a.example.com" "$OUT"
else
  echo "  (skipping list_ingress_domains: jq not installed)"
fi

finish
