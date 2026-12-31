use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::media_stars;
use crate::models::{self, PostMark};
use crate::protos::*;

pub fn get_starred_media(
    request: GetStarredMediaRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<GetStarredMediaResponse, Status> {
    let (media, has_next_page) = media_stars::marked_media(PostMark::Star, request.page, user, conn)?;
    Ok(GetStarredMediaResponse { media, has_next_page })
}
