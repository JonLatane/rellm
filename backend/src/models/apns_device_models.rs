use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::apns_devices;

/// A native app install's Apple Push Notification service token, registered for one user -- see
/// `RegisterApnsDevice`'s own RPC doc comment.
#[derive(Debug, Queryable, Identifiable, Clone)]
#[diesel(table_name = apns_devices)]
pub struct ApnsDevice {
    pub id: i64,
    pub user_id: i64,
    pub device_token: String,
    pub bundle_id: String,
    pub sandbox: bool,
    pub created_at: SystemTime,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = apns_devices)]
pub struct NewApnsDevice {
    pub user_id: i64,
    pub device_token: String,
    pub bundle_id: String,
    pub sandbox: bool,
}

/// Registers `new_device`, or -- if `(user_id, device_token)` is already on file -- updates its bundle
/// and environment in place (a build moving between TestFlight and Xcode keeps its token string only
/// when it is the same environment, but re-registering on every launch must never be an error).
pub fn upsert_apns_device(new_device: &NewApnsDevice, conn: &mut PgPooledConnection) -> Result<ApnsDevice, Status> {
    insert_into(apns_devices::table)
        .values(new_device)
        .on_conflict((apns_devices::user_id, apns_devices::device_token))
        .do_update()
        .set((apns_devices::bundle_id.eq(&new_device.bundle_id), apns_devices::sandbox.eq(new_device.sandbox)))
        .get_result::<ApnsDevice>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_registering_apns_device"))
}

/// Unregisters `user_id`'s `device_token`. Not an error if no such row exists.
pub fn delete_apns_device(user_id: i64, device_token: &str, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(apns_devices::table.filter(apns_devices::user_id.eq(user_id)).filter(apns_devices::device_token.eq(device_token)))
        .execute(conn)
        .map_err(|_| Status::new(Code::Internal, "error_unregistering_apns_device"))?;
    Ok(())
}

/// Every device token of any of `user_ids` -- what a new-Message notification fans out to besides the
/// browsers' (see `web_push::notify_message_recipients`).
pub fn get_apns_devices_for_users(user_ids: &[i64], conn: &mut PgPooledConnection) -> Result<Vec<ApnsDevice>, Status> {
    if user_ids.is_empty() {
        return Ok(vec![]);
    }
    apns_devices::table
        .filter(apns_devices::user_id.eq_any(user_ids))
        .load::<ApnsDevice>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_apns_devices"))
}

/// Deletes one row by id: Apple said its token is dead (the app was uninstalled, or the token belongs to
/// another environment/app), so it stops being tried on every future notification.
pub fn delete_apns_device_by_id(id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(apns_devices::table.filter(apns_devices::id.eq(id)))
        .execute(conn)
        .map_err(|_| Status::new(Code::Internal, "error_pruning_apns_device"))?;
    Ok(())
}
