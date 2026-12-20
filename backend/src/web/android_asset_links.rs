//! `/.well-known/assetlinks.json`: what lets Android open a link to this server's pages in the native app (an *App Link*) instead of
//! the browser, and lets a password manager fill the app's sign-in form with this server's saved logins (`get_login_creds`). The app
//! side is its manifest's `android:autoVerify="true"` intent filter for the server's host; Android fetches this file when the app is installed, and only a package whose signing certificate is listed here is
//! verified -- the two have to agree, or Android silently keeps opening links in the browser.
//!
//! Which apps may claim the links is **server-wide environment configuration**: `ANDROID_APP_LINKS`, a comma-separated list of
//! `<package name>:<SHA-256 signing certificate fingerprint>` (`org.rellm.app:14:6D:E9:...`). Repeat a package for more than one
//! certificate (the Play App Signing key *and* the upload key, say). Unset, the file doesn't exist (404) and every link keeps opening
//! in the browser. The paths the app handles are declared in its manifest, not here.

use rocket::{http::Status, response::content::RawJson, routes, Route};
use rocket_cache_response::CacheResponse;

/// A package and the certificate fingerprints that may sign it, in the order they were first named.
#[derive(Debug, PartialEq, Eq)]
pub struct AppLink {
    pub package_name: String,
    pub fingerprints: Vec<String>,
}

/// The apps in `value` (the `ANDROID_APP_LINKS` variable). Anything that isn't shaped like a package and a SHA-256 fingerprint is
/// dropped, so a typo can't put garbage in a file Google's verifier fetches. Fingerprints are normalized to Android's own spelling
/// (upper-case hex pairs joined by colons), so one pasted without the colons, or in lower case, still matches.
pub fn parse_app_links(value: &str) -> Vec<AppLink> {
    let mut apps: Vec<AppLink> = vec![];
    for entry in value.split(',').map(str::trim) {
        let Some((package_name, fingerprint)) = entry.split_once(':') else { continue };
        let (package_name, Some(fingerprint)) = (package_name.trim(), normalize_fingerprint(fingerprint)) else { continue };
        if !is_package_name(package_name) {
            continue;
        }
        match apps.iter_mut().find(|app| app.package_name == package_name) {
            Some(app) if app.fingerprints.contains(&fingerprint) => {}
            Some(app) => app.fingerprints.push(fingerprint),
            None => apps.push(AppLink { package_name: package_name.to_string(), fingerprints: vec![fingerprint] }),
        }
    }
    apps
}

fn is_package_name(name: &str) -> bool {
    // Java-style: at least two dot-separated segments, each starting with a letter.
    let segments: Vec<&str> = name.split('.').collect();
    segments.len() >= 2
        && name.len() <= 155
        && segments.iter().all(|segment| {
            segment.chars().next().is_some_and(|c| c.is_ascii_alphabetic())
                && segment.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
        })
}

/// `AB:CD:...` (32 pairs) from a SHA-256 fingerprint written with or without colons, in either case.
fn normalize_fingerprint(raw: &str) -> Option<String> {
    let hex: String = raw.trim().chars().filter(|c| *c != ':').collect();
    if hex.len() != 64 || !hex.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let hex = hex.to_ascii_uppercase();
    Some(hex.as_bytes().chunks(2).map(|pair| std::str::from_utf8(pair).unwrap_or("")).collect::<Vec<_>>().join(":"))
}

/// The asset-links file for `apps`; `None` for none (nothing to associate).
pub fn build_asset_links(apps: &[AppLink]) -> Option<String> {
    if apps.is_empty() {
        return None;
    }
    let statements: Vec<serde_json::Value> = apps
        .iter()
        .map(|app| {
            serde_json::json!({
                // `handle_all_urls`: open this server's links in the app. `get_login_creds`: let the password manager (Google's,
                // 1Password, ...) offer this server's saved logins in the app's sign-in form, by host.
                "relation": ["delegate_permission/common.handle_all_urls", "delegate_permission/common.get_login_creds"],
                "target": {
                    "namespace": "android_app",
                    "package_name": app.package_name,
                    "sha256_cert_fingerprints": app.fingerprints,
                },
            })
        })
        .collect();
    serde_json::to_string_pretty(&statements).ok().map(|json| format!("{}\n", json))
}

lazy_static! {
    pub static ref ANDROID_ASSET_LINKS_PAGES: Vec<Route> = routes![assetlinks];
}

#[rocket::get("/.well-known/assetlinks.json")]
fn assetlinks() -> Result<CacheResponse<RawJson<String>>, Status> {
    let apps = parse_app_links(&std::env::var("ANDROID_APP_LINKS").unwrap_or_default());
    // Served as `application/json` with no redirect, as Google's verifier requires. An hour: it changes only when the operator does.
    build_asset_links(&apps).map(|file| CacheResponse::public(RawJson(file), 3600)).ok_or(Status::NotFound)
}

#[cfg(test)]
mod tests {
    use super::*;

    const FP: &str = "14:6D:E9:83:C5:73:06:B8:7E:3E:1D:DC:1A:7B:33:25:9B:45:29:6A:0B:5C:76:31:AC:11:5C:1C:8A:5E:E5:71";

    #[test]
    fn apps_are_parsed_normalized_and_malformed_ones_dropped() {
        let lower_no_colons = FP.replace(':', "").to_lowercase();
        let value = format!(
            " org.rellm.app:{FP} , org.rellm.app:{lower_no_colons},org.rellm.jonline:{FP},nonsense,single:{FP},1bad.pkg:{FP},org.rellm.app:ABCD,org.rellm.app:{}",
            "G".repeat(64)
        );
        let apps = parse_app_links(&value);
        assert_eq!(
            apps,
            vec![
                AppLink { package_name: "org.rellm.app".into(), fingerprints: vec![FP.into()] },
                AppLink { package_name: "org.rellm.jonline".into(), fingerprints: vec![FP.into()] },
            ]
        );
        assert!(parse_app_links("").is_empty());
    }

    #[test]
    fn a_package_can_name_several_certificates() {
        let other = "AA:".repeat(31) + "AA";
        let apps = parse_app_links(&format!("org.rellm.app:{FP},org.rellm.app:{other}"));
        assert_eq!(apps.len(), 1);
        assert_eq!(apps[0].fingerprints, vec![FP.to_string(), other]);
    }

    #[test]
    fn the_file_is_the_standard_statement_list() {
        let file = build_asset_links(&parse_app_links(&format!("org.rellm.app:{FP}"))).unwrap();
        let parsed: serde_json::Value = serde_json::from_str(&file).unwrap();
        assert_eq!(
            parsed[0]["relation"],
            serde_json::json!(["delegate_permission/common.handle_all_urls", "delegate_permission/common.get_login_creds"])
        );
        assert_eq!(parsed[0]["target"]["namespace"], "android_app");
        assert_eq!(parsed[0]["target"]["package_name"], "org.rellm.app");
        assert_eq!(parsed[0]["target"]["sha256_cert_fingerprints"], serde_json::json!([FP]));
    }

    #[test]
    fn no_apps_means_no_file() {
        assert!(build_asset_links(&[]).is_none());
    }

    #[rocket::async_test]
    async fn the_route_outranks_the_spa_catch_all_and_serves_json() {
        use rocket::local::asynchronous::Client;

        #[rocket::get("/<_path..>", rank = 20)]
        fn catch_all(_path: std::path::PathBuf) -> rocket::response::content::RawHtml<&'static str> {
            rocket::response::content::RawHtml("<html>the SPA</html>")
        }
        let rocket = rocket::build().mount("/", (*ANDROID_ASSET_LINKS_PAGES).clone()).mount("/", rocket::routes![catch_all]);
        let client = Client::tracked(rocket).await.unwrap();

        // (The only spec that reads this variable, so setting it can't race another.)
        unsafe { std::env::remove_var("ANDROID_APP_LINKS") };
        assert_eq!(client.get("/.well-known/assetlinks.json").dispatch().await.status(), Status::NotFound);

        unsafe { std::env::set_var("ANDROID_APP_LINKS", format!("org.rellm.app:{FP}")) };
        let response = client.get("/.well-known/assetlinks.json").dispatch().await;
        assert_eq!(response.status(), Status::Ok);
        assert_eq!(response.content_type().map(|t| t.to_string()), Some("application/json".to_string()));
        let body = response.into_string().await.unwrap();
        assert!(body.contains("org.rellm.app"), "{body}");
        unsafe { std::env::remove_var("ANDROID_APP_LINKS") };
    }
}
