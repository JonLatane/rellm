use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;

/// `GetInbox`: the caller's whole Inbox in one call -- see `inbox.proto` and `logic::inbox::snapshot`. *Authenticated.* Needs no
/// permission of its own: the parts a user may not read come back empty.
pub fn get_inbox(
    _request: GetInboxRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Inbox, Status> {
    crate::logic::inbox::snapshot(user, conn)
}
