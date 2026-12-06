use rocket::{fs::*, http::Status, routes, Route};
use rocket_cache_response::CacheResponse;
use std::path::*;

lazy_static! {
    pub static ref ELM_PAGES: Vec<Route> = routes![
        elm_root_style,
        elm_root_dist,
        elm_root_vendor,
        elm_root_markdown_js,
        elm_root_rellm_media_js,
        elm_root_rellm_video_js,
        elm_root_rellm_inbox_stream_js,
        elm_root_oauth_callback,
        elm_root_service_worker,
        super::elm_username_or_custom_tab::elm_username_or_custom_tab,
    ];
}

/// The Elm SPA is served at the server's *root*, and `index.html` references its assets at plain
/// `/style/*`, `/dist/elm.js`, `/vendor/*`, and `/markdown.js`, `/rellm-media.js`, `/rellm-video.js`,
/// `/rellm-inbox-stream.js`, which would otherwise only ever reach
/// `elm_username_or_custom_tab`'s `/<_..>` catch-all (there is no other root route for them). These routes
/// claim those paths first -- literal/mostly-literal routes outrank a bare `/<file..>` wildcard under Rocket's default
/// ranking.
#[rocket::get("/style/<file..>")]
async fn elm_root_style(
    file: PathBuf,
) -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(&Path::new("style").join(file)).await;
    CacheResponse::public(result, 60)
}

#[rocket::get("/dist/<file..>")]
async fn elm_root_dist(
    file: PathBuf,
) -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(&Path::new("dist").join(file)).await;
    CacheResponse::public(result, 60)
}

#[rocket::get("/vendor/<file..>")]
async fn elm_root_vendor(
    file: PathBuf,
) -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(&Path::new("vendor").join(file)).await;
    CacheResponse::public(result, 60)
}

#[rocket::get("/markdown.js")]
async fn elm_root_markdown_js() -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(Path::new("markdown.js")).await;
    CacheResponse::public(result, 60)
}

/// The players' shared rules (`public/rellm-media.js`), for the same reason as `elm_root_markdown_js`.
#[rocket::get("/rellm-media.js")]
async fn elm_root_rellm_media_js() -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(Path::new("rellm-media.js")).await;
    CacheResponse::public(result, 60)
}

/// The `<rellm-video>` player (`public/rellm-video.js`), for the same reason as `elm_root_markdown_js`.
#[rocket::get("/rellm-video.js")]
async fn elm_root_rellm_video_js() -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(Path::new("rellm-video.js")).await;
    CacheResponse::public(result, 60)
}

/// The Messages panel's inbox-stream client (`public/rellm-inbox-stream.js`), for the same reason as `elm_root_markdown_js`. Without
/// this route `index.html`'s script tag gets the SPA's HTML at root, the script is refused, `window.attachRellmInboxStreams` is
/// undefined, and the app dies at startup with a blank page.
#[rocket::get("/rellm-inbox-stream.js")]
async fn elm_root_rellm_inbox_stream_js() -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(Path::new("rellm-inbox-stream.js")).await;
    CacheResponse::public(result, 60)
}

/// The OAuth popup's `redirect_uri` target for every provider (Facebook/Threads/X Twitter/Mastodon --
/// see `public/index.html`'s `facebookLoginPopup` port and `public/oauth-callback.html`) -- computed
/// client-side as `window.location.origin + "/oauth-callback.html"`, so it needs its own route for the same reason
/// `elm_root_markdown_js`/etc do: without one, `/oauth-callback.html` falls through to
/// `elm_username_or_custom_tab`'s catch-all and gets misinterpreted as a username lookup.
#[rocket::get("/oauth-callback.html")]
async fn elm_root_oauth_callback() -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(Path::new("oauth-callback.html")).await;
    CacheResponse::public(result, 60)
}

/// The service worker script `index.html` registers for Web Push (see `Ports.subscribeToPush`'s
/// own doc comment) -- same reasoning as `elm_root_oauth_callback` just above: the browser
/// fetches this at the literal root `/service-worker.js`, which would otherwise fall through to `elm_username_or_custom_tab`'s
/// catch-all and get served `index.html` -- the wrong content (and MIME type: browsers refuse to
/// register a service worker whose script doesn't come back as JavaScript). Also load-bearing for
/// *scope*, not just content: a service worker's default max scope is everything at or below its
/// own script's own path, so this has to actually be served from `/` for it to be
/// able to control the whole origin.
#[rocket::get("/service-worker.js")]
async fn elm_root_service_worker() -> CacheResponse<Result<NamedFile, Status>> {
    let result = elm_asset(Path::new("service-worker.js")).await;
    CacheResponse::public(result, 60)
}

async fn elm_asset(relative: &Path) -> Result<NamedFile, Status> {
    match NamedFile::open(Path::new("opt/elm_web/").join(relative)).await {
        Ok(file) => Ok(file),
        Err(_) => {
            match NamedFile::open(Path::new("../frontends/elm-spa/public/").join(relative)).await {
                Ok(file) => Ok(file),
                Err(_) => Err(Status::NotFound),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    /// The catch-all (`/<_..>`, rank 20) that serves `/username`, `/~short`, custom tabs and `/auth/from/...` must be in
    /// `ELM_PAGES`: nothing else registers it, and without it those direct links 404.
    #[test]
    fn the_spa_catch_all_is_registered() {
        assert!(
            super::ELM_PAGES.iter().any(|route| route.method == rocket::http::Method::Get
                && route.uri.path() == "/<_..>"
                && route.rank == 20),
            "ELM_PAGES lacks the `/<_..>` catch-all (elm_username_or_custom_tab)"
        );
    }

    /// `index.html` loads its top-level scripts from `/x.js` -- a path only an
    /// `elm_root_*` route above serves (anything else gets the SPA's HTML, the script is refused, and the app dies at startup with a
    /// blank page). So every top-level script `index.html` references needs such a route, *registered* in `ELM_PAGES`.
    #[test]
    fn every_top_level_script_index_html_loads_has_a_root_route() {
        let index = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../frontends/elm-spa/public/index.html");
        let Ok(index) = std::fs::read_to_string(index) else {
            return; // built outside the monorepo (no frontend checkout to read)
        };
        let needle = "<script src=\"/";
        let mut checked = 0;
        for (at, _) in index.match_indices(needle) {
            let rest = &index[at + needle.len()..];
            let name = rest.split(['"', '\'']).next().unwrap_or("");
            if name.ends_with(".js") && !name.contains('/') {
                checked += 1;
                let path = format!("/{name}");
                assert!(
                    super::ELM_PAGES.iter().any(|route| route.method == rocket::http::Method::Get && route.uri.path() == path.as_str()),
                    "index.html loads {path} but ELM_PAGES has no GET route for it: add an `elm_root_*` route and register it in ELM_PAGES"
                );
            }
        }
        assert!(checked >= 4, "expected to find index.html's top-level scripts, found {checked}");
    }
}
