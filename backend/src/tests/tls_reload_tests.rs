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

use crate::servers::{start_rocket_secure_on, start_tonic_server, tls_reload::TEST_ENV_LOCK};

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
