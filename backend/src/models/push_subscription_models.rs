use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models::apns_device_models::session_still_live;
use crate::schema::{apns_devices, fcm_devices, push_subscriptions, user_refresh_tokens};

#[derive(Debug, Queryable, Identifiable, Clone)]
#[diesel(table_name = push_subscriptions)]
pub struct PushSubscription {
    pub id: i64,
    pub user_id: i64,
    pub endpoint: String,
    pub p256dh_key: String,
    pub auth_key: String,
    pub created_at: SystemTime,
    /// The session (refresh token) that registered it: the subscription goes when the session does. `None` for a row from before sessions were recorded.
    pub refresh_token_id: Option<i64>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = push_subscriptions)]
pub struct NewPushSubscription {
    pub user_id: i64,
    pub endpoint: String,
    pub p256dh_key: String,
    pub auth_key: String,
    pub refresh_token_id: Option<i64>,
}

/// Registers `new_subscription`, or -- if `(user_id, endpoint)` is already on file -- updates its
/// keys in place. See `RegisterPushSubscription`'s own RPC doc comment on why re-registration
/// isn't an error.
pub fn upsert_push_subscription(
    new_subscription: &NewPushSubscription,
    conn: &mut PgPooledConnection,
) -> Result<PushSubscription, Status> {
    // A registration only moves the binding *forward*: sessions are numbered as they are made, so a delayed registration of an older, still-live
    // login arriving after a newer login registered the same endpoint cannot hand the row back to the older session (whose sign-out would then
    // be the one to remove it, or fail to). A row with no session yet takes any.
    insert_into(push_subscriptions::table)
        .values(new_subscription)
        .on_conflict((push_subscriptions::user_id, push_subscriptions::endpoint))
        .do_update()
        .set((
            // The keys go with the session they were made for: a late registration of an *older* session leaves the newer one's keys alone
            // (the row is bound to the newer session, and its keys must be the ones that session registered). A row with no session yet takes any.
            push_subscriptions::p256dh_key.eq(diesel::dsl::sql::<diesel::sql_types::Text>(
                "CASE WHEN excluded.refresh_token_id IS NULL OR push_subscriptions.refresh_token_id IS NULL OR excluded.refresh_token_id >= push_subscriptions.refresh_token_id THEN excluded.p256dh_key ELSE push_subscriptions.p256dh_key END",
            )),
            push_subscriptions::auth_key.eq(diesel::dsl::sql::<diesel::sql_types::Text>(
                "CASE WHEN excluded.refresh_token_id IS NULL OR push_subscriptions.refresh_token_id IS NULL OR excluded.refresh_token_id >= push_subscriptions.refresh_token_id THEN excluded.auth_key ELSE push_subscriptions.auth_key END",
            )),
            // Registering again is a new registration: the sessions pages show when it was made.
            // (Only when this registration is the one that wins the binding, like the keys: a late one of an older session changes nothing.)
            push_subscriptions::created_at.eq(diesel::dsl::sql::<diesel::sql_types::Timestamp>(
                "CASE WHEN excluded.refresh_token_id IS NULL OR push_subscriptions.refresh_token_id IS NULL OR excluded.refresh_token_id >= push_subscriptions.refresh_token_id THEN now() ELSE push_subscriptions.created_at END",
            )),
            // `GREATEST` ignores NULLs: a row with no session yet takes the new one, and the highest session number stays.
            push_subscriptions::refresh_token_id.eq(diesel::dsl::sql::<diesel::sql_types::Nullable<diesel::sql_types::Int8>>(
                "GREATEST(push_subscriptions.refresh_token_id, excluded.refresh_token_id)",
            )),
        ))
        .get_result::<PushSubscription>(conn)
        .map_err(|e| match e {
            // The session was signed out between the request being authenticated and this write: nothing to register for.
            result::Error::DatabaseError(result::DatabaseErrorKind::ForeignKeyViolation, _) => Status::new(Code::Unauthenticated, "invalid_auth_token"),
            _ => Status::new(Code::Internal, "error_registering_push_subscription"),
        })
}

/// Unregisters `user_id`'s subscription to `endpoint`. Not an error if no such row exists -- see
/// `UnregisterPushSubscription`'s own RPC doc comment.
pub fn delete_push_subscription(
    user_id: i64,
    endpoint: &str,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    delete(
        push_subscriptions::table
            .filter(push_subscriptions::user_id.eq(user_id))
            .filter(push_subscriptions::endpoint.eq(endpoint)),
    )
    .execute(conn)
    .map_err(|_| Status::new(Code::Internal, "error_unregistering_push_subscription"))?;
    Ok(())
}

/// Every push subscription belonging to any of `user_ids` -- used to fan a new-Message
/// notification out to every device each recipient has registered (see
/// `web_push::notify_message_recipients`).
pub fn get_push_subscriptions_for_users(
    user_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<PushSubscription>, Status> {
    if user_ids.is_empty() {
        return Ok(vec![]);
    }
    // A registration with no session is a legacy one (from before registrations belonged to sessions), and is only sent to for
    // `UNBOUND_PUSH_GRACE`: after that it is *dormant* -- kept, so the account still shows as registered for that browser and the web
    // app's next page load binds it again (`GetPushSubscriptionStatus`), but never sent a preview, which is what a browser that signed
    // out before sessions were recorded would otherwise keep getting.
    let unbound_cutoff = SystemTime::now() - UNBOUND_PUSH_GRACE;
    push_subscriptions::table
        .filter(push_subscriptions::user_id.eq_any(user_ids))
        .filter(session_still_live!(push_subscriptions))
        .filter(push_subscriptions::refresh_token_id.is_not_null().or(push_subscriptions::created_at.ge(unbound_cutoff)))
        .load::<PushSubscription>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_push_subscriptions"))
}

/// Whether `user_id` has a `PushSubscription` registered for `endpoint` -- see
/// `GetPushSubscriptionStatus`'s own RPC doc comment on why the frontend needs this at all (a
/// browser subscription's own endpoint says nothing about which locally-known account, if any, is
/// actually registered against it server-side).
pub fn push_subscription_exists(
    user_id: i64,
    endpoint: &str,
    conn: &mut PgPooledConnection,
) -> Result<bool, Status> {
    diesel::select(diesel::dsl::exists(
        push_subscriptions::table
            .filter(push_subscriptions::user_id.eq(user_id))
            .filter(push_subscriptions::endpoint.eq(endpoint)),
    ))
    .get_result(conn)
    .map_err(|_| Status::new(Code::Internal, "error_checking_push_subscription_status"))
}

/// Deletes a subscription by its database id -- used once the push service itself reports one
/// Gone (404/410), so a dead endpoint stops being retried on every future Message. See
/// `web_push::send_push`.
pub fn delete_push_subscription_by_id(id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    delete(push_subscriptions::table.filter(push_subscriptions::id.eq(id)))
        .execute(conn)
        .map_err(|_| Status::new(Code::Internal, "error_pruning_push_subscription"))?;
    Ok(())
}

/// How long a push registration with no session (`refresh_token_id` NULL) is still *sent to*. Registrations made before they belonged
/// to sessions are like that; a client that is still in use registers again at its next launch or page load, which binds the row to its
/// session and restarts its clock. What is still unbound after this long belongs to a browser or phone nobody has opened since --
/// often one that signed out *before* registrations were tied to sessions, which nothing else would ever stop, so it would keep
/// being sent message previews. A browser's row is not deleted then (see [`UNBOUND_PUSH_RETENTION`]): it stays as the account's record of
/// that browser's opt-in, so a reader who comes back after a long absence is still shown as registered and is re-bound at once.
pub const UNBOUND_PUSH_GRACE: std::time::Duration = std::time::Duration::from_secs(14 * 24 * 60 * 60);

/// How long a *native* push registration with no session is kept. Past [`UNBOUND_PUSH_GRACE`] it is dormant (never sent to); past this
/// it is deleted: the apps register again at every launch, so a phone nobody has opened in half a year has nothing to lose.
/// A browser's unbound Web Push row is **never** deleted by age: the server's row is the only account-level record of that browser's
/// opt-in (the web app learns it from the status check), so a reader who comes back after any absence is still shown as registered
/// and is re-bound at once. It is inert while dormant (never sent to) and goes when the push service reports the endpoint dead, when
/// the browser unsubscribes, or when the account is deleted.
pub const UNBOUND_PUSH_RETENTION: std::time::Duration = std::time::Duration::from_secs(180 * 24 * 60 * 60);

/// Deletes every APNs and FCM registration that still has no session and is older than [`UNBOUND_PUSH_RETENTION`]; returns how many
/// went (Web Push rows are kept, see above). Called by the `delete_expired_tokens` job. (The migration restarts every existing row's
/// clock, so the periods are counted from the deploy, not from when the device first registered.)
pub fn prune_unbound_push_registrations(conn: &mut PgConnection) -> usize {
    let cutoff = SystemTime::now() - UNBOUND_PUSH_RETENTION;
    // A failed delete is logged (by table and error code, never row data) and counts as none gone, so one table failing -- say a jobs pod
    // that starts before that table's migration finished -- neither hides itself nor stops the other from being swept.
    fn swept<E: std::fmt::Debug>(table: &str, result: Result<usize, E>) -> usize {
        result.unwrap_or_else(|e| {
            log::warn!("Could not delete unbound {} registrations: {}", table, crate::logic::log_redaction::safe_error(&e));
            0
        })
    }
    let apns = swept("APNs", delete(apns_devices::table.filter(apns_devices::refresh_token_id.is_null()).filter(apns_devices::created_at.lt(cutoff))).execute(conn));
    let fcm = swept("FCM", delete(fcm_devices::table.filter(fcm_devices::refresh_token_id.is_null()).filter(fcm_devices::created_at.lt(cutoff))).execute(conn));
    apns + fcm
}
