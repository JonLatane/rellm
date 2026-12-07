use lazy_static::lazy_static;
use rocket::{
    http::{ContentType, Status},
    response::{self, Responder},
    tokio::sync::RwLock,
    Request, Response,
};
use rocket_cache_response::CacheResponse;
use std::{io::Cursor, time::{Duration, Instant}};
use rocket::tokio;

use super::spa_cache;

/// A rendered page of the SPA. Always sent with an `ETag` (a hash of the exact page, link preview included) and
/// answered with a bodiless `304` when the browser already has it -- see `spa_cache`.
#[derive(Clone)]
pub struct RellmResponder {
    pub inner: String,
    pub content_type: ContentType,
}

impl<'r> Responder<'r, 'static> for RellmResponder {
    fn respond_to(self, request: &'r Request<'_>) -> response::Result<'static> {
        let etag = spa_cache::content_etag(self.inner.as_bytes());
        // The `Cache-Control` is the `CacheResponse` around this (the callers set it).
        if spa_cache::not_modified(request, &etag) {
            return Response::build()
                .status(Status::NotModified)
                .raw_header("ETag", etag)
                .raw_header("Vary", "Accept-Encoding")
                .ok();
        }
        Response::build()
            .header(self.content_type)
            .raw_header("ETag", etag)
            .raw_header("Vary", "Accept-Encoding")
            .sized_body(self.inner.len(), Cursor::new(self.inner))
            .ok()
    }
}

// Used to provide post/event/group/user link previews for Rellm pages.
#[derive(Clone)]
pub struct RellmSummary {
    pub title: Option<String>,
    pub description: Option<String>,
    pub image: Option<String>,
}

/// What link-preview summaries (`RellmSummary`) call a server and show for it -- derived from its
/// `ServerConfiguration`, which `elm_pages`' summary closures are handed whole.
pub trait ServerSummaryInfo {
    /// `ServerInfo.name`, else "Rellm" -- used in titles ("Videos | Server Name").
    fn display_name(&self) -> String;
    /// `ServerInfo.short_name` if set, else `display_name` -- used in descriptions
    /// ("Videos from Server").
    fn short_name(&self) -> String;
    /// `/media/{id}` of the server's square logo, if it has one.
    fn logo_url(&self) -> Option<String>;
}

impl ServerSummaryInfo for crate::protos::ServerConfiguration {
    fn display_name(&self) -> String {
        non_blank(self.server_info.as_ref().and_then(|i| i.name.as_deref())).unwrap_or_else(|| "Rellm".to_string())
    }

    fn short_name(&self) -> String {
        non_blank(self.server_info.as_ref().and_then(|i| i.short_name.as_deref()))
            .unwrap_or_else(|| self.display_name())
    }

    fn logo_url(&self) -> Option<String> {
        self.server_info
            .as_ref()
            .and_then(|i| i.logo.as_ref())
            .and_then(|l| l.square_media_id.as_ref())
            .map(|id| format!("/media/{}", id))
    }
}

fn non_blank(value: Option<&str>) -> Option<String> {
    value.map(str::trim).filter(|v| !v.is_empty()).map(str::to_string)
}

// `index.html` is read from disk (the server's own copy, else the monorepo checkout's, for local dev) and kept for a few
// seconds, not for the life of the process: the shell names its stylesheets and scripts by content hash
// (`spa_cache::version_asset_urls`), and the files can be replaced under a running server (the Linux updater does), so
// the references have to follow them. (A request that still names the old version gets the new bytes, never stored.)
const INDEX_TEMPLATE_TTL: Duration = Duration::from_secs(10);

lazy_static! {
    static ref INDEX_TEMPLATE: RwLock<Option<(Instant, String)>> = RwLock::new(None);
    /// Held while the template is reloaded, so requests that find it expired together don't each reload it.
    static ref INDEX_RELOAD: tokio::sync::Mutex<()> = tokio::sync::Mutex::new(());
}

/// The cached template, if there is one and it is younger than `INDEX_TEMPLATE_TTL` (or, with `stale_ok`, whatever age).
async fn cached_index_template(stale_ok: bool) -> Option<String> {
    INDEX_TEMPLATE
        .read()
        .await
        .as_ref()
        .filter(|(loaded, _)| stale_ok || loaded.elapsed() < INDEX_TEMPLATE_TTL)
        .map(|(_, body)| body.clone())
}

async fn index_template() -> Option<RellmResponder> {
    let body = match cached_index_template(false).await {
        Some(body) => body,
        None => {
            // One request reloads; the rest wait for it, then find the fresh copy.
            let _reloading = INDEX_RELOAD.lock().await;
            match cached_index_template(false).await {
                Some(body) => body,
                None => {
                    let read = std::fs::read_to_string("opt/elm_web/index.html")
                        .or_else(|_| std::fs::read_to_string("../frontends/elm-spa/public/index.html"));
                    match read {
                        Ok(body) => {
                            // Its stylesheets and scripts get `?v=<content hash>` URLs, which `spa_cache` serves
                            // cached for a year.
                            let body = spa_cache::version_asset_urls(&body).await;
                            *INDEX_TEMPLATE.write().await = Some((Instant::now(), body.clone()));
                            body
                        }
                        // A failed reload (the file mid-replacement) keeps serving the last good shell.
                        Err(_) => cached_index_template(true).await?,
                    }
                }
            }
        }
    };
    Some(RellmResponder { inner: body, content_type: ContentType::HTML })
}


/// The first line of `text`, escaped for use as a double- or single-quoted HTML attribute value (`<meta
/// property="og:title" content="…" />`) or as element text (`<title>…</title>`).
///
/// Everything that ends up in a page's `<head>` from a `RellmSummary` goes through this, and most of it is
/// user-controlled (post titles and content, usernames, bios, and text from other networks). It has to escape
/// `&`, `<`, `>`, `"` and `'`: HTML has no backslash escape, so a `"` turned into `\"` still ends the attribute,
/// and the rest of the text then parses as markup -- `" /><script>…</script>` in a post title was a script that ran
/// for every visitor of that post's URL.
pub fn meta_text(text: &str) -> String {
    text.split('\n')
        .next()
        .unwrap_or("")
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}

/// Per-request facts a link preview needs beyond its `RellmSummary`: where the page lives (crawlers need *absolute*
/// `og:image`/`og:url` URLs -- iMessage, Slack, Discord and Mastodon all ignore a relative `/media/ID`) and what the
/// site is called (`og:site_name`, kept out of `og:title`).
#[derive(Clone, Debug)]
pub struct PreviewContext {
    /// `https://host` (no trailing slash) -- the request's own host, so subdomains and custom domains preview as
    /// themselves.
    pub origin: String,
    /// The request path, as the browser sent it.
    pub path: String,
    pub site_name: String,
}

impl PreviewContext {
    pub fn new(host: &rocket::http::uri::Host<'_>, path: &str, site_name: &str) -> Self {
        PreviewContext {
            origin: origin_for_host(host.domain().as_ref(), host.port()),
            path: path.to_string(),
            site_name: site_name.to_string(),
        }
    }
}

/// `https://domain`, except `http://` (and the port kept) for local development hosts -- Rocket can't see the scheme
/// behind a TLS-terminating proxy, and every real deployment is https.
pub fn origin_for_host(domain: &str, port: Option<u16>) -> String {
    let local = domain == "localhost"
        || domain.ends_with(".localhost")
        || domain.parse::<std::net::IpAddr>().is_ok();
    match port {
        Some(port) if local => format!("http://{}:{}", domain, port),
        _ if local => format!("http://{}", domain),
        _ => format!("https://{}", domain),
    }
}

/// A link to `origin` + `path` when `path` is site-relative; anything else (already absolute) is left alone.
fn absolute_url(origin: &str, path: &str) -> String {
    if path.starts_with('/') && !path.starts_with("//") {
        format!("{}{}", origin, path)
    } else {
        path.to_string()
    }
}

/// `og:title`: the page's title without the trailing `| Site Name` (that is `og:site_name`), and with the remaining
/// `|` separators as dashes -- iMessage showed only the text after the last `|` ("Bull City | Social" -> "Social")
/// as the whole title of a link.
pub fn og_title(title: &str, site_name: &str) -> String {
    let suffix = format!(" | {}", site_name);
    let without_site = match title.strip_suffix(&suffix) {
        Some(rest) if !rest.is_empty() => rest,
        _ => title,
    };
    without_site.replace(" | ", " \u{2013} ")
}

/// The link-preview summary shown for the SPA's home page.
pub fn index_summary(server_name: &str, server_logo: Option<String>) -> Option<RellmSummary> {
    Some(RellmSummary {
        title: Some(server_name.to_string()),
        description: None,
        image: server_logo.or(Some("/favicon.png".to_string())),
    })
}

/// Render a page of the Elm SPA. Interpolates `RellmSummary` data into the `<title/>`,
/// `<meta property="og:title"/>`, etc. tags of `frontends/elm-spa/public/index.html`'s `<head>`. Elm is a true SPA,
/// so every route serves the same `index.html`; only the link-preview tags differ.
pub async fn render_elm_index(
    summary: Option<RellmSummary>,
    context: &PreviewContext,
) -> CacheResponse<Result<RellmResponder, Status>> {
    let mut template = index_template().await;
    match (summary, template.as_mut()) {
        (Some(summary), Some(template)) => {
            if let Some(title) = summary.title {
                // `og:title` first: the page's own text is inserted by each step, so a post titled
                // "Rellm Social Link" must not be found by a later step's marker search.
                template.inner = template.inner.replacen(
                    "Rellm Social Link",
                    &meta_text(&og_title(&title, &context.site_name)),
                    1,
                );
                template.inner = template.inner.replacen(
                    "<title>Rellm</title>",
                    &format!("<title>{}</title>", meta_text(&title)),
                    1,
                );
            }

            let description = meta_text(&summary.description.unwrap_or_default());
            template.inner = template
                .inner
                .replacen(
                    "A link from a fediverse community with events, posts, and realtime chat",
                    &description,
                    1,
                )
                // The plain `<meta name="description">` (what search engines and non-OpenGraph crawlers read).
                .replacen(
                    "Rellm is a decentralized, federated, easy-to-deploy social network built in Rust and gRPC, with an Elm web frontend.",
                    &description,
                    1,
                );

            let mut tags = String::new();
            if let Some(image) = &summary.image {
                tags.push_str(&format!(
                    "<meta property=\"og:image\" content=\"{}\"/>",
                    meta_text(&absolute_url(&context.origin, image))
                ));
            }
            tags.push_str(&format!(
                "<meta property=\"og:site_name\" content=\"{}\"/>\
                 <meta property=\"og:url\" content=\"{}\"/>\
                 <meta property=\"og:type\" content=\"website\"/>\
                 <meta name=\"twitter:card\" content=\"{}\"/>",
                meta_text(&context.site_name),
                meta_text(&absolute_url(&context.origin, &context.path)),
                if summary.image.is_some() { "summary_large_image" } else { "summary" },
            ));
            template.inner = template.inner.replacen(
                "<meta property=\"og:image\" content=\"/favicon.png\" />",
                &tags,
                1,
            );
        }
        _ => (),
    };
    // `no-cache`: always ask (a `304` when unchanged), so a deploy -- or a CDN's idea of a browser TTL -- never keeps
    // an old shell (and with it the old versioned asset URLs) around.
    CacheResponse::no_cache(template.map_or(Err(Status::NotFound), Ok))
}
