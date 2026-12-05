use rocket::http::Status;
use rocket_cache_response::CacheResponse;

use super::{rellm_path_responder, RellmResponder, RellmSummary};

/// Strips the `/elm` prefix (if the request path is under it) so route handlers that derive meaning from path
/// segments (e.g. extracting a post/user/group id by index) can be written once, assuming no prefix -- otherwise
/// everything under "/elm" resolves one segment off from what it should.
///
/// The Elm SPA is served both unprefixed ("/") and under "/elm" (see `SPA_PAGES` in `spa_pages.rs`).
pub fn strip_spa_prefix(path: &str) -> String {
    match path.strip_prefix("/elm") {
        Some(rest) if rest.is_empty() => "/".to_string(),
        Some(rest) if rest.starts_with('/') => rest.to_string(),
        _ => path.to_string(),
    }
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
    /// The request path, as the browser sees it (including any `/elm` prefix).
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

/// The link-preview summary shown for the SPA's home page. Shared so the "/" and "/elm" home routes render
/// identical text.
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
pub async fn spa_web_path(
    summary: Option<RellmSummary>,
    context: &PreviewContext,
) -> CacheResponse<Result<RellmResponder, Status>> {
    let mut template = rellm_path_responder(
        "elm_web/index.html",
        "opt/elm_web/index.html",
        "../frontends/elm-spa/public/index.html",
    )
    .await;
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
    CacheResponse::public(template.map_or(Err(Status::NotFound), Ok), 60)
}
