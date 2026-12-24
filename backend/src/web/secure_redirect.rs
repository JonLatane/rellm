use rocket::http::uri::{Host, Origin};
use rocket::{get, post, response::Redirect, State};

use super::{configured_backend_domain, RocketState};

/// The same address over HTTPS, query included.
fn secure_url(state: &State<RocketState>, host: &Host<'_>, origin: &Origin<'_>) -> String {
    format!("https://{}{}", configured_backend_domain(state, host), origin)
}

#[get("/<_..>")]
pub fn redirect_to_secure(state: &State<RocketState>, host: &Host<'_>, origin: &Origin<'_>) -> Redirect {
    Redirect::to(secure_url(state, host, origin))
}

/// A gRPC call to port 80 (any service's: `grpcurl` starts with reflection). `308` rather than the pages' `303`, so a
/// client that follows it repeats the very same `POST`.
#[post("/<_..>")]
pub fn redirect_grpc_to_secure(state: &State<RocketState>, host: &Host<'_>, origin: &Origin<'_>) -> Redirect {
    Redirect::permanent(secure_url(state, host, origin))
}
