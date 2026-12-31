use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

/// The reverse of `star_post`: a signed-in user takes back their own star (never an anonymous one).
pub fn unstar_post(request: Post, user: &Option<&models::User>, conn: &mut PgPooledConnection) -> Result<Post, Status> {
    match user {
        Some(user) => stars::mark_post(PostMark::Star, false, request, user, conn),
        None => stars::star_anonymously(false, request, conn),
    }
}
