//! The public listeners: ports 80, 443 and 8000, each serving *both* the website (Rocket) and the gRPC API (tonic).
//!
//! Rocket 0.5 is a whole server (on an old `hyper`, with no way to hand it a connection or a request, or to send the
//! HTTP/2 trailers native gRPC needs), and a browser mixes page, media and gRPC-Web requests on one HTTP/2 connection,
//! so the ports can't be shared by looking at connections: they are shared by looking at *requests*. This module owns
//! the sockets, TLS and HTTP (1.1 and 2; also HTTP/2 without TLS, for `grpcurl -plaintext`), and hands each request
//! to tonic in-process if it is gRPC's (`servers::tonic::is_grpc`), else forwards it, streaming both ways, to Rocket
//! on a private loopback port.
//!
//! What each port does:
//! * **443** serves both over TLS, from the moment there is a usable certificate. A renewed certificate
//!   (`servers::tls_reload`) is used for new connections at once; nothing restarts and no connection is dropped.
//! * **80** serves both in the clear only on a server with no TLS. Once TLS is configured it only ever redirects to
//!   HTTPS, gRPC calls included (`308`, which keeps their method and body).
//! * **8000** always serves both in the clear: emergency access. `--no-port-8000` turns it off.

use std::{
    io,
    net::{IpAddr, Ipv4Addr, SocketAddr},
    pin::Pin,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    task::{Context, Poll},
    time::Duration,
};

use ::log::{error, info, warn};
use http::{header, HeaderMap, HeaderValue, Request, Response, StatusCode, Uri};
use hyper::body::Incoming;
use hyper_util::{
    client::legacy::{
        connect::{Connected, Connection, HttpConnector},
        Client,
    },
    rt::{TokioExecutor, TokioIo, TokioTimer},
    server::conn::auto,
};
use tokio::{
    io::{AsyncRead, AsyncWrite},
    net::{TcpListener, TcpStream},
    sync::{watch, Notify},
    task::{JoinHandle, JoinSet},
};
use tokio_rustls::{
    rustls::{
        crypto::CryptoProvider,
        pki_types::{pem::PemObject, CertificateDer, PrivateKeyDer},
        server::{danger::ClientCertVerifier, WebPkiClientVerifier},
        RootCertStore, ServerConfig,
    },
    TlsAcceptor,
};
use tonic::body::Body;
use tower::ServiceExt;

use super::{
    rocket::{launch_website, Website},
    tls_reload::{self, TlsMaterial},
    tonic::{grpc_service, is_grpc, request_host, GrpcService},
};
use crate::{critical::critical, db_connection::PgPool, env_var, logic::log_redaction::safe_error, report_error};

/// How long a client has to complete its TLS handshake.
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);
/// How long a new connection may sit without sending a single request. (Browsers open spare connections.)
const FIRST_REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
/// How long an HTTP/1.1 connection may take to send a request's headers, which includes sitting idle between requests.
/// Longer than any proxy or CDN in front keeps idle connections to reuse (Cloudflare: 15 minutes; Traefik: 90 s), so
/// that it is always the proxy that closes one, never this server just as a request is sent down it -- which visitors
/// would see as an occasional 520 or 502.
const HEADER_TIMEOUT: Duration = Duration::from_secs(16 * 60);
/// HTTP/2 connections are pinged this often, and closed if a ping isn't answered (a phone that lost its network).
const PING_INTERVAL: Duration = Duration::from_secs(30);
const PING_TIMEOUT: Duration = Duration::from_secs(20);
/// How long requests in flight get to finish when the server is asked to stop. Streams (`StreamInbox`) never would.
const DRAIN: Duration = Duration::from_secs(5);

/// How a public port treats requests.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PortMode {
    /// TLS (443).
    Secure,
    /// In the clear until TLS is configured, then only redirects to HTTPS (80).
    RedirectWhenSecure,
    /// In the clear, always (8000).
    AlwaysPlain,
}

/// The public ports of a server run with these command line arguments: all of them, but 8000 only without
/// `--no-port-8000`.
pub fn public_ports(args: &[String]) -> Vec<(u16, PortMode)> {
    let mut ports = vec![(443, PortMode::Secure), (80, PortMode::RedirectWhenSecure)];
    if !args.iter().any(|arg| arg == "--no-port-8000") {
        ports.push((8000, PortMode::AlwaysPlain));
    }
    ports
}

/// Starts the website and the gRPC API behind `ports`. The returned task ends once the process has been asked to stop
/// and every port has drained.
pub async fn start_public_servers(
    ports: &[(u16, PortMode)],
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> Result<JoinHandle<()>, Box<dyn std::error::Error + Send + Sync>> {
    let website = launch_website(pool.clone(), bucket.clone(), tempdir).await?;
    let mut connector = HttpConnector::new();
    connector.set_nodelay(true);
    let redirect_only = Arc::new(AtomicBool::new(tls_reload::configured() || tls_reload::is_active()));
    let site = Arc::new(Site {
        grpc: grpc_service(pool, bucket),
        app_port: website.app_port,
        redirect_port: website.redirect_port,
        client: Client::builder(TokioExecutor::new())
            .pool_timer(TokioTimer::new())
            .pool_idle_timeout(Duration::from_secs(30))
            .build(connector.map_response(AnswerFirst::over as fn(_) -> _)),
        redirect_only: redirect_only.clone(),
        grpc_needs_client_cert: env_var("CA_CERT").is_some(),
    });

    let stopping = tls_reload::watch_for_shutdown();
    // Latches: a server that has ever been secure never serves port 80 in the clear again.
    let secure_watcher = tokio::spawn(critical("The TLS watcher", async move {
        tls_reload::wait_until_secure().await;
        if !redirect_only.swap(true, Ordering::SeqCst) {
            info!("TLS is now configured; port 80 switches to redirecting to HTTPS.");
        }
    }));
    let mut listeners = JoinSet::new();
    for &(port, mode) in ports {
        let (site, stopping) = (site.clone(), stopping.clone());
        listeners.spawn(critical("A public port's listener", async move {
            if let Err(e) = serve_port(port, mode, site, stopping).await {
                warn!("Unable to serve port {}", port);
                report_error(e);
            }
        }));
    }
    // Aborting the returned task (tests do) drops the `JoinSet`s, which stops the listeners and their connections.
    Ok(tokio::spawn(async move {
        while listeners.join_next().await.is_some() {}
        secure_watcher.abort();
        drop(site);
        // Rocket stops last, so requests already accepted still had something to answer them.
        let Website { servers, .. } = website;
        for (shutdown, server) in servers {
            shutdown.notify();
            let _ = server.await;
        }
    }))
}

/// Everything needed to answer a request, whichever port it came in on.
struct Site {
    grpc: GrpcService,
    app_port: u16,
    redirect_port: u16,
    client: Client<ToWebsite, Body>,
    redirect_only: Arc<AtomicBool>,
    /// `CA_CERT` is set: gRPC over TLS is only for clients that present a certificate signed by it. The website on the
    /// same port isn't, so the handshake only *asks* for one and `answer` does the refusing.
    grpc_needs_client_cert: bool,
}

/// What a connection knows that its requests don't.
#[derive(Clone, Copy)]
struct ConnectionInfo {
    mode: PortMode,
    has_client_cert: bool,
}

impl Site {
    async fn answer(&self, request: Request<Incoming>, connection: ConnectionInfo) -> Response<Body> {
        let redirecting =
            connection.mode == PortMode::RedirectWhenSecure && self.redirect_only.load(Ordering::SeqCst);
        if is_grpc(&request) {
            // A preflight is answered here even when redirecting: browsers refuse to follow a redirect of one, and
            // with it the call itself would never be sent (and redirected).
            if !redirecting || request.method() == http::Method::OPTIONS {
                if connection.mode == PortMode::Secure
                    && self.grpc_needs_client_cert
                    && !connection.has_client_cert
                    && request.method() != http::Method::OPTIONS
                {
                    return plain(StatusCode::FORBIDDEN, "A client certificate is required.\n");
                }
                return match self.grpc.clone().oneshot(request.map(Body::new)).await {
                    Ok(response) => response,
                    Err(e) => match e {},
                };
            }
        }
        if redirecting {
            // A redirect says nothing about the body, so it isn't passed on: Rocket waits for the start of one before
            // it answers, and a streaming call (`grpcurl list`) sends little and leaves the rest open.
            let (mut parts, _) = request.into_parts();
            parts.headers.remove(header::CONTENT_LENGTH);
            return self.forward(Request::from_parts(parts, Body::empty()), self.redirect_port).await;
        }
        self.forward(request.map(Body::new), self.app_port).await
    }

    /// Passes a request on to Rocket, and its answer back, streaming both bodies.
    async fn forward(&self, request: Request<Body>, port: u16) -> Response<Body> {
        let host = request_host(&request);
        let (mut parts, body) = request.into_parts();
        let path = parts.uri.path_and_query().map(|p| p.as_str()).unwrap_or("/");
        let Ok(uri) = Uri::builder()
            .scheme("http")
            .authority(format!("{}:{port}", Ipv4Addr::LOCALHOST))
            .path_and_query(path)
            .build()
        else {
            return plain(StatusCode::BAD_REQUEST, "Bad request.\n");
        };
        parts.uri = uri;
        parts.version = http::Version::HTTP_11;
        remove_hop_by_hop(&mut parts.headers);
        // Rocket decides a lot by the host (subdomains, `/backend_host`): the one the client asked for, never ours.
        match host.and_then(|h| HeaderValue::from_str(&h).ok()) {
            Some(host) => parts.headers.insert(header::HOST, host),
            None => parts.headers.insert(header::HOST, HeaderValue::from_static("")),
        };
        match self.client.request(Request::from_parts(parts, body)).await {
            Ok(mut response) => {
                remove_hop_by_hop(response.headers_mut());
                *response.version_mut() = http::Version::default();
                response.map(Body::new)
            }
            Err(e) => {
                warn!("The web server didn't answer: {}", safe_error(&e));
                plain(StatusCode::BAD_GATEWAY, "The web server didn't answer.\n")
            }
        }
    }
}

type ToWebsite = tower::util::MapResponse<HttpConnector, fn(TokioIo<TcpStream>) -> AnswerFirst>;

/// A connection to Rocket on which only *reading* fails. Rocket answers some uploads (not signed in, too big) without
/// reading them, and hangs up; `hyper` would give up on the request at the first write that fails, losing the answer
/// that is there to be read. If there is none, reading says so.
struct AnswerFirst {
    stream: TokioIo<TcpStream>,
    hung_up: bool,
}

impl AnswerFirst {
    fn over(stream: TokioIo<TcpStream>) -> Self {
        Self { stream, hung_up: false }
    }

    /// The result of a write, or, once one has failed, `pretended`.
    fn unless_hung_up<T>(&mut self, result: Poll<io::Result<T>>, pretended: T) -> Poll<io::Result<T>> {
        match result {
            Poll::Ready(Err(_)) => {
                self.hung_up = true;
                Poll::Ready(Ok(pretended))
            }
            other => other,
        }
    }
}

impl hyper::rt::Read for AnswerFirst {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: hyper::rt::ReadBufCursor<'_>,
    ) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_read(cx, buf)
    }
}

impl hyper::rt::Write for AnswerFirst {
    fn poll_write(mut self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &[u8]) -> Poll<io::Result<usize>> {
        if self.hung_up {
            return Poll::Ready(Ok(buf.len()));
        }
        let result = Pin::new(&mut self.stream).poll_write(cx, buf);
        self.unless_hung_up(result, buf.len())
    }

    fn poll_write_vectored(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        bufs: &[io::IoSlice<'_>],
    ) -> Poll<io::Result<usize>> {
        let all = bufs.iter().map(|b| b.len()).sum();
        if self.hung_up {
            return Poll::Ready(Ok(all));
        }
        let result = Pin::new(&mut self.stream).poll_write_vectored(cx, bufs);
        self.unless_hung_up(result, all)
    }

    fn is_write_vectored(&self) -> bool {
        self.stream.is_write_vectored()
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        let result = Pin::new(&mut self.stream).poll_flush(cx);
        self.unless_hung_up(result, ())
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        let result = Pin::new(&mut self.stream).poll_shutdown(cx);
        self.unless_hung_up(result, ())
    }
}

impl Connection for AnswerFirst {
    fn connected(&self) -> Connected {
        self.stream.connected()
    }
}

fn plain(status: StatusCode, text: &'static str) -> Response<Body> {
    let mut response = Response::new(Body::new(http_body_util::Full::new(bytes::Bytes::from_static(text.as_bytes()))));
    *response.status_mut() = status;
    response.headers_mut().insert(header::CONTENT_TYPE, HeaderValue::from_static("text/plain; charset=utf-8"));
    response
}

/// Headers about one connection, not the message, which don't survive being passed on to another one (RFC 9110 7.6.1).
fn remove_hop_by_hop(headers: &mut HeaderMap) {
    let named: Vec<String> = headers
        .get_all(header::CONNECTION)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(','))
        .map(|name| name.trim().to_ascii_lowercase())
        .filter(|name| !name.is_empty())
        .collect();
    for name in named {
        headers.remove(name.as_str());
    }
    for name in ["connection", "keep-alive", "proxy-connection", "te", "trailer", "transfer-encoding", "upgrade"] {
        headers.remove(name);
    }
}

/// Accepts connections on `port` until the process is asked to stop, then lets them drain.
async fn serve_port(
    port: u16,
    mode: PortMode,
    site: Arc<Site>,
    mut stopping: watch::Receiver<bool>,
) -> io::Result<()> {
    let ip: IpAddr = crate::bind_address()
        .parse()
        .expect("RELLM_BIND_ADDRESS must be an IP address (e.g. 0.0.0.0 or 127.0.0.2)");
    let tls = match mode {
        // Nothing listens on the secure port until there is a certificate to serve.
        PortMode::Secure => tokio::select! {
            tls = ReloadingTls::start() => match tls {
                Some(tls) => Some(tls),
                None => return Ok(()),
            },
            _ = asked_to_stop(&mut stopping) => return Ok(()),
        },
        _ => None,
    };
    let listener = TcpListener::bind(SocketAddr::new(ip, port)).await?;
    if tls.is_some() {
        // HTTPS is up: port 80 (if it started without TLS) switches to redirect-only.
        tls_reload::mark_active();
    }
    info!("Serving the website and gRPC on port {} ({:?})", port, mode);

    let mut connections = JoinSet::new();
    loop {
        let stream = tokio::select! {
            accepted = listener.accept() => match accepted {
                Ok((stream, _)) => stream,
                Err(e) => {
                    // Almost always "too many open files", which only waiting helps.
                    warn!("Error accepting a connection on port {}: {}", port, e.kind());
                    tokio::time::sleep(Duration::from_millis(100)).await;
                    continue;
                }
            },
            // Finished connections are forgotten as they end.
            Some(_) = connections.join_next() => continue,
            _ = asked_to_stop(&mut stopping) => break,
        };
        let _ = stream.set_nodelay(true);
        let acceptor = tls.as_ref().map(|tls| tls.acceptor());
        connections.spawn(serve_stream(stream, acceptor, mode, site.clone(), stopping.clone()));
    }
    drop(listener);
    let _ = tokio::time::timeout(DRAIN, async { while connections.join_next().await.is_some() {} }).await;
    Ok(())
}

/// Resolves once the process has been asked to stop.
async fn asked_to_stop(stopping: &mut watch::Receiver<bool>) {
    let _ = stopping.wait_for(|stopped| *stopped).await;
}

async fn serve_stream(
    stream: TcpStream,
    acceptor: Option<TlsAcceptor>,
    mode: PortMode,
    site: Arc<Site>,
    stopping: watch::Receiver<bool>,
) {
    match acceptor {
        None => serve_connection(stream, ConnectionInfo { mode, has_client_cert: false }, site, stopping).await,
        Some(acceptor) => {
            // A failed handshake (a port scan, a client that doesn't trust the certificate) is the client's business.
            let Ok(Ok(stream)) = tokio::time::timeout(HANDSHAKE_TIMEOUT, acceptor.accept(stream)).await else { return };
            let has_client_cert = stream.get_ref().1.peer_certificates().is_some();
            serve_connection(stream, ConnectionInfo { mode, has_client_cert }, site, stopping).await
        }
    }
}

async fn serve_connection<S: AsyncRead + AsyncWrite + Send + Unpin + 'static>(
    stream: S,
    info: ConnectionInfo,
    site: Arc<Site>,
    mut stopping: watch::Receiver<bool>,
) {
    let mut builder = auto::Builder::new(TokioExecutor::new());
    builder.http1().timer(TokioTimer::new()).header_read_timeout(HEADER_TIMEOUT);
    builder
        .http2()
        .timer(TokioTimer::new())
        .keep_alive_interval(PING_INTERVAL)
        .keep_alive_timeout(PING_TIMEOUT);

    let first_request = Arc::new(Notify::new());
    let service = hyper::service::service_fn({
        let first_request = first_request.clone();
        move |request| {
            first_request.notify_one();
            let site = site.clone();
            async move { Ok::<_, std::convert::Infallible>(site.answer(request, info).await) }
        }
    });
    let connection = builder.serve_connection(TokioIo::new(stream), service);
    tokio::pin!(connection);

    let mut waiting_for_first = true;
    let mut draining = false;
    let too_quiet = tokio::time::sleep(FIRST_REQUEST_TIMEOUT);
    tokio::pin!(too_quiet);
    loop {
        tokio::select! {
            // Whatever ended it (usually the client hanging up) concerns only this connection.
            _ = connection.as_mut() => return,
            _ = first_request.notified(), if waiting_for_first => waiting_for_first = false,
            _ = &mut too_quiet, if waiting_for_first => return,
            _ = asked_to_stop(&mut stopping), if !draining => {
                draining = true;
                connection.as_mut().graceful_shutdown();
            }
        }
    }
}

/// The TLS configuration new connections get, replaced whenever the certificate files change.
///
/// A server that is configured for TLS never goes back to unencrypted: a certificate that can't be used leaves the
/// last good one in place, and until there has been a good one, nothing listens on the secure port.
struct ReloadingTls {
    current: watch::Receiver<Arc<ServerConfig>>,
    reloader: JoinHandle<()>,
}

impl ReloadingTls {
    /// Resolves once there is a usable certificate: from the mounted files, else (when those are unusable) from the
    /// environment, else whenever the files hold one. `None` if there is none and never could be (no TLS configured).
    async fn start() -> Option<Self> {
        let mut bad = None;
        let mut candidates = [tls_reload::current(), tls_reload::env_material()].into_iter().flatten();
        let (mut material, config) = loop {
            let candidate = match candidates.next() {
                Some(candidate) => candidate,
                None if tls_reload::watches_files() => {
                    if tls_reload::configured() {
                        error!("TLS is configured but there is no usable certificate. Not serving port 443 (nor unencrypted gRPC on port 80) until one appears.");
                    } else {
                        info!("No TLS certificate yet; the secure server starts when one appears.");
                    }
                    tls_reload::wait_for_change(None, bad.clone()).await
                }
                None => return None,
            };
            if bad.as_ref() == Some(&candidate) {
                continue;
            }
            match server_config(&candidate) {
                Ok(config) => break (candidate, config),
                Err(e) => {
                    warn!("This TLS certificate can't be used: {}", safe_error(&e));
                    bad = Some(candidate);
                }
            }
        };
        info!("TLS successfully configured.");
        let (sender, current) = watch::channel(Arc::new(config));
        let reloader = tokio::spawn(async move {
            loop {
                let candidate = tls_reload::wait_for_change(Some(&material), bad.clone()).await;
                match server_config(&candidate) {
                    Ok(config) => {
                        info!("Serving the new TLS certificate.");
                        sender.send_replace(Arc::new(config));
                        material = candidate;
                        bad = None;
                    }
                    Err(e) => {
                        warn!("The new TLS certificate can't be used, so the current one stays: {}", safe_error(&e));
                        bad = Some(candidate);
                    }
                }
            }
        });
        Some(ReloadingTls { current, reloader })
    }

    fn acceptor(&self) -> TlsAcceptor {
        TlsAcceptor::from(self.current.borrow().clone())
    }
}

impl Drop for ReloadingTls {
    fn drop(&mut self) {
        self.reloader.abort();
    }
}

/// The one `init_crypto` installed.
fn crypto_provider() -> Result<Arc<CryptoProvider>, &'static str> {
    CryptoProvider::get_default().cloned().ok_or("no crypto provider is installed")
}

fn server_config(material: &TlsMaterial) -> Result<ServerConfig, Box<dyn std::error::Error + Send + Sync>> {
    let chain = CertificateDer::pem_slice_iter(material.cert.as_bytes()).collect::<Result<Vec<_>, _>>()?;
    let key = PrivateKeyDer::from_pem_slice(material.key.as_bytes())?;
    let builder = ServerConfig::builder_with_provider(crypto_provider()?).with_safe_default_protocol_versions()?;
    let builder = match env_var("CA_CERT").map(|ca_cert| client_verifier(&ca_cert)) {
        Some(Ok(verifier)) => builder.with_client_cert_verifier(verifier),
        // The website doesn't need the CA, so it stays up. With no verifier no client can present a certificate, so
        // `Site::answer` refuses every gRPC call: a CA that can't be read never opens gRPC to everyone.
        Some(Err(e)) => {
            error!("CA_CERT can't be used, so gRPC is refused on port 443: {}", safe_error(&e));
            builder.with_no_client_auth()
        }
        None => builder.with_no_client_auth(),
    };
    let mut config = builder.with_single_cert(chain, key)?;
    config.alpn_protocols = vec![b"h2".to_vec(), b"http/1.1".to_vec()];
    Ok(config)
}

/// Checks client certificates against `ca_cert` (PEM). They are asked for, not required: the website shares the port.
/// See `Site::grpc_needs_client_cert`.
fn client_verifier(ca_cert: &str) -> Result<Arc<dyn ClientCertVerifier>, Box<dyn std::error::Error + Send + Sync>> {
    let mut roots = RootCertStore::empty();
    for certificate in CertificateDer::pem_slice_iter(ca_cert.as_bytes()) {
        roots.add(certificate?)?;
    }
    Ok(WebPkiClientVerifier::builder_with_provider(Arc::new(roots), crypto_provider()?).allow_unauthenticated().build()?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn port_8000_is_served_unless_turned_off() {
        let ports = |args: &[&str]| {
            let args: Vec<String> = args.iter().map(|a| a.to_string()).collect();
            public_ports(&args).into_iter().map(|(port, _)| port).collect::<Vec<_>>()
        };
        assert_eq!(ports(&["rellm"]), [443, 80, 8000]);
        assert_eq!(ports(&["rellm", "--no-internal-server"]), [443, 80, 8000]);
        assert_eq!(ports(&["rellm", "--no-internal-server", "--no-port-8000"]), [443, 80]);
        assert!(public_ports(&[]).contains(&(8000, PortMode::AlwaysPlain)), "never redirects, never TLS");
    }

    #[test]
    fn connection_headers_are_not_passed_on() {
        let mut headers = HeaderMap::new();
        headers.append("connection", HeaderValue::from_static("keep-alive, X-Private"));
        headers.append("x-private", HeaderValue::from_static("1"));
        headers.append("transfer-encoding", HeaderValue::from_static("chunked"));
        headers.append("range", HeaderValue::from_static("bytes=0-1"));
        remove_hop_by_hop(&mut headers);
        assert_eq!(headers.keys().map(|k| k.as_str()).collect::<Vec<_>>(), ["range"]);
    }
}

#[cfg(test)]
mod answer_first_tests {
    use super::*;
    use hyper::rt::{Read, ReadBuf, Write};
    use tokio::io::AsyncWriteExt;

    /// The website answered and hung up in the middle of an upload: the answer still gets read.
    #[tokio::test]
    async fn an_answer_is_read_even_after_writing_has_failed() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let stream = TcpStream::connect(listener.local_addr().unwrap()).await.unwrap();
        let (mut website, _) = listener.accept().await.unwrap();
        let mut connection = AnswerFirst::over(TokioIo::new(stream));

        website.write_all(b"HTTP/1.1 401").await.unwrap();
        drop(website);
        let part = [0u8; 65536];
        for _ in 0..200 {
            let written = std::future::poll_fn(|cx| Pin::new(&mut connection).poll_write(cx, &part)).await;
            assert!(written.is_ok());
            tokio::time::sleep(Duration::from_millis(1)).await;
            if connection.hung_up {
                break;
            }
        }
        assert!(connection.hung_up, "writing should have failed by now");
        std::future::poll_fn(|cx| Pin::new(&mut connection).poll_flush(cx)).await.unwrap();

        let mut bytes = [0u8; 64];
        let mut buf = ReadBuf::new(&mut bytes);
        std::future::poll_fn(|cx| Pin::new(&mut connection).poll_read(cx, buf.unfilled())).await.unwrap();
        assert_eq!(buf.filled(), b"HTTP/1.1 401");
    }
}
