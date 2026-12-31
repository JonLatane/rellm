use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

pub fn unsave_post(request: Post, user: &models::User, conn: &mut PgPooledConnection) -> Result<Post, Status> {
    stars::mark_post(PostMark::Save, false, request, user, conn)
}
