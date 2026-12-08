//! The secure Rocket listener picks up a renewed certificate from the mounted Secret files without a process
//! restart (`servers::tls_reload`), starts serving once a first certificate appears, and ignores certificate
//! files that are unusable. Uses the `openssl` CLI to
//! mint throwaway certificates and to look at what the listener actually serves; skipped where it's missing.

use std::{
    net::TcpListener,
    path::Path,
    process::{Command, Stdio},
    sync::Arc,
    time::{Duration, Instant},
};

use diesel::{r2d2::{ConnectionManager, Pool}, PgConnection};
use s3::{creds::Credentials, Bucket, Region};

use crate::servers::{
    start_rocket_http_port, start_rocket_secure_on, start_tonic_server, tls_reload::TEST_ENV_LOCK,
};

fn have_openssl() -> bool {
    Command::new("openssl").arg("version").stdout(Stdio::null()).status().map(|s| s.success()).unwrap_or(false)
}

/// Writes a fresh self-signed certificate/key for `CN=<cn>` to `<dir>/<name>.crt` and `<dir>/<name>.key`.
fn mint(dir: &Path, name: &str, cn: &str) {
    let status = Command::new("openssl")
        .args(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", &format!("/CN={cn}")])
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

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn secure_listener_serves_renewed_certificate_without_restart() {
    if !have_openssl() {
        eprintln!("openssl not installed; skipping");
        return;
    }
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    mint(dir.path(), "one", "cert-one");
    mint(dir.path(), "two", "cert-two");
    // The mounted Secret's files, as the kubelet presents them -- not there yet: a new site whose certificate
    // is still being issued.
    let (live_crt, live_key) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
    // Safety: serialized by TEST_ENV_LOCK; nothing else reads these.
    unsafe {
        std::env::set_var("TLS_CERT_FILE", &live_crt);
        std::env::set_var("TLS_KEY_FILE", &live_key);
        std::env::set_var("TLS_RELOAD_INTERVAL_SECS", "1");
        // Don't let an inherited TLS identity make the server serve before the mounted files appear.
        for v in ["TLS_CERT", "TLS_KEY", "CA_CERT"] {
            std::env::remove_var(v);
        }
    }

    let port = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let pool = Pool::builder()
        .min_idle(Some(0))
        .build_unchecked(ConnectionManager::<PgConnection>::new("postgres://unreachable.invalid/none"));
    let bucket = Bucket::new(
        "unreachable",
        Region::Custom { region: "none".into(), endpoint: "http://unreachable.invalid".into() },
        Credentials::new(Some("a"), Some("b"), None, None, None).unwrap(),
    )
    .unwrap()
    .with_path_style();
    let server = start_rocket_secure_on(
        port,
        Arc::new(pool),
        Arc::new(*bucket),
        Arc::new(tempfile::tempdir().unwrap()),
    );

    let result = tokio::task::spawn_blocking(move || {
        // No certificate yet: nothing serves TLS...
        std::thread::sleep(Duration::from_secs(4));
        assert!(served_subject(port).is_none(), "nothing should be listening before a certificate exists");
        // ...until the Secret is populated, with no restart.
        std::fs::copy(dir.path().join("one.crt"), &live_crt).unwrap();
        std::fs::copy(dir.path().join("one.key"), &live_key).unwrap();
        wait_until_serving(port, "cert-one");

        // Garbage in the files (a half-written Secret): keep serving the current certificate.
        std::fs::write(&live_crt, "not a certificate").unwrap();
        std::thread::sleep(Duration::from_secs(6));
        assert!(served_subject(port).is_some_and(|s| s.contains("cert-one")), "listener should keep cert-one");

        // The renewal lands: the listener re-launches with the new certificate.
        std::fs::copy(dir.path().join("two.crt"), &live_crt).unwrap();
        std::fs::copy(dir.path().join("two.key"), &live_key).unwrap();
        wait_until_serving(port, "cert-two");
    })
    .await;

    server.abort();
    unsafe {
        for v in ["TLS_CERT_FILE", "TLS_KEY_FILE", "TLS_RELOAD_INTERVAL_SECS"] {
            std::env::remove_var(v);
        }
    }
    result.unwrap();
}

/// A server configured for TLS never serves unencrypted, however broken its certificate: with unusable certificate
/// files it doesn't listen at all (rather than falling back to plaintext), starts TLS when a usable certificate
/// appears, and keeps serving the last good one if the files later break.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn tonic_never_falls_back_to_unencrypted_once_tls_is_configured() {
    if !have_openssl() {
        eprintln!("openssl not installed; skipping");
        return;
    }
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    mint(dir.path(), "one", "cert-one");
    let (live_crt, live_key) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
    // TLS is configured (there's material), but unusable.
    std::fs::write(&live_crt, "not a certificate").unwrap();
    std::fs::write(&live_key, "not a key").unwrap();
    // Safety: serialized by TEST_ENV_LOCK; nothing else reads these.
    unsafe {
        std::env::set_var("TLS_CERT_FILE", &live_crt);
        std::env::set_var("TLS_KEY_FILE", &live_key);
        std::env::set_var("TLS_RELOAD_INTERVAL_SECS", "1");
        std::env::remove_var("TLS_CERT");
        std::env::remove_var("TLS_KEY");
        std::env::remove_var("CA_CERT");
    }

    let port = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let pool = Pool::builder()
        .min_idle(Some(0))
        .build_unchecked(ConnectionManager::<PgConnection>::new("postgres://unreachable.invalid/none"));
    let bucket = Bucket::new(
        "unreachable",
        Region::Custom { region: "none".into(), endpoint: "http://unreachable.invalid".into() },
        Credentials::new(Some("a"), Some("b"), None, None, None).unwrap(),
    )
    .unwrap()
    .with_path_style();
    // Safety: as above (bind_address is read by the server at startup).
    unsafe { std::env::set_var("RELLM_BIND_ADDRESS", "127.0.0.1") };
    // tonic's TLS needs the process-wide rustls provider, which `main` installs before starting any server.
    crate::init_crypto();
    let secure = start_tonic_server(Arc::new(pool), Arc::new(*bucket), port).expect("start");
    assert!(!secure, "no usable certificate at startup");

    let result = tokio::task::spawn_blocking(move || {
        // Unusable certificate: nothing is listening -- in particular, no plaintext listener.
        std::thread::sleep(Duration::from_secs(4));
        assert!(
            std::net::TcpStream::connect(("127.0.0.1", port)).is_err(),
            "the server must not listen unencrypted while its TLS certificate is unusable"
        );

        // A usable certificate appears: TLS starts, with no restart.
        std::fs::copy(dir.path().join("one.crt"), &live_crt).unwrap();
        std::fs::copy(dir.path().join("one.key"), &live_key).unwrap();
        wait_until_serving(port, "cert-one");

        // The files break again: the last good certificate keeps being served, still encrypted.
        std::fs::write(&live_crt, "not a certificate").unwrap();
        std::thread::sleep(Duration::from_secs(6));
        assert!(served_subject(port).is_some_and(|s| s.contains("cert-one")), "TLS with the last good certificate");
    })
    .await;

    unsafe {
        for v in ["TLS_CERT_FILE", "TLS_KEY_FILE", "TLS_RELOAD_INTERVAL_SECS", "RELLM_BIND_ADDRESS"] {
            std::env::remove_var(v);
        }
    }
    result.unwrap();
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

fn free_port() -> u16 {
    TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port()
}

fn clear_tls_env() {
    // Safety: callers hold TEST_ENV_LOCK.
    unsafe {
        for v in ["TLS_CERT_FILE", "TLS_KEY_FILE", "TLS_CERT", "TLS_KEY", "CA_CERT", "TLS_RELOAD_INTERVAL_SECS"] {
            std::env::remove_var(v);
        }
    }
}

/// A server with no TLS configured at all (an intentionally unencrypted deployment) has no secure task to keep the
/// process alive: it finishes at once, so it can't hold up shutdown.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn secure_task_ends_immediately_when_tls_is_not_configured() {
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    clear_tls_env();
    let server = start_rocket_secure_on(
        free_port(),
        unreachable_pool(),
        unreachable_bucket(),
        Arc::new(tempfile::tempdir().unwrap()),
    );
    tokio::time::timeout(Duration::from_secs(5), server)
        .await
        .expect("the secure task should finish immediately when there's nothing to wait for")
        .unwrap();
}

/// The status code of `GET /` on `127.0.0.1:port`, sent as plain HTTP (None if nothing answers).
fn plain_http_status(port: u16) -> Option<u16> {
    use std::io::{Read, Write};
    let mut stream = std::net::TcpStream::connect(("127.0.0.1", port)).ok()?;
    stream.set_read_timeout(Some(Duration::from_secs(10))).ok()?;
    stream.write_all(b"GET / HTTP/1.1\r\nHost: example.test\r\nConnection: close\r\n\r\n").ok()?;
    let mut response = String::new();
    let _ = stream.read_to_string(&mut response);
    response.split_whitespace().nth(1)?.parse().ok()
}

/// Port 80 started before any certificate existed serves the app; the moment TLS material shows up (even unusable
/// material) it switches to redirect-only, rather than serving the app in the clear until the pod restarts.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn port_80_switches_to_redirect_only_once_tls_is_configured() {
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    clear_tls_env();
    // The "HTTPS is serving" flag is process-wide and other tests latch it; this one starts from "not yet".
    crate::servers::tls_reload::reset_active_for_test();
    let dir = tempfile::tempdir().unwrap();
    let (live_crt, live_key) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
    // Safety: serialized by TEST_ENV_LOCK.
    unsafe {
        std::env::set_var("TLS_CERT_FILE", &live_crt);
        std::env::set_var("TLS_KEY_FILE", &live_key);
        std::env::set_var("TLS_RELOAD_INTERVAL_SECS", "1");
    }
    let port = free_port();
    // Unlike the TLS-handshake tests above, this one needs a real database: the app routes (what port 80 serves before
    // TLS exists) and the redirect's backend-domain lookup both query it. Same `test_pool()` as the rest of the suite.
    let server = start_rocket_http_port(
        port as i32,
        crate::tests::factories::test_pool(),
        unreachable_bucket(),
        Arc::new(tempfile::tempdir().unwrap()),
        false,
    );

    let result = tokio::task::spawn_blocking(move || {
        let deadline = Instant::now() + Duration::from_secs(30);
        let before = loop {
            if let Some(status) = plain_http_status(port) {
                break status;
            }
            assert!(Instant::now() < deadline, "port 80 server never came up");
            std::thread::sleep(Duration::from_millis(200));
        };
        assert!(!(300..400).contains(&before), "before TLS exists, port 80 serves the app (got {before})");

        // Unusable material is enough: TLS is configured, so no more unencrypted app.
        std::fs::write(&live_crt, "not a certificate").unwrap();
        let deadline = Instant::now() + Duration::from_secs(30);
        loop {
            let status = plain_http_status(port);
            if status.is_some_and(|s| (300..400).contains(&s)) {
                break;
            }
            assert!(Instant::now() < deadline, "port 80 should redirect once TLS is configured, last status {status:?}");
            std::thread::sleep(Duration::from_millis(250));
        }
    })
    .await;

    server.abort();
    clear_tls_env();
    result.unwrap();
}

/// gRPC started unencrypted (nothing configured) stops serving in the clear as soon as TLS material shows up -- even
/// material that turns out to be unusable -- instead of staying plaintext until a *usable* pair arrives.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn tonic_stops_serving_unencrypted_when_unusable_tls_material_appears() {
    let _guard = TEST_ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    clear_tls_env();
    let dir = tempfile::tempdir().unwrap();
    let (live_crt, live_key) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
    // Safety: serialized by TEST_ENV_LOCK.
    unsafe {
        std::env::set_var("TLS_CERT_FILE", &live_crt);
        std::env::set_var("TLS_KEY_FILE", &live_key);
        std::env::set_var("TLS_RELOAD_INTERVAL_SECS", "1");
        std::env::set_var("RELLM_BIND_ADDRESS", "127.0.0.1");
    }
    crate::init_crypto();
    let port = free_port();
    let secure = start_tonic_server(unreachable_pool(), unreachable_bucket(), port).expect("start");
    assert!(!secure);

    let result = tokio::task::spawn_blocking(move || {
        let deadline = Instant::now() + Duration::from_secs(30);
        while std::net::TcpStream::connect(("127.0.0.1", port)).is_err() {
            assert!(Instant::now() < deadline, "the unconfigured server should be listening (unencrypted)");
            std::thread::sleep(Duration::from_millis(200));
        }

        std::fs::write(&live_crt, "not a certificate").unwrap();
        let deadline = Instant::now() + Duration::from_secs(30);
        while std::net::TcpStream::connect(("127.0.0.1", port)).is_ok() {
            assert!(Instant::now() < deadline, "the server must stop listening unencrypted once TLS is configured");
            std::thread::sleep(Duration::from_millis(250));
        }
    })
    .await;

    clear_tls_env();
    unsafe { std::env::remove_var("RELLM_BIND_ADDRESS") };
    result.unwrap();
}
