use std::path::PathBuf;

use rocket::http::uri::Host;
use rocket::{get, post, response::Redirect, State};

use super::{configured_backend_domain, RocketState};

#[get("/<path..>")]
pub fn redirect_to_secure(state: &State<RocketState>, host: &Host<'_>, path: PathBuf) -> Redirect {
    let configured_backend_domain = configured_backend_domain(state, host);
    let redirect_url = format!(
        "https://{}/{}",
        configured_backend_domain,
        path.to_string_lossy()
    );
    // format!("Hello from {}. Redirecting to {}", domain, redirect_url)
    Redirect::to(redirect_url)
}

/// A gRPC-Web call to port 80. `308` rather than the pages' `303`, so the client repeats the very same `POST`.
#[post("/rellm.Rellm/<method>")]
pub fn redirect_grpc_to_secure(state: &State<RocketState>, host: &Host<'_>, method: &str) -> Redirect {
    Redirect::permanent(format!(
        "https://{}/rellm.Rellm/{}",
        configured_backend_domain(state, host),
        rocket::http::RawStr::new(method).percent_encode(),
    ))
}
