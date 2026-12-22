use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::policies;
use crate::rpcs::{get_current_user, get_server_configuration_proto};
use crate::{models, protos};

pub fn accept_policies(
    request: protos::AcceptPoliciesRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<protos::User, Status> {
    log::info!("AcceptPolicies called for user_id={}", user.id);
    let server_info = get_server_configuration_proto(conn)?.server_info.unwrap_or_default();
    policies::accept_policies(
        &server_info,
        user.id,
        request.privacy_policy_updated_at.as_ref(),
        request.media_policy_updated_at.as_ref(),
        conn,
    )?;
    get_current_user((), user, conn)
}
