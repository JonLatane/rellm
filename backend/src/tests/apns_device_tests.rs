//! Specs for `RegisterApnsDevice` / `UnregisterApnsDevice` -- the native app's counterpart of the Web Push
//! subscription RPCs (`push_subscription_tests`). Delivery itself (the provider token, Apple's answers, what
//! is pruned) is covered by `web_push::apns`'s own specs against a fake Apple.

use diesel::Connection;
use tonic::Code;

use crate::models;
use crate::protos::*;
use crate::rpcs::{register_apns_device, unregister_apns_device};
use crate::tests::factories::*;

fn token(seed: &str) -> String {
    seed.repeat(32)
}

fn request(token: &str, environment: ApnsEnvironment) -> RegisterApnsDeviceRequest {
    RegisterApnsDeviceRequest {
        device_token: token.to_string(),
        bundle_id: "org.rellm.app".to_string(),
        environment: environment as i32,
    }
}

#[test]
fn registering_stores_the_token_with_its_topic_and_environment() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_register");
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsSandbox), &user, None, conn)?;

        let devices = models::get_apns_devices_for_users(&[user.id], conn)?;
        assert_eq!(devices.len(), 1);
        assert_eq!(devices[0].device_token, token("ab"));
        assert_eq!(devices[0].bundle_id, "org.rellm.app");
        assert!(devices[0].sandbox);
        Ok(())
    });
}

#[test]
fn registering_again_updates_in_place() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_reregister");
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsSandbox), &user, None, conn)?;
        let mut again = request(&token("ab"), ApnsEnvironment::ApnsProduction);
        again.bundle_id = "org.rellm.jonline".to_string();
        register_apns_device(again, &user, None, conn)?;

        let devices = models::get_apns_devices_for_users(&[user.id], conn)?;
        assert_eq!(devices.len(), 1, "the same token is one row, not two");
        assert_eq!(devices[0].bundle_id, "org.rellm.jonline");
        assert!(!devices[0].sandbox);
        Ok(())
    });
}

#[test]
fn one_device_can_be_registered_for_several_accounts_and_each_unregisters_alone() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let first = create_user(conn, "apns_first");
        let second = create_user(conn, "apns_second");
        register_apns_device(request(&token("cd"), ApnsEnvironment::ApnsProduction), &first, None, conn)?;
        register_apns_device(request(&token("cd"), ApnsEnvironment::ApnsProduction), &second, None, conn)?;
        assert_eq!(models::get_apns_devices_for_users(&[first.id, second.id], conn)?.len(), 2);

        unregister_apns_device(UnregisterApnsDeviceRequest { device_token: token("cd") }, &first, conn)?;
        let left = models::get_apns_devices_for_users(&[first.id, second.id], conn)?;
        assert_eq!(left.iter().map(|d| d.user_id).collect::<Vec<_>>(), vec![second.id]);

        // Not an error to unregister what isn't there.
        unregister_apns_device(UnregisterApnsDeviceRequest { device_token: token("cd") }, &first, conn)?;
        Ok(())
    });
}

#[test]
fn a_malformed_token_or_bundle_is_refused() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_invalid");
        for bad in ["", "short", "zz".repeat(32).as_str(), "ab/../".repeat(10).as_str(), "ab".repeat(101).as_str()] {
            let error = register_apns_device(request(bad, ApnsEnvironment::ApnsProduction), &user, None, conn).unwrap_err();
            assert_eq!(error.code(), Code::InvalidArgument, "token {:?}", bad);
            assert_eq!(error.message(), "invalid_device_token");
        }
        for bad in ["", "org rellm", "org.rellm.app\r\nx: y", "a/b"] {
            let mut bad_bundle = request(&token("ab"), ApnsEnvironment::ApnsProduction);
            bad_bundle.bundle_id = bad.to_string();
            assert!(register_apns_device(bad_bundle, &user, None, conn).is_err(), "bundle {:?}", bad);
        }
        assert!(models::get_apns_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn a_dead_token_is_pruned_unless_the_app_corrected_it_meanwhile() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_prune");
        register_apns_device(request(&token("ef"), ApnsEnvironment::ApnsProduction), &user, None, conn)?;
        let sent = models::get_apns_devices_for_users(&[user.id], conn)?.remove(0);

        // The app re-registers the same token for the sandbox while Apple's refusal of the production push is in flight.
        register_apns_device(request(&token("ef"), ApnsEnvironment::ApnsSandbox), &user, None, conn)?;
        models::delete_apns_device_if_unchanged(&sent, conn)?;
        assert_eq!(models::get_apns_devices_for_users(&[user.id], conn)?.len(), 1, "the corrected row stays");

        let current = models::get_apns_devices_for_users(&[user.id], conn)?.remove(0);
        models::delete_apns_device_if_unchanged(&current, conn)?;
        assert!(models::get_apns_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn an_account_keeps_at_most_a_set_number_of_devices_the_newest_ones() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_cap");
        let cap = crate::rpcs::MAX_APNS_DEVICES_PER_USER as usize;
        let tokens: Vec<String> = (0..cap + 3).map(|i| format!("{:02x}", i).repeat(32)).collect();
        for t in &tokens {
            register_apns_device(request(t, ApnsEnvironment::ApnsProduction), &user, None, conn)?;
        }
        let kept: Vec<String> = models::get_apns_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.device_token).collect();
        assert_eq!(kept.len(), cap);
        assert!(kept.contains(tokens.last().unwrap()), "the one just registered is kept");
        assert!(!kept.contains(&tokens[0]), "the oldest goes");
        Ok(())
    });
}

#[test]
fn a_device_that_registers_again_is_the_last_to_be_shed_at_the_cap() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_recent");
        let cap = crate::rpcs::MAX_APNS_DEVICES_PER_USER as usize;
        let tokens: Vec<String> = (0..cap + 1).map(|i| format!("{:02x}", i).repeat(32)).collect();
        for t in &tokens[..cap] {
            register_apns_device(request(t, ApnsEnvironment::ApnsProduction), &user, None, conn)?;
        }
        // The first phone registered is the one in use: it registers again, then one more device arrives over the limit.
        register_apns_device(request(&tokens[0], ApnsEnvironment::ApnsProduction), &user, None, conn)?;
        register_apns_device(request(&tokens[cap], ApnsEnvironment::ApnsProduction), &user, None, conn)?;
        let kept: Vec<String> = models::get_apns_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.device_token).collect();
        assert_eq!(kept.len(), cap);
        assert!(kept.contains(&tokens[0]), "the phone that just registered again stays");
        assert!(!kept.contains(&tokens[1]), "the least recently registered goes instead");
        Ok(())
    });
}

/// A new session (refresh token) for `user_id`: its id, as the RPC wrappers hand it to `register_*_device`.
fn session(conn: &mut crate::db_connection::PgPooledConnection, user_id: i64) -> i64 {
    use diesel::prelude::*;
    use crate::schema::user_refresh_tokens;
    let tokens = crate::auth::generate_refresh_and_access_token(user_id, conn, &None, None);
    user_refresh_tokens::table
        .filter(user_refresh_tokens::token.eq(tokens.refresh_token.unwrap().token))
        .select(user_refresh_tokens::id)
        .first(conn)
        .unwrap()
}

/// Signs `session_id` out the way `DeleteRefreshTokens` does: the refresh token's row goes (and what references it with it).
fn sign_out(conn: &mut crate::db_connection::PgPooledConnection, session_id: i64) {
    use diesel::prelude::*;
    use crate::schema::user_refresh_tokens;
    diesel::delete(user_refresh_tokens::table.filter(user_refresh_tokens::id.eq(session_id))).execute(conn).unwrap();
}

#[test]
fn a_registration_goes_with_the_session_that_made_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_session_bound");
        let phone = session(conn, user.id);
        let tablet = session(conn, user.id);
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsProduction), &user, Some(phone), conn)?;
        register_apns_device(request(&token("cd"), ApnsEnvironment::ApnsProduction), &user, Some(tablet), conn)?;
        let bound: Vec<_> = models::get_apns_devices_for_users(&[user.id], conn)?.into_iter().map(|d| (d.device_token, d.refresh_token_id)).collect();
        assert!(bound.contains(&(token("ab"), Some(phone))) && bound.contains(&(token("cd"), Some(tablet))));

        // Signing the phone out takes its registration and nobody else's.
        sign_out(conn, phone);
        let left: Vec<_> = models::get_apns_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.device_token).collect();
        assert_eq!(left, vec![token("cd")]);
        Ok(())
    });
}

#[test]
fn a_session_that_ended_before_the_write_registers_nothing() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_session_gone");
        let phone = session(conn, user.id);
        // The request was authenticated, then the session was signed out, then the registration was written.
        sign_out(conn, phone);
        let error = register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsProduction), &user, Some(phone), conn).unwrap_err();
        assert_eq!(error.code(), Code::Unauthenticated);
        assert!(models::get_apns_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn signing_in_again_registers_the_same_token_under_the_new_session() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_session_rebound");
        let before = session(conn, user.id);
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsProduction), &user, Some(before), conn)?;
        sign_out(conn, before);
        assert!(models::get_apns_devices_for_users(&[user.id], conn)?.is_empty());

        let after = session(conn, user.id);
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsProduction), &user, Some(after), conn)?;
        let devices = models::get_apns_devices_for_users(&[user.id], conn)?;
        assert_eq!(devices.len(), 1);
        assert_eq!(devices[0].refresh_token_id, Some(after));
        Ok(())
    });
}

/// Lets `session_id` run out without the sweep (`delete_expired_tokens`) having removed it yet.
fn expire(conn: &mut crate::db_connection::PgPooledConnection, session_id: i64) {
    use diesel::prelude::*;
    use crate::schema::user_refresh_tokens;
    diesel::update(user_refresh_tokens::table.filter(user_refresh_tokens::id.eq(session_id)))
        .set(user_refresh_tokens::expires_at.eq(Some(std::time::SystemTime::now() - std::time::Duration::from_secs(3600))))
        .execute(conn)
        .unwrap();
}

#[test]
fn a_device_of_an_expired_session_is_not_notified_even_before_the_sweep() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "apns_session_expired");
        let phone = session(conn, user.id);
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsProduction), &user, Some(phone), conn)?;
        assert_eq!(models::get_apns_devices_for_users(&[user.id], conn)?.len(), 1);
        expire(conn, phone);
        assert!(models::get_apns_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}
