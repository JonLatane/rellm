use rocket::{http::Status, State};
use rocket_cache_response::CacheResponse;

use super::{elm_web::home_page, RellmResponder, RocketState};

/// The unprefixed "/" home page: the Elm SPA, with the same link preview as `elm_web::elm_index`.
#[rocket::get("/")]
pub async fn main_index(
    state: &State<RocketState>,
    host: &rocket::http::uri::Host<'_>,
) -> CacheResponse<Result<RellmResponder, Status>> {
    home_page(state, host, "/").await
}
