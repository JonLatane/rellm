//! `/.well-known/apple-app-site-association`: what lets iOS open a link to this server's pages in the native app (a *universal link*)
//! instead of Safari, and what lets a password manager (iCloud Keychain, 1Password, ...) offer this server's saved logins in the
//! app's sign-in form (`webcredentials`). The app side is its `applinks:<server host>` and `webcredentials:<server host>`
//! associated-domains entitlements; the two have to agree, or iOS silently keeps opening links in the browser and offering no
//! passwords. (Nothing is claimed until `APPLE_APP_IDS` is set: with it unset the file is a 404 and neither works.)
//!
//! Which apps may claim the links is **server-wide environment configuration**: `APPLE_APP_IDS`, a comma-separated list of
//! `<Apple Team ID>.<bundle ID>` (`ABCDE12345.org.rellm.app`). One server is normally one brand's app; list several if you ship more.
//! Unset, the file doesn't exist (404) and every link keeps opening in the browser.
//!
//! The paths are the ones the app has a screen for and that can't be mistaken for a username or a custom tab (the SPA serves
//! `/<username>` and custom tab paths, which iOS can't be told apart from by pattern): a post, an event, Messages, the home page
//! and the app's own top-level pages (`/events`, `/posts`, `/audio`, ...; a page the server's navigation has no tab for gets one
//! in the app). Everything else stays in the browser.

use rocket::{http::Status, response::content::RawJson, routes, Route};
use rocket_cache_response::CacheResponse;

/// The URL paths the native app opens (`AppRoute` on the app side parses the same ones). `/auth/app/*` is the end of a sign-in the app
/// started through the server's own web page (`/auth/to/...?app=1`, see the Federated Authentication section of `rellm.proto`): the
/// page's "Open the app" link carries a one-time sign-in code there. (The web app's own `/auth/from/*` is deliberately not claimed: its
/// secret is in the browser, not the app.)
pub const APP_LINK_PATHS: [&str; 15] = [
    "/post/*", "/event/*", "/messages", "/", "/events", "/posts", "/people", "/about", "/market", "/media", "/video", "/videos", "/audio",
    "/images", "/auth/app/*",
];

/// The pages of [`APP_LINK_PATHS`] that open in the app only as the bare page: with a query or fragment (a calendar view, a search, a
/// selected conversation) the link stays in the browser. (`/post/*`, `/event/*` and `/auth/app/*` are addresses of one thing, and the app
/// reads what it needs from the path.)
pub const STATEFUL_PAGES: [&str; 12] = [
    "/messages", "/", "/events", "/posts", "/people", "/about", "/market", "/media", "/video", "/videos", "/audio", "/images",
];

/// The fragments of the home page's address that name one media item (`https://<host>/#video-<id>`, a media menu's "Copy Link"), which
/// the app opens itself (`MediaLink` on the app side) -- unlike any other fragment there.
pub const MEDIA_LINK_FRAGMENTS: [&str; 4] = ["video-*", "track-*", "image-*", "media-*"];

/// The app IDs in `value` (the `APPLE_APP_IDS` variable): `TEAMID.bundle.id`, comma-separated. Anything that isn't shaped like one
/// is dropped, so a typo can't put garbage in a file Apple's CDN fetches.
pub fn parse_app_ids(value: &str) -> Vec<String> {
    let mut ids: Vec<String> = vec![];
    for id in value.split(',').map(str::trim).filter(|id| is_app_id(id)) {
        if !ids.iter().any(|known| known == id) {
            ids.push(id.to_string());
        }
    }
    ids
}

fn is_app_id(id: &str) -> bool {
    // A 10-character team ID, a dot, then a bundle identifier (letters, digits, hyphens and dots).
    let Some((team, bundle)) = id.split_once('.') else { return false };
    team.len() == 10
        && team.chars().all(|c| c.is_ascii_alphanumeric())
        && !bundle.is_empty()
        && bundle.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')
        && !bundle.starts_with('.')
        && !bundle.ends_with('.')
}

/// The association file for `app_ids`; `None` for none (nothing to associate).
pub fn build_association(app_ids: &[String]) -> Option<String> {
    if app_ids.is_empty() {
        return None;
    }
    // A page opens in the app as just that page: a link that selects something in it (a conversation, a message, a search or an order
    // in Messages; `?display=calendar&search_text=...` on Events or Posts; `#...`) stays in the browser, which can show it, since the app's
    // tabs don't restore that state -- except a link to one media item, which has a page of its own. (Components match in order, first
    // match wins, so the exclusions come first, and the media links before the home page's "any fragment" one.)
    let mut components: Vec<serde_json::Value> = vec![];
    for path in STATEFUL_PAGES {
        components.push(serde_json::json!({ "/": path, "?": "?*", "exclude": true }));
        if path == "/" {
            components.extend(MEDIA_LINK_FRAGMENTS.iter().map(|fragment| serde_json::json!({ "/": path, "#": fragment })));
        }
        components.push(serde_json::json!({ "/": path, "#": "?*", "exclude": true }));
    }
    components.extend(APP_LINK_PATHS.iter().map(|path| serde_json::json!({ "/": path })));
    let file = serde_json::json!({
        "applinks": { "details": [{ "appIDs": app_ids, "components": components }] },
        // Lets the apps' sign-in forms be filled from the password manager's saved logins for this server's host.
        "webcredentials": { "apps": app_ids }
    });
    serde_json::to_string_pretty(&file).ok().map(|json| format!("{}\n", json))
}

lazy_static! {
    pub static ref APPLE_APP_SITE_ASSOCIATION_PAGES: Vec<Route> = routes![apple_app_site_association];
}

/// What specs serve instead of `APPLE_APP_IDS` (the process environment is shared by every thread, so a spec must not edit it).
/// (Not Rocket managed state: a route that asks for `&State<T>` makes every server that doesn't manage it refuse to launch.)
#[cfg(test)]
static TEST_APP_IDS: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);

fn configured_app_ids() -> String {
    #[cfg(test)]
    if let Some(ids) = TEST_APP_IDS.lock().unwrap().clone() {
        return ids;
    }
    std::env::var("APPLE_APP_IDS").unwrap_or_default()
}

#[rocket::get("/.well-known/apple-app-site-association")]
fn apple_app_site_association() -> Result<CacheResponse<RawJson<String>>, Status> {
    let value = configured_app_ids();
    let app_ids = parse_app_ids(&value);
    // Served as `application/json` with no redirect, as Apple's CDN requires. An hour: it changes only when the operator does.
    build_association(&app_ids).map(|file| CacheResponse::public(RawJson(file), 3600)).ok_or(Status::NotFound)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn app_ids_are_parsed_and_malformed_ones_dropped() {
        assert_eq!(
            parse_app_ids(" ABCDE12345.org.rellm.app , ABCDE12345.org.rellm.jonline,ABCDE12345.org.rellm.app,nonsense,SHORT.org.x,ABCDE12345.,ABCDE12345.a b"),
            vec!["ABCDE12345.org.rellm.app".to_string(), "ABCDE12345.org.rellm.jonline".to_string()]
        );
        assert!(parse_app_ids("").is_empty());
    }

    #[test]
    fn the_file_names_the_apps_and_only_the_screens_the_app_has() {
        let file = build_association(&["ABCDE12345.org.rellm.app".to_string()]).unwrap();
        let parsed: serde_json::Value = serde_json::from_str(&file).unwrap();
        let details = &parsed["applinks"]["details"][0];
        assert_eq!(details["appIDs"], serde_json::json!(["ABCDE12345.org.rellm.app"]));
        assert_eq!(
            details["components"],
            serde_json::json!([
                { "/": "/messages", "?": "?*", "exclude": true },
                { "/": "/messages", "#": "?*", "exclude": true },
                { "/": "/", "?": "?*", "exclude": true },
                { "/": "/", "#": "video-*" },
                { "/": "/", "#": "track-*" },
                { "/": "/", "#": "image-*" },
                { "/": "/", "#": "media-*" },
                { "/": "/", "#": "?*", "exclude": true },
                { "/": "/events", "?": "?*", "exclude": true },
                { "/": "/events", "#": "?*", "exclude": true },
                { "/": "/posts", "?": "?*", "exclude": true },
                { "/": "/posts", "#": "?*", "exclude": true },
                { "/": "/people", "?": "?*", "exclude": true },
                { "/": "/people", "#": "?*", "exclude": true },
                { "/": "/about", "?": "?*", "exclude": true },
                { "/": "/about", "#": "?*", "exclude": true },
                { "/": "/market", "?": "?*", "exclude": true },
                { "/": "/market", "#": "?*", "exclude": true },
                { "/": "/media", "?": "?*", "exclude": true },
                { "/": "/media", "#": "?*", "exclude": true },
                { "/": "/video", "?": "?*", "exclude": true },
                { "/": "/video", "#": "?*", "exclude": true },
                { "/": "/videos", "?": "?*", "exclude": true },
                { "/": "/videos", "#": "?*", "exclude": true },
                { "/": "/audio", "?": "?*", "exclude": true },
                { "/": "/audio", "#": "?*", "exclude": true },
                { "/": "/images", "?": "?*", "exclude": true },
                { "/": "/images", "#": "?*", "exclude": true },
                { "/": "/post/*" },
                { "/": "/event/*" },
                { "/": "/messages" },
                { "/": "/" },
                { "/": "/events" },
                { "/": "/posts" },
                { "/": "/people" },
                { "/": "/about" },
                { "/": "/market" },
                { "/": "/media" },
                { "/": "/video" },
                { "/": "/videos" },
                { "/": "/audio" },
                { "/": "/images" },
                { "/": "/auth/app/*" }
            ])
        );
    }

    #[test]
    fn the_same_apps_may_fill_in_this_servers_saved_logins() {
        let ids = vec!["ABCDE12345.org.rellm.app".to_string(), "ABCDE12345.org.rellm.bullcity".to_string()];
        let parsed: serde_json::Value = serde_json::from_str(&build_association(&ids).unwrap()).unwrap();
        assert_eq!(parsed["webcredentials"], serde_json::json!({ "apps": ids }));
    }

    #[test]
    fn no_apps_means_no_file() {
        assert!(build_association(&[]).is_none());
    }

    #[rocket::async_test]
    async fn the_route_outranks_the_spa_catch_all_and_serves_json() {
        use rocket::local::asynchronous::Client;

        #[rocket::get("/<_path..>", rank = 20)]
        fn catch_all(_path: std::path::PathBuf) -> rocket::response::content::RawHtml<&'static str> {
            rocket::response::content::RawHtml("<html>the SPA</html>")
        }
        let rocket = rocket::build().mount("/", (*APPLE_APP_SITE_ASSOCIATION_PAGES).clone()).mount("/", rocket::routes![catch_all]);
        let client = Client::tracked(rocket).await.unwrap();

        *TEST_APP_IDS.lock().unwrap() = Some(String::new());
        assert_eq!(client.get("/.well-known/apple-app-site-association").dispatch().await.status(), Status::NotFound);

        *TEST_APP_IDS.lock().unwrap() = Some("ABCDE12345.org.rellm.app".to_string());
        let response = client.get("/.well-known/apple-app-site-association").dispatch().await;
        assert_eq!(response.status(), Status::Ok);
        assert_eq!(response.content_type().map(|t| t.to_string()), Some("application/json".to_string()));
        let body = response.into_string().await.unwrap();
        assert!(body.contains("ABCDE12345.org.rellm.app"), "{body}");
        *TEST_APP_IDS.lock().unwrap() = None;
    }
}
