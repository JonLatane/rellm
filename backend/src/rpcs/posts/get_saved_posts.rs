use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

pub fn get_saved_posts(
    request: GetSavedPostsRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<GetSavedPostsResponse, Status> {
    let (posts, has_next_page) = stars::marked_posts(PostMark::Save, request.page, user, conn)?;
    Ok(GetSavedPostsResponse { posts, has_next_page })
}
