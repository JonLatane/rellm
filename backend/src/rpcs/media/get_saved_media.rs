use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::media_stars;
use crate::models::{self, PostMark};
use crate::protos::*;

pub fn get_saved_media(
    request: GetSavedMediaRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<GetSavedMediaResponse, Status> {
    let (media, has_next_page) = media_stars::marked_media(PostMark::Save, request.page, user, conn)?;
    Ok(GetSavedMediaResponse { media, has_next_page })
}
