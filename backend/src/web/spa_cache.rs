//! Caching for the Elm SPA's own files: validators (`ETag` + `304`) for every one of them, and versioned URLs
//! (`/dist/elm.js?v=<hash>`) so the files that never change under a given URL can be cached for a year.
//!
//! Why: the files used to go out as `public, max-age=60`. A CDN in front (Cloudflare's default "Browser Cache TTL")
//! raises a short `max-age` to hours, and browsers -- the native app's web views among them -- then keep running a
//! previous deploy's web app for that long, even though the server (and the app talking to it) already changed.
//! Now:
//!
//! * The HTML shell (`index.html`, with its per-page link preview) and any asset fetched by a plain URL are
//!   `no-cache` with a content-hash `ETag`: a browser asks every time and gets a bodiless `304` when nothing changed,
//!   so a deploy shows up on the very next load, whatever a CDN does to `max-age`.
//! * The shell's own references to its stylesheets and scripts carry `?v=<hash of that file's content>`
//!   ([`version_asset_urls`]). When the version in the URL is the file's current one -- and the file is the deployed
//!   copy, not a dev checkout's -- the file is `public, max-age=31536000, immutable`: it can't change under that
//!   URL, and a new deploy's shell names a new one. A request whose version is *not* the current one (a stale page,
//!   or a made-up number) is answered with the current file but `no-cache`, so it can't plant the wrong bytes under
//!   a year-long cache entry.

use std::{collections::HashMap, path::{Path, PathBuf}, sync::Mutex, time::SystemTime};

use ring::digest::{digest, SHA256};
use rocket::{
    fs::NamedFile,
    http::Status,
    response::{self, Responder},
    Request, Response,
};

use crate::logic::if_none_match_matches;

/// `Cache-Control` for a file a browser must ask about every time.
pub const REVALIDATE: &str = "no-cache";
/// `Cache-Control` for a file at a URL that names its exact content.
pub const IMMUTABLE: &str = "public, max-age=31536000, immutable";

/// Where the server's own copy of the SPA lives (the Docker image), then the monorepo checkout's (local dev).
const DEPLOYED_DIR: &str = "opt/elm_web/";
const CHECKOUT_DIR: &str = "../frontends/elm-spa/public/";

/// A strong `ETag` for `bytes`: the start of their SHA-256.
pub fn content_etag(bytes: &[u8]) -> String {
    format!("\"{}\"", hex_prefix(bytes, 16))
}

/// The `v` in `?v=` for a file with this content.
pub fn content_version(bytes: &[u8]) -> String {
    hex_prefix(bytes, 6)
}

fn hex_prefix(bytes: &[u8], take: usize) -> String {
    digest(&SHA256, bytes).as_ref().iter().take(take).map(|byte| format!("{byte:02x}")).collect()
}

/// Whether the request's `If-None-Match` names `etag` (weakly, as RFC 9110 requires -- a CDN that compresses a
/// response may turn a strong `ETag` into a weak one).
pub fn not_modified(request: &Request<'_>, etag: &str) -> bool {
    request.headers().get_one("If-None-Match").is_some_and(|header| if_none_match_matches(header, etag))
}

/// `response` (or a bodiless `304` if the client already has this version) with its `ETag` and `Cache-Control`.
pub fn validated<'r>(
    request: &Request<'_>,
    etag: &str,
    cache_control: &'static str,
    response: impl FnOnce() -> response::Result<'r>,
) -> response::Result<'r> {
    if not_modified(request, etag) {
        return Response::build()
            .status(Status::NotModified)
            .raw_header("ETag", etag.to_string())
            .raw_header("Cache-Control", cache_control)
            .ok();
    }
    Response::build_from(response()?)
        .raw_header("ETag", etag.to_string())
        .raw_header("Cache-Control", cache_control)
        .ok()
}

/// What is known about one file's content, remembered while the file (its length and modification time) is unchanged.
#[derive(Clone)]
struct Hashed {
    modified: Option<SystemTime>,
    len: u64,
    etag: String,
    version: String,
}

lazy_static! {
    static ref HASHES: Mutex<HashMap<PathBuf, Hashed>> = Mutex::new(HashMap::new());
}

/// A file's `ETag` and `?v=` version, reading it only the first time (and again whenever it changes on disk).
async fn hashed(path: &Path) -> Option<Hashed> {
    let metadata = rocket::tokio::fs::metadata(path).await.ok()?;
    let (modified, len) = (metadata.modified().ok(), metadata.len());
    if let Some(known) = HASHES.lock().ok()?.get(path) {
        if known.modified == modified && known.len == len {
            return Some(known.clone());
        }
    }
    let bytes = rocket::tokio::fs::read(path).await.ok()?;
    let entry = Hashed { modified, len, etag: content_etag(&bytes), version: content_version(&bytes) };
    HASHES.lock().ok()?.insert(path.to_path_buf(), entry.clone());
    Some(entry)
}

/// Where `relative` (a path under the SPA's `public/`) is served from, and whether that's the deployed copy.
fn locate(deployed_dir: &Path, checkout_dir: &Path, relative: &Path) -> Option<(PathBuf, bool)> {
    let deployed = deployed_dir.join(relative);
    if deployed.is_file() {
        return Some((deployed, true));
    }
    let checkout = checkout_dir.join(relative);
    checkout.is_file().then_some((checkout, false))
}

/// One of the SPA's files, with the headers described in the module doc.
pub struct SpaAsset {
    file: NamedFile,
    etag: String,
    immutable: bool,
}

impl<'r> Responder<'r, 'static> for SpaAsset {
    fn respond_to(self, request: &'r Request<'_>) -> response::Result<'static> {
        let cache_control = if self.immutable { IMMUTABLE } else { REVALIDATE };
        validated(request, &self.etag, cache_control, || self.file.respond_to(request))
    }
}

/// `relative` under the SPA's `public/`, as requested with `version` (the `?v=` of the URL, if it had one).
pub async fn spa_asset(relative: &Path, version: Option<&str>) -> Result<SpaAsset, Status> {
    spa_asset_in(Path::new(DEPLOYED_DIR), Path::new(CHECKOUT_DIR), relative, version).await
}

async fn spa_asset_in(
    deployed_dir: &Path,
    checkout_dir: &Path,
    relative: &Path,
    version: Option<&str>,
) -> Result<SpaAsset, Status> {
    let (path, deployed) = locate(deployed_dir, checkout_dir, relative).ok_or(Status::NotFound)?;
    let known = hashed(&path).await.ok_or(Status::NotFound)?;
    let file = NamedFile::open(&path).await.map_err(|_| Status::NotFound)?;
    // Immutable only for the deployed copy (a dev checkout is edited under a running server) and only when the URL
    // names the content actually served.
    let immutable = deployed && version == Some(known.version.as_str());
    Ok(SpaAsset { file, etag: known.etag, immutable })
}

/// Files the shell references that must keep their plain URLs: the stylesheet is generated per server (and already
/// revalidates), and a service worker is updated by the browser comparing its bytes at that one URL.
const UNVERSIONED: [&str; 2] = ["/custom_css.css", "/service-worker.js"];

/// `html` with `?v=<content hash>` added to every `href="/….css"` / `src="/….js"` it has that names a file the server
/// has -- so a changed file is a new URL, and an unchanged one can be cached for a year.
pub async fn version_asset_urls(html: &str) -> String {
    version_asset_urls_in(Path::new(DEPLOYED_DIR), Path::new(CHECKOUT_DIR), html).await
}

async fn version_asset_urls_in(deployed_dir: &Path, checkout_dir: &Path, html: &str) -> String {
    let reference = regex::Regex::new(r#"(?P<attr>href|src)="(?P<path>/[^"?#\s]+\.(?:css|js))""#)
        .expect("a valid pattern");
    let mut versions: HashMap<String, String> = HashMap::new();
    for found in reference.captures_iter(html) {
        let path = found["path"].to_string();
        if versions.contains_key(&path) || UNVERSIONED.contains(&path.as_str()) {
            continue;
        }
        let relative = path.trim_start_matches('/');
        if let Some((file, _)) = locate(deployed_dir, checkout_dir, Path::new(relative)) {
            if let Some(known) = hashed(&file).await {
                versions.insert(path, known.version);
            }
        }
    }
    reference
        .replace_all(html, |found: &regex::Captures<'_>| match versions.get(&found["path"]) {
            Some(version) => format!(r#"{}="{}?v={}""#, &found["attr"], &found["path"], version),
            None => found[0].to_string(),
        })
        .into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn etags_and_versions_follow_content() {
        assert_eq!(content_etag(b"a"), content_etag(b"a"));
        assert_ne!(content_etag(b"a"), content_etag(b"b"));
        assert!(content_etag(b"a").starts_with('"') && content_etag(b"a").ends_with('"'));
        assert_eq!(content_version(b"a").len(), 12);
        assert_ne!(content_version(b"a"), content_version(b"b"));
    }

    /// A scratch `public/` (with `style/a.css` and `app.js`) as the deployed copy, and an empty checkout.
    fn scratch(name: &str) -> (PathBuf, PathBuf) {
        let root = std::env::temp_dir().join(format!("rellm-spa-cache-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let deployed = root.join("deployed");
        std::fs::create_dir_all(deployed.join("style")).unwrap();
        std::fs::write(deployed.join("style/a.css"), "a { color: red }").unwrap();
        std::fs::write(deployed.join("app.js"), "console.log(1)").unwrap();
        let checkout = root.join("checkout");
        std::fs::create_dir_all(&checkout).unwrap();
        (deployed, checkout)
    }

    #[rocket::async_test]
    async fn references_to_real_files_are_versioned_and_the_rest_left_alone() {
        let (deployed, checkout) = scratch("urls");
        let html = r#"<link href="/style/a.css"><script src="/app.js"></script><script src="/missing.js"></script>
            <link href="/custom_css.css"><a href="/style/a.css.html">x</a><script src="https://cdn.test/x.js"></script>"#;
        let versioned = version_asset_urls_in(&deployed, &checkout, html).await;
        let css = content_version(b"a { color: red }");
        let js = content_version(b"console.log(1)");
        assert!(versioned.contains(&format!(r#"href="/style/a.css?v={css}""#)), "{versioned}");
        assert!(versioned.contains(&format!(r#"src="/app.js?v={js}""#)), "{versioned}");
        assert!(versioned.contains(r#"src="/missing.js""#), "a file the server lacks keeps its URL");
        assert!(versioned.contains(r#"href="/custom_css.css""#), "the generated stylesheet keeps its URL");
        assert!(versioned.contains(r#"href="/style/a.css.html""#) && versioned.contains(r#"src="https://cdn.test/x.js""#));
    }

    /// Plain URLs revalidate; the current `?v=` of a deployed file is immutable; any other `?v=` (a stale page's, or a
    /// made-up one) is answered with the current bytes but never a year-long cache entry; a dev checkout's files are
    /// never immutable; and a matching `If-None-Match` is a bodiless `304`.
    #[rocket::async_test]
    async fn assets_are_cached_by_what_the_url_promises() {
        use rocket::{http::Header, local::asynchronous::Client};

        let (deployed, checkout) = scratch("assets");
        std::fs::create_dir_all(checkout.join("style")).unwrap();
        std::fs::write(checkout.join("style/dev.css"), "dev").unwrap();
        let current = content_version(b"a { color: red }");
        let etag = content_etag(b"a { color: red }");

        #[rocket::get("/<dir>/<name>?<v>")]
        async fn one(
            dirs: &rocket::State<(PathBuf, PathBuf)>,
            dir: &str,
            name: &str,
            v: Option<&str>,
        ) -> Result<SpaAsset, Status> {
            spa_asset_in(&dirs.0, &dirs.1, &Path::new(dir).join(name), v).await
        }
        let rocket = rocket::build().manage((deployed, checkout)).mount("/", rocket::routes![one]);
        let client = Client::tracked(rocket).await.unwrap();
        let cache = |response: &rocket::local::asynchronous::LocalResponse<'_>| {
            response.headers().get_one("Cache-Control").map(str::to_string)
        };

        let plain = client.get("/style/a.css").dispatch().await;
        assert_eq!((plain.status(), cache(&plain).as_deref(), plain.headers().get_one("ETag")), (Status::Ok, Some(REVALIDATE), Some(etag.as_str())));

        let versioned = client.get(format!("/style/a.css?v={current}")).dispatch().await;
        assert_eq!((versioned.status(), cache(&versioned).as_deref()), (Status::Ok, Some(IMMUTABLE)));

        let stale = client.get("/style/a.css?v=000000000000").dispatch().await;
        assert_eq!((stale.status(), cache(&stale).as_deref()), (Status::Ok, Some(REVALIDATE)));

        let dev_version = content_version(b"dev");
        let dev = client.get(format!("/style/dev.css?v={dev_version}")).dispatch().await;
        assert_eq!((dev.status(), cache(&dev).as_deref()), (Status::Ok, Some(REVALIDATE)), "a checkout's file is edited in place");

        let again = client.get("/style/a.css").header(Header::new("If-None-Match", format!("W/{etag}"))).dispatch().await;
        assert_eq!((again.status(), cache(&again).as_deref()), (Status::NotModified, Some(REVALIDATE)));
        assert!(again.into_string().await.unwrap_or_default().is_empty());

        assert_eq!(client.get("/style/none.css").dispatch().await.status(), Status::NotFound);
    }

    /// The shell's real `index.html`: its stylesheets and scripts are versioned, and nothing else about it changes.
    #[rocket::async_test]
    async fn the_real_index_html_is_only_versioned() {
        let index = Path::new(env!("CARGO_MANIFEST_DIR")).join("../frontends/elm-spa/public/index.html");
        let Ok(index) = std::fs::read_to_string(index) else {
            return; // built outside the monorepo
        };
        let public = Path::new(env!("CARGO_MANIFEST_DIR")).join("../frontends/elm-spa/public/");
        let versioned = version_asset_urls_in(Path::new("/nonexistent"), &public, &index).await;
        assert!(versioned.contains("src=\"/markdown.js?v="), "root scripts get a version");
        assert!(versioned.contains("href=\"/style/main.css?v="), "stylesheets get a version");
        assert!(versioned.contains("src=\"/vendor/marked.js?v="), "vendored scripts get a version");
        assert!(versioned.contains("href=\"/custom_css.css\""), "the generated stylesheet keeps its URL");
        let stripped = regex::Regex::new(r"\?v=[0-9a-f]{12}").unwrap().replace_all(&versioned, "").into_owned();
        assert_eq!(stripped, index);
    }
}
