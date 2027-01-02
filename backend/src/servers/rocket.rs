use std::sync::Arc;

use crate::critical::critical;
use crate::db_connection::PgPool;
use crate::failures::{Scope, Source};
use crate::{report_error, web};

use ::log::warn;
use rocket::*;
use rocket::http::MediaType;
use rocket_async_compression::Compression;
use tokio::task::JoinHandle;

/// The website, running on private loopback ports behind `servers::front`, which owns the public ones.
pub struct Website {
    /// Where the app (pages, media, feeds, webhooks) answers.
    pub app_port: u16,
    /// Where everything is a redirect to HTTPS.
    pub redirect_port: u16,
    pub servers: Vec<(rocket::Shutdown, JoinHandle<()>)>,
}

/// Launches the website's two Rocket instances and resolves once both accept connections.
pub async fn launch_website(
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> Result<Website, Box<dyn std::error::Error + Send + Sync>> {
    let app = create_website(loopback_figment(), pool.clone(), bucket.clone(), tempdir.clone());
    let redirect = create_rocket_https_redirect(loopback_figment(), pool, bucket, tempdir);
    let (app_port, app) = launch_on_loopback(app).await?;
    let (redirect_port, redirect) = launch_on_loopback(redirect).await?;
    Ok(Website { app_port, redirect_port, servers: vec![app, redirect] })
}

/// A free loopback port, plain HTTP, stopped only by `servers::front` (after it has drained the public ports) rather
/// than by the process's signals.
fn loopback_figment() -> rocket::figment::Figment {
    rocket::Config::figment()
        .merge(("port", 0))
        .merge(("address", "127.0.0.1"))
        .merge(("shutdown.ctrlc", false))
        .merge(("shutdown.signals", Vec::<String>::new()))
        .merge(("shutdown.grace", 1))
        .merge(("shutdown.mercy", 1))
}

async fn launch_on_loopback(
    server: rocket::Rocket<rocket::Build>,
) -> Result<(u16, (rocket::Shutdown, JoinHandle<()>)), Box<dyn std::error::Error + Send + Sync>> {
    // Rocket picks the port when it binds, and says which in its liftoff configuration.
    let (sender, mut port) = tokio::sync::watch::channel(0u16);
    let server = server
        .attach(rocket::fairing::AdHoc::on_liftoff("Report the port", move |rocket| {
            Box::pin(async move {
                sender.send_replace(rocket.config().port);
            })
        }))
        .ignite()
        .await?;
    let shutdown = server.shutdown();
    let task = rocket::tokio::spawn(critical("The website's server", async move {
        match server.launch().await {
            // "Outstanding background I/O": the server did stop, with a connection still open. That is a finished shutdown.
            Err(e) if !matches!(e.kind(), rocket::error::ErrorKind::Shutdown(_, None)) => {
                warn!("The website's server failed");
                report_error(e);
            }
            _ => (),
        }
    }));
    // (The sender goes away, ending the wait, if the launch fails.)
    let port = *port.wait_for(|port| *port != 0).await.map_err(|_| "the website's server did not start")?;
    Ok((port, (shutdown, task)))
}

/// Starts the internal-only Rocket instance used by the Stalwart mail server (see
/// `deploys/email`) to deliver accepted inbound mail -- see `web::email::create_email_message`.
/// Deliberately separate from the website on the public 80/443/8000 ports (`servers::front`): this port has no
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
    let server = create_internal_website(figment, pool, bucket, tempdir);

    rocket::tokio::spawn(critical("The internal mail delivery server", async move {
        match server.launch().await {
            Ok(_) => (),
            Err(e) => {
                warn!("Unable to start internal Rocket server on port {}", port);
                report_error(e);
            }
        };
    }))
}

/// What answers inside the cluster only (see `web::email`).
pub(crate) fn create_internal_website<T: rocket::figment::Provider>(
    figment: T,
    pool: Arc<PgPool>,
    bucket: Arc<s3::Bucket>,
    tempdir: Arc<tempfile::TempDir>,
) -> rocket::Rocket<rocket::Build> {
    rocket::custom(figment)
        .manage(web::RocketState {
            pool,
            bucket,
            tempdir,
        })
        .mount("/", recording_failures((*web::EMAIL_ENDPOINTS).clone()))
}

/// A route's handler, whose failures are recorded as that route's (see `failures`), an otherwise unexplained `500` included.
#[derive(Clone)]
struct RecordedHandler {
    /// The route as declared (`GET /media/<id>`), not the path that was asked for.
    name: String,
    handler: Box<dyn route::Handler>,
}

#[rocket::async_trait]
impl route::Handler for RecordedHandler {
    async fn handle<'r>(&self, request: &'r Request<'_>, data: Data<'r>) -> route::Outcome<'r> {
        let scope = Scope::new(Source::ServerFailureWeb, &self.name);
        let outcome = scope.clone().run(self.handler.handle(request, data)).await;
        let status = match &outcome {
            route::Outcome::Success(response) => response.status(),
            route::Outcome::Error(status) => *status,
            route::Outcome::Forward(_) => return outcome,
        };
        if status == rocket::http::Status::InternalServerError {
            scope.answered_with_error("Answered 500");
        }
        outcome
    }
}

fn recording_failures(routes: Vec<Route>) -> Vec<Route> {
    routes
        .into_iter()
        .map(|mut route| {
            let name = format!("{} {}", route.method, route.uri.path());
            route.handler = Box::new(RecordedHandler { name, handler: route.handler });
            route
        })
        .collect()
}

/// The website itself: every route it answers.
pub(crate) fn create_website<T: rocket::figment::Provider>(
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
    routes.append(&mut (*web::MEDIA_UPLOAD_ENDPOINTS).clone());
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
        .mount("/", recording_failures(routes))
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

pub(crate) fn create_rocket_https_redirect<T: rocket::figment::Provider>(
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
        .mount("/", routes![web::redirect_to_secure, web::redirect_grpc_to_secure])
        .register("/", catchers![web::catchers::not_found])
}
