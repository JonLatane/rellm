# Rellm Ingress

A single shared [Traefik](https://traefik.io) ingress that lets many Rellm instances (each in its own namespace, each with its own domain, Postgres, object storage and Cert-Manager certs) share **one** external IP/LoadBalancer instead of one each. On most cloud providers a LoadBalancer/external IP is the most expensive part of running a small Rellm instance, so this is the difference between paying for `N` of them and paying for 1, no matter how many domains you host.

This whole setup is domain-agnostic and cluster-agnostic: nothing you type here ends up in a file this repo tracks in git (same principle as [the Cert-Manager setup](../generated_certs/README.md), which never commits your actual domain either).

The commands below use `rellm deploy`, from the Homebrew and Linux packages. From a clone, use `make -C deploys <target> NAMESPACE=... DOMAIN=...` instead.

## How it works

Your `rellm` backend already terminates its own TLS (see `create_internal_backend`/`update_internal_backend` in `../Makefile`, and `k8s/server_internal.yaml`) using the Cert-Manager certs set up per [`../generated_certs/README.md`](../generated_certs/README.md). This ingress does **not** re-terminate that TLS. Instead it reads the plaintext SNI hostname out of the TLS handshake's first message (the same mechanism that lets any single IP host multiple HTTPS sites) to decide which namespace's `rellm` Service to forward the still-encrypted bytes to, then gets out of the way. Your certs, your `rellm-generated-tls` secrets, and Cert-Manager's renewal all keep working completely untouched, in their existing per-namespace locations.

Plain HTTP (port 80) is routed the normal way, by `Host` header.

Port 8000 is **not** exposed. Every Rellm server serves the website and API there unencrypted, always, as a way in when something is wrong with TLS, so it has no business on the web. To use it, tunnel to it from your own computer:

```bash
rellm deploy port_forward_backend -n mynamespace   # then open http://localhost:8000
```

An ingress set up by an older version of Rellm did expose it; [update it](#updating-the-shared-controller) to close it.

This controller also carries a plain TCP passthrough entrypoint on port 25 for the shared Stalwart mail server (see [`../email/README.md`](../email/README.md)) - unlike the ports above, there's nothing to route *between* there (Stalwart is cluster-wide, not per-namespace), so its `IngressRouteTCP` just catches everything with ``HostSNI(`*`)`` and forwards it straight through.

Because of this, a domain's routing config is a handful of small `IngressRoute`/`IngressRouteTCP` objects that live in *that domain's own namespace* (see `k8s/rellm-routes.template.yaml`), right next to its `rellm` Service - not in some central config. Traefik discovers them across every namespace automatically.

## One-time setup: install the shared controller

```bash
rellm deploy create_ingress
```

This installs Traefik's CRDs (pinned to `TRAEFIK_VERSION` at the top of the `Makefile`) and the Traefik `Deployment`/`Service` itself, in the `traefik-ingress` namespace. It's completely generic - run it once per cluster, regardless of how many domains you plan to host.

Get its external IP with:

```bash
rellm deploy get_ingress_external_ip
```

### Updating the shared controller

CI doesn't touch the shared ingress, so after upgrading Rellm (`brew upgrade rellm`, or a new Linux package), bring it up to date with:

```bash
rellm deploy update_ingress
```

This covers every domain at once: it applies the current Traefik manifest and deletes, in each namespace, only the routes Rellm no longer uses. If a site's server is still too old for that, it says which one and how to update it, and changes nothing. It is safe to run again.

### Sites that answer `404 page not found`

A plain-text `404 page not found` comes from Traefik, not from Rellm: it has no route for that domain, or none of that site's `rellm` pods is ready (`kubectl get pods -n my_namespace`). Two readiness probes keep restarts from causing it: a new Traefik pod gets traffic only once it has read the routes (its probe, `/ready`, is itself a route), and a new `rellm` pod only once it is listening. A CDN may keep such a 404 for a few minutes after the site is back; purge its cache to end it sooner.

### Removing it

To tear the shared controller back down (leaving any per-domain routes in place, harmlessly inert, and without touching the Traefik CRDs - deleting those would delete every domain's routes across the whole cluster, not just the controller):

```bash
rellm deploy remove_ingress --confirm traefik-ingress
```

## Onboarding a domain

Once a namespace already has its own `rellm` backend, Postgres, object storage and Cert-Manager certs set up (i.e. you've already done the [Basic Deployment](../README.md#basic-deployment) for it) and it's currently using `server_external.yaml` (its own LoadBalancer), you can move it behind the shared ingress:

```bash
rellm deploy add_ingress_domain -n mynamespace --domain my.domain.example.com
```

**Before touching DNS**, validate the route directly against the shared ingress's IP (from `rellm deploy get_ingress_external_ip`), for the website and gRPC:

```bash
curl --resolve my.domain.example.com:443:<ingress-ip> https://my.domain.example.com/
curl --resolve my.domain.example.com:80:<ingress-ip>  http://my.domain.example.com/
grpcurl -authority my.domain.example.com <ingress-ip>:443 list
```

Once that all looks right, point `my.domain.example.com`'s DNS A record at the shared ingress's IP. Only *after* traffic has actually moved over (watch it drain from the old LoadBalancer, or just wait out the old DNS TTL), switch that namespace off its own LoadBalancer to reclaim its cost:

```bash
rellm deploy update_internal_backend -n mynamespace
```

Doing this out of order - switching off the old LoadBalancer before DNS has actually moved - will take the site down until DNS propagates, so don't skip the validation step above.

### Fronting a domain with a CDN/proxy (e.g. Cloudflare)

If something sits in front of Traefik and connects to it under a *different* hostname than `DOMAIN` - e.g. Cloudflare proxying `jonline.io` to an origin that's actually `jonline.io.getj.online` - you need to tell Traefik about that extra hostname too, or it won't recognize the connection (SNI passthrough on 443 and Host-routing on 80 both key off whatever hostname is presented *to Traefik*, not the one your Cert-Manager certs were issued for). Pass it via `EXTRA_DOMAINS` (space-separated if there's more than one):

```bash
rellm deploy add_ingress_domain -n mynamespace --domain my.domain.example.com EXTRA_DOMAINS=my.cdn-fronted-domain.com
```

This is unrelated to TLS certs - your origin keeps presenting its one Cert-Manager cert for `DOMAIN` regardless of which hostname was used to reach it, so a CDN validating that cert against its own hostname (e.g. Cloudflare's "Full (Strict)" mode) will see a mismatch and fail; using the CDN's "Full" (encrypt, don't validate) mode, or otherwise letting the CDN accept a non-matching origin cert, is the expected way to run this setup.

gRPC shares port 443 with the website, and that changes nothing for a CDN: apps ask the public name for `/backend_host` and then call that un-proxied ("DNS only") backend host directly, on 443. So `EXTRA_DOMAINS` and the DNS records stay as they are, and the CDN's own gRPC setting can stay off.


To see every namespace/domain currently wired up to the shared ingress (queried live from the cluster, not from local files):

```bash
rellm deploy list_ingress_domains
```

To remove a domain from the shared ingress (e.g. to move it back to its own LoadBalancer):

```bash
rellm deploy remove_ingress_domain -n mynamespace --domain my.domain.example.com
```
