use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

pub fn get_starred_posts(
    request: GetStarredPostsRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<GetStarredPostsResponse, Status> {
    let (posts, has_next_page) = stars::marked_posts(PostMark::Star, request.page, user, conn)?;
    Ok(GetStarredPostsResponse { posts, has_next_page })
}
