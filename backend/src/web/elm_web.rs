use rocket::{http::Status, routes, Route};
use std::path::*;

use super::spa_cache::{spa_asset, SpaAsset};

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
///
/// Every one of them is a `SpaAsset` (`spa_cache`): an `ETag` + `304`, `no-cache` by default, immutable at the
/// `?v=<content hash>` URLs the shell's own references carry -- hence each takes the optional `?<v>`.
#[rocket::get("/style/<file..>?<v>")]
async fn elm_root_style(file: PathBuf, v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(&Path::new("style").join(file), v).await
}

#[rocket::get("/dist/<file..>?<v>")]
async fn elm_root_dist(file: PathBuf, v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(&Path::new("dist").join(file), v).await
}

#[rocket::get("/vendor/<file..>?<v>")]
async fn elm_root_vendor(file: PathBuf, v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(&Path::new("vendor").join(file), v).await
}

#[rocket::get("/markdown.js?<v>")]
async fn elm_root_markdown_js(v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(Path::new("markdown.js"), v).await
}

/// The players' shared rules (`public/rellm-media.js`), for the same reason as `elm_root_markdown_js`.
#[rocket::get("/rellm-media.js?<v>")]
async fn elm_root_rellm_media_js(v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(Path::new("rellm-media.js"), v).await
}

/// The `<rellm-video>` player (`public/rellm-video.js`), for the same reason as `elm_root_markdown_js`.
#[rocket::get("/rellm-video.js?<v>")]
async fn elm_root_rellm_video_js(v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(Path::new("rellm-video.js"), v).await
}

/// The Messages panel's inbox-stream client (`public/rellm-inbox-stream.js`), for the same reason as `elm_root_markdown_js`. Without
/// this route `index.html`'s script tag gets the SPA's HTML at root, the script is refused, `window.attachRellmInboxStreams` is
/// undefined, and the app dies at startup with a blank page.
#[rocket::get("/rellm-inbox-stream.js?<v>")]
async fn elm_root_rellm_inbox_stream_js(v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(Path::new("rellm-inbox-stream.js"), v).await
}

/// The OAuth popup's `redirect_uri` target for every provider (Facebook/Threads/X Twitter/Mastodon --
/// see `public/index.html`'s `facebookLoginPopup` port and `public/oauth-callback.html`) -- computed
/// client-side as `window.location.origin + "/oauth-callback.html"`, so it needs its own route for the same reason
/// `elm_root_markdown_js`/etc do: without one, `/oauth-callback.html` falls through to
/// `elm_username_or_custom_tab`'s catch-all and gets misinterpreted as a username lookup.
#[rocket::get("/oauth-callback.html?<v>")]
async fn elm_root_oauth_callback(v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(Path::new("oauth-callback.html"), v).await
}

/// The service worker script `index.html` registers for Web Push (see `Ports.subscribeToPush`'s
/// own doc comment) -- same reasoning as `elm_root_oauth_callback` just above: the browser
/// fetches this at the literal root `/service-worker.js`, which would otherwise fall through to `elm_username_or_custom_tab`'s
/// catch-all and get served `index.html` -- the wrong content (and MIME type: browsers refuse to
/// register a service worker whose script doesn't come back as JavaScript). Also load-bearing for
/// *scope*, not just content: a service worker's default max scope is everything at or below its
/// own script's own path, so this has to actually be served from `/` for it to be
/// able to control the whole origin.
#[rocket::get("/service-worker.js?<v>")]
async fn elm_root_service_worker(v: Option<&str>) -> Result<SpaAsset, Status> {
    elm_asset(Path::new("service-worker.js"), v).await
}

/// One of the SPA's files (`spa_cache` has the caching rules); `version` is the request's `?v=`.
async fn elm_asset(relative: &Path, version: Option<&str>) -> Result<SpaAsset, Status> {
    spa_asset(relative, version).await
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
