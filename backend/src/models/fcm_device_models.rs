use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::{fcm_devices, user_refresh_tokens};

/// A native Android app install's Firebase Cloud Messaging registration token, registered for one user -- see
/// `RegisterFcmDevice`'s own RPC doc comment. The Android twin of `ApnsDevice`.
#[derive(Debug, Queryable, Identifiable, Clone)]
#[diesel(table_name = fcm_devices)]
pub struct FcmDevice {
    pub id: i64,
    pub user_id: i64,
    pub registration_token: String,
    pub package_name: String,
    pub created_at: SystemTime,
    /// The session (refresh token) that registered it: the registration goes when the session does. `None` for a row from before sessions were recorded.
    pub refresh_token_id: Option<i64>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = fcm_devices)]
pub struct NewFcmDevice {
    pub user_id: i64,
    pub registration_token: String,
    pub package_name: String,
    pub refresh_token_id: Option<i64>,
}

/// Registers `new_device`, or -- if `(user_id, registration_token)` is already on file -- updates its package in place
/// (re-registering on every launch must never be an error). It is also bound to the registering session (the row moves to the newest session
/// that registers it), and a session that has ended meanwhile fails it as `Unauthenticated`.
pub fn upsert_fcm_device(new_device: &NewFcmDevice, conn: &mut PgPooledConnection) -> Result<FcmDevice, Status> {
    insert_into(fcm_devices::table)
        .values(new_device)
        .on_conflict((fcm_devices::user_id, fcm_devices::registration_token))
        .do_update()
        .set((fcm_devices::package_name.eq(&new_device.package_name), fcm_devices::refresh_token_id.eq(new_device.refresh_token_id)))
        .get_result::<FcmDevice>(conn)
        .map_err(|e| match e {
            // The session was signed out between the request being authenticated and this write: nothing to register for.
            result::Error::DatabaseError(result::DatabaseErrorKind::ForeignKeyViolation, _) => Status::new(Code::Unauthenticated, "invalid_auth_token"),
            _ => Status::new(Code::Internal, "error_registering_fcm_device"),
        })
}

/// Unregisters `user_id`'s `registration_token`. Not an error if no such row exists.
pub fn delete_fcm_device(user_id: i64, registration_token: &str, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(fcm_devices::table.filter(fcm_devices::user_id.eq(user_id)).filter(fcm_devices::registration_token.eq(registration_token)))
        .execute(conn)
        .map_err(|_| Status::new(Code::Internal, "error_unregistering_fcm_device"))?;
    Ok(())
}

/// Whether `package_name` may be registered or sent to, given `FCM_ALLOWED_PACKAGE_NAMES` (comma-separated; unset or blank = any).
pub fn package_name_allowed(package_name: &str, allowed: Option<&str>) -> bool {
    let list: Vec<&str> = allowed.map(|a| a.split(',').map(str::trim).filter(|s| !s.is_empty()).collect()).unwrap_or_default();
    list.is_empty() || list.iter().any(|allowed| allowed.eq_ignore_ascii_case(package_name))
}

/// Every registration token of any of `user_ids` -- what a new-Message notification fans out to besides the browsers' and the
/// iPhones' (see `web_push::notify_message_recipients`).
pub fn get_fcm_devices_for_users(user_ids: &[i64], conn: &mut PgPooledConnection) -> Result<Vec<FcmDevice>, Status> {
    if user_ids.is_empty() {
        return Ok(vec![]);
    }
    fcm_devices::table
        .filter(fcm_devices::user_id.eq_any(user_ids))
        .filter(super::apns_device_models::session_still_live!(fcm_devices))
        .load::<FcmDevice>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_fcm_devices"))
        // (An operator who narrows `FCM_ALLOWED_PACKAGE_NAMES` later also stops pushes to rows registered before.)
        .map(|devices| {
            let allowed = std::env::var("FCM_ALLOWED_PACKAGE_NAMES").ok();
            devices.into_iter().filter(|d| package_name_allowed(&d.package_name, allowed.as_deref())).collect()
        })
}

/// Deletes the row only if it still says what it said when the push was sent (FCM said that token is dead): the app
/// re-registering a corrected package in the meantime keeps the same row, and the old refusal must not delete it.
pub fn delete_fcm_device_if_unchanged(device: &FcmDevice, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(
        fcm_devices::table
            .filter(fcm_devices::id.eq(device.id))
            .filter(fcm_devices::registration_token.eq(&device.registration_token))
            .filter(fcm_devices::package_name.eq(&device.package_name)),
    )
    .execute(conn)
    .map_err(|_| Status::new(Code::Internal, "error_pruning_fcm_device"))?;
    Ok(())
}

/// Takes a transaction-scoped advisory lock on `user_id`'s Android device list: registrations (and their trims) for one account
/// run one at a time, for as long as the enclosing transaction lasts.
pub fn lock_fcm_devices_of(user_id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    sql_query("SELECT pg_advisory_xact_lock(hashtext($1))")
        .bind::<sql_types::Text, _>(format!("fcm_devices:{user_id}"))
        .execute(conn)
        .map(|_| ())
        .map_err(|_| Status::new(Code::Internal, "error_registering_fcm_device"))
}

/// Keeps at most `keep` devices for `user_id`: the least recently registered (lowest id) beyond that go, never `except_token`
/// (the one being registered now). A reinstalled app gets a new token each time, so old ones pile up until FCM calls them dead;
/// this bounds what a notification to one user fans out to.
pub fn trim_fcm_devices(user_id: i64, except_token: &str, keep: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    let ids: Vec<i64> = fcm_devices::table
        .filter(fcm_devices::user_id.eq(user_id))
        .filter(fcm_devices::registration_token.ne(except_token))
        .order(fcm_devices::id.desc())
        .select(fcm_devices::id)
        .offset((keep - 1).max(0))
        .load(conn)
        .map_err(|_| Status::new(Code::Internal, "error_trimming_fcm_devices"))?;
    if !ids.is_empty() {
        delete(fcm_devices::table.filter(fcm_devices::id.eq_any(ids)))
            .execute(conn)
            .map_err(|_| Status::new(Code::Internal, "error_trimming_fcm_devices"))?;
    }
    Ok(())
}
