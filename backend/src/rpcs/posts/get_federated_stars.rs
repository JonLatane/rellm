use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::stars;
use crate::models;
use crate::protos::*;

/// `own_hosts`: `stars::own_hosts`, by which a post of this very server is recognized.
pub fn get_federated_stars(
    request: GetFederatedStarsRequest,
    user: &Option<&models::User>,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<GetFederatedStarsResponse, Status> {
    stars::federated_stars(request, user, own_hosts, conn)
}
