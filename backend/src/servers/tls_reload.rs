//! Where the secure listener (443, shared by the website and gRPC: `servers::front`) gets its TLS certificate from, and
//! how it finds out it was renewed.
//!
//! cert-manager renews the certificate into a Kubernetes Secret ~30 days before expiry. Env vars
//! (`secretKeyRef`) are only read when a container *starts*, so a server configured with `TLS_CERT`/`TLS_KEY`
//! keeps serving the old, eventually expired, certificate until something happens to restart it. Mounted
//! Secret *files* are refreshed in place by the kubelet, so the manifests mount the Secret and set
//! `TLS_CERT_FILE`/`TLS_KEY_FILE`; [`wait_for_change`] polls them, and the listener uses the new material for
//! every connection made after it changes, without restarting (see `servers::front`).
//!
//! `TLS_CERT`/`TLS_KEY` (PEM contents in env vars) still work as a fallback -- used when the files aren't
//! set or readable -- but can never be reloaded.

use std::time::Duration;

use ::log::{info, warn};

use crate::{critical::critical, env_var};

/// How often the mounted files are checked. The kubelet itself takes up to a minute or so to propagate a
/// changed Secret into a mounted volume, so polling much faster than this buys nothing.
const DEFAULT_POLL_INTERVAL: Duration = Duration::from_secs(30);

/// After a change is seen, wait this long and re-read before using it. The kubelet swaps the whole mounted
/// directory atomically, but `tls.crt` and `tls.key` are still two separate reads -- this keeps us from
/// pairing a new certificate with the previous key.
const SETTLE: Duration = Duration::from_secs(3);

#[derive(Clone, PartialEq, Eq)]
pub struct TlsMaterial {
    /// PEM certificate chain.
    pub cert: String,
    /// PEM private key.
    pub key: String,
}

impl TlsMaterial {
    /// A cheap sanity check, so that a half-written or empty file doesn't take down a working listener.
    /// (It doesn't verify the key matches the certificate; a listener that can't use new material
    /// keeps the last material that worked.)
    pub fn is_plausible(&self) -> bool {
        self.cert.contains("-----BEGIN CERTIFICATE-----") && self.key.contains("PRIVATE KEY-----")
    }
}

/// Whether TLS comes from mounted files that can change (as opposed to env vars, or nothing at all).
pub fn watches_files() -> bool {
    file_paths().is_some()
}

/// `TLS_CERT_FILE`/`TLS_KEY_FILE`, when both are set.
fn file_paths() -> Option<(String, String)> {
    Some((env_var("TLS_CERT_FILE")?, env_var("TLS_KEY_FILE")?))
}

fn read_files(cert_path: &str, key_path: &str) -> Option<TlsMaterial> {
    let cert = std::fs::read_to_string(cert_path).ok()?;
    let key = std::fs::read_to_string(key_path).ok()?;
    if cert.trim().is_empty() || key.trim().is_empty() {
        return None;
    }
    Some(TlsMaterial { cert, key })
}

/// Whether this server is *configured to be secure*: any TLS material has been provided -- a non-empty `TLS_CERT` or
/// `TLS_KEY`, or a non-empty file at `TLS_CERT_FILE`/`TLS_KEY_FILE` (even one that turns out to be unusable).
///
/// A server for which this is true never serves unencrypted connections: with a certificate it can't use, it
/// refuses connections rather than downgrading. (With *no* material at all -- a first deploy before any
/// certificate exists -- the server runs unencrypted, as it always has, until one appears.)
pub fn configured() -> bool {
    let non_empty_file = |path: String| std::fs::metadata(path).map(|m| m.is_file() && m.len() > 0).unwrap_or(false);
    env_var("TLS_CERT").is_some()
        || env_var("TLS_KEY").is_some()
        || env_var("TLS_CERT_FILE").is_some_and(non_empty_file)
        || env_var("TLS_KEY_FILE").is_some_and(non_empty_file)
}

/// Set once a secure listener is actually serving TLS. A server that started without any certificate (so port 80 was
/// serving the app in the clear) uses it to switch port 80 to redirect-only the moment HTTPS comes up.
static ACTIVE: std::sync::LazyLock<tokio::sync::watch::Sender<bool>> =
    std::sync::LazyLock::new(|| tokio::sync::watch::channel(false).0);

pub fn mark_active() {
    ACTIVE.send_replace(true);
}

/// Tests share one process, so the flag latches across them; the ones that depend on it start from false.
#[cfg(test)]
pub(crate) fn reset_active_for_test() {
    ACTIVE.send_replace(false);
}

pub fn is_active() -> bool {
    *ACTIVE.borrow()
}

fn poll_interval() -> Duration {
    env_var("TLS_RELOAD_INTERVAL_SECS")
        .and_then(|s| s.parse::<u64>().ok())
        .filter(|s| *s > 0)
        .map(Duration::from_secs)
        .unwrap_or(DEFAULT_POLL_INTERVAL)
}

/// Resolves once [`configured`] becomes true (TLS material, even unusable material, showed up in the mounted
/// files). Never resolves when TLS isn't file-based, since nothing else can change under a running process.
pub async fn wait_until_configured() {
    // `configured()` counts a populated file at *either* path, so watch when either is set (not only a complete pair).
    if env_var("TLS_CERT_FILE").is_none() && env_var("TLS_KEY_FILE").is_none() {
        return std::future::pending().await;
    }
    let interval = poll_interval();
    while !configured() {
        tokio::time::sleep(interval).await;
    }
}

/// Resolves once the server should stop treating itself as unencrypted: HTTPS is serving, or TLS material was provided.
pub async fn wait_until_secure() {
    let mut active = ACTIVE.subscribe();
    tokio::select! {
        _ = async { let _ = active.wait_for(|v| *v).await; } => {}
        _ = wait_until_configured() => {}
    }
}

/// Resolves when the process is asked to stop (ctrl-c / SIGTERM), so a task that's merely waiting (for a first
/// certificate) doesn't keep the process from exiting.
pub async fn shutdown_requested() {
    #[cfg(unix)]
    {
        use tokio::signal::unix::{signal, SignalKind};
        match signal(SignalKind::terminate()) {
            Ok(mut term) => tokio::select! {
                _ = tokio::signal::ctrl_c() => {}
                _ = term.recv() => {}
            },
            Err(_) => {
                let _ = tokio::signal::ctrl_c().await;
            }
        }
    }
    #[cfg(not(unix))]
    {
        let _ = tokio::signal::ctrl_c().await;
    }
}

/// Turns true once the process is asked to stop (ctrl-c / SIGTERM). A supervisor that re-launches a listener checks it
/// first, and also connects it to each replacement's shutdown handle (`Receiver::wait_for` resolves at once if it's
/// already true), so a stop that races a re-launch can't leave a listener nobody will ever stop.
pub fn watch_for_shutdown() -> tokio::sync::watch::Receiver<bool> {
    let (stopping, observer) = tokio::sync::watch::channel(false);
    tokio::spawn(critical("The shutdown watcher", async move {
        shutdown_requested().await;
        stopping.send_replace(true);
    }));
    observer
}

/// The TLS material to serve with right now: the mounted files if configured and readable, else the
/// `TLS_CERT`/`TLS_KEY` env vars, else `None` (the server runs without TLS).
pub fn current() -> Option<TlsMaterial> {
    if let Some((cert_path, key_path)) = file_paths() {
        match read_files(&cert_path, &key_path) {
            Some(material) if material.is_plausible() => return Some(material),
            Some(_) => warn!(
                "{} / {} don't look like a PEM certificate and key. Falling back to TLS_CERT/TLS_KEY.",
                cert_path, key_path
            ),
            None => warn!(
                "TLS_CERT_FILE/TLS_KEY_FILE are set but {} / {} can't be read (is the Secret mounted?). Falling back to TLS_CERT/TLS_KEY.",
                cert_path, key_path
            ),
        }
    }
    env_material()
}

/// The `TLS_CERT`/`TLS_KEY` env vars' contents, if both are set. Read once at startup by nature; also the
/// last resort when the mounted files turn out to be unusable.
pub fn env_material() -> Option<TlsMaterial> {
    Some(TlsMaterial {
        cert: env_var("TLS_CERT")?,
        key: env_var("TLS_KEY")?,
    })
}

/// Resolves with the new material once the mounted files hold something different from `serving` (and
/// plausible). `serving` is `None` for a server that started without any certificate (a new site whose
/// certificate is still being issued): this resolves once the first one appears. Never resolves when TLS isn't
/// file-based, since env vars can't change under a running process.
///
/// `bad` is material that already turned out to be unusable (the listener kept `serving`), so that it isn't
/// retried until the files change again.
pub async fn wait_for_change(serving: Option<&TlsMaterial>, bad: Option<TlsMaterial>) -> TlsMaterial {
    wait_for_change_with(serving, bad, poll_interval(), SETTLE).await
}

async fn wait_for_change_with(
    serving: Option<&TlsMaterial>,
    bad: Option<TlsMaterial>,
    interval: Duration,
    settle: Duration,
) -> TlsMaterial {
    let Some((cert_path, key_path)) = file_paths() else {
        return std::future::pending().await;
    };
    // Material we already rejected (implausible, or it failed to launch), so it's reported once, not every poll.
    let mut rejected: Option<TlsMaterial> = bad;
    loop {
        // Look first, then sleep: files that are already there (a server that just stopped serving unencrypted because
        // they appeared) are picked up at once rather than a whole poll interval later.
        if let Some(found) = read_files(&cert_path, &key_path) {
            if Some(&found) != serving && rejected.as_ref() != Some(&found) {
                tokio::time::sleep(settle).await;
                if let Some(settled) = read_files(&cert_path, &key_path) {
                    if Some(&settled) != serving {
                        if settled.is_plausible() {
                            info!("TLS certificate files changed; reloading.");
                            return settled;
                        }
                        warn!("TLS certificate files changed but don't look like a PEM certificate and key; keeping the current certificate.");
                        rejected = Some(settled);
                    }
                }
            }
        }
        tokio::time::sleep(interval).await;
    }
}

/// Env vars are process-global, so tests that set `TLS_*` must not run concurrently (this module's unit tests
/// and `tests::tls_reload_tests`).
#[cfg(test)]
pub(crate) static TEST_ENV_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

#[cfg(test)]
mod tests {
    use super::*;
    use super::TEST_ENV_LOCK as ENV_LOCK;

    const CERT_A: &str = "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n";
    const CERT_B: &str = "-----BEGIN CERTIFICATE-----\nBBBB\n-----END CERTIFICATE-----\n";
    const KEY: &str = "-----BEGIN PRIVATE KEY-----\nKKKK\n-----END PRIVATE KEY-----\n";

    // Edition 2024 makes env mutation `unsafe` (it races with concurrent env reads). Only these tests touch the
    // TLS_* variables, and they hold ENV_LOCK, so there's no concurrent access.
    fn set_env(name: &str, value: impl AsRef<std::ffi::OsStr>) {
        unsafe { std::env::set_var(name, value) }
    }

    fn clear_env() {
        for v in ["TLS_CERT_FILE", "TLS_KEY_FILE", "TLS_CERT", "TLS_KEY"] {
            unsafe { std::env::remove_var(v) }
        }
    }

    #[test]
    fn prefers_files_then_falls_back_to_env() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        assert!(current().is_none());

        set_env("TLS_CERT", CERT_A);
        set_env("TLS_KEY", KEY);
        assert_eq!(current().unwrap().cert, CERT_A);

        let dir = tempfile::tempdir().unwrap();
        let (cert_path, key_path) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_KEY_FILE", &key_path);
        // Files configured but not there (Secret not mounted): env fallback.
        assert_eq!(current().unwrap().cert, CERT_A);

        std::fs::write(&cert_path, CERT_B).unwrap();
        std::fs::write(&key_path, KEY).unwrap();
        assert_eq!(current().unwrap().cert, CERT_B);
        clear_env();
    }

    #[test]
    fn unusable_mounted_files_fall_back_to_env() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        let dir = tempfile::tempdir().unwrap();
        let (cert_path, key_path) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
        std::fs::write(&cert_path, "garbage").unwrap();
        std::fs::write(&key_path, "garbage").unwrap();
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_KEY_FILE", &key_path);
        set_env("TLS_CERT", CERT_A);
        set_env("TLS_KEY", KEY);
        assert_eq!(current().unwrap().cert, CERT_A);
        clear_env();
    }

    #[tokio::test]
    async fn waits_for_the_first_certificate_when_started_without_one() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        let dir = tempfile::tempdir().unwrap();
        let (cert_path, key_path) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_KEY_FILE", &key_path);
        assert!(current().is_none());

        let tick = Duration::from_millis(20);
        let watcher = tokio::spawn(async move { wait_for_change_with(None, None, tick, tick).await });
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(!watcher.is_finished());

        std::fs::write(&cert_path, CERT_A).unwrap();
        std::fs::write(&key_path, KEY).unwrap();
        let first = tokio::time::timeout(Duration::from_secs(5), watcher).await.unwrap().unwrap();
        assert_eq!(first.cert, CERT_A);
        clear_env();
    }

    #[test]
    fn configured_means_any_tls_material_was_provided() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        assert!(!configured(), "nothing provided: a first deploy, still allowed to run unencrypted");

        let dir = tempfile::tempdir().unwrap();
        let (cert_path, key_path) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_KEY_FILE", &key_path);
        assert!(!configured(), "Secret mounted but not populated yet");
        std::fs::write(&cert_path, "").unwrap();
        assert!(!configured(), "empty files don't count");

        std::fs::write(&cert_path, "garbage").unwrap();
        assert!(configured(), "any content counts, even unusable: it must not downgrade");
        clear_env();

        set_env("TLS_KEY", "anything");
        assert!(configured(), "env vars count too, even half a pair");
        clear_env();
    }

    #[tokio::test]
    async fn files_already_present_are_picked_up_without_waiting_a_poll_interval() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        let dir = tempfile::tempdir().unwrap();
        let (cert_path, key_path) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
        std::fs::write(&cert_path, CERT_A).unwrap();
        std::fs::write(&key_path, KEY).unwrap();
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_KEY_FILE", &key_path);
        // A one-minute poll interval, but the files are already there: only the settle delay applies.
        let found = tokio::time::timeout(
            Duration::from_secs(5),
            wait_for_change_with(None, None, Duration::from_secs(60), Duration::from_millis(20)),
        )
        .await
        .expect("should not wait for a poll interval");
        assert_eq!(found.cert, CERT_A);
        clear_env();
    }

    #[tokio::test]
    async fn wait_until_configured_reacts_to_a_single_populated_path() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        let dir = tempfile::tempdir().unwrap();
        let cert_path = dir.path().join("tls.crt");
        // Only one of the two path variables is set, as `configured()` allows.
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_RELOAD_INTERVAL_SECS", "1");
        let waiting = tokio::spawn(wait_until_configured());
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert!(!waiting.is_finished());
        std::fs::write(&cert_path, "garbage").unwrap();
        tokio::time::timeout(Duration::from_secs(5), waiting).await.expect("should notice the populated file").unwrap();
        clear_env();
        unsafe { std::env::remove_var("TLS_RELOAD_INTERVAL_SECS") };
    }

    #[test]
    fn plausibility() {
        let ok = TlsMaterial { cert: CERT_A.into(), key: KEY.into() };
        assert!(ok.is_plausible());
        assert!(!TlsMaterial { cert: "".into(), key: KEY.into() }.is_plausible());
        assert!(!TlsMaterial { cert: CERT_A.into(), key: "garbage".into() }.is_plausible());
    }

    #[tokio::test]
    async fn resolves_when_files_change_and_ignores_garbage() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        let dir = tempfile::tempdir().unwrap();
        let (cert_path, key_path) = (dir.path().join("tls.crt"), dir.path().join("tls.key"));
        std::fs::write(&cert_path, CERT_A).unwrap();
        std::fs::write(&key_path, KEY).unwrap();
        set_env("TLS_CERT_FILE", &cert_path);
        set_env("TLS_KEY_FILE", &key_path);
        let serving = current().unwrap();

        let tick = Duration::from_millis(20);
        let watcher = tokio::spawn({
            let serving = serving.clone();
            async move { wait_for_change_with(Some(&serving), None, tick, tick).await }
        });

        // Unchanged files and implausible garbage must not trigger a reload.
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(!watcher.is_finished());
        std::fs::write(&cert_path, "garbage").unwrap();
        tokio::time::sleep(Duration::from_millis(150)).await;
        assert!(!watcher.is_finished());

        std::fs::write(&cert_path, CERT_B).unwrap();
        let changed = tokio::time::timeout(Duration::from_secs(5), watcher)
            .await
            .expect("watcher should notice the renewed certificate")
            .unwrap();
        assert_eq!(changed.cert, CERT_B);
        clear_env();
    }

    #[tokio::test]
    async fn env_only_never_resolves() {
        let _guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        clear_env();
        let serving = TlsMaterial { cert: CERT_A.into(), key: KEY.into() };
        let tick = Duration::from_millis(10);
        assert!(
            tokio::time::timeout(Duration::from_millis(100), wait_for_change_with(Some(&serving), None, tick, tick))
                .await
                .is_err()
        );
    }
}
