use std::{env, sync::Arc};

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

/// Starts the tonic gRPC server. Returns whether it's secure (TLS configured successfully).
///
/// tonic reads its certificate once, when the server starts, so to pick up a renewed certificate (see
/// [`tls_reload`]) the server is shut down gracefully and started again with the new one. If the new
/// certificate is unusable, the last one that worked keeps being served until the files change again.
pub fn start_tonic_server(
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    port: u16,
) -> Result<bool, Box<dyn std::error::Error>> {
    let inbox = crate::logic::inbox_dispatcher::InboxDispatcher::start(pool.clone());
    let rellm = Arc::new(RellmService { pool, bucket, inbox });

    let mut material = tls_reload::current();
    let secure_mode = match material.as_ref() {
        Some(m) => match Server::builder().tls_config(tls_config(m)) {
            Ok(_) => {
                info!("TLS successfully configured.");
                true
            }
            Err(details) => {
                info!("Error configuring TLS. Connections are not secure.");
                report_error(details);
                false
            }
        },
        None => false,
    };

    tokio::spawn(async move {
        let bind_ip: std::net::IpAddr = crate::bind_address()
            .parse()
            .expect("RELLM_BIND_ADDRESS must be an IP address (e.g. 0.0.0.0 or 127.0.0.2)");
        let tonic_addr = SocketAddr::new(bind_ip, port);
        let mut last_good: Option<TlsMaterial> = None;
        // Material that failed; the watcher won't offer it again until the files change.
        let mut bad: Option<TlsMaterial> = None;
        loop {
            let tonic_server = match material.as_ref() {
                Some(m) => match Server::builder().tls_config(tls_config(m)) {
                    Ok(server) => server,
                    Err(details) => {
                        info!("Error configuring TLS. Connections are not secure.");
                        report_error(details);
                        match last_good.take() {
                            Some(good) if Some(&good) != material.as_ref() => {
                                warn!("Reverting to the previous TLS certificate.");
                                bad = material.replace(good);
                                continue;
                            }
                            _ => Server::builder(),
                        }
                    }
                },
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

            // Shut the server down (gracefully) when the certificate files change.
            let changed: Arc<std::sync::Mutex<Option<TlsMaterial>>> = Default::default();
            let shutdown = {
                let changed = changed.clone();
                let serving = material.clone();
                let ignore = bad.clone();
                async move {
                    match serving {
                        Some(serving) => {
                            let new_material = tls_reload::wait_for_change(&serving, ignore).await;
                            *changed.lock().unwrap() = Some(new_material);
                        }
                        None => std::future::pending().await,
                    }
                }
            };

            info!("Starting Tonic server on {}", tonic_addr);
            match tonic_router.serve_with_shutdown(tonic_addr, shutdown).await {
                Ok(_) => {
                    let new_material = changed.lock().unwrap().take();
                    match new_material {
                        // Shut down because the certificate changed: start again with it.
                        Some(new_material) => {
                            last_good = material.replace(new_material);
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
