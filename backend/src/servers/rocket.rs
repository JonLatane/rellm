use std::{fs, sync::Arc};

use crate::db_connection::PgPool;
use super::tls_reload;
use crate::{report_error, web};

use ::log::{info, warn};
use rocket::*;
use rocket::http::MediaType;
use rocket_async_compression::Compression;
use tokio::task::JoinHandle;

/// Starts a secure Rocket instance on port 443 in a separate thread.
///
/// Rocket reads its certificate once, at launch, so to pick up a renewed certificate (see
/// [`tls_reload`](super::tls_reload)) the instance is shut down gracefully and launched again with the new
/// one. If the new certificate fails to launch, the last one that worked is served until the files change
/// again.
pub fn start_rocket_secure(
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> JoinHandle<()> {
    start_rocket_secure_on(443, pool, bucket, tempdir)
}

/// [`start_rocket_secure`] on a port of the caller's choosing (so tests needn't bind 443).
pub fn start_rocket_secure_on(
    port: u16,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> JoinHandle<()> {
    rocket::tokio::spawn(async move {
        // One subscription to "the process is stopping" for this task's whole life, created before anything can wait
        // on it, so a stop can't slip between two separate subscriptions.
        let stopping = tls_reload::watch_for_shutdown();
        // No certificate yet (a new site whose certificate is still being issued): wait for the first one to
        // appear in the mounted files, rather than needing a restart. (Never returns if TLS isn't file-based.)
        let mut material = match tls_reload::current() {
            Some(material) => material,
            // Nothing configured that could ever change (an intentionally unencrypted deployment): no secure server.
            None if !tls_reload::watches_files() => return,
            None => {
                info!("No TLS certificate yet; the secure server starts when one appears.");
                // Waiting must not keep the process from exiting on SIGTERM/ctrl-c.
                let mut stop = stopping.clone();
                tokio::select! {
                    material = tls_reload::wait_for_change(None, None) => material,
                    _ = stop.wait_for(|stopped| *stopped) => return,
                }
            }
        };
        // The certificate may have shown up in the same instant as the stop: then there's nothing to start.
        if *stopping.borrow() {
            return;
        }
        // If the mounted files turn out to be unusable at startup, the env vars' certificate (when set) is next.
        let mut last_good: Option<tls_reload::TlsMaterial> =
            tls_reload::env_material().filter(|env| *env != material);
        // Material that failed to launch; the watcher won't offer it again until the files change.
        let mut bad: Option<tls_reload::TlsMaterial> = None;
        // Rocket wants file paths. Its own private scratch directory (0700, removed when this task ends), not the
        // working directory, so the private key never lands in a checkout.
        let tls_dir = tempfile::tempdir().expect("Unable to create a directory for the TLS files");
        let (cert_path, key_path) = (tls_dir.path().join("tls.crt"), tls_dir.path().join("tls.key"));
        loop {
            info!("Configuring Rocket TLS...");
            write_private(&cert_path, &material.cert).expect("Unable to write TLS certificate");
            write_private(&key_path, &material.key).expect("Unable to write TLS key");
            let figment = rocket::Config::figment()
                .merge(("port", port))
                .merge(("address", crate::bind_address()))
                .merge(("tls.certs", cert_path.clone()))
                .merge(("tls.key", key_path.clone()));
            let rocket = match create_rocket(figment, pool.clone(), bucket.clone(), tempdir.clone())
                .ignite()
                .await
            {
                Ok(rocket) => rocket,
                Err(e) => {
                    warn!("Unable to start secure Rocket server on port {}", port);
                    report_error(e);
                    match last_good.take() {
                        // The new certificate is unusable: go back to the one that worked.
                        Some(good) if good != material => {
                            warn!("Reverting to the previous TLS certificate.");
                            bad = Some(std::mem::replace(&mut material, good));
                            continue;
                        }
                        _ => return,
                    }
                }
            };

            // HTTPS is coming up: port 80 (if it started without TLS) switches to redirect-only.
            tls_reload::mark_active();
            // Shut this instance down (gracefully) when the certificate files change. The new material is
            // recorded *before* Rocket is told to shut down, so whatever ends `launch()` below, "the certificate
            // changed" is decided by this slot, not by whether the watcher task happens to have finished yet.
            let next: Arc<std::sync::Mutex<Option<tls_reload::TlsMaterial>>> = Default::default();
            let shutdown = rocket.shutdown();
            let serving = material.clone();
            let ignore = bad.clone();
            let reload = rocket::tokio::spawn({
                let next = next.clone();
                async move {
                    let new_material = tls_reload::wait_for_change(Some(&serving), ignore).await;
                    *next.lock().unwrap() = Some(new_material);
                    shutdown.notify();
                }
            });

            // ...and when the process is asked to stop -- including a stop that raced this (re)launch.
            let stop = rocket::tokio::spawn({
                let (mut stopping, shutdown) = (stopping.clone(), rocket.shutdown());
                async move {
                    let _ = stopping.wait_for(|stopped| *stopped).await;
                    shutdown.notify();
                }
            });

            let launched = rocket.launch().await;
            reload.abort();
            stop.abort();
            // Rocket reports `ErrorKind::Shutdown` when the server *did* stop but some connection task still held a
            // reference to it afterwards ("outstanding background I/O" -- a TLS client that hadn't hung up when the
            // grace period ended is enough). The listener is down and its port free, so that is a finished shutdown,
            // not a failed launch: treating it as one gave up on the secure listener (nothing left serving) whenever
            // a renewal landed while a connection was open. (A `Shutdown` that carries an I/O error means the server
            // itself failed: that stays on the error path below.)
            let launched = match launched {
                Err(e) if matches!(e.kind(), rocket::error::ErrorKind::Shutdown(_, None)) => {
                    warn!("Secure Rocket server on port {} shut down with outstanding connections.", port);
                    Ok(())
                }
                other => other.map(|_| ()),
            };
            if let Err(e) = launched {
                warn!("Unable to start secure Rocket server on port {}", port);
                report_error(e);
                match last_good.take() {
                    Some(good) if good != material => {
                        warn!("Reverting to the previous TLS certificate.");
                        bad = Some(std::mem::replace(&mut material, good));
                        continue;
                    }
                    _ => return,
                }
            }
            let new_material = next.lock().unwrap().take();
            match new_material {
                // The process is stopping (the certificate change landed during the same drain): don't relaunch.
                Some(_) if *stopping.borrow() => return,
                // Shut down because the certificate changed: launch again with it.
                Some(new_material) => {
                    last_good = Some(std::mem::replace(&mut material, new_material));
                }
                // Shut down for any other reason (SIGTERM, ctrl-c): we're done.
                None => return,
            }
        }
    })
}

/// Writes a file only its owner can read (the TLS private key goes through here).
fn write_private(path: &std::path::Path, contents: &str) -> std::io::Result<()> {
    use std::io::Write;
    let mut options = fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    options.open(path)?.write_all(contents.as_bytes())
}

pub fn start_rocket_unsecured(
    port: i32,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,

    as_redirect: bool,
) -> JoinHandle<()> {
    let figment = rocket::Config::figment()
        .merge(("port", port))
        .merge(("address", crate::bind_address()));
    let server_build = if as_redirect {
        create_rocket_https_redirect(figment, pool, bucket, tempdir)
    } else {
        create_rocket(figment, pool, bucket, tempdir)
    };

    rocket::tokio::spawn(async move {
        match server_build.launch().await {
            Ok(_) => (),
            Err(e) => {
                warn!("Unable to start Rocket server on port {}", port);
                report_error(e);
            }
        };
        ()
    })
}

/// Port 80. Redirect-only (to HTTPS) when `as_redirect` -- and from then on always: once TLS is configured, or HTTPS is
/// serving, this never serves the app unencrypted again. A server that *started* without any TLS (so `as_redirect` is
/// false) is restarted as a redirect the moment HTTPS comes up or TLS material shows up, rather than leaving port 80
/// serving the app in the clear until the pod is restarted.
pub fn start_rocket_http_port(
    port: i32,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
    mut as_redirect: bool,
) -> JoinHandle<()> {
    rocket::tokio::spawn(async move {
        let stopping = tls_reload::watch_for_shutdown();
        loop {
            as_redirect = as_redirect || tls_reload::is_active() || tls_reload::configured();
            let figment = rocket::Config::figment()
                .merge(("port", port))
                .merge(("address", crate::bind_address()));
            let build = if as_redirect {
                create_rocket_https_redirect(figment, pool.clone(), bucket.clone(), tempdir.clone())
            } else {
                create_rocket(figment, pool.clone(), bucket.clone(), tempdir.clone())
            };
            let rocket = match build.ignite().await {
                Ok(rocket) => rocket,
                Err(e) => {
                    warn!("Unable to start Rocket server on port {}", port);
                    report_error(e);
                    return;
                }
            };
            let switch = Arc::new(std::sync::atomic::AtomicBool::new(false));
            let watcher = (!as_redirect).then(|| {
                let (shutdown, switch) = (rocket.shutdown(), switch.clone());
                rocket::tokio::spawn(async move {
                    tls_reload::wait_until_secure().await;
                    switch.store(true, std::sync::atomic::Ordering::SeqCst);
                    shutdown.notify();
                })
            });
            let stop = rocket::tokio::spawn({
                let (mut stopping, shutdown) = (stopping.clone(), rocket.shutdown());
                async move {
                    let _ = stopping.wait_for(|stopped| *stopped).await;
                    shutdown.notify();
                }
            });
            let launched = rocket.launch().await;
            stop.abort();
            if let Some(watcher) = watcher {
                watcher.abort();
            }
            if let Err(e) = launched {
                warn!("Unable to start Rocket server on port {}", port);
                report_error(e);
                return;
            }
            if switch.load(std::sync::atomic::Ordering::SeqCst) && !*stopping.borrow() {
                info!("TLS is now configured; port {} switches to redirecting to HTTPS.", port);
                as_redirect = true;
                continue;
            }
            return;
        }
    })
}

/// Starts the internal-only Rocket instance used by the Stalwart mail server (see
/// `deploys/email`) to deliver accepted inbound mail -- see `web::email::create_email_message`.
/// Deliberately separate from `create_rocket`'s public 80/443/8000 instances: this port has no
/// authentication of its own (it trusts whatever calls it completely), so it must stay off the
/// public ingress and be restricted at the network layer (e.g. a K8s NetworkPolicy) to Stalwart's
/// pod alone -- see `deploys/email/README.md`.
pub fn start_rocket_internal(
    port: i32,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> JoinHandle<()> {
    let figment = rocket::Config::figment()
        .merge(("port", port))
        .merge(("address", crate::bind_address()));
    let server = rocket::custom(figment)
        .manage(web::RocketState {
            pool,
            bucket,
            tempdir,
        })
        .mount("/", (*web::EMAIL_ENDPOINTS).clone());

    rocket::tokio::spawn(async move {
        match server.launch().await {
            Ok(_) => (),
            Err(e) => {
                warn!("Unable to start internal Rocket server on port {}", port);
                report_error(e);
            }
        };
        ()
    })
}

fn create_rocket<T: rocket::figment::Provider>(
    figment: T,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> rocket::Rocket<rocket::Build> {
    let mut routes = routes![web::main_index::main_index,];
    routes.append(&mut (*web::EXTERNAL_CDN_PAGES).clone());
    routes.append(&mut (*web::ICAL_PAGES).clone());
    routes.append(&mut (*web::RSS_PAGES).clone());
    routes.append(&mut (*web::ATOM_PAGES).clone());
    routes.append(&mut (*web::INFORMATIONAL_PAGES).clone());
    routes.append(&mut (*web::SEO_PAGES).clone());
    routes.append(&mut (*web::APPLE_APP_SITE_ASSOCIATION_PAGES).clone());
    routes.append(&mut (*web::ANDROID_ASSET_LINKS_PAGES).clone());
    routes.append(&mut (*web::MEDIA_ENDPOINTS).clone());
    routes.append(&mut (*web::MEDIA_HLS_ENDPOINTS).clone());
    routes.append(&mut (*web::STRIPE_WEBHOOK_ENDPOINTS).clone());
    routes.append(&mut (*web::APPLE_WEBHOOK_ENDPOINTS).clone());
    routes.append(&mut (*web::CONTACT_INTEGRATIONS_WEBHOOK_ENDPOINTS).clone());
    routes.append(&mut (*web::CUSTOM_CSS_PAGES).clone());
    routes.append(&mut (*web::ELM_PAGES).clone());
    routes.append(&mut (*web::LEGACY_FRONTEND_REDIRECTS).clone());
    routes.append(&mut (*web::ELM_PREVIEW_PAGES).clone());
    let server = rocket::custom(figment)
        .attach(web::cors::CORS)
        .manage(web::RocketState {
            pool,
            bucket,
            tempdir,
        })
        .mount("/", routes)
        .register("/", catchers![web::catchers::not_found]);
    // Delete the "false &&" to disable compression in debug mode. Useful for debugging.
    if false && cfg!(debug_assertions) {
        server
    } else {
        // Cache all compressed responses, with some exclusions
        // server.attach(CachedCompression {
        //     cached_path_prefixes: vec!["".to_string()],
        //     excluded_path_prefixes: CachedCompression::static_paths(vec![
        //         "/media",
        //         "media",
        //         "/info_shield",
        //         "info_shield",
        //     ]),
        //     level: Some(async_compression::Level::Fastest),
        //     ..Default::default()
        // })
        // Audio/video/images are already compressed -- brotli/gzip on top only burns CPU and, worse for
        // media, replaces the `Content-Length` with a chunked stream the browser can't size or seek in
        // (and mangles `Range` responses, see `web::media::RangedFile`). Serve them as stored.
        let mut compression = Compression::with_level(async_compression::Level::Fastest);
        for media_type in [
            MediaType::new("audio", "*"),
            MediaType::new("video", "*"),
            MediaType::new("image", "*"),
        ] {
            compression.excluded_content_types().push(media_type);
        }
        server.attach(compression)
    }
}

fn create_rocket_https_redirect<T: rocket::figment::Provider>(
    figment: T,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> rocket::Rocket<rocket::Build> {
    rocket::custom(figment)
        .attach(web::cors::CORS)
        .manage(web::RocketState {
            pool,
            bucket,
            tempdir,
        })
        .mount("/", routes![web::redirect_to_secure,])
        .register("/", catchers![web::catchers::not_found])
}

// fn create_tonic_router(pool: Arc<PgPool>) -> (tonic::transport::server::Router, bool) {
// }
