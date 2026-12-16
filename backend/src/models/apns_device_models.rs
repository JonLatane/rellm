use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::{apns_devices, user_refresh_tokens, users};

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
    /// The session (refresh token) that registered it: the registration goes when the session does. `None` for a row from before sessions were recorded.
    pub refresh_token_id: Option<i64>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = apns_devices)]
pub struct NewApnsDevice {
    pub user_id: i64,
    pub device_token: String,
    pub bundle_id: String,
    pub sandbox: bool,
    pub refresh_token_id: Option<i64>,
}

/// Registers `new_device`, or -- if `(user_id, device_token)` is already on file -- updates its bundle
/// and environment in place (a build moving between TestFlight and Xcode keeps its token string only
/// when it is the same environment, but re-registering on every launch must never be an error). It is also bound to the registering session
/// (the row moves to the newest session that registers it), and a session that has ended meanwhile fails it as `Unauthenticated`.
pub fn upsert_apns_device(new_device: &NewApnsDevice, conn: &mut PgPooledConnection) -> Result<ApnsDevice, Status> {
    insert_into(apns_devices::table)
        .values(new_device)
        .on_conflict((apns_devices::user_id, apns_devices::device_token))
        .do_update()
        .set((
            apns_devices::bundle_id.eq(&new_device.bundle_id),
            apns_devices::sandbox.eq(new_device.sandbox),
            apns_devices::refresh_token_id.eq(new_device.refresh_token_id),
        ))
        .get_result::<ApnsDevice>(conn)
        .map_err(|e| match e {
            // The session was signed out between the request being authenticated and this write: nothing to register for.
            result::Error::DatabaseError(result::DatabaseErrorKind::ForeignKeyViolation, _) => Status::new(Code::Unauthenticated, "invalid_auth_token"),
            _ => Status::new(Code::Internal, "error_registering_apns_device"),
        })
}

/// Unregisters `user_id`'s `device_token`. Not an error if no such row exists.
pub fn delete_apns_device(user_id: i64, device_token: &str, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(apns_devices::table.filter(apns_devices::user_id.eq(user_id)).filter(apns_devices::device_token.eq(device_token)))
        .execute(conn)
        .map_err(|_| Status::new(Code::Internal, "error_unregistering_apns_device"))?;
    Ok(())
}

/// Locks the user and the session a device registration is made under (`FOR KEY SHARE`, in that order) for the rest of the transaction,
/// *before* anything else it writes. Signing a session out deletes its row and cascades to its registrations, and deleting an account
/// deletes the user row, which cascades to the sessions and from there to the registrations: taking the same locks in the same order
/// (user, then session, then device) means none of them can deadlock with a registration and abort -- a sign-out that would then leave
/// the session active, or an account deletion that fails after part of it was committed. A sign-out or deletion under way finishes
/// first, and a user or session that is already gone fails as `Unauthenticated`. `None` (no session known) locks only the user.
pub fn lock_session_for_device_registration(user_id: i64, session: Option<i64>, conn: &mut PgPooledConnection) -> Result<(), Status> {
    let internal = |_| Status::new(Code::Internal, "error_registering_device");
    let gone = || Status::new(Code::Unauthenticated, "invalid_auth_token");
    users::table.filter(users::id.eq(user_id)).select(users::id).for_key_share().first::<i64>(conn).optional().map_err(internal)?.ok_or_else(gone)?;
    let Some(session) = session else { return Ok(()) };
    user_refresh_tokens::table
        .filter(user_refresh_tokens::id.eq(session))
        .select(user_refresh_tokens::id)
        .for_key_share()
        .first::<i64>(conn)
        .optional()
        .map_err(internal)?
        .ok_or_else(gone)?;
    Ok(())
}

/// A device whose session has expired (but not yet been swept by `delete_expired_tokens`) is not notified, just as its access tokens no
/// longer work; one with no recorded session is a registration from before sessions were recorded.
macro_rules! session_still_live {
    ($table:ident) => {
        $table::refresh_token_id.is_null().or(dsl::exists(
            user_refresh_tokens::table
                .filter(user_refresh_tokens::id.nullable().eq($table::refresh_token_id))
                .filter(user_refresh_tokens::expires_at.is_null().or(user_refresh_tokens::expires_at.gt(dsl::now.nullable()))),
        ))
    };
}
pub(crate) use session_still_live;

/// Whether `bundle_id` may be registered or sent to, given `APNS_ALLOWED_BUNDLE_IDS` (comma-separated; unset or blank = any).
pub fn bundle_id_allowed(bundle_id: &str, allowed: Option<&str>) -> bool {
    let list: Vec<&str> = allowed.map(|a| a.split(',').map(str::trim).filter(|s| !s.is_empty()).collect()).unwrap_or_default();
    list.is_empty() || list.iter().any(|allowed| allowed.eq_ignore_ascii_case(bundle_id))
}

/// Every device token of any of `user_ids` -- what a new-Message notification fans out to besides the
/// browsers' (see `web_push::notify_message_recipients`).
pub fn get_apns_devices_for_users(user_ids: &[i64], conn: &mut PgPooledConnection) -> Result<Vec<ApnsDevice>, Status> {
    if user_ids.is_empty() {
        return Ok(vec![]);
    }
    apns_devices::table
        .filter(apns_devices::user_id.eq_any(user_ids))
        .filter(session_still_live!(apns_devices))
        .load::<ApnsDevice>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_apns_devices"))
        // (An operator who narrows `APNS_ALLOWED_BUNDLE_IDS` later also stops pushes to rows registered before.)
        .map(|devices| {
            let allowed = std::env::var("APNS_ALLOWED_BUNDLE_IDS").ok();
            devices.into_iter().filter(|d| bundle_id_allowed(&d.bundle_id, allowed.as_deref())).collect()
        })
}

/// Deletes the row only if it still says what it said when the push was sent (Apple said that token, for that bundle and
/// environment, is dead): the app re-registering a corrected bundle or environment in the meantime keeps the same row, and the
/// old refusal must not delete it. The device then stops being tried on every future notification.
pub fn delete_apns_device_if_unchanged(device: &ApnsDevice, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(
        apns_devices::table
            .filter(apns_devices::id.eq(device.id))
            .filter(apns_devices::device_token.eq(&device.device_token))
            .filter(apns_devices::bundle_id.eq(&device.bundle_id))
            .filter(apns_devices::sandbox.eq(device.sandbox)),
    )
    .execute(conn)
    .map_err(|_| Status::new(Code::Internal, "error_pruning_apns_device"))?;
    Ok(())
}

/// Takes a transaction-scoped advisory lock on `user_id`'s device list: registrations (and their trims) for one account run one
/// at a time, for as long as the enclosing transaction lasts.
pub fn lock_apns_devices_of(user_id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    sql_query("SELECT pg_advisory_xact_lock(hashtext($1))")
        .bind::<sql_types::Text, _>(format!("apns_devices:{user_id}"))
        .execute(conn)
        .map(|_| ())
        .map_err(|_| Status::new(Code::Internal, "error_registering_apns_device"))
}

/// Keeps at most `keep` devices for `user_id`: the least recently registered (lowest id: a registration is always a fresh row) beyond that go, never `except_token`
/// (the one being registered now). A reinstalled app registers a new token each time, so old ones pile up until Apple calls
/// them dead; this bounds what a notification to one user fans out to.
pub fn trim_apns_devices(user_id: i64, except_token: &str, keep: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    let ids: Vec<i64> = apns_devices::table
        .filter(apns_devices::user_id.eq(user_id))
        .filter(apns_devices::device_token.ne(except_token))
        .order(apns_devices::id.desc())
        .select(apns_devices::id)
        .offset((keep - 1).max(0))
        .load(conn)
        .map_err(|_| Status::new(Code::Internal, "error_trimming_apns_devices"))?;
    if !ids.is_empty() {
        delete(apns_devices::table.filter(apns_devices::id.eq_any(ids)))
            .execute(conn)
            .map_err(|_| Status::new(Code::Internal, "error_trimming_apns_devices"))?;
    }
    Ok(())
}
