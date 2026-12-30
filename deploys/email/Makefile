.NOTPARALLEL:

# Namespace the shared Stalwart runs in (there is normally only one per cluster). Every target here also takes it as
# NAMESPACE, which is what `rellm deploy <target> -n <namespace>` sets -- except add_email_domain/remove_email_domain,
# whose NAMESPACE is the *site* the domain's mail goes to: for those, only EMAIL_NAMESPACE says where Stalwart is.
# EMAIL_NAMESPACE wins if both are given (the domain targets rely on that when they start a port-forward).
ifndef EMAIL_NAMESPACE
ifeq ($(filter add_email_domain remove_email_domain,$(MAKECMDGOALS)),)
EMAIL_NAMESPACE := $(NAMESPACE)
endif
endif
ifeq ($(EMAIL_NAMESPACE),)
EMAIL_NAMESPACE := rellm-email
endif
# It ends up in a sed replacement and in generated YAML, so only a plain namespace name will do.
ifeq ($(shell printf '%s' "$(EMAIL_NAMESPACE)" | grep -Eq '^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$$' && echo valid),)
$(error EMAIL_NAMESPACE '$(EMAIL_NAMESPACE)' is not a valid Kubernetes namespace name -- use lowercase letters, digits and '-' only, starting/ending with a letter or digit)
endif

# k8s/stalwart.yaml with its namespace (rellm-email) replaced.
email_manifest = sed 's/rellm-email/$(EMAIL_NAMESPACE)/g' k8s/stalwart.yaml
# Shell: sets $$in to the namespaces that have a Stalwart, one per line; stops if the cluster can't say.
find_stalwart = in="$$(kubectl get deployment,statefulset -A -l app=stalwart -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}')" || exit 1

# create_email: boots the shared Stalwart controller (Namespace, PVC, StatefulSet, two ClusterIP
# Services, and an IngressRouteTCP on the shared Traefik ingress's `smtp` entrypoint -- see
# k8s/stalwart.yaml's comments). Requires deploys/ingress's shared controller to already be
# installed (`make create_ingress`) -- Stalwart has no external IP of its own; port 25 reaches
# it through Traefik, same LoadBalancer your other domains already share. Run once per cluster.
#
# Run create_email_admin_secret (below) FIRST if you want add_email_domain/etc. to work --
# Stalwart's StatefulSet picks up STALWART_RECOVERY_ADMIN from that Secret on first boot only.
#
# Refused if the cluster already has a Stalwart anywhere: a second one would compete for port 25, or -- beside one that
# is still a Deployment (see update_email) -- share its data volume.
create_email:
	@$(find_stalwart); \
	test -z "$$in" || (echo "Stalwart is already installed, in" $$in "-- to update it, run: rellm deploy update_email -n" $$in >&2 && exit 1)
	$(email_manifest) | kubectl create -f - --save-config -n $(EMAIL_NAMESPACE)
# Stalwart was a Deployment before it was a StatefulSet. An old Deployment (and its pod: foreground deletion waits
# for it) must be gone before the StatefulSet starts, or two Stalwarts would share the data volume. The PVC is left alone.
# The dry run comes first so a manifest the cluster refuses doesn't leave it with no mail server.
# Refused if Stalwart is only in some other namespace, where this would start a second one. (If there is none at all it
# goes ahead, so that an update interrupted after the delete can be run again.)
update_email:
	@$(find_stalwart); \
	test -z "$$in" || printf '%s\n' "$$in" | grep -qx '$(EMAIL_NAMESPACE)' || (echo "Stalwart isn't in $(EMAIL_NAMESPACE), it's in" $$in "-- run: rellm deploy update_email -n" $$in >&2 && exit 1)
	$(email_manifest) | kubectl apply -f - -n $(EMAIL_NAMESPACE) --dry-run=server
	kubectl delete deployment stalwart -n $(EMAIL_NAMESPACE) --ignore-not-found --cascade=foreground
	$(email_manifest) | kubectl apply -f - -n $(EMAIL_NAMESPACE)
restart_email:
	kubectl rollout restart statefulset stalwart -n $(EMAIL_NAMESPACE)
# Deletes the shared mail server's Namespace, PVC and StatefulSet (so, its stored mail), hence CONFIRM. The whole
# namespace goes, so it is refused if Stalwart isn't there, or anything else runs or stores data there (e.g. `-n` named
# a site). Stalwart's own pods are told apart by their label, everything else by name.
remove_email:
	@test "$(CONFIRM)" = "$(EMAIL_NAMESPACE)" || (echo "This deletes the shared Stalwart mail server in $(EMAIL_NAMESPACE), including its data volume and the namespace itself. Re-run with CONFIRM=$(EMAIL_NAMESPACE)." >&2 && exit 1)
	@found="$$(kubectl get deployment,statefulset,daemonset,cronjob,job,pvc -n $(EMAIL_NAMESPACE) -o name)" || exit 1; \
	pods="$$(kubectl get pod -l 'app!=stalwart' -n $(EMAIL_NAMESPACE) -o name)" || exit 1; \
	printf '%s\n' "$$found" | grep -qE '/stalwart(-data)?$$' || (echo "Not deleting $(EMAIL_NAMESPACE): Stalwart isn't in it." >&2 && exit 1) || exit 1; \
	others="$$(printf '%s\n' "$$found" "$$pods" | grep -vE '^$$|/stalwart(-data)?$$')"; \
	test -z "$$others" || (echo "Not deleting $(EMAIL_NAMESPACE): it also holds" $$others >&2 && exit 1)
	$(email_manifest) | kubectl delete -f - -n $(EMAIL_NAMESPACE)

# create_email_admin_secret: pre-codes Stalwart's initial admin credentials into a Secret instead
# of hunting a random one-time password out of `kubectl logs` (see k8s/stalwart.yaml's
# STALWART_RECOVERY_ADMIN comment, `optional: true` so skipping this is still safe). Also doubles
# as the credential add_email_domain/remove_email_domain/list_email_domains authenticate with
# against Stalwart's Management API below -- same Secret, same "user:pass" value either way. Must
# run BEFORE create_email: Stalwart only reads STALWART_RECOVERY_ADMIN on a totally empty
# stalwart-data volume, not on every boot. No default ADMIN_PASSWORD on purpose (mirrors
# NAMESPACE/DOMAIN elsewhere in this repo not defaulting) -- pick your own, don't silently reuse a
# placeholder.
ADMIN_USER ?= admin
create_email_admin_secret:
	@test -n "$(ADMIN_PASSWORD)" || (echo "ADMIN_PASSWORD is required, e.g. ADMIN_USER=admin ADMIN_PASSWORD=correct-horse-battery-staple make create_email_admin_secret" && exit 1)
	kubectl create namespace $(EMAIL_NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl create secret generic stalwart-admin -n $(EMAIL_NAMESPACE) \
	  --from-literal=credentials="$(ADMIN_USER):$(ADMIN_PASSWORD)" \
	  --dry-run=client -o yaml | kubectl apply -f -

deploy_email_get_ip:
# Suppress echoing this so `make deploy_email_get_ip` is easily composable -- this is what your
# domains' MX records should point at (see ../README.md). Stalwart has no Service IP of its own
# any more -- this is just the shared ingress's IP, from ../ingress/Makefile.
	@$(MAKE) -C ../ingress get_ingress_external_ip

deploy_email_restart:
	kubectl rollout restart statefulset stalwart -n $(EMAIL_NAMESPACE)
deploy_email_monitor_rollout:
	kubectl rollout status statefulset/stalwart -n $(EMAIL_NAMESPACE) --timeout 2m

# Reaches the setup wizard / admin UI at http://localhost:8080 -- this is *never* exposed
# publicly (see k8s/stalwart.yaml), so this is the only way in.
deploy_email_admin_port_forward:
	kubectl port-forward service/stalwart-admin -n $(EMAIL_NAMESPACE) 8080:8080

# Dev ergonomics counterpart to the above -- kills any matching port-forward, whether it was
# started by hand or by add_email_domain's self-managed background one below. No-ops cleanly if
# nothing's running.
deploy_email_admin_stop_port_forwarding:
	@pkill -f "$(stalwart_port_forward_pattern)" 2>/dev/null && echo "Stopped." || echo "No matching port-forward was running."

# add_email_domain / remove_email_domain / list_email_domains: unlike ../ingress's
# add_ingress_domain, these are NOT `kubectl apply` of generated YAML -- Stalwart keeps accepted
# domains and MTA hook definitions in its own database, so instead these script Stalwart's HTTP
# Management API (its JMAP-based `x:Domain`/`x:MtaHook` extension objects under `urn:stalwart:jmap`
# -- see https://stalw.art/docs/ref/object/domain/ and .../mta-hook), authenticated with the
# credentials from create_email_admin_secret above.
#
# CAVEAT: this talks to the same API the admin UI does, but has only been checked against
# Stalwart's documented API shape, NOT exercised against a live instance (verify the domain shows
# up correctly -- `make list_email_domains` or the admin UI -- before pointing real DNS at it, and
# recheck this against your Stalwart version if it starts failing; see ../README.md's original
# note on this API's syntax evolving between releases).
#
# Requires Stalwart's admin API reachable at localhost:8080 (it's ClusterIP-only, per
# k8s/stalwart.yaml -- never a LoadBalancer). All three targets below handle this themselves: each
# checks the port first and, if nothing's there, starts `deploy_email_admin_port_forward` in the
# background just for the duration of the call and stops it again afterward (only if it started
# it -- an existing port-forward from another terminal is left running).
STALWART_ADMIN_URL ?= http://localhost:8080/jmap
stalwart_admin_auth = $$(kubectl get secret stalwart-admin -n $(EMAIL_NAMESPACE) -o jsonpath='{.data.credentials}' | base64 -d)
stalwart_port_forward_pattern = port-forward service/stalwart-admin -n $(EMAIL_NAMESPACE)

add_email_domain:
	@test -n "$(NAMESPACE)" || (echo "NAMESPACE is required, e.g. NAMESPACE=bullcitysocial DOMAIN=bullcity.social make add_email_domain" && exit 1)
	@test -n "$(DOMAIN)" || (echo "DOMAIN is required, e.g. NAMESPACE=bullcitysocial DOMAIN=bullcity.social make add_email_domain" && exit 1)
	@started_pf=0; \
	if ! curl -s -o /dev/null http://localhost:8080/ 2>/dev/null; then \
	  echo "localhost:8080 unreachable -- starting 'make deploy_email_admin_port_forward' in the background (will stop it when done)..."; \
	  $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_port_forward >/tmp/stalwart-admin-port-forward.log 2>&1 & \
	  started_pf=1; \
	  up=0; \
	  for i in $$(seq 1 20); do \
	    if curl -s -o /dev/null http://localhost:8080/ 2>/dev/null; then up=1; break; fi; \
	    sleep 0.5; \
	  done; \
	  if [ $$up -eq 0 ]; then \
	    echo "Timed out waiting for the port-forward to come up -- see /tmp/stalwart-admin-port-forward.log"; \
	    $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_stop_port_forwarding; \
	    exit 1; \
	  fi; \
	fi; \
	hurl="http://rellm.$(NAMESPACE).svc.cluster.local:27705/email"; \
	resp="$$(jq -n '{using: ["urn:ietf:params:jmap:core", "urn:stalwart:jmap"], methodCalls: [["x:Domain/get", {ids: null}, "c1"], ["x:MtaHook/get", {ids: null}, "c2"]]}' | curl -sf -u "$(stalwart_admin_auth)" -H 'Content-Type: application/json' --data @- $(STALWART_ADMIN_URL))"; \
	did="$$(printf '%s\n' "$$resp" | jq -r --arg d "$(DOMAIN)" '.methodResponses[0][1].list[] | select(.name==$$d) | .id' | head -1)"; \
	hid="$$(printf '%s\n' "$$resp" | jq -r --arg u "$$hurl" '.methodResponses[1][1].list[] | select(.url==$$u) | .id' | head -1)"; \
	if [ -n "$$did" ]; then echo "Domain '$(DOMAIN)' already exists (id $$did) -- leaving it as-is."; fi; \
	if [ -n "$$hid" ]; then echo "MTA hook for '$$hurl' already exists (id $$hid) -- leaving it as-is."; fi; \
	jq -n --arg domain "$(DOMAIN)" --arg url "$$hurl" --arg expr "rcpt_domain == '$(DOMAIN)'" --arg did "$$did" --arg hid "$$hid" \
	  '{using: ["urn:ietf:params:jmap:core", "urn:stalwart:jmap"], methodCalls: [ \
	     ["x:Domain/set", (if $$did == "" then {create: {d1: {name: $$domain, allowRelaying: true}}} else {} end), "c1"], \
	     ["x:MtaHook/set", (if $$hid == "" then {create: {h1: {url: $$url, stages: {data: true}, httpAuth: {"@type": "Unauthenticated"}, enable: {match: {"0": {"if": $$expr, then: "true"}}, "else": "false"}}}} else {} end), "c2"] \
	   ]}' | curl -sf -u "$(stalwart_admin_auth)" -H 'Content-Type: application/json' --data @- $(STALWART_ADMIN_URL) | jq .; \
	if [ $$started_pf -eq 1 ]; then \
	  $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_stop_port_forwarding; \
	fi
	@echo "If that succeeded (check for \"notCreated\" errors above), point '$(DOMAIN)'s MX record at"
	@echo "this cluster's mail IP (make deploy_email_get_ip); see ../README.md's DNS table for SPF/DMARC."

remove_email_domain:
	@test -n "$(NAMESPACE)" || (echo "NAMESPACE is required, e.g. NAMESPACE=bullcitysocial DOMAIN=bullcity.social make remove_email_domain" && exit 1)
	@test -n "$(DOMAIN)" || (echo "DOMAIN is required, e.g. NAMESPACE=bullcitysocial DOMAIN=bullcity.social make remove_email_domain" && exit 1)
	@started_pf=0; \
	if ! curl -s -o /dev/null http://localhost:8080/ 2>/dev/null; then \
	  echo "localhost:8080 unreachable -- starting 'make deploy_email_admin_port_forward' in the background (will stop it when done)..."; \
	  $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_port_forward >/tmp/stalwart-admin-port-forward.log 2>&1 & \
	  started_pf=1; \
	  up=0; \
	  for i in $$(seq 1 20); do \
	    if curl -s -o /dev/null http://localhost:8080/ 2>/dev/null; then up=1; break; fi; \
	    sleep 0.5; \
	  done; \
	  if [ $$up -eq 0 ]; then \
	    echo "Timed out waiting for the port-forward to come up -- see /tmp/stalwart-admin-port-forward.log"; \
	    $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_stop_port_forwarding; \
	    exit 1; \
	  fi; \
	fi; \
	resp="$$(jq -n '{using: ["urn:ietf:params:jmap:core", "urn:stalwart:jmap"], methodCalls: [["x:Domain/get", {ids: null}, "c1"], ["x:MtaHook/get", {ids: null}, "c2"], ["x:DkimSignature/get", {ids: null}, "c3"]]}' | curl -sf -u "$(stalwart_admin_auth)" -H 'Content-Type: application/json' --data @- $(STALWART_ADMIN_URL))"; \
	did="$$(printf '%s\n' "$$resp" | jq -r --arg d "$(DOMAIN)" '.methodResponses[0][1].list[] | select(.name==$$d) | .id')"; \
	hurl="http://rellm.$(NAMESPACE).svc.cluster.local:27705/email"; \
	hids="$$(printf '%s\n' "$$resp" | jq -c --arg u "$$hurl" '[.methodResponses[1][1].list[] | select(.url==$$u) | .id]')"; \
	kids="$$(printf '%s\n' "$$resp" | jq -c --arg did "$$did" '[.methodResponses[2][1].list[] | select(.domainId==$$did) | .id]')"; \
	rc=0; \
	if [ -z "$$did" ]; then \
	  echo "No domain named '$(DOMAIN)' found via the API."; \
	  rc=1; \
	else \
	  jq -n --arg did "$$did" --argjson hids "$$hids" --argjson kids "$$kids" '{using: ["urn:ietf:params:jmap:core", "urn:stalwart:jmap"], methodCalls: [["x:MtaHook/set", {destroy: $$hids}, "c1"], ["x:DkimSignature/set", {destroy: $$kids}, "c2"], ["x:Domain/set", {destroy: [$$did]}, "c3"]]}' | curl -sf -u "$(stalwart_admin_auth)" -H 'Content-Type: application/json' --data @- $(STALWART_ADMIN_URL) | jq .; \
	fi; \
	if [ $$started_pf -eq 1 ]; then \
	  $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_stop_port_forwarding; \
	fi; \
	exit $$rc

list_email_domains:
	@started_pf=0; \
	if ! curl -s -o /dev/null http://localhost:8080/ 2>/dev/null; then \
	  echo "localhost:8080 unreachable -- starting 'make deploy_email_admin_port_forward' in the background (will stop it when done)..."; \
	  $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_port_forward >/tmp/stalwart-admin-port-forward.log 2>&1 & \
	  started_pf=1; \
	  up=0; \
	  for i in $$(seq 1 20); do \
	    if curl -s -o /dev/null http://localhost:8080/ 2>/dev/null; then up=1; break; fi; \
	    sleep 0.5; \
	  done; \
	  if [ $$up -eq 0 ]; then \
	    echo "Timed out waiting for the port-forward to come up -- see /tmp/stalwart-admin-port-forward.log"; \
	    $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_stop_port_forwarding; \
	    exit 1; \
	  fi; \
	fi; \
	jq -n '{using: ["urn:ietf:params:jmap:core", "urn:stalwart:jmap"], methodCalls: [["x:Domain/get", {ids: null}, "c1"]]}' | curl -sf -u "$(stalwart_admin_auth)" -H 'Content-Type: application/json' --data @- $(STALWART_ADMIN_URL) | jq -r '.methodResponses[0][1].list[] | .name'; \
	if [ $$started_pf -eq 1 ]; then \
	  $(MAKE) --no-print-directory EMAIL_NAMESPACE=$(EMAIL_NAMESPACE) deploy_email_admin_stop_port_forwarding; \
	fi
