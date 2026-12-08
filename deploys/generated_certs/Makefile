.NOTPARALLEL:

# The prompts below use bash's `read -s`/`-p`; make's default /bin/sh is dash on Debian/Ubuntu (and so in CI),
# which rejects them ("read: Illegal option -s").
SHELL := /bin/bash

# Configure these variables to deploy/test the official Rellm images on your own cluster.
NAMESPACE ?= rellm

# K8S_PROVIDER, CERT_MANAGER_DOMAIN, CERT_MANAGER_EMAIL and CERT_MANAGER_API_TOKEN
# are no longer configured via environment variables. The targets below that need
# them prompt for them interactively instead.

# Certificate-related targets
get_backend_generated_certs:
	kubectl get secret rellm-generated-tls -n $(NAMESPACE)
get_backend_generated_ca_certs:
	kubectl get configmap rellm-generated-ca -n $(NAMESPACE)

deploy_certmanager:
	kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.11.0/cert-manager.yaml

# Cert-Manager targets: These all revolve around generating a (.gitignored)
# cert-manager.*.generated.yaml from a cert-manager.*.template.yaml
deploy_certmanager_credential:
	@read -p "Enter your Kubernetes provider (default: digitalocean): " k8s_provider; \
	k8s_provider=$${k8s_provider:-digitalocean}; \
	$(MAKE) deploy_certmanager_credential_$${k8s_provider}_store_apitoken && \
	$(MAKE) deploy_certmanager_credential_$${k8s_provider}_prepare && \
	$(MAKE) deploy_certmanager_credential_$${k8s_provider}_apply
deploy_certmanager_credential_apply:
	@read -p "Enter your Kubernetes provider (default: digitalocean): " k8s_provider; \
	$(MAKE) deploy_certmanager_credential_$${k8s_provider:-digitalocean}_apply
deploy_certmanager_credential_clean:
	@read -p "Enter your Kubernetes provider (default: digitalocean): " k8s_provider; \
	$(MAKE) deploy_certmanager_credential_$${k8s_provider:-digitalocean}_clean

# Renewal health. cert-manager renews ~30 days before expiry; when it can't (an expired or revoked DNS API token is
# the usual cause) it keeps retrying quietly until the certificate runs out. See README.md, "When renewal fails".

# Does the stored DigitalOcean token still work, and what do this namespace's certificates say?
check_certmanager_credential:
	@token=$$(kubectl get secret digitalocean-dns -n $(NAMESPACE) -o jsonpath='{.data.access-token}' | base64 -d); \
	if [ -z "$$token" ]; then echo "No digitalocean-dns Secret with an access-token in namespace $(NAMESPACE)."; exit 1; fi; \
	code=$$(printf 'header = "Authorization: Bearer %s"\n' "$$token" | \
	  curl -s -o /dev/null -w '%{http_code}' -m 20 -K - "https://api.digitalocean.com/v2/domains?per_page=1"); \
	case "$$code" in \
	  200) echo "OK: the DigitalOcean token in $(NAMESPACE)/digitalocean-dns is accepted (read access verified; write access to DNS, which renewal needs, is only exercised by a renewal)." ;; \
	  401) echo "REJECTED (401): the DigitalOcean token in $(NAMESPACE)/digitalocean-dns is expired or revoked. Fix: rellm deploy rotate_certmanager_credential -n $(NAMESPACE)"; kubectl get certificate -n $(NAMESPACE); exit 1 ;; \
	  *) echo "Unexpected response from the DigitalOcean API: HTTP $$code"; exit 1 ;; \
	esac; \
	kubectl get certificate -n $(NAMESPACE)

# Throws away stuck ACME orders/challenges (namespace-wide on purpose: cert-manager just recreates any attempt
# that was still healthy) so cert-manager starts a fresh attempt right away. After a *failed* attempt it also
# backs off for up to hours between tries; cert-manager's own `cmctl renew` skips that, so it's used when installed.
retry_certificate_renewal:
	kubectl delete challenges.acme.cert-manager.io,orders.acme.cert-manager.io --all -n $(NAMESPACE) --ignore-not-found
	@if command -v cmctl >/dev/null 2>&1; then cmctl renew --all -n $(NAMESPACE); \
	else echo "(Install cmctl -- https://cert-manager.io/docs/reference/cmctl/ -- to also skip cert-manager's retry backoff after a failed attempt.)"; fi

# The fix for "renewal failed because the DNS API token expired": store the new token, then retry right away.
rotate_certmanager_credential:
	$(MAKE) deploy_certmanager_credential_digitalocean_store_apitoken
	$(MAKE) retry_certificate_renewal
	@echo "Watch with: kubectl get certificate -n $(NAMESPACE) -w. Servers reload a renewed certificate on their own; an older image needs: rellm deploy restart_backend -n $(NAMESPACE)"

# DigitalOcean Cert-Manager targets
deploy_certmanager_credential_digitalocean_clean:
	rm -f k8s/cert-manager.digitalocean.generated.yaml
# Creates the token Secret, or replaces it if it exists (so this is also how you rotate an expired token).
deploy_certmanager_credential_digitalocean_store_apitoken: deploy_ensure_namespace
	@read -s -p "Enter your Cert-Manager API token (hidden): " cert_manager_api_token; \
	echo; \
	cert_manager_api_token=$$(echo "$$cert_manager_api_token" | xargs); \
	if [ -z "$$cert_manager_api_token" ]; then echo "No token entered; nothing changed." >&2; exit 1; fi; \
	kubectl create secret generic digitalocean-dns --from-literal=access-token="$$cert_manager_api_token" -n $(NAMESPACE) \
	  --dry-run=client -o yaml | kubectl apply -f -
deploy_certmanager_credential_digitalocean_prepare:
	@read -p "Enter your Cert-Manager domain: " cert_manager_domain; \
	read -p "Enter an administrator email for Cert-Manager: " cert_manager_email; \
	cat k8s/cert-manager.digitalocean.template.yaml | \
	  sed "s/\$${CERT_MANAGER_EMAIL}/$$cert_manager_email/g" | \
	  sed "s/\$${CERT_MANAGER_DOMAIN}/$$cert_manager_domain/g" \
	  > k8s/cert-manager.digitalocean.generated.yaml
deploy_certmanager_credential_digitalocean_apply: deploy_ensure_namespace
	kubectl apply -f k8s/cert-manager.digitalocean.generated.yaml -n $(NAMESPACE)
deploy_certmanager_credential_digitalocean_delete: deploy_ensure_namespace
	kubectl delete -f k8s/cert-manager.digitalocean.generated.yaml -n $(NAMESPACE)


# Custom CA certificate generation targets
certs_generate: certs_ca_generate certs_server_generate

certs_ca_generate:
	@read -p "Enter your Cert-Manager domain: " cert_manager_domain; \
	openssl req -x509 \
	          -sha256 -days 365 \
	          -nodes \
	          -newkey rsa:2048 \
	          -subj "/CN=$$cert_manager_domain/C=US/L=Durham" \
	          -keyout ca.key -out ca.pem

certs_server_generate:
	openssl genpkey -out server.key -algorithm RSA -pkeyopt rsa_keygen_bits:2048
	openssl req -new -key server.key -config server.csr.conf -out server.csr
	openssl x509 -req \
	  -in server.csr \
	  -CA ca.pem -CAkey ca.key \
	  -CAcreateserial -out server.pem \
	  -days 365 \
	  -sha256 -extfile server.extfile.conf

certs_store_in_k8s: certs_server_store_in_k8s certs_ca_store_in_k8s
certs_delete_from_k8s:
	- $(MAKE) certs_server_delete_from_k8s
	- $(MAKE) certs_ca_delete_from_k8s

certs_server_store_in_k8s:
	kubectl create secret tls rellm-generated-tls --cert=server.pem --key=server.key -n $(NAMESPACE)
certs_server_delete_from_k8s:
	kubectl delete secret rellm-generated-tls -n $(NAMESPACE)
certs_ca_store_in_k8s:
	kubectl create configmap rellm-generated-ca --from-file ca.crt=ca.pem -n $(NAMESPACE)
certs_ca_delete_from_k8s:
	kubectl delete configmap rellm-generated-ca -n $(NAMESPACE)

# Custom CA cert testing targets
certs_gen_test: certs_gen_test_pass_openssl_verify
certs_gen_test_pass_openssl_verify:
	openssl verify -CAfile ca.pem server.pem

# Useful things
deploy_ensure_namespace:
	- kubectl create namespace $(NAMESPACE)
