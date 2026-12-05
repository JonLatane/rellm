use rocket::{http::Status, State};
use rocket_cache_response::CacheResponse;

use super::{index_summary, render_elm_index, PreviewContext, RellmResponder, RocketState};

/// The "/" home page: the Elm SPA, with the server's name and logo as its link preview.
#[rocket::get("/")]
pub async fn main_index(
    state: &State<RocketState>,
    host: &rocket::http::uri::Host<'_>,
) -> CacheResponse<Result<RellmResponder, Status>> {
    let mut connection = state.pool.get().unwrap();
    let configuration = crate::web::subdomain_web::request_configuration(&mut connection, host);
    let server_info = configuration.server_info.unwrap_or_default();
    let server_name = server_info.name.clone().unwrap_or("Rellm".to_string());
    let server_logo = server_info
        .logo
        .clone()
        .unwrap_or_default()
        .square_media_id
        .map(|id| format!("/media/{}", id));
    render_elm_index(
        index_summary(&server_name, server_logo),
        &PreviewContext::new(host, "/", &server_name),
    )
    .await
}
