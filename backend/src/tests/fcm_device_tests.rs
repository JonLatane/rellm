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
        register_fcm_device(request(&token("ab")), &user, conn)?;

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
        register_fcm_device(request(&token("ab")), &user, conn)?;
        let mut again = request(&token("ab"));
        again.package_name = "org.rellm.jonline".to_string();
        register_fcm_device(again, &user, conn)?;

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
        register_fcm_device(request(&token("cd")), &first, conn)?;
        register_fcm_device(request(&token("cd")), &second, conn)?;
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
            let error = register_fcm_device(request(bad), &user, conn).unwrap_err();
            assert_eq!(error.code(), Code::InvalidArgument, "token {:?}", bad);
            assert_eq!(error.message(), "invalid_registration_token");
        }
        for bad in ["", "org rellm", "org.rellm.app\r\nx: y", "a/b"] {
            let mut bad_package = request(&token("ab"));
            bad_package.package_name = bad.to_string();
            assert!(register_fcm_device(bad_package, &user, conn).is_err(), "package {:?}", bad);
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
        register_fcm_device(request(&token("ef")), &user, conn)?;
        let sent = models::get_fcm_devices_for_users(&[user.id], conn)?.remove(0);

        // The app re-registers the same token under another package while FCM's refusal of the first push is in flight.
        let mut corrected = request(&token("ef"));
        corrected.package_name = "org.rellm.jonline".to_string();
        register_fcm_device(corrected, &user, conn)?;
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
            register_fcm_device(request(t), &user, conn)?;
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
            register_fcm_device(request(t), &user, conn)?;
        }
        // The first phone registered is the one in use: it registers again, then one more device arrives over the limit.
        register_fcm_device(request(&tokens[0]), &user, conn)?;
        register_fcm_device(request(&tokens[cap]), &user, conn)?;
        let kept: Vec<String> = models::get_fcm_devices_for_users(&[user.id], conn)?.into_iter().map(|d| d.registration_token).collect();
        assert_eq!(kept.len(), cap);
        assert!(kept.contains(&tokens[0]), "the phone that just registered again stays");
        assert!(!kept.contains(&tokens[1]), "the least recently registered goes instead");
        Ok(())
    });
}
