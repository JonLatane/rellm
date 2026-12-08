use std::{env, sync::Arc, time::Duration};

use crate::rellm_service::RellmService;
use crate::{db_connection::PgPool, env_var};

use crate::report_error;

use crate::protos::rellm_server::RellmServer;

use ::log::{info, warn};
use std::net::SocketAddr;
use super::tls_reload::{self, TlsMaterial};
use tonic::transport::{Certificate, Identity, Server, ServerTlsConfig};
use tonic_web::GrpcWebLayer;
use tower_http::cors::CorsLayer;

/// Copies each request's host (`:authority` for HTTP/2, `Host` for HTTP/1.1 gRPC-Web) into the request's
/// extensions as a [`RequestHost`], which Tonic hands on to the RPC (`request.extensions()`) -- how
/// `GetPosts`/`GetEvents`/`GetServerConfiguration`/... know whether they were addressed to a Rellm Subdomain
/// (see `logic::subdomains`).
#[derive(Clone, Copy, Default)]
pub struct RequestHostLayer;

impl<S> tower::Layer<S> for RequestHostLayer {
    type Service = RequestHostService<S>;
    fn layer(&self, inner: S) -> Self::Service {
        RequestHostService { inner }
    }
}

#[derive(Clone)]
pub struct RequestHostService<S> {
    inner: S,
}

impl<S, B> tower::Service<http::Request<B>> for RequestHostService<S>
where
    S: tower::Service<http::Request<B>>,
{
    type Response = S::Response;
    type Error = S::Error;
    type Future = S::Future;

    fn poll_ready(
        &mut self,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Result<(), Self::Error>> {
        self.inner.poll_ready(cx)
    }

    fn call(&mut self, mut request: http::Request<B>) -> Self::Future {
        let host = request
            .uri()
            .authority()
            .map(|a| a.as_str().to_string())
            .or_else(|| {
                request
                    .headers()
                    .get(http::header::HOST)
                    .and_then(|h| h.to_str().ok())
                    .map(str::to_string)
            });
        if let Some(host) = host {
            request.extensions_mut().insert(crate::logic::subdomains::RequestHost(host));
        }

        self.inner.call(request)
    }
}

const FILE_DESCRIPTOR_SET: &[u8] = tonic::include_file_descriptor_set!("greeter_descriptor");

/// How long a certificate-triggered shutdown waits for in-flight RPCs before giving up on them. A graceful shutdown
/// stops accepting new connections right away but waits for existing ones, and long-lived streams
/// (`StreamInbox`/`StreamReplies`) can run for many minutes -- during which nobody new could connect (log in...).
/// After the deadline the old listener is closed and a new one (with the new certificate) takes the port; a stream
/// that's still running keeps going to its natural end on its already-encrypted connection.
const RELOAD_DRAIN: Duration = Duration::from_secs(15);

/// Starts the tonic gRPC server. Returns whether it's secure (TLS configured successfully).
///
/// tonic reads its certificate once, when the server starts, so to pick up a renewed certificate (see
/// [`tls_reload`]) the server is shut down gracefully and started again with the new one. If the new
/// certificate is unusable, the last one that worked keeps being served until the files change again. A server
/// that starts with no TLS material at all (a new site whose certificate is still being issued) serves insecurely
/// until one appears, then restarts with it. But a server that is configured for TLS ([`tls_reload::configured`])
/// or has ever served it **never goes back to unencrypted**: with no usable certificate it doesn't serve gRPC at
/// all until one appears.
pub fn start_tonic_server(
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    port: u16,
) -> Result<bool, Box<dyn std::error::Error>> {
    let inbox = crate::logic::inbox_dispatcher::InboxDispatcher::start(pool.clone());
    let rellm = Arc::new(RellmService { pool, bucket, inbox });

    // The certificate to start with: the mounted files, else (when those are unusable) the env vars'.
    let mut material: Option<TlsMaterial> = None;
    let mut bad: Option<TlsMaterial> = None;
    for candidate in [tls_reload::current(), tls_reload::env_material()].into_iter().flatten() {
        if material.is_some() || Some(&candidate) == bad.as_ref() {
            continue;
        }
        match Server::builder().tls_config(tls_config(&candidate)) {
            Ok(_) => {
                info!("TLS successfully configured.");
                material = Some(candidate);
            }
            Err(details) => {
                warn!("Error configuring TLS with this certificate.");
                report_error(details);
                bad = Some(candidate);
            }
        }
    }
    let secure_mode = material.is_some();
    // Once true, never serve unencrypted again (see above).
    let mut strict = secure_mode || tls_reload::configured();

    tokio::spawn(async move {
        let bind_ip: std::net::IpAddr = crate::bind_address()
            .parse()
            .expect("RELLM_BIND_ADDRESS must be an IP address (e.g. 0.0.0.0 or 127.0.0.2)");
        let tonic_addr = SocketAddr::new(bind_ip, port);
        let mut last_good: Option<TlsMaterial> = None;
        loop {
            strict |= material.is_some() || tls_reload::configured();
            let tonic_server = match material.as_ref() {
                Some(m) => match Server::builder().tls_config(tls_config(m)) {
                    Ok(server) => server,
                    Err(details) => {
                        warn!("Error configuring TLS with this certificate.");
                        report_error(details);
                        match last_good.take() {
                            Some(good) if Some(&good) != material.as_ref() => {
                                warn!("Reverting to the previous TLS certificate.");
                                bad = material.replace(good);
                                continue;
                            }
                            // Nothing to fall back to, and unencrypted is not an option: wait for usable material.
                            _ => {
                                bad = material.take();
                                continue;
                            }
                        }
                    }
                },
                None if strict => {
                    ::log::error!("TLS is configured but there is no usable certificate. Not serving gRPC (it never falls back to unencrypted) until one appears.");
                    material = Some(tls_reload::wait_for_change(None, bad.clone()).await);
                    continue;
                }
                None => {
                    warn!("No TLS keys available. Connections are not secure.");
                    Server::builder()
                }
            };

            let reflection_service = tonic_reflection::server::Builder::configure()
                .register_encoded_file_descriptor_set(FILE_DESCRIPTOR_SET)
                .build_v1()
                .unwrap();
            let tonic_router = tonic_server
                .accept_http1(true)
                .layer(RequestHostLayer)
                .layer(CorsLayer::permissive())
                .layer(GrpcWebLayer::new())
                // .layer(CorsLayer::permissive())
                .add_service(RellmServer::from_arc(rellm.clone()))
                .add_service(reflection_service);

            // Shut the server down (gracefully) when the certificate files change (or, with no certificate yet,
            // appear). The new material is recorded before the shutdown signal resolves.
            let changed: Arc<std::sync::Mutex<Option<TlsMaterial>>> = Default::default();
            let became_strict = Arc::new(std::sync::atomic::AtomicBool::new(false));
            let fired = Arc::new(tokio::sync::Notify::new());
            let shutdown = {
                let changed = changed.clone();
                let became_strict = became_strict.clone();
                let fired = fired.clone();
                let serving = material.clone();
                let ignore = bad.clone();
                let unencrypted = !strict && material.is_none();
                async move {
                    if unencrypted {
                        // Serving unencrypted (nothing was configured at startup): stop doing so as soon as ANY TLS
                        // material appears, even material that turns out to be unusable.
                        tokio::select! {
                            new_material = tls_reload::wait_for_change(None, ignore) => {
                                *changed.lock().unwrap() = Some(new_material);
                            }
                            _ = tls_reload::wait_until_configured() => {
                                became_strict.store(true, std::sync::atomic::Ordering::SeqCst);
                            }
                        }
                    } else {
                        let new_material = tls_reload::wait_for_change(serving.as_ref(), ignore).await;
                        *changed.lock().unwrap() = Some(new_material);
                    }
                    fired.notify_one();
                }
            };

            if material.is_some() {
                tls_reload::mark_active();
            }
            info!("Starting Tonic server on {}", tonic_addr);
            let serve = tonic_router.serve_with_shutdown(tonic_addr, shutdown);
            tokio::pin!(serve);
            let result = tokio::select! {
                result = &mut serve => result,
                // Draining is taking too long (see RELOAD_DRAIN): stop waiting and restart the listener.
                _ = async { fired.notified().await; tokio::time::sleep(RELOAD_DRAIN).await } => {
                    warn!("Tonic server still had open streams {}s after the certificate changed; restarting its listener without waiting for them.", RELOAD_DRAIN.as_secs());
                    Ok(())
                }
            };
            drop(serve);

            match result {
                Ok(_) => {
                    let new_material = changed.lock().unwrap().take();
                    match new_material {
                        // Shut down because the certificate changed: start again with it.
                        Some(new_material) => {
                            last_good = material.replace(new_material);
                            continue;
                        }
                        // TLS material appeared but isn't usable: loop around, which (strictly) refuses to serve.
                        None if became_strict.load(std::sync::atomic::Ordering::SeqCst) => {
                            // Remembered from here on: even if the files vanish again, never go back to unencrypted.
                            strict = true;
                            continue;
                        }
                        None => {
                            ::log::warn!("Tonic server stopped unexpectedly. Sending a panic! to stop the Rellm server...");
                            panic!("Tonic server stopped on {}", tonic_addr)
                        }
                    }
                }
                Err(e) => {
                    ::log::warn!("Unable to start Tonic server on port {}", port);
                    report_error(e);
                    match last_good.take() {
                        Some(good) if Some(&good) != material.as_ref() => {
                            warn!("Reverting to the previous TLS certificate.");
                            bad = material.replace(good);
                            continue;
                        }
                        _ => break,
                    }
                }
            }
        }
    });

    Ok(secure_mode)
}

fn tls_config(material: &TlsMaterial) -> ServerTlsConfig {
    let identity = Identity::from_pem(&material.cert, &material.key);
    match env_var("CA_CERT") {
        Some(ca_cert) => {
            info!("Configuring TLS with custom CA...");
            ServerTlsConfig::new()
                .identity(identity)
                .client_ca_root(Certificate::from_pem(ca_cert))
        }
        None => {
            info!("Configuring TLS with official CAs...");
            ServerTlsConfig::new().identity(identity)
        }
    }
}
