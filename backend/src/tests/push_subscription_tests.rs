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

#[test]
fn a_session_lists_the_push_registrations_it_made_without_their_secrets() {
    use crate::rpcs::{get_account_sessions, get_current_user_refresh_tokens, register_apns_device, register_fcm_device, update_refresh_token};
    use crate::protos::session_push_registration::Channel;
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let admin = create_user(conn, "session_push_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let user = create_user(conn, "session_push_listing");
        let (phone, browser, bare) = (session(conn, user.id), session(conn, user.id), session(conn, user.id));
        register_push_subscription(subscription_request(), &user, Some(browser), conn)?;
        register_apns_device(
            RegisterApnsDeviceRequest {
                device_token: "ab".repeat(32),
                bundle_id: "org.rellm.app".to_string(),
                environment: ApnsEnvironment::ApnsSandbox as i32,
            },
            &user,
            Some(phone),
            conn,
        )?;
        register_fcm_device(
            RegisterFcmDeviceRequest { registration_token: format!("cd:APA91b{}", "x".repeat(40)), package_name: "org.rellm.android".to_string() },
            &user,
            Some(phone),
            conn,
        )?;

        let listed = get_current_user_refresh_tokens((), &user, Some(browser), conn)?.refresh_tokens;
        let of = |id: i64| listed.iter().find(|s| s.id == id as u64).unwrap();
        // The browser's subscription: where it goes, never the endpoint's secret path.
        let web = &of(browser).push_registrations;
        assert_eq!(web.len(), 1);
        assert_eq!((web[0].channel, web[0].target.as_str()), (Channel::Web as i32, "fcm.googleapis.com"));
        // The phone's two registrations, with the environment of the Apple one.
        let mut native: Vec<_> = of(phone).push_registrations.iter().map(|r| (r.channel, r.target.clone(), r.sandbox)).collect();
        native.sort();
        assert_eq!(native, vec![(Channel::Apns as i32, "org.rellm.app".to_string(), true), (Channel::Fcm as i32, "org.rellm.android".to_string(), false)]);
        assert!(of(bare).push_registrations.is_empty());

        // The admin listing and a rename answer carry them too.
        let account = get_account_sessions(GetAccountSessionsRequest { limit: None }, &admin, None, conn)?
            .accounts
            .into_iter()
            .find(|a| a.user.as_ref().and_then(|u| u.username.as_deref()) == Some("session_push_listing"))
            .unwrap();
        assert_eq!(account.sessions.iter().map(|s| s.push_registrations.len()).sum::<usize>(), 3);
        let renamed = update_refresh_token(UpdateRefreshTokenRequest { id: Some(phone as u64), device_name: "Pixel".into() }, &user, Some(browser), conn)?;
        assert_eq!(renamed.push_registrations.len(), 2);

        // Signing a session out takes its registrations from the list with it.
        sign_out(conn, phone);
        let after = get_current_user_refresh_tokens((), &user, Some(browser), conn)?.refresh_tokens;
        assert_eq!(after.iter().map(|s| s.push_registrations.len()).sum::<usize>(), 1);
        Ok(())
    });
}

/// A registration made before registrations belonged to sessions (`refresh_token_id` NULL), `age_days` old -- the three channels.
fn legacy_registrations(conn: &mut crate::db_connection::PgPooledConnection, user_id: i64, tag: &str, age_days: u64) {
    use diesel::prelude::*;
    use crate::models::{NewApnsDevice, NewFcmDevice, NewPushSubscription};
    use crate::schema::{apns_devices, fcm_devices, push_subscriptions};
    let old = std::time::SystemTime::now() - std::time::Duration::from_secs(age_days * 24 * 60 * 60);
    crate::models::upsert_push_subscription(
        &NewPushSubscription { user_id, endpoint: format!("https://push.example/{tag}"), p256dh_key: "k".into(), auth_key: "a".into(), refresh_token_id: None },
        conn,
    )
    .unwrap();
    diesel::update(push_subscriptions::table.filter(push_subscriptions::endpoint.eq(format!("https://push.example/{tag}"))))
        .set(push_subscriptions::created_at.eq(old))
        .execute(conn)
        .unwrap();
    crate::models::upsert_apns_device(
        &NewApnsDevice { user_id, device_token: format!("{tag}-apns"), bundle_id: "org.rellm.app".into(), sandbox: false, refresh_token_id: None },
        conn,
    )
    .unwrap();
    diesel::update(apns_devices::table.filter(apns_devices::device_token.eq(format!("{tag}-apns"))))
        .set(apns_devices::created_at.eq(old))
        .execute(conn)
        .unwrap();
    crate::models::upsert_fcm_device(
        &NewFcmDevice { user_id, registration_token: format!("{tag}-fcm"), package_name: "org.rellm.app".into(), refresh_token_id: None },
        conn,
    )
    .unwrap();
    diesel::update(fcm_devices::table.filter(fcm_devices::registration_token.eq(format!("{tag}-fcm"))))
        .set(fcm_devices::created_at.eq(old))
        .execute(conn)
        .unwrap();
}

#[test]
fn unbound_registrations_go_dormant_after_the_grace_period_and_native_ones_are_pruned_after_the_retention() {
    use diesel::prelude::*;
    use crate::schema::{apns_devices, fcm_devices, push_subscriptions};
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "push_unbound_prune");
        legacy_registrations(conn, user.id, "abandoned", 400);
        legacy_registrations(conn, user.id, "dormant", 30);
        legacy_registrations(conn, user.id, "recent", 3);
        // One bound to a live session survives however old it is.
        let tokens = crate::auth::generate_refresh_and_access_token(user.id, conn, &None, None);
        let session: i64 = crate::schema::user_refresh_tokens::table
            .filter(crate::schema::user_refresh_tokens::token.eq(tokens.refresh_token.unwrap().token))
            .select(crate::schema::user_refresh_tokens::id)
            .first(conn)
            .unwrap();
        crate::models::upsert_push_subscription(
            &crate::models::NewPushSubscription { user_id: user.id, endpoint: "https://push.example/bound".into(), p256dh_key: "k".into(), auth_key: "a".into(), refresh_token_id: Some(session) },
            conn,
        )?;
        diesel::update(push_subscriptions::table.filter(push_subscriptions::endpoint.eq("https://push.example/bound")))
            .set(push_subscriptions::created_at.eq(std::time::SystemTime::now() - std::time::Duration::from_secs(400 * 24 * 60 * 60)))
            .execute(conn)
            .unwrap();

        // Dormant: past the grace period an unbound row is no longer sent to, but is still there as the account's record of the opt-in.
        let sent_to: Vec<String> = crate::models::get_push_subscriptions_for_users(&[user.id], conn)?.into_iter().map(|s| s.endpoint).collect();
        assert!(sent_to.contains(&"https://push.example/recent".to_string()), "within the grace period it is sent to");
        assert!(sent_to.contains(&"https://push.example/bound".to_string()), "a session-bound one is sent to however old");
        assert!(!sent_to.contains(&"https://push.example/dormant".to_string()), "past the grace period it is dormant");
        assert!(!sent_to.contains(&"https://push.example/abandoned".to_string()));
        assert!(crate::models::push_subscription_exists(user.id, "https://push.example/dormant", conn)?, "still reported as registered, so a returning browser re-binds it");

        let pruned = crate::models::prune_unbound_push_registrations(conn);
        assert!(pruned >= 2, "the abandoned APNs and FCM rows went ({pruned})");

        let endpoints: Vec<String> = push_subscriptions::table.filter(push_subscriptions::user_id.eq(user.id)).select(push_subscriptions::endpoint).load(conn).unwrap();
        assert!(endpoints.contains(&"https://push.example/abandoned".to_string()), "a browser's row is the only record of its opt-in: kept however old");
        assert!(endpoints.contains(&"https://push.example/dormant".to_string()), "kept until the retention period");
        assert!(endpoints.contains(&"https://push.example/recent".to_string()));
        assert!(endpoints.contains(&"https://push.example/bound".to_string()), "a session-bound one is never pruned by age");
        let apns: Vec<String> = apns_devices::table.filter(apns_devices::user_id.eq(user.id)).select(apns_devices::device_token).order(apns_devices::device_token).load(conn).unwrap();
        assert_eq!(apns, vec!["dormant-apns".to_string(), "recent-apns".to_string()]);
        let fcm: Vec<String> = fcm_devices::table.filter(fcm_devices::user_id.eq(user.id)).select(fcm_devices::registration_token).order(fcm_devices::registration_token).load(conn).unwrap();
        assert_eq!(fcm, vec!["dormant-fcm".to_string(), "recent-fcm".to_string()]);
        Ok(())
    });
}

#[test]
fn registering_again_binds_a_legacy_row_and_restarts_its_grace_clock() {
    use diesel::prelude::*;
    use crate::schema::push_subscriptions;
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "push_unbound_rebind");
        legacy_registrations(conn, user.id, "rebind", 30);
        let tokens = crate::auth::generate_refresh_and_access_token(user.id, conn, &None, None);
        let session: i64 = crate::schema::user_refresh_tokens::table
            .filter(crate::schema::user_refresh_tokens::token.eq(tokens.refresh_token.unwrap().token))
            .select(crate::schema::user_refresh_tokens::id)
            .first(conn)
            .unwrap();
        // What the web app does at its next page load for a registration the server confirms.
        crate::models::upsert_push_subscription(
            &crate::models::NewPushSubscription { user_id: user.id, endpoint: "https://push.example/rebind".into(), p256dh_key: "k".into(), auth_key: "a".into(), refresh_token_id: Some(session) },
            conn,
        )?;
        crate::models::prune_unbound_push_registrations(conn);
        let (bound, age): (Option<i64>, std::time::SystemTime) = push_subscriptions::table
            .filter(push_subscriptions::endpoint.eq("https://push.example/rebind"))
            .select((push_subscriptions::refresh_token_id, push_subscriptions::created_at))
            .first(conn)
            .unwrap();
        assert_eq!(bound, Some(session));
        assert!(age > std::time::SystemTime::now() - std::time::Duration::from_secs(60 * 60), "registering again restarted the clock");
        Ok(())
    });
}
