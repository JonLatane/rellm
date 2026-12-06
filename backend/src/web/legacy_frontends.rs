//! Redirects for paths the Elm SPA used to be (or was never) served under: the retired React/Tamagui (`/tamagui/...`) and
//! Flutter (`/flutter/...`) web frontends, and the `/elm/...` mount the Elm SPA itself used to have. Links shared while
//! those existed keep working by landing on the same page at the root.
//!
//! `/elm/...` matters beyond old bookmarks: an *older* Rellm server sends a cross-server sign-in back to
//! `https://<this host>/elm/auth/from/...`.
use lazy_static::lazy_static;
use rocket::{http::uri::Origin, response::Redirect, routes, Route};


lazy_static! {
    pub static ref LEGACY_FRONTEND_REDIRECTS: Vec<Route> =
        routes![tamagui_home, tamagui_page, flutter_home, flutter_page, elm_home, elm_page];
}

/// `/tamagui/post/abc?x=1` -> `/post/abc?x=1`: the Tamagui and Elm apps shared one page structure, so the rest of the
/// URL (still percent-encoded, as the browser sent it) carries over untouched.
fn without_prefix(origin: &Origin<'_>, prefix: &str) -> String {
    let rest = origin.path().as_str().strip_prefix(prefix).unwrap_or("");
    // Rocket's router skips empty segments, so `/elm//evil.com` reaches these routes with `//evil.com` left over --
    // which a browser would read as a protocol-relative URL, making the redirect an open one. (`\` is read as `/`
    // by browsers too.) A real old link never starts with an empty segment, so collapse any leading run into one `/`.
    let tail = rest.trim_start_matches(|c| c == '/' || c == '\\');
    let path = format!("/{tail}");
    match origin.query() {
        Some(query) => format!("{}?{}", path, query.as_str()),
        None => path,
    }
}

#[rocket::get("/tamagui")]
fn tamagui_home(origin: &Origin<'_>) -> Redirect {
    Redirect::to(without_prefix(origin, "/tamagui"))
}

#[rocket::get("/tamagui/<_..>", rank = 2)]
fn tamagui_page(origin: &Origin<'_>) -> Redirect {
    Redirect::to(without_prefix(origin, "/tamagui"))
}

#[rocket::get("/flutter")]
fn flutter_home() -> Redirect {
    Redirect::to("/")
}

/// Flutter's routes were client-side only and have no Elm equivalent, so everything under `/flutter` goes home.
#[rocket::get("/flutter/<_..>", rank = 2)]
fn flutter_page() -> Redirect {
    Redirect::to("/")
}

#[rocket::get("/elm")]
fn elm_home(origin: &Origin<'_>) -> Redirect {
    Redirect::to(without_prefix(origin, "/elm"))
}

/// `/elm/auth/from/KEY?x=1` -> `/auth/from/KEY?x=1`, assets included (`/elm/dist/elm.js`, `/elm/custom_css.css`) for
/// pages an old `index.html` is still loading.
#[rocket::get("/elm/<_..>", rank = 2)]
fn elm_page(origin: &Origin<'_>) -> Redirect {
    Redirect::to(without_prefix(origin, "/elm"))
}

#[cfg(test)]
mod tests {
    use super::without_prefix;
    use rocket::http::uri::Origin;

    #[test]
    fn tamagui_urls_land_on_the_same_elm_path() {
        let go = |uri: &'static str| without_prefix(&Origin::parse(uri).unwrap(), "/tamagui");
        assert_eq!(go("/tamagui/post/abc"), "/post/abc");
        assert_eq!(go("/tamagui/g/short%20name/posts?x=1&y=2"), "/g/short%20name/posts?x=1&y=2");
        assert_eq!(go("/tamagui/"), "/");
        assert_eq!(go("/tamagui?tab=popular"), "/?tab=popular");
        assert_eq!(go("/tamagui"), "/");
    }

    /// A leading empty segment must never survive: `//host` in a `Location` header is a protocol-relative URL.
    #[test]
    fn the_target_never_starts_with_two_slashes() {
        let go = |uri: &'static str, prefix| without_prefix(&Origin::parse(uri).unwrap(), prefix);
        assert_eq!(go("/elm//evil.com/login", "/elm"), "/evil.com/login");
        assert_eq!(go("/elm////evil.com?x=1", "/elm"), "/evil.com?x=1");
        assert_eq!(go("/tamagui//evil.com/x", "/tamagui"), "/evil.com/x");
        assert_eq!(go("/elm//", "/elm"), "/");
    }

    #[test]
    fn elm_urls_land_on_the_same_path_at_the_root() {
        let go = |uri: &'static str| without_prefix(&Origin::parse(uri).unwrap(), "/elm");
        assert_eq!(go("/elm/auth/from/abc%2Bdef?start_path=%2Fposts"), "/auth/from/abc%2Bdef?start_path=%2Fposts");
        assert_eq!(go("/elm/~did:plc:x~y@bluesky"), "/~did:plc:x~y@bluesky");
        assert_eq!(go("/elm/"), "/");
    }

    #[test]
    fn the_redirect_routes_answer_with_the_right_locations() {
        use rocket::{http::Status, local::blocking::Client};
        let client = Client::tracked(rocket::build().mount("/", super::LEGACY_FRONTEND_REDIRECTS.clone())).unwrap();
        let location = |uri: &str| {
            let response = client.get(uri.to_string()).dispatch();
            assert_eq!(response.status(), Status::SeeOther, "{uri}");
            response.headers().get_one("Location").unwrap().to_string()
        };
        assert_eq!(location("/elm"), "/");
        assert_eq!(location("/elm/auth/from/abc?start_path=%2Fposts"), "/auth/from/abc?start_path=%2Fposts");
        assert_eq!(location("/elm/~did:plc:x~y@bluesky:"), "/~did:plc:x~y@bluesky:");
        assert_eq!(location("/tamagui/post/abc"), "/post/abc");
        assert_eq!(location("/tamagui?tab=popular"), "/?tab=popular");
        for uri in ["/elm//evil.com", "/elm//evil.com/login?x=1", "/tamagui//evil.com/x", "/tamagui///evil.com"] {
            assert!(!location(uri).starts_with("//"), "{uri} must not redirect off-site");
        }
        assert_eq!(location("/flutter/anything/here"), "/");
    }
}
