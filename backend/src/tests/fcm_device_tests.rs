//! Specs for `RegisterFcmDevice` / `UnregisterFcmDevice` -- the Android app's counterpart of the APNs and Web Push registration
//! RPCs (`apns_device_tests`, `push_subscription_tests`). Delivery itself (the access token, Google's answers, what is pruned) is
//! covered by `web_push::fcm`'s own specs against a fake Google.

use diesel::Connection;
use tonic::Code;

use crate::models;
use crate::protos::*;
use crate::rpcs::{register_fcm_device, unregister_fcm_device};
use crate::tests::factories::*;

fn token(seed: &str) -> String {
    format!("{}:APA91b{}", seed, "x".repeat(40))
}

fn request(token: &str) -> RegisterFcmDeviceRequest {
    RegisterFcmDeviceRequest { registration_token: token.to_string(), package_name: "org.rellm.app".to_string() }
}

#[test]
fn registering_stores_the_token_with_its_package() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_register");
        register_fcm_device(request(&token("ab")), &user, None, conn)?;

        let devices = models::get_fcm_devices_for_users(&[user.id], conn)?;
        assert_eq!(devices.len(), 1);
        assert_eq!(devices[0].registration_token, token("ab"));
        assert_eq!(devices[0].package_name, "org.rellm.app");
        Ok(())
    });
}

#[test]
fn registering_again_updates_in_place() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_reregister");
        register_fcm_device(request(&token("ab")), &user, None, conn)?;
        let mut again = request(&token("ab"));
        again.package_name = "org.rellm.jonline".to_string();
        register_fcm_device(again, &user, None, conn)?;

        let devices = models::get_fcm_devices_for_users(&[user.id], conn)?;
        assert_eq!(devices.len(), 1, "the same token is one row, not two");
        assert_eq!(devices[0].package_name, "org.rellm.jonline");
        Ok(())
    });
}

#[test]
fn one_device_can_be_registered_for_several_accounts_and_each_unregisters_alone() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let first = create_user(conn, "fcm_first");
        let second = create_user(conn, "fcm_second");
        register_fcm_device(request(&token("cd")), &first, None, conn)?;
        register_fcm_device(request(&token("cd")), &second, None, conn)?;
        assert_eq!(models::get_fcm_devices_for_users(&[first.id, second.id], conn)?.len(), 2);

        unregister_fcm_device(UnregisterFcmDeviceRequest { registration_token: token("cd") }, &first, conn)?;
        let left = models::get_fcm_devices_for_users(&[first.id, second.id], conn)?;
        assert_eq!(left.iter().map(|d| d.user_id).collect::<Vec<_>>(), vec![second.id]);

        // Not an error to unregister what isn't there.
        unregister_fcm_device(UnregisterFcmDeviceRequest { registration_token: token("cd") }, &first, conn)?;
        Ok(())
    });
}

#[test]
fn a_malformed_token_or_package_is_refused() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_invalid");
        for bad in ["", "short", "has spaces ".repeat(5).as_str(), "x\"y".repeat(20).as_str(), "a".repeat(4097).as_str()] {
            let error = register_fcm_device(request(bad), &user, None, conn).unwrap_err();
            assert_eq!(error.code(), Code::InvalidArgument, "token {:?}", bad);
            assert_eq!(error.message(), "invalid_registration_token");
        }
        for bad in ["", "org rellm", "org.rellm.app\r\nx: y", "a/b"] {
            let mut bad_package = request(&token("ab"));
            bad_package.package_name = bad.to_string();
            assert!(register_fcm_device(bad_package, &user, None, conn).is_err(), "package {:?}", bad);
        }
        assert!(models::get_fcm_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn a_dead_token_is_pruned_unless_the_app_corrected_it_meanwhile() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_prune");
        register_fcm_device(request(&token("ef")), &user, None, conn)?;
        let sent = models::get_fcm_devices_for_users(&[user.id], conn)?.remove(0);

        // The app re-registers the same token under another package while FCM's refusal of the first push is in flight.
        let mut corrected = request(&token("ef"));
        corrected.package_name = "org.rellm.jonline".to_string();
        register_fcm_device(corrected, &user, None, conn)?;
        models::delete_fcm_device_if_unchanged(&sent, conn)?;
        assert_eq!(models::get_fcm_devices_for_users(&[user.id], conn)?.len(), 1, "the corrected row stays");

        let current = models::get_fcm_devices_for_users(&[user.id], conn)?.remove(0);
        models::delete_fcm_device_if_unchanged(&current, conn)?;
        assert!(models::get_fcm_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn an_account_keeps_at_most_a_set_number_of_devices_the_newest_ones() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_cap");
        let cap = crate::rpcs::MAX_FCM_DEVICES_PER_USER as usize;
        let tokens: Vec<String> = (0..cap + 3).map(|i| token(&format!("{:02x}", i))).collect();
        for t in &tokens {
            register_fcm_device(request(t), &user, None, conn)?;
        }
        let kept: Vec<String> = models::get_fcm_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.registration_token).collect();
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
        let user = create_user(conn, "fcm_recent");
        let cap = crate::rpcs::MAX_FCM_DEVICES_PER_USER as usize;
        let tokens: Vec<String> = (0..cap + 1).map(|i| token(&format!("{:02x}", i))).collect();
        for t in &tokens[..cap] {
            register_fcm_device(request(t), &user, None, conn)?;
        }
        // The first phone registered is the one in use: it registers again, then one more device arrives over the limit.
        register_fcm_device(request(&tokens[0]), &user, None, conn)?;
        register_fcm_device(request(&tokens[cap]), &user, None, conn)?;
        let kept: Vec<String> = models::get_fcm_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.registration_token).collect();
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
        let user = create_user(conn, "fcm_session_bound");
        let phone = session(conn, user.id);
        let tablet = session(conn, user.id);
        register_fcm_device(request(&token("ab")), &user, Some(phone), conn)?;
        register_fcm_device(request(&token("cd")), &user, Some(tablet), conn)?;
        let bound: Vec<_> = models::get_fcm_devices_for_users(&[user.id], conn)?.into_iter().map(|d| (d.registration_token, d.refresh_token_id)).collect();
        assert!(bound.contains(&(token("ab"), Some(phone))) && bound.contains(&(token("cd"), Some(tablet))));

        // Signing the phone out takes its registration and nobody else's.
        sign_out(conn, phone);
        let left: Vec<_> = models::get_fcm_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.registration_token).collect();
        assert_eq!(left, vec![token("cd")]);
        Ok(())
    });
}

#[test]
fn a_session_that_ended_before_the_write_registers_nothing() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_session_gone");
        let phone = session(conn, user.id);
        // The request was authenticated, then the session was signed out, then the registration was written.
        sign_out(conn, phone);
        let error = register_fcm_device(request(&token("ab")), &user, Some(phone), conn).unwrap_err();
        assert_eq!(error.code(), Code::Unauthenticated);
        assert!(models::get_fcm_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}

#[test]
fn signing_in_again_registers_the_same_token_under_the_new_session() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let user = create_user(conn, "fcm_session_rebound");
        let before = session(conn, user.id);
        register_fcm_device(request(&token("ab")), &user, Some(before), conn)?;
        sign_out(conn, before);
        assert!(models::get_fcm_devices_for_users(&[user.id], conn)?.is_empty());

        let after = session(conn, user.id);
        register_fcm_device(request(&token("ab")), &user, Some(after), conn)?;
        let devices = models::get_fcm_devices_for_users(&[user.id], conn)?;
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
        let user = create_user(conn, "fcm_session_expired");
        let phone = session(conn, user.id);
        register_fcm_device(request(&token("ab")), &user, Some(phone), conn)?;
        assert_eq!(models::get_fcm_devices_for_users(&[user.id], conn)?.len(), 1);
        expire(conn, phone);
        assert!(models::get_fcm_devices_for_users(&[user.id], conn)?.is_empty());
        Ok(())
    });
}
