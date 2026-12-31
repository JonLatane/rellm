use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models::{self, PostMark};
use crate::protos::*;

/// `own_hosts`: `stars::own_hosts`, by which a post of this very server is recognized.
pub fn unsave_federated_post(
    request: FederatedPostRequest,
    user: &models::User,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<FederatedPostStars, Status> {
    stars::mark_federated_post(PostMark::Save, false, request, user, own_hosts, conn)
}
