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
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsSandbox), &user, conn)?;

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
        register_apns_device(request(&token("ab"), ApnsEnvironment::ApnsSandbox), &user, conn)?;
        let mut again = request(&token("ab"), ApnsEnvironment::ApnsProduction);
        again.bundle_id = "org.rellm.jonline".to_string();
        register_apns_device(again, &user, conn)?;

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
        register_apns_device(request(&token("cd"), ApnsEnvironment::ApnsProduction), &first, conn)?;
        register_apns_device(request(&token("cd"), ApnsEnvironment::ApnsProduction), &second, conn)?;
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
            let error = register_apns_device(request(bad, ApnsEnvironment::ApnsProduction), &user, conn).unwrap_err();
            assert_eq!(error.code(), Code::InvalidArgument, "token {:?}", bad);
            assert_eq!(error.message(), "invalid_device_token");
        }
        for bad in ["", "org rellm", "org.rellm.app\r\nx: y", "a/b"] {
            let mut bad_bundle = request(&token("ab"), ApnsEnvironment::ApnsProduction);
            bad_bundle.bundle_id = bad.to_string();
            assert!(register_apns_device(bad_bundle, &user, conn).is_err(), "bundle {:?}", bad);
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
        register_apns_device(request(&token("ef"), ApnsEnvironment::ApnsProduction), &user, conn)?;
        let sent = models::get_apns_devices_for_users(&[user.id], conn)?.remove(0);

        // The app re-registers the same token for the sandbox while Apple's refusal of the production push is in flight.
        register_apns_device(request(&token("ef"), ApnsEnvironment::ApnsSandbox), &user, conn)?;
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
            register_apns_device(request(t, ApnsEnvironment::ApnsProduction), &user, conn)?;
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
            register_apns_device(request(t, ApnsEnvironment::ApnsProduction), &user, conn)?;
        }
        // The first phone registered is the one in use: it registers again, then one more device arrives over the limit.
        register_apns_device(request(&tokens[0], ApnsEnvironment::ApnsProduction), &user, conn)?;
        register_apns_device(request(&tokens[cap], ApnsEnvironment::ApnsProduction), &user, conn)?;
        let kept: Vec<String> = models::get_apns_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.device_token).collect();
        assert_eq!(kept.len(), cap);
        assert!(kept.contains(&tokens[0]), "the phone that just registered again stays");
        assert!(!kept.contains(&tokens[1]), "the least recently registered goes instead");
        Ok(())
    });
}
