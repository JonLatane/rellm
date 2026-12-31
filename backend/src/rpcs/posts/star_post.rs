use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

/// A signed-in user's star is a row of their own; anyone else's only adds to the post's anonymous count. See `logic::stars`.
pub fn star_post(request: Post, user: &Option<&models::User>, conn: &mut PgPooledConnection) -> Result<Post, Status> {
    match user {
        Some(user) => stars::mark_post(PostMark::Star, true, request, user, conn),
        None => stars::star_anonymously(true, request, conn),
    }
}
