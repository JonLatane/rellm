//! Redirects for the retired React/Tamagui (`/tamagui/...`) and Flutter (`/flutter/...`) web frontends: links shared
//! while those apps existed keep working by landing on the Elm SPA.
use lazy_static::lazy_static;
use rocket::{http::uri::Origin, response::Redirect, routes, Route};

use super::spa_path::SpaPath;

lazy_static! {
    pub static ref LEGACY_FRONTEND_REDIRECTS: Vec<Route> =
        routes![tamagui_home, tamagui_page, flutter_home, flutter_page];
}

/// `/tamagui/post/abc?x=1` -> `/post/abc?x=1`: the Tamagui and Elm apps shared one page structure, so the rest of the
/// URL (still percent-encoded, as the browser sent it) carries over untouched.
fn without_prefix(origin: &Origin<'_>, prefix: &str) -> String {
    let rest = origin.path().as_str().strip_prefix(prefix).unwrap_or("");
    let path = if rest.starts_with('/') { rest } else { "/" };
    match origin.query() {
        Some(query) => format!("{}?{}", path, query.as_str()),
        None => path.to_string(),
    }
}

#[rocket::get("/tamagui")]
fn tamagui_home() -> Redirect {
    Redirect::to("/")
}

#[rocket::get("/tamagui/<_rest..>", rank = 2)]
fn tamagui_page(_rest: SpaPath, origin: &Origin<'_>) -> Redirect {
    Redirect::to(without_prefix(origin, "/tamagui"))
}

#[rocket::get("/flutter")]
fn flutter_home() -> Redirect {
    Redirect::to("/")
}

/// Flutter's routes were client-side only and have no Elm equivalent, so everything under `/flutter` goes home.
#[rocket::get("/flutter/<_rest..>", rank = 2)]
fn flutter_page(_rest: SpaPath) -> Redirect {
    Redirect::to("/")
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
    }
}
