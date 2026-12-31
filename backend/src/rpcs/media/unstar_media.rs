use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::media_stars;
use crate::models::{self, PostMark};
use crate::protos::*;

/// `own_hosts`: `stars::own_hosts`, by which an item of this very server is recognized.
pub fn unstar_media(
    request: MediaStarRequest,
    user: &models::User,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<MediaStars, Status> {
    media_stars::mark_media(PostMark::Star, false, request, user, own_hosts, conn)
}
