use diesel::Connection;
use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validations::*;

/// Registers (or re-registers) `user`'s subscription to `request.endpoint` -- see
/// `RegisterPushSubscription`'s own RPC doc comment. The subscription belongs to the calling `session` and goes when it does (sign-out,
/// a password reset, expiry); the web app registers again whenever the reader signs in to an account that had notifications on. Doesn't check whether the server actually has
/// a `WebPushConfig`: a subscription with nothing configured to send it a notification is
/// harmless, and rejecting registration here would just make the client special-case a server
/// state it has no other reason to know about ahead of time.
pub fn register_push_subscription(
    request: RegisterPushSubscriptionRequest,
    user: &models::User,
    session: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<PushSubscription, Status> {
    validate_length(&request.endpoint, "endpoint", 1, 2048)?;
    validate_length(&request.p256dh_key, "p256dh_key", 1, 255)?;
    validate_length(&request.auth_key, "auth_key", 1, 255)?;

    let new_subscription = models::NewPushSubscription {
        user_id: user.id,
        endpoint: request.endpoint,
        p256dh_key: request.p256dh_key,
        auth_key: request.auth_key,
        refresh_token_id: session,
    };
    // The user and session rows are locked first, the order sign-out and account deletion take them in, so the write can't deadlock with
    // either (see `lock_session_for_device_registration`).
    let mut failure: Option<Status> = None;
    let outcome = conn.transaction::<_, diesel::result::Error, _>(|conn| {
        let step = (|| {
            models::lock_session_for_device_registration(user.id, session, conn)?;
            models::upsert_push_subscription(&new_subscription, conn)
        })();
        step.map_err(|status| {
            failure = Some(status);
            diesel::result::Error::RollbackTransaction
        })
    });
    let subscription = match (outcome, failure) {
        (_, Some(status)) => return Err(status),
        (Err(_), None) => return Err(Status::new(tonic::Code::Internal, "error_registering_push_subscription")),
        (Ok(subscription), None) => subscription,
    };

    Ok(subscription.to_proto())
}
