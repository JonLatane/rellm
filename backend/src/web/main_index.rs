use super::*;
use rocket::{http::Status, State};

use super::RocketState;

use rocket_cache_response::CacheResponse;

/// The unprefixed "/" home page: the Elm SPA, with the same `RellmSummary` as
/// `elm_web::elm_index` (see `spa_web_path.rs`'s `index_summary`).
#[rocket::get("/")]
pub async fn main_index(
    state: &State<RocketState>,
    host: &rocket::http::uri::Host<'_>,
) -> CacheResponse<Result<RellmResponder, Status>> {
    let mut conn = state.pool.get().unwrap();
    let configuration = crate::web::subdomain_web::request_configuration(&mut conn, host);
    let server_info = configuration.server_info.unwrap_or_default();

    let server_name = server_info.name.clone().unwrap_or("Rellm".to_string());
    let server_logo = server_info
        .logo
        .clone()
        .unwrap_or_default()
        .square_media_id
        .map(|id| format!("/media/{}", id));
    spa_web_path(
        index_summary(&server_name, server_logo),
        &PreviewContext::new(host, "/", &server_name),
    )
    .await
}
