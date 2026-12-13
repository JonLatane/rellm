use diesel::Connection;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;

/// Unregisters a device token. Takes the same per-account lock as `register_apns_device` (which deletes and re-inserts the row), so
/// it runs wholly before or wholly after a registration -- never in the gap between its delete and its insert, where it would find
/// nothing to remove and report success while the registration then lands.
pub fn unregister_apns_device(
    request: UnregisterApnsDeviceRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let mut failure: Option<Status> = None;
    let outcome = conn.transaction::<(), diesel::result::Error, _>(|conn| {
        let step = (|| {
            models::lock_apns_devices_of(user.id, conn)?;
            models::delete_apns_device(user.id, &request.device_token, conn)
        })();
        step.map_err(|status| {
            failure = Some(status);
            diesel::result::Error::RollbackTransaction
        })
    });
    match (outcome, failure) {
        (_, Some(status)) => Err(status),
        (Err(_), None) => Err(Status::new(Code::Internal, "error_unregistering_apns_device")),
        (Ok(()), None) => Ok(()),
    }
}
