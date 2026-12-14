//! Specs for `GetPushSubscriptionStatus` -- see that RPC's own doc comment on why the frontend
//! needs it at all: a browser only ever exposes its own subscription's `endpoint`, never *who* on
//! the server side is registered against it, which matters once multiple local accounts on the
//! same server can share one browser subscription (see `register_push_subscription`'s own doc
//! comment on why re-registering the same endpoint for another user is fine).

use diesel::Connection;

use crate::protos::*;
use crate::rpcs::{get_push_subscription_status, register_push_subscription, unregister_push_subscription};
use crate::tests::factories::*;

const ENDPOINT: &str = "https://fcm.googleapis.com/fcm/send/some-endpoint-id";

fn subscription_request() -> RegisterPushSubscriptionRequest {
    RegisterPushSubscriptionRequest {
        endpoint: ENDPOINT.to_string(),
        p256dh_key: "some-p256dh-key".to_string(),
        auth_key: "some-auth-key".to_string(),
    }
}

#[test]
fn returns_false_when_never_registered() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "pushstatus_never");

        let status = get_push_subscription_status(
            GetPushSubscriptionStatusRequest { endpoint: ENDPOINT.to_string() },
            &user,
            conn,
        )?;
        assert!(!status.registered);

        Ok(())
    });
}

#[test]
fn returns_true_once_registered() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "pushstatus_registered");
        register_push_subscription(subscription_request(), &user, None, conn)?;

        let status = get_push_subscription_status(
            GetPushSubscriptionStatusRequest { endpoint: ENDPOINT.to_string() },
            &user,
            conn,
        )?;
        assert!(status.registered);

        Ok(())
    });
}

#[test]
fn returns_false_again_after_unregistering() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "pushstatus_unregistered");
        register_push_subscription(subscription_request(), &user, None, conn)?;
        unregister_push_subscription(
            UnregisterPushSubscriptionRequest { endpoint: ENDPOINT.to_string() },
            &user,
            conn,
        )?;

        let status = get_push_subscription_status(
            GetPushSubscriptionStatusRequest { endpoint: ENDPOINT.to_string() },
            &user,
            conn,
        )?;
        assert!(!status.registered);

        Ok(())
    });
}

/// The whole point of this RPC (see its own doc comment): two different local accounts can share
/// the exact same browser subscription `endpoint`, but each user's *own* registration is
/// independent -- registering it for one user must not report it as registered for another.
#[test]
fn is_independent_per_user_for_the_same_shared_endpoint() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user_a = create_user(conn, "pushstatus_shared_a");
        let user_b = create_user(conn, "pushstatus_shared_b");
        register_push_subscription(subscription_request(), &user_a, None, conn)?;

        let status_a = get_push_subscription_status(
            GetPushSubscriptionStatusRequest { endpoint: ENDPOINT.to_string() },
            &user_a,
            conn,
        )?;
        let status_b = get_push_subscription_status(
            GetPushSubscriptionStatusRequest { endpoint: ENDPOINT.to_string() },
            &user_b,
            conn,
        )?;
        assert!(status_a.registered);
        assert!(!status_b.registered);

        Ok(())
    });
}

fn session(conn: &mut crate::db_connection::PgPooledConnection, user_id: i64) -> i64 {
    use crate::schema::user_refresh_tokens;
    use diesel::prelude::*;
    let tokens = crate::auth::generate_refresh_and_access_token(user_id, conn, &None, None);
    user_refresh_tokens::table
        .filter(user_refresh_tokens::token.eq(tokens.refresh_token.unwrap().token))
        .select(user_refresh_tokens::id)
        .first(conn)
        .unwrap()
}

fn sign_out(conn: &mut crate::db_connection::PgPooledConnection, session_id: i64) {
    use crate::schema::user_refresh_tokens;
    use diesel::prelude::*;
    diesel::delete(user_refresh_tokens::table.filter(user_refresh_tokens::id.eq(session_id))).execute(conn).unwrap();
}

fn status(conn: &mut crate::db_connection::PgPooledConnection, user: &crate::models::User) -> bool {
    get_push_subscription_status(GetPushSubscriptionStatusRequest { endpoint: ENDPOINT.to_string() }, user, conn).unwrap().registered
}

#[test]
fn a_subscription_goes_with_the_session_that_made_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "webpush_session_bound");
        let laptop = session(conn, user.id);
        register_push_subscription(subscription_request(), &user, Some(laptop), conn)?;
        assert!(status(conn, &user));
        assert_eq!(crate::models::get_push_subscriptions_for_users(&[user.id], conn)?.len(), 1);

        // Signing that session out takes the subscription with it: that browser is no longer sent message previews.
        sign_out(conn, laptop);
        assert!(!status(conn, &user));
        assert!(crate::models::get_push_subscriptions_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn signing_in_again_registers_the_same_endpoint_under_the_new_session() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "webpush_session_rebound");
        let first = session(conn, user.id);
        register_push_subscription(subscription_request(), &user, Some(first), conn)?;
        let second = session(conn, user.id);
        register_push_subscription(subscription_request(), &user, Some(second), conn)?;
        let rows = crate::models::get_push_subscriptions_for_users(&[user.id], conn)?;
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].refresh_token_id, Some(second));

        // The first session ending no longer touches it; the second one does.
        sign_out(conn, first);
        assert!(status(conn, &user));
        sign_out(conn, second);
        assert!(!status(conn, &user));
        Ok(())
    });
}

#[test]
fn a_session_that_ended_before_the_write_registers_nothing() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "webpush_session_gone");
        let gone = session(conn, user.id);
        sign_out(conn, gone);
        let error = register_push_subscription(subscription_request(), &user, Some(gone), conn).unwrap_err();
        assert_eq!(error.code(), tonic::Code::Unauthenticated);
        assert!(!status(conn, &user));
        Ok(())
    });
}

#[test]
fn a_subscription_of_an_expired_session_is_not_notified_even_before_the_sweep() {
    use crate::schema::user_refresh_tokens;
    use diesel::prelude::*;
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "webpush_session_expired");
        let laptop = session(conn, user.id);
        register_push_subscription(subscription_request(), &user, Some(laptop), conn)?;
        diesel::update(user_refresh_tokens::table.filter(user_refresh_tokens::id.eq(laptop)))
            .set(user_refresh_tokens::expires_at.eq(Some(std::time::SystemTime::now() - std::time::Duration::from_secs(3600))))
            .execute(conn)
            .unwrap();
        assert!(crate::models::get_push_subscriptions_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn two_accounts_can_share_one_endpoint_and_each_goes_with_its_own_session() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let a = create_user(conn, "webpush_share_a");
        let b = create_user(conn, "webpush_share_b");
        let (sa, sb) = (session(conn, a.id), session(conn, b.id));
        register_push_subscription(subscription_request(), &a, Some(sa), conn)?;
        register_push_subscription(subscription_request(), &b, Some(sb), conn)?;
        sign_out(conn, sa);
        assert!(!status(conn, &a));
        assert!(status(conn, &b));
        Ok(())
    });
}

#[test]
fn a_late_registration_of_an_older_session_does_not_take_the_row_back() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let a = create_user(conn, "webpush_older_late");
        let (older, newer) = (session(conn, a.id), session(conn, a.id));
        let keyed = |p256dh: &str| RegisterPushSubscriptionRequest { p256dh_key: p256dh.to_string(), ..subscription_request() };
        register_push_subscription(keyed("newer-keys"), &a, Some(newer), conn)?;
        // The older login's registration arrives after the newer one's, with keys of its own: the row keeps the newer session's keys too.
        register_push_subscription(keyed("older-keys"), &a, Some(older), conn)?;
        let rows = crate::models::get_push_subscriptions_for_users(&[a.id], conn)?;
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].p256dh_key, "newer-keys");
        // Signing out the newer session takes the subscription with it: it is not left bound to the older one.
        sign_out(conn, newer);
        assert!(!status(conn, &a));
        Ok(())
    });
}
