//! The public ports (`servers::front`), each shared by the website and gRPC: what 443, 80 and 8000 serve before, during
//! and after TLS is configured, and how 443 picks up certificates from the mounted Secret files (`servers::tls_reload`)
//! without a restart. Uses the `openssl` CLI to mint throwaway certificates and to look at what the listener actually
//! serves; the specs that need it are skipped where it's missing.

use std::{
    net::TcpListener,
    path::Path,
    process::{Command, Stdio},
    sync::Arc,
    time::{Duration, Instant},
};

use diesel::{r2d2::{ConnectionManager, Pool}, PgConnection};
use s3::{creds::Credentials, Bucket, Region};
use tokio_rustls::rustls::{
    crypto::{aws_lc_rs::kx_group, CryptoProvider, SupportedKxGroup},
    pki_types::{pem::PemObject, CertificateDer, ServerName},
    ClientConfig, NamedGroup, RootCertStore,
};

use crate::{
    protos::rellm_client::RellmClient,
    servers::{start_public_servers, tls_reload::TEST_ENV_LOCK, PortMode},
};

fn have_openssl() -> bool {
    Command::new("openssl").arg("version").stdout(Stdio::null()).status().map(|s| s.success()).unwrap_or(false)
}

/// Writes a fresh self-signed certificate/key for `CN=<cn>` to `<dir>/<name>.crt` and `<dir>/<name>.key`, valid for the
/// addresses the specs use, so that `web_client` can check it like any other.
fn mint(dir: &Path, name: &str, cn: &str) {
    let config = dir.join(format!("{name}.cnf"));
    std::fs::write(
        &config,
        "[req]\ndistinguished_name=dn\nx509_extensions=ext\n[dn]\n\
         [ext]\nbasicConstraints=critical,CA:FALSE\nsubjectAltName=DNS:site.test,IP:127.0.0.1\n",
    )
    .unwrap();
    let status = Command::new("openssl")
        .args(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", &format!("/CN={cn}")])
        .arg("-config")
        .arg(&config)
        .arg("-keyout")
        .arg(dir.join(format!("{name}.key")))
        .arg("-out")
        .arg(dir.join(format!("{name}.crt")))
        .stderr(Stdio::null())
        .status()
        .expect("run openssl");
    assert!(status.success(), "openssl failed to mint {name}");
}

/// The subject (`CN=...`) of the certificate the listener on `port` serves right now, if it answers a handshake.
fn served_subject(port: u16) -> Option<String> {
    let mut s_client = Command::new("openssl")
        .args(["s_client", "-connect", &format!("127.0.0.1:{port}")])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let pem = {
        use std::io::Read;
        let mut out = String::new();
        s_client.stdout.take()?.read_to_string(&mut out).ok()?;
        out
    };
    let _ = s_client.wait();
    let mut x509 = Command::new("openssl")
        .args(["x509", "-noout", "-subject"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    {
        use std::io::Write;
        x509.stdin.take()?.write_all(pem.as_bytes()).ok()?;
    }
    let out = x509.wait_with_output().ok()?;
    let subject = String::from_utf8(out.stdout).ok()?;
    (!subject.trim().is_empty()).then(|| subject.trim().to_string())
}

fn wait_until_serving(port: u16, cn: &str) {
    let deadline = Instant::now() + Duration::from_secs(30);
    loop {
        let subject = served_subject(port);
        if subject.as_deref().is_some_and(|s| s.contains(cn)) {
            return;
        }
        assert!(Instant::now() < deadline, "expected the listener to serve CN={cn}, last saw {subject:?}");
        std::thread::sleep(Duration::from_millis(250));
    }
}

fn unreachable_bucket() -> Arc<Bucket> {
    Arc::new(
        *Bucket::new(
            "unreachable",
            Region::Custom { region: "none".into(), endpoint: "http://unreachable.invalid".into() },
            Credentials::new(Some("a"), Some("b"), None, None, None).unwrap(),
        )
        .unwrap()
        .with_path_style(),
    )
}

fn unreachable_pool() -> Arc<Pool<ConnectionManager<PgConnection>>> {
    Arc::new(
        Pool::builder()
            .min_idle(Some(0))
            .connection_timeout(Duration::from_millis(300))
            .build_unchecked(ConnectionManager::<PgConnection>::new("postgres://unreachable.invalid/none")),
    )
}

/// The suite's database (the website's pages and its redirects query it), in a transaction that is never committed: a
/// server reading its configuration creates the default one, which every other spec would then see.
fn rolled_back_pool() -> Arc<Pool<ConnectionManager<PgConnection>>> {
    crate::tests::factories::test_pool(); // migrates the database if need be
    let url = std::env::var("TEST_DATABASE_URL").expect("TEST_DATABASE_URL");
    Arc::new(
        Pool::builder()
            .max_size(1)
            .connection_customizer(Box::new(diesel::r2d2::TestCustomizer))
            .build(ConnectionManager::<PgConnection>::new(url))
            .expect("connect to the test database"),
    )
}

fn free_port() -> u16 {
    TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port()
}

fn clear_tls_env() {
    // Safety: callers hold TEST_ENV_LOCK.
    unsafe {
        for v in ["TLS_CERT_FILE", "TLS_KEY_FILE", "TLS_CERT", "TLS_KEY", "CA_CERT", "TLS_RELOAD_INTERVAL_SECS", "RELLM_BIND_ADDRESS"] {
            std::env::remove_var(v);
        }
    }
}

/// Starts the servers on `127.0.0.1` with TLS files in `dir` (absent until a spec writes them), checked every second.
/// The caller holds `TEST_ENV_LOCK`, and calls `clear_tls_env` when done.
async fn start(dir: &Path, ports: &[(u16, PortMode)]) -> tokio::task::JoinHandle<()> {
    clear_tls_env();
    // The "HTTPS is serving" flag is process-wide and other tests latch it; each one starts from "not yet".
    crate::servers::tls_reload::reset_active_for_test();
    // Safety: serialized by TEST_ENV_LOCK; nothing else reads these.
    unsafe {
        std::env::set_var("TLS_CERT_FILE", dir.join("tls.crt"));
        std::env::set_var("TLS_KEY_FILE", dir.join("tls.key"));
        std::env::set_var("TLS_RELOAD_INTERVAL_SECS", "1");
        std::env::set_var("RELLM_BIND_ADDRESS", "127.0.0.1");
    }
    crate::init_crypto();
    start_public_servers(
        ports,
        rolled_back_pool(),
        unreachable_bucket(),
        Arc::new(tempfile::tempdir().unwrap()),
    )
    .await
    .expect("start")
}

/// Puts the certificate `name` (see `mint`) where the server looks for it.
fn install(dir: &Path, name: &str) {
    std::fs::copy(dir.join(format!("{name}.crt")), dir.join("tls.crt")).unwrap();
    std::fs::copy(dir.join(format!("{name}.key")), dir.join("tls.key")).unwrap();
}

fn listening(port: u16) -> bool {
    std::net::TcpStream::connect(("127.0.0.1", port)).is_ok()
}

async fn eventually(what: &str, mut check: impl AsyncFnMut() -> bool) {
    let deadline = Instant::now() + Duration::from_secs(30);
    while !check().await {
        assert!(Instant::now() < deadline, "never happened: {what}");
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
}

/// Trusts only the certificates `mint`ed in `dir`, and doesn't follow redirects (so specs can see them).
fn web_client_builder(dir: &Path) -> reqwest::ClientBuilder {
    crate::init_crypto();
    let minted = ["one.crt", "two.crt"].iter().filter_map(|name| std::fs::read(dir.join(name)).ok());
    reqwest::Client::builder()
        .tls_certs_only(minted.map(|pem| reqwest::Certificate::from_pem(&pem).unwrap()))
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(10))
}

fn web_client(dir: &Path) -> reqwest::Client {
    web_client_builder(dir).build().unwrap()
}

/// `GetServiceVersion` (needs no database) over gRPC-Web; an empty message is a five-byte frame of zeros.
async fn grpc_web(dir: &Path, base: &str) -> reqwest::Response {
    web_client(dir)
        .post(format!("{base}/rellm.Rellm/GetServiceVersion"))
        .header("content-type", "application/grpc-web+proto")
        .header("x-grpc-web", "1")
        .body(vec![0u8; 5])
        .send()
        .await
        .expect("an answer")
}

async fn assert_serves_grpc_web(dir: &Path, base: &str) {
    let response = grpc_web(dir, base).await;
    assert_eq!(response.status(), 200);
    assert_eq!(response.headers()["content-type"], "application/grpc-web+proto");
    let body = response.bytes().await.unwrap();
    assert!(String::from_utf8_lossy(&body).contains("grpc-status:0"), "{body:?}");
}

/// Native gRPC (HTTP/2 without TLS: `grpcurl -plaintext`).
async fn assert_serves_native_grpc(port: u16) {
    let mut client = RellmClient::connect(format!("http://127.0.0.1:{port}")).await.expect("connect");
    let version = client.get_service_version(tonic::Request::new(())).await.expect("native gRPC").into_inner();
    assert!(!version.version.is_empty());
}

async fn assert_serves_website(dir: &Path, base: &str) {
    // Addressed by name, as visitors do: `Host` over HTTP/1.1, `:authority` over HTTP/2.
    let mut url = reqwest::Url::parse(base).unwrap().join("/backend_host").unwrap();
    let address = std::net::SocketAddr::from(([127, 0, 0, 1], url.port().unwrap()));
    url.set_host(Some("site.test")).unwrap();
    let client = web_client_builder(dir).resolve("site.test", address).build().unwrap();
    let response = client.get(url).send().await.unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(response.text().await.unwrap(), "site.test", "the website sees the host the client asked for");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn secure_port_serves_renewed_certificates_without_restart() {
    if !have_openssl() {
        eprintln!("openssl not installed; skipping");
        return;
    }
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    mint(dir.path(), "one", "cert-one");
    mint(dir.path(), "two", "cert-two");
    let port = free_port();
    // The mounted Secret's files aren't there yet: a new site whose certificate is still being issued.
    let server = start(dir.path(), &[(port, PortMode::Secure)]).await;
    tokio::time::sleep(Duration::from_secs(2)).await;
    assert!(!listening(port), "nothing should be listening before a certificate exists");

    // The Secret is populated, with no restart. Both kinds of traffic share the port.
    install(dir.path(), "one");
    let wait = |cn: &'static str| tokio::task::spawn_blocking(move || wait_until_serving(port, cn));
    wait("cert-one").await.unwrap();
    let base = format!("https://127.0.0.1:{port}");
    assert_serves_grpc_web(dir.path(), &base).await;
    assert_serves_website(dir.path(), &base).await;
    let page = web_client(dir.path()).get(format!("{base}/backend_host")).send().await.unwrap();
    assert_eq!(page.version(), reqwest::Version::HTTP_2, "negotiated with ALPN");

    // Garbage in the files (a half-written Secret), then a key that isn't the certificate's: keep serving the current one.
    std::fs::write(dir.path().join("tls.crt"), "not a certificate").unwrap();
    tokio::time::sleep(Duration::from_secs(5)).await;
    wait("cert-one").await.unwrap();
    std::fs::copy(dir.path().join("two.crt"), dir.path().join("tls.crt")).unwrap();
    tokio::time::sleep(Duration::from_secs(5)).await;
    wait("cert-one").await.unwrap();

    // The renewal lands.
    install(dir.path(), "two");
    wait("cert-two").await.unwrap();
    assert_serves_grpc_web(dir.path(), &base).await;

    server.abort();
    clear_tls_env();
}

/// The key exchange the listener on `port` agrees on with a client that offers `groups`.
async fn negotiated_group(dir: &Path, port: u16, groups: Vec<&'static dyn SupportedKxGroup>) -> NamedGroup {
    let mut roots = RootCertStore::empty();
    roots.add(CertificateDer::from_pem_file(dir.join("one.crt")).unwrap()).unwrap();
    let mut provider = (**CryptoProvider::get_default().expect("`init_crypto` installs one")).clone();
    provider.kx_groups = groups;
    let config = ClientConfig::builder_with_provider(Arc::new(provider))
        .with_safe_default_protocol_versions()
        .unwrap()
        .with_root_certificates(roots)
        .with_no_client_auth();
    let socket = tokio::net::TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    let stream = tokio_rustls::TlsConnector::from(Arc::new(config))
        .connect(ServerName::try_from("site.test").unwrap(), socket)
        .await
        .expect("a TLS handshake");
    stream.get_ref().1.negotiated_key_exchange_group().unwrap().name()
}

/// Traffic recorded today can't be decrypted by a later quantum computer: our listener and our own clients (which all
/// use the installed provider's defaults) pick the hybrid key exchange. A client without it still connects.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn tls_prefers_a_post_quantum_key_exchange() {
    if !have_openssl() {
        eprintln!("openssl not installed; skipping");
        return;
    }
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    mint(dir.path(), "one", "cert-one");
    install(dir.path(), "one");
    let port = free_port();
    let server = start(dir.path(), &[(port, PortMode::Secure)]).await;
    eventually("443 opens", async || listening(port)).await;

    let defaults = CryptoProvider::get_default().unwrap().kx_groups.clone();
    assert_eq!(defaults[0].name(), NamedGroup::X25519MLKEM768, "what our clients offer first");
    assert_eq!(negotiated_group(dir.path(), port, defaults).await, NamedGroup::X25519MLKEM768);
    assert_eq!(negotiated_group(dir.path(), port, vec![kx_group::X25519]).await, NamedGroup::X25519);

    server.abort();
    clear_tls_env();
}

/// A server configured for TLS never serves unencrypted on 443 or 80, however broken its certificate.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn never_falls_back_to_unencrypted_once_tls_is_configured() {
    if !have_openssl() {
        eprintln!("openssl not installed; skipping");
        return;
    }
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    mint(dir.path(), "one", "cert-one");
    std::fs::write(dir.path().join("tls.crt"), "not a certificate").unwrap();
    std::fs::write(dir.path().join("tls.key"), "not a key").unwrap();
    let (secure, plain) = (free_port(), free_port());
    let server = start(dir.path(), &[(secure, PortMode::Secure), (plain, PortMode::RedirectWhenSecure)]).await;
    eventually("port 80 is up", async || listening(plain)).await;
    tokio::time::sleep(Duration::from_secs(2)).await;
    assert!(!listening(secure), "must not listen while the certificate is unusable");
    assert_eq!(grpc_web(dir.path(), &format!("http://127.0.0.1:{plain}")).await.status(), 308, "no unencrypted gRPC either");

    install(dir.path(), "one");
    tokio::task::spawn_blocking(move || wait_until_serving(secure, "cert-one")).await.unwrap();

    server.abort();
    clear_tls_env();
}

/// Without TLS, port 80 serves the website and gRPC. The moment TLS material shows up (even unusable material) it only
/// redirects, for both. Port 8000 carries on serving both throughout.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn port_80_switches_to_redirects_and_8000_stays_once_tls_is_configured() {
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    let (web, emergency) = (free_port(), free_port());
    let server = start(dir.path(), &[(web, PortMode::RedirectWhenSecure), (emergency, PortMode::AlwaysPlain)]).await;
    eventually("both ports are up", async || listening(web) && listening(emergency)).await;
    for port in [web, emergency] {
        let base = format!("http://127.0.0.1:{port}");
        assert_serves_website(dir.path(), &base).await;
        assert_serves_grpc_web(dir.path(), &base).await;
        assert_serves_native_grpc(port).await;
    }

    std::fs::write(dir.path().join("tls.crt"), "not a certificate").unwrap();
    let base = format!("http://127.0.0.1:{web}");
    eventually("port 80 redirects", async || {
        web_client(dir.path()).get(format!("{base}/events")).send().await.unwrap().status().is_redirection()
    })
    .await;
    let call = web_client(dir.path())
        .post(format!("{base}/rellm.Rellm/GetServiceVersion"))
        .header("host", "site.test")
        .header("origin", "http://elsewhere.test")
        .header("content-type", "application/grpc-web+proto")
        .body(vec![0u8; 5])
        .send()
        .await
        .unwrap();
    assert_eq!(call.status(), 308, "keeps the method and body");
    assert_eq!(call.headers()["location"], "https://site.test/rellm.Rellm/GetServiceVersion");
    assert_eq!(call.headers()["access-control-allow-origin"], "*", "or a browser wouldn't follow it");
    // A browser asks first, and wouldn't follow a redirect of the question.
    let preflight = web_client(dir.path())
        .request(reqwest::Method::OPTIONS, format!("{base}/rellm.Rellm/GetServiceVersion"))
        .header("origin", "http://elsewhere.test")
        .header("access-control-request-method", "POST")
        .send()
        .await
        .unwrap();
    assert_eq!(preflight.status(), 200);
    assert_eq!(preflight.headers()["access-control-allow-origin"], "*");
    // `grpcurl` asks the reflection service first: one small message, on a stream it leaves open.
    let unfinished = tokio_stream::StreamExt::chain(
        tokio_stream::once(Ok::<_, std::io::Error>(hyper::body::Frame::data(bytes::Bytes::from_static(&[0; 5])))),
        tokio_stream::pending(),
    );
    let reflection = web_client(dir.path())
        .post(format!("{base}/grpc.reflection.v1.ServerReflection/ServerReflectionInfo"))
        .header("content-type", "application/grpc")
        .body(reqwest::Body::wrap(http_body_util::StreamBody::new(unfinished)))
        .timeout(Duration::from_secs(10))
        .send()
        .await
        .expect("an answer that doesn't wait for the rest of the call");
    assert_eq!(reflection.status(), 308);
    let page = web_client(dir.path()).get(format!("{base}/posts?a=1&b=%20")).header("host", "site.test").send().await.unwrap();
    assert_eq!(page.status(), 303);
    assert_eq!(page.headers()["location"], "https://site.test/posts?a=1&b=%20");
    let native = RellmClient::connect(base.clone()).await.unwrap().get_service_version(tonic::Request::new(())).await;
    assert!(native.is_err(), "native gRPC clients don't follow redirects, and must not be served");

    let base = format!("http://127.0.0.1:{emergency}");
    assert_serves_website(dir.path(), &base).await;
    assert_serves_grpc_web(dir.path(), &base).await;
    assert_serves_native_grpc(emergency).await;

    server.abort();
    clear_tls_env();
}

/// `CA_CERT` limits gRPC to clients with a certificate of that authority; the website on the same port stays open.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_client_ca_guards_grpc_but_not_the_website() {
    client_ca_guards_grpc_only(|dir| std::fs::read_to_string(dir.join("one.crt")).unwrap()).await;
}

/// A `CA_CERT` that can't be read refuses gRPC to everyone, but doesn't take the website down with it.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_unusable_client_ca_closes_grpc_but_not_the_website() {
    client_ca_guards_grpc_only(|_| "not a certificate".to_string()).await;
    client_ca_guards_grpc_only(|_| "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n".to_string()).await;
}

async fn client_ca_guards_grpc_only(ca: impl Fn(&Path) -> String) {
    if !have_openssl() {
        eprintln!("openssl not installed; skipping");
        return;
    }
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    mint(dir.path(), "one", "cert-one");
    install(dir.path(), "one");
    let port = free_port();
    clear_tls_env();
    let ca = ca(dir.path());
    let server = {
        // `start` clears the environment, so the CA is set by hand around the same steps.
        crate::servers::tls_reload::reset_active_for_test();
        // Safety: serialized by TEST_ENV_LOCK.
        unsafe {
            std::env::set_var("TLS_CERT_FILE", dir.path().join("tls.crt"));
            std::env::set_var("TLS_KEY_FILE", dir.path().join("tls.key"));
            std::env::set_var("RELLM_BIND_ADDRESS", "127.0.0.1");
            std::env::set_var("CA_CERT", ca);
        }
        crate::init_crypto();
        start_public_servers(
            &[(port, PortMode::Secure)],
            rolled_back_pool(),
            unreachable_bucket(),
            Arc::new(tempfile::tempdir().unwrap()),
        )
        .await
        .expect("start")
    };
    eventually("the secure port is up", async || listening(port)).await;
    let base = format!("https://127.0.0.1:{port}");
    assert_serves_website(dir.path(), &base).await;
    assert_eq!(grpc_web(dir.path(), &base).await.status(), 403);

    server.abort();
    clear_tls_env();
}

/// Jobs reach a cluster conductor on the port its website is on, or, if it is from before that (its website answers there,
/// but not gRPC), on the old gRPC-only one.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_conductor_from_before_the_shared_port_is_still_reached() {
    use crate::logic::first_answering;
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    let grpc_port = free_port();
    let server = start(dir.path(), &[(grpc_port, PortMode::AlwaysPlain)]).await;
    eventually("the port is up", async || listening(grpc_port)).await;
    let website_only = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let website_port = website_only.local_addr().unwrap().port();
    let website = tokio::spawn(async move {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        while let Ok((mut stream, _)) = website_only.accept().await {
            let _ = stream.read(&mut [0u8; 1024]).await;
            let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\ncontent-length: 0\r\nconnection: close\r\n\r\n").await;
        }
    });

    let endpoint = |port: u16| {
        tonic::transport::Endpoint::from_shared(format!("http://127.0.0.1:{port}")).unwrap().timeout(Duration::from_secs(5))
    };
    let answers = async |ports: &[u16]| first_answering(ports.iter().map(|&p| endpoint(p)).collect()).await.is_ok();
    assert!(answers(&[grpc_port, website_port]).await, "the shared port");
    assert!(answers(&[website_port, grpc_port]).await, "falls back to the old one");
    assert!(answers(&[free_port(), grpc_port]).await, "nothing listening on the first");
    assert!(!answers(&[website_port, free_port()]).await, "neither");

    website.abort();
    server.abort();
    clear_tls_env();
}

/// A server with no TLS configured at all (an intentionally unencrypted deployment) just has no secure port.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn secure_port_stays_closed_when_tls_is_not_configured() {
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    clear_tls_env();
    crate::init_crypto();
    let port = free_port();
    let server = start_public_servers(
        &[(port, PortMode::Secure)],
        unreachable_pool(),
        unreachable_bucket(),
        Arc::new(tempfile::tempdir().unwrap()),
    )
    .await
    .expect("start");
    // With nothing left to serve it finishes, so a secure port that never comes can't hold up shutdown.
    tokio::time::timeout(Duration::from_secs(10), server).await.expect("should finish").unwrap();
    assert!(!listening(port));
}
