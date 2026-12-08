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
        let Some(mut material) = tls_reload::current() else {
            return;
        };
        let mut last_good: Option<tls_reload::TlsMaterial> = None;
        // Material that failed to launch; the watcher won't offer it again until the files change.
        let mut bad: Option<tls_reload::TlsMaterial> = None;
        // Rocket wants file paths. Its own scratch directory (removed when this task ends), not the working
        // directory, so the private key never lands in a checkout.
        let tls_dir = tempfile::tempdir().expect("Unable to create a directory for the TLS files");
        let (cert_path, key_path) = (tls_dir.path().join("tls.crt"), tls_dir.path().join("tls.key"));
        loop {
            info!("Configuring Rocket TLS...");
            fs::write(&cert_path, &material.cert).expect("Unable to write TLS certificate");
            fs::write(&key_path, &material.key).expect("Unable to write TLS key");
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

            // Shut this instance down (gracefully) when the certificate files change.
            let shutdown = rocket.shutdown();
            let serving = material.clone();
            let ignore = bad.clone();
            let reload = rocket::tokio::spawn(async move {
                let new_material = tls_reload::wait_for_change(&serving, ignore).await;
                shutdown.notify();
                new_material
            });

            let launched = rocket.launch().await;
            if let Err(e) = launched {
                warn!("Unable to start secure Rocket server on port {}", port);
                report_error(e);
                reload.abort();
                match last_good.take() {
                    Some(good) if good != material => {
                        warn!("Reverting to the previous TLS certificate.");
                        bad = Some(std::mem::replace(&mut material, good));
                        continue;
                    }
                    _ => return,
                }
            }
            match reload.is_finished() {
                // Shut down because the certificate changed: launch again with it.
                true => match reload.await {
                    Ok(new_material) => {
                        last_good = Some(std::mem::replace(&mut material, new_material));
                    }
                    Err(_) => return,
                },
                // Shut down for any other reason (SIGTERM, ctrl-c): we're done.
                false => {
                    reload.abort();
                    return;
                }
            }
        }
    })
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
    routes.append(&mut (*web::MEDIA_ENDPOINTS).clone());
    routes.append(&mut (*web::MEDIA_HLS_ENDPOINTS).clone());
    routes.append(&mut (*web::STRIPE_WEBHOOK_ENDPOINTS).clone());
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
