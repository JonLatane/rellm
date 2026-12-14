//! Specs for the APNs keys an admin saves in `ConfigureServer` (`web_push::apns_config`): write-only private keys, the three
//! slots' rules, admin-only visibility, and the saved keys replacing the `APNS_*` variables.

use base64::prelude::BASE64_STANDARD;
use base64::Engine;
use diesel::*;
use tonic::Code;

use crate::protos::*;
use crate::rpcs::{configure_server, get_server_configuration};
use crate::schema::apns_credentials;
use crate::tests::factories::*;
use crate::web_push::apns::ApnsEnvironment;
use crate::web_push::apns_config::{self, credentials_for, stored_keys, StoredKey};

/// A real P-256 key (the Apple test fixtures' leaf key), as a `.p8`'s PEM text.
const KEY_DER: &[u8] = include_bytes!("fixtures/apple/leaf_key.pk8");

fn pem() -> String {
    let body = BASE64_STANDARD.encode(KEY_DER);
    let lines: Vec<String> = body.as_bytes().chunks(64).map(|c| String::from_utf8_lossy(c).to_string()).collect();
    format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"))
}

fn key(team: &str, key_id: &str, private_key: &str) -> Option<ApnsKey> {
    Some(ApnsKey { team_id: team.into(), key_id: key_id.into(), private_key: private_key.into(), private_key_set: false })
}

fn stored(slot: &str, team: &str, key_id: &str) -> StoredKey {
    StoredKey { slot: slot.into(), team_id: team.into(), key_id: key_id.into(), private_key: pem() }
}

#[test]
fn saved_keys_present_the_slots_to_the_credential_rules_as_variables() {
    // One shared key serves both environments.
    let shared = [stored("shared", "TEAM123456", "SHAREDKEY1")];
    assert!(credentials_for(&shared, ApnsEnvironment::Production).is_some());
    assert!(credentials_for(&shared, ApnsEnvironment::Sandbox).is_some());

    // A sandbox-only key (its team from the shared slot, which holds just a team ID) sends nothing to production.
    let only_sandbox = [
        StoredKey { slot: "shared".into(), team_id: "TEAM123456".into(), key_id: String::new(), private_key: String::new() },
        StoredKey { slot: "sandbox".into(), team_id: String::new(), key_id: "SANDBOXKEY".into(), private_key: pem() },
    ];
    assert!(credentials_for(&only_sandbox, ApnsEnvironment::Sandbox).is_some());
    assert!(credentials_for(&only_sandbox, ApnsEnvironment::Production).is_none());
}

#[test]
fn private_keys_are_write_only_and_a_blank_one_keeps_what_is_stored() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(apns_credentials::table).execute(conn).unwrap();
        let admin = create_user(conn, "apns_cfg_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let other = create_user(conn, "apns_cfg_other");

        let mut config = get_server_configuration((), &Some(&admin), conn)?;
        config.apns_config = Some(ApnsConfig { shared: key("TEAM123456", "KEYID00001", &pem()), ..Default::default() });
        let saved = configure_server(config.clone(), &admin, conn)?;
        let shown = saved.apns_config.expect("the saving admin sees it").shared.expect("the shared slot");
        assert_eq!((shown.private_key.as_str(), shown.private_key_set, shown.key_id.as_str()), ("", true, "KEYID00001"));

        // Only an admin sees the IDs, and nobody sees the key.
        let as_admin = get_server_configuration((), &Some(&admin), conn)?;
        assert_eq!(as_admin.apns_config.unwrap().shared.unwrap().team_id, "TEAM123456");
        assert!(get_server_configuration((), &Some(&other), conn)?.apns_config.is_none());
        assert!(get_server_configuration((), &None, conn)?.apns_config.is_none());

        // Saving the configuration back as it was read (blank key) keeps the stored key, and a key ID sent without its private key
        // is ignored -- the ID goes with the key, so a stale echo can never pair an old ID with a newly rotated key.
        config.apns_config = Some(ApnsConfig { shared: key("TEAM123456", "KEYID00002", ""), ..Default::default() });
        configure_server(config.clone(), &admin, conn)?;
        let keys = stored_keys(conn).unwrap();
        assert_eq!(keys.len(), 1);
        assert_eq!((keys[0].key_id.as_str(), keys[0].private_key.trim()), ("KEYID00001", pem().trim()));
        // (A team ID sent without the key is no change either: team, key ID and private key are one credential.)
        config.apns_config = Some(ApnsConfig { shared: key("TEAM654321", "KEYID00001", ""), ..Default::default() });
        configure_server(config.clone(), &admin, conn)?;
        assert_eq!(stored_keys(conn).unwrap()[0].team_id, "TEAM123456");
        // A new key replaces all of them.
        config.apns_config = Some(ApnsConfig { shared: key("TEAM654321", "KEYID00002", &pem()), ..Default::default() });
        configure_server(config.clone(), &admin, conn)?;
        assert_eq!(stored_keys(conn).unwrap()[0].key_id, "KEYID00002");

        // An unset message leaves everything alone; a slot sent entirely blank is removed.
        config.apns_config = None;
        configure_server(config.clone(), &admin, conn)?;
        assert_eq!(stored_keys(conn).unwrap().len(), 1);
        config.apns_config = Some(ApnsConfig { shared: key("", "", ""), ..Default::default() });
        configure_server(config, &admin, conn)?;
        assert!(stored_keys(conn).unwrap().is_empty());
        Ok(())
    });
}

#[test]
fn a_key_that_cannot_sign_or_a_half_key_is_refused_and_nothing_is_saved() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(apns_credentials::table).execute(conn).unwrap();
        let try_save = |conn: &mut crate::db_connection::PgPooledConnection, config: ApnsConfig| apns_config::save(&config, conn).unwrap_err();

        let junk = try_save(conn, ApnsConfig { shared: key("TEAM123456", "KEYID00001", "not a key"), ..Default::default() });
        assert_eq!((junk.code(), junk.message()), (Code::InvalidArgument, "apns_private_key_invalid"));
        // A key with no team ID (and none to borrow from the shared slot).
        let no_team = try_save(conn, ApnsConfig { production: key("", "KEYID00001", &pem()), ..Default::default() });
        assert_eq!(no_team.message(), "apns_team_id_required");
        // Blank private key with nothing stored to keep.
        let no_key = try_save(conn, ApnsConfig { shared: key("TEAM123456", "KEYID00001", ""), ..Default::default() });
        assert_eq!(no_key.message(), "apns_private_key_required");
        // A per-environment slot is a key or nothing.
        let team_only = try_save(conn, ApnsConfig { sandbox: key("TEAM123456", "", ""), ..Default::default() });
        assert_eq!(team_only.message(), "apns_key_required");
        // A team ID alone would replace working environment variables with nothing that can sign; Apple's IDs are 10 letters/digits.
        let lone_team = try_save(conn, ApnsConfig { shared: key("TEAM123456", "", ""), ..Default::default() });
        assert_eq!(lone_team.message(), "apns_key_required");
        let short_key_id = try_save(conn, ApnsConfig { shared: key("TEAM123456", "KEY1", &pem()), ..Default::default() });
        assert_eq!(short_key_id.message(), "apns_key_id_invalid");
        let odd_team = try_save(conn, ApnsConfig { shared: key("TEAM 12345", "KEYID00001", &pem()), ..Default::default() });
        assert_eq!(odd_team.message(), "apns_team_id_invalid");
        assert!(stored_keys(conn).unwrap().is_empty());

        // The per-environment key borrows the shared slot's team.
        apns_config::save(&ApnsConfig { shared: key("TEAM123456", "", ""), sandbox: key("", "SANDBOXKEY", &pem()), ..Default::default() }, conn).unwrap();
        assert_eq!(stored_keys(conn).unwrap().len(), 2);
        Ok(())
    });
}

#[test]
fn a_slot_left_out_of_a_save_is_not_touched_by_a_stale_echo_of_another() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(apns_credentials::table).execute(conn).unwrap();
        apns_config::save(&ApnsConfig { shared: key("TEAM123456", "SHAREDKEY1", &pem()), sandbox: key("", "SANDBOXKEY", &pem()), ..Default::default() }, conn).unwrap();
        // Another admin adds a production key and rotates the sandbox one...
        apns_config::save(&ApnsConfig { production: key("", "PRODKEY001", &pem()), sandbox: key("", "SANDBOX002", &pem()), ..Default::default() }, conn).unwrap();
        // ...then a save from a snapshot taken before (the sandbox slot as it was, production absent) lands.
        apns_config::save(&ApnsConfig { sandbox: key("", "SANDBOXKEY", ""), ..Default::default() }, conn).unwrap();
        // Another admin moves the shared slot to a key from a different team; a snapshot with the old team and key ID lands.
        apns_config::save(&ApnsConfig { shared: key("TEAM654321", "SHAREDKEY2", &pem()), ..Default::default() }, conn).unwrap();
        apns_config::save(&ApnsConfig { shared: key("TEAM123456", "SHAREDKEY1", ""), ..Default::default() }, conn).unwrap();
        assert_eq!(
            stored_keys(conn).unwrap().iter().find(|k| k.slot == "shared").map(|k| (k.team_id.clone(), k.key_id.clone())),
            Some(("TEAM654321".to_string(), "SHAREDKEY2".to_string()))
        );
        let keys = stored_keys(conn).unwrap();
        let id = |slot: &str| keys.iter().find(|k| k.slot == slot).map(|k| k.key_id.clone());
        assert_eq!((id("production"), id("sandbox"), id("shared")), (Some("PRODKEY001".into()), Some("SANDBOX002".into()), Some("SHAREDKEY2".into())));
        Ok(())
    });
}

#[test]
fn moving_the_shared_team_leaves_an_untouched_environment_key_under_the_team_it_was_saved_for() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(apns_credentials::table).execute(conn).unwrap();
        // A sandbox key that names no team signs for the shared slot's...
        apns_config::save(&ApnsConfig { shared: key("TEAM123456", "SHAREDKEY1", &pem()), sandbox: key("", "SANDBOXKEY", &pem()), ..Default::default() }, conn).unwrap();
        // ...until an admin moves the shared slot to a key of another team: the sandbox key stays under the team it was saved for.
        apns_config::save(&ApnsConfig { shared: key("TEAM654321", "SHAREDKEY2", &pem()), ..Default::default() }, conn).unwrap();
        let keys = stored_keys(conn).unwrap();
        let team = |slot: &str| keys.iter().find(|k| k.slot == slot).map(|k| k.team_id.clone());
        assert_eq!((team("shared"), team("sandbox")), (Some("TEAM654321".into()), Some("TEAM123456".into())));
        // A sandbox key sent anew with its private key and no team follows the new shared team, as an admin entering it would expect.
        apns_config::save(&ApnsConfig { sandbox: key("", "SANDBOX002", &pem()), ..Default::default() }, conn).unwrap();
        let keys = stored_keys(conn).unwrap();
        assert_eq!(keys.iter().find(|k| k.slot == "sandbox").map(|k| k.team_id.clone()), Some(String::new()));
        Ok(())
    });
}
