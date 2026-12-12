use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;

pub fn unregister_apns_device(
    request: UnregisterApnsDeviceRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    models::delete_apns_device(user.id, &request.device_token, conn)
}
