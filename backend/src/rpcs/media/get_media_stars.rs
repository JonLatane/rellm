use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::media_stars;
use crate::models;
use crate::protos::*;

/// `own_hosts`: `stars::own_hosts`, by which an item of this very server is recognized.
pub fn get_media_stars(
    request: GetMediaStarsRequest,
    user: &Option<&models::User>,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<GetMediaStarsResponse, Status> {
    media_stars::media_stars(request, user, own_hosts, conn)
}
