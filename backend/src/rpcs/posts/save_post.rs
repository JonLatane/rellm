use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

pub fn save_post(request: Post, user: &models::User, conn: &mut PgPooledConnection) -> Result<Post, Status> {
    stars::mark_post(PostMark::Save, true, request, user, conn)
}
