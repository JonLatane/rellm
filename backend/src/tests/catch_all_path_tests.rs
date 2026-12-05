//! The Elm SPA's catch-all route (`web::elm_username_or_custom_tab`) must be reached by a short Bluesky post URL
//! whose final segment ends in `:` (`/~did:plc:…~rkey@bluesky:`): Rocket's `PathBuf` guard refuses such a segment, so
//! the catch-all declares its path as the unguarded `<_..>` and reads it from the request instead.

use rocket::{get, http::Status, local::blocking::Client, routes};

#[get("/<_..>", rank = 20)]
fn catch_all() -> &'static str {
    "spa"
}

#[test]
fn an_unguarded_catch_all_accepts_a_final_segment_ending_in_a_colon() {
    let client = Client::tracked(rocket::build().mount("/", routes![catch_all])).unwrap();
    for path in [
        "/~did:plc:wv5mhfadfpt6wmvoxedgqzyw~3mte7ozu3qc2s@bluesky:",
        "/~did:plc:wv5mhfadfpt6wmvoxedgqzyw~3mte7ozu3qc2s@bluesky",
        "/someuser",
        "/a/b/c",
    ] {
        let response = client.get(path).dispatch();
        assert_eq!(response.status(), Status::Ok, "{path}");
    }
}
