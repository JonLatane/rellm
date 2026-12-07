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
//!   or a made-up number) is answered with the current file but `no-store`, so it can't plant the wrong bytes under
//!   a year-long cache entry (or any entry) -- mid-rollout, a request can reach a replica that has another build.
//!
//! A file's bytes, `ETag` and version always come from one read (`Snapshot`), so a file replaced in place -- the Linux
//! updater does -- is never served under another content's validator or version. `ETag`s are *weak*: the compression
//! fairing re-encodes the body (brotli, gzip, identity) without touching headers, so no single strong tag could be
//! right for all of them (and the `Vary: Accept-Encoding` every response here carries says the encoding matters).

use std::{collections::HashMap, io::Cursor, path::{Path, PathBuf}, sync::{Arc, Mutex}, time::{Duration, SystemTime}};

use ring::digest::{digest, SHA256};
use rocket::{
    http::{ContentType, Status},
    response::{self, Responder},
    Request, Response,
};

use crate::logic::if_none_match_matches;

/// `Cache-Control` for a file a browser must ask about every time.
pub const REVALIDATE: &str = "no-cache";
/// `Cache-Control` for a file at a URL that names its exact content.
pub const IMMUTABLE: &str = "public, max-age=31536000, immutable";
/// How long a file must have been unchanged before its URL is trusted for a year: one being written -- an update
/// extracting over the installed files -- can be read half-finished, and those bytes must not be pinned under their own
/// version. (Until then it is `no-cache`; the next change of the file is a new version anyway.)
const SETTLE: Duration = Duration::from_secs(5);

/// `Cache-Control` for a file requested at a version it doesn't have: the right bytes for the client's *request*, but
/// nothing may keep them under that URL.
pub const NO_STORE: &str = "no-store";

/// Where the server's own copy of the SPA lives (the Docker image), then the monorepo checkout's (local dev).
const DEPLOYED_DIR: &str = "opt/elm_web/";
const CHECKOUT_DIR: &str = "../frontends/elm-spa/public/";

/// A weak `ETag` for `bytes`: the start of their SHA-256 (weak because the body is re-encoded on its way out, see the
/// module doc).
pub fn content_etag(bytes: &[u8]) -> String {
    format!("W/\"{}\"", hex_prefix(bytes, 16))
}

/// The `v` in `?v=` for a file with this content.
pub fn content_version(bytes: &[u8]) -> String {
    hex_prefix(bytes, 6)
}

fn hex_prefix(bytes: &[u8], take: usize) -> String {
    hex(digest(&SHA256, bytes).as_ref(), take)
}

fn hex(digest: &[u8], take: usize) -> String {
    digest.iter().take(take).map(|byte| format!("{byte:02x}")).collect()
}

/// `(content_etag, content_version)` of `bytes` from a single pass over them.
fn fingerprint(bytes: &[u8]) -> (String, String) {
    let digest = digest(&SHA256, bytes);
    (format!("W/\"{}\"", hex(digest.as_ref(), 16)), hex(digest.as_ref(), 6))
}

/// Whether the request's `If-None-Match` names `etag` (weakly, as RFC 9110 requires -- a CDN that compresses a
/// response may turn a strong `ETag` into a weak one).
pub fn not_modified(request: &Request<'_>, etag: &str) -> bool {
    request.headers().get_one("If-None-Match").is_some_and(|header| if_none_match_matches(header, etag))
}

/// `response` (or a bodiless `304` if the client already has this version) with its `ETag`, `Cache-Control` and
/// `Vary: Accept-Encoding` (on the `304` too).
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
            .raw_header("Vary", "Accept-Encoding")
            .ok();
    }
    Response::build_from(response()?)
        .raw_header("ETag", etag.to_string())
        .raw_header("Cache-Control", cache_control)
        .raw_header("Vary", "Accept-Encoding")
        .ok()
}

/// One read of a file: the bytes and everything derived from them, kept together so what is served, its `ETag` and its
/// `?v=` version can never disagree. Valid while the file's length and modification time are unchanged.
#[derive(Clone)]
struct Snapshot {
    modified: Option<SystemTime>,
    len: u64,
    bytes: Arc<[u8]>,
    etag: String,
    version: String,
}

impl Snapshot {
    /// Whether the file has been unchanged for `SETTLE` (not one that is, or just was, being written).
    fn settled(&self) -> bool {
        self.modified.and_then(|modified| modified.elapsed().ok()).is_some_and(|age| age >= SETTLE)
    }
}

lazy_static! {
    static ref SNAPSHOTS: Mutex<HashMap<PathBuf, Snapshot>> = Mutex::new(HashMap::new());
}

/// The file's current snapshot, reading it only the first time (and again whenever it changes on disk).
async fn snapshot(path: &Path) -> Option<Snapshot> {
    let metadata = rocket::tokio::fs::metadata(path).await.ok()?;
    let (modified, len) = (metadata.modified().ok(), metadata.len());
    if let Some(known) = SNAPSHOTS.lock().ok()?.get(path) {
        if known.modified == modified && known.len == len {
            return Some(known.clone());
        }
    }
    let bytes = rocket::tokio::fs::read(path).await.ok()?;
    let (etag, version) = fingerprint(&bytes);
    let entry = Snapshot { modified, len, etag, version, bytes: Arc::from(bytes) };
    SNAPSHOTS.lock().ok()?.insert(path.to_path_buf(), entry.clone());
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
    bytes: Arc<[u8]>,
    content_type: ContentType,
    etag: String,
    cache_control: &'static str,
}

impl<'r> Responder<'r, 'static> for SpaAsset {
    fn respond_to(self, request: &'r Request<'_>) -> response::Result<'static> {
        validated(request, &self.etag, self.cache_control, || {
            Response::build()
                .header(self.content_type)
                .sized_body(self.bytes.len(), Cursor::new(self.bytes))
                .ok()
        })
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
    let known = snapshot(&path).await.ok_or(Status::NotFound)?;
    let content_type = path
        .extension()
        .and_then(|extension| extension.to_str())
        .and_then(ContentType::from_extension)
        .unwrap_or(ContentType::Binary);
    let cache_control = match version {
        None => REVALIDATE,
        // The URL names these exact bytes (they come from the same read as the version), and only a deployed copy
        // that has stopped changing is trusted for a year -- a dev checkout is edited under a running server, and an
        // update may still be writing the file.
        Some(v) if v == known.version && deployed && known.settled() => IMMUTABLE,
        Some(v) if v == known.version => REVALIDATE,
        // A request for a build this server doesn't have (a stale page, a replica mid-rollout, a made-up number).
        Some(_) => NO_STORE,
    };
    Ok(SpaAsset { bytes: known.bytes, content_type, etag: known.etag, cache_control })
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
            if let Some(known) = snapshot(&file).await {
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
        // Weak: the compression fairing re-encodes bodies, so no strong tag could be right for every encoding.
        assert!(content_etag(b"a").starts_with("W/\"") && content_etag(b"a").ends_with('"'));
        assert_eq!(content_version(b"a").len(), 12);
        assert_ne!(content_version(b"a"), content_version(b"b"));
    }

    /// Makes `path` look like it was last written a minute ago (a file has to have settled to be trusted for a year).
    fn backdate(path: &Path) {
        let file = std::fs::OpenOptions::new().write(true).open(path).unwrap();
        file.set_modified(SystemTime::now() - Duration::from_secs(60)).unwrap();
    }

    /// A scratch `public/` (with `style/a.css` and `app.js`, both settled) as the deployed copy, and an empty checkout.
    fn scratch(name: &str) -> (PathBuf, PathBuf) {
        let root = std::env::temp_dir().join(format!("rellm-spa-cache-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let deployed = root.join("deployed");
        std::fs::create_dir_all(deployed.join("style")).unwrap();
        std::fs::write(deployed.join("style/a.css"), "a { color: red }").unwrap();
        std::fs::write(deployed.join("app.js"), "console.log(1)").unwrap();
        backdate(&deployed.join("style/a.css"));
        backdate(&deployed.join("app.js"));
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

    /// Plain URLs revalidate; the current `?v=` of a deployed file is immutable; any other `?v=` (a stale page's, a
    /// replica's mid-rollout, or a made-up one) is answered with the current bytes but never stored; a dev checkout's
    /// files are never immutable; and a matching `If-None-Match` is a bodiless `304`. Every response says
    /// `Vary: Accept-Encoding`.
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
        let dirs_deployed = deployed.clone();
        let rocket = rocket::build().manage((deployed, checkout)).mount("/", rocket::routes![one]);
        let client = Client::tracked(rocket).await.unwrap();
        let cache = |response: &rocket::local::asynchronous::LocalResponse<'_>| {
            response.headers().get_one("Cache-Control").map(str::to_string)
        };

        let plain = client.get("/style/a.css").dispatch().await;
        assert_eq!((plain.status(), cache(&plain).as_deref(), plain.headers().get_one("ETag")), (Status::Ok, Some(REVALIDATE), Some(etag.as_str())));

        let versioned = client.get(format!("/style/a.css?v={current}")).dispatch().await;
        assert_eq!((versioned.status(), cache(&versioned).as_deref()), (Status::Ok, Some(IMMUTABLE)));

        assert_eq!(versioned.headers().get_one("Vary"), Some("Accept-Encoding"));
        assert_eq!(versioned.headers().get_one("Content-Type"), Some("text/css; charset=utf-8"));
        assert_eq!(versioned.into_string().await.as_deref(), Some("a { color: red }"));

        let stale = client.get("/style/a.css?v=000000000000").dispatch().await;
        assert_eq!((stale.status(), cache(&stale).as_deref()), (Status::Ok, Some(NO_STORE)));
        assert_eq!(stale.into_string().await.as_deref(), Some("a { color: red }"), "the bytes the server has");

        let dev_version = content_version(b"dev");
        let dev = client.get(format!("/style/dev.css?v={dev_version}")).dispatch().await;
        assert_eq!((dev.status(), cache(&dev).as_deref()), (Status::Ok, Some(REVALIDATE)), "a checkout's file is edited in place");

        // A CDN may hand the tag back strong or weak; either is the same content.
        for tag in [etag.clone(), etag.trim_start_matches("W/").to_string()] {
            let again = client.get("/style/a.css").header(Header::new("If-None-Match", tag)).dispatch().await;
            assert_eq!((again.status(), cache(&again).as_deref()), (Status::NotModified, Some(REVALIDATE)));
            assert_eq!(again.headers().get_one("Vary"), Some("Accept-Encoding"));
            assert!(again.into_string().await.unwrap_or_default().is_empty());
        }

        assert_eq!(client.get("/style/none.css").dispatch().await.status(), Status::NotFound);

        // The file replaced in place (the Linux updater does): the bytes, `ETag` and version all follow the new content,
        // and the old version is no longer immutable -- it can't pin the replacement's bytes for a year.
        let replacement = "a { color: blue; margin: 0 }";
        std::fs::write(dirs_deployed.join("style/a.css"), replacement).unwrap();
        let url = format!("/style/a.css?v={}", content_version(replacement.as_bytes()));
        // Just written (an update may still be writing it): the right URL, but not yet trusted for a year.
        let fresh = client.get(url.clone()).dispatch().await;
        assert_eq!((fresh.status(), cache(&fresh).as_deref()), (Status::Ok, Some(REVALIDATE)));
        assert_eq!(fresh.headers().get_one("ETag"), Some(content_etag(replacement.as_bytes()).as_str()));
        assert_eq!(fresh.into_string().await.as_deref(), Some(replacement));
        // Settled:
        backdate(&dirs_deployed.join("style/a.css"));
        let replaced = client.get(url).dispatch().await;
        assert_eq!((replaced.status(), cache(&replaced).as_deref()), (Status::Ok, Some(IMMUTABLE)));
        let old = client.get(format!("/style/a.css?v={current}")).dispatch().await;
        assert_eq!((old.status(), cache(&old).as_deref()), (Status::Ok, Some(NO_STORE)));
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
