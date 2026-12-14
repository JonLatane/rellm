//! Specs for the FCM service account an admin saves in `ConfigureServer` (`web_push::fcm_config`): a write-only key file, admin-only
//! visibility, a blank one keeping what is stored, `clear_service_account` removing it, and the saved key replacing the environment
//! variable.

use diesel::*;
use serde_json::json;
use tonic::Code;

use crate::protos::*;
use crate::rpcs::{configure_server, get_server_configuration};
use crate::schema::fcm_credentials;
use crate::tests::factories::*;
use crate::web_push::fcm::FcmCredentials;
use crate::web_push::fcm_config::{self, credentials_for, stored_json};

/// A service account file around a throwaway 2048-bit RSA key made for these specs (kept as bare base64 so it is never mistaken for
/// a real credential).
fn service_account(project: &str) -> String {
    let pem = format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", include_str!("../web_push/test_rsa_key.b64").trim());
    json!({ "type": "service_account", "project_id": project, "client_email": format!("push@{}.iam.gserviceaccount.com", project), "private_key": pem }).to_string()
}

fn fcm(json: &str) -> Option<FcmConfig> {
    Some(FcmConfig { service_account_json: json.into(), ..Default::default() })
}

#[test]
fn the_saved_key_is_write_only_and_a_blank_one_keeps_what_is_stored() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(fcm_credentials::table).execute(conn).unwrap();
        let admin = create_user(conn, "fcm_cfg_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let other = create_user(conn, "fcm_cfg_other");

        let mut config = get_server_configuration((), &Some(&admin), conn)?;
        config.fcm_config = fcm(&service_account("rellm-one"));
        let saved = configure_server(config.clone(), &admin, conn)?;
        let shown = saved.fcm_config.expect("the saving admin sees it");
        assert_eq!(shown.service_account_json, "");
        assert!(shown.service_account_set && !shown.using_environment);
        assert_eq!((shown.project_id.as_str(), shown.client_email.as_str()), ("rellm-one", "push@rellm-one.iam.gserviceaccount.com"));

        // Only an admin sees even the project, and nobody sees the file.
        assert_eq!(get_server_configuration((), &Some(&admin), conn)?.fcm_config.unwrap().project_id, "rellm-one");
        assert!(get_server_configuration((), &Some(&other), conn)?.fcm_config.is_none());
        assert!(get_server_configuration((), &None, conn)?.fcm_config.is_none());

        // Saving the configuration back as it was read (blank file) keeps the stored key...
        config.fcm_config = Some(get_server_configuration((), &Some(&admin), conn)?.fcm_config.unwrap());
        configure_server(config.clone(), &admin, conn)?;
        assert!(stored_json(conn).unwrap().unwrap().contains("rellm-one"));
        // ...an unset message leaves it alone too...
        config.fcm_config = None;
        configure_server(config.clone(), &admin, conn)?;
        assert!(stored_json(conn).unwrap().is_some());
        // ...a new file replaces it...
        config.fcm_config = fcm(&service_account("rellm-two"));
        configure_server(config.clone(), &admin, conn)?;
        assert!(stored_json(conn).unwrap().unwrap().contains("rellm-two"));
        // ...and only `clear_service_account` removes it.
        config.fcm_config = Some(FcmConfig { clear_service_account: true, ..Default::default() });
        configure_server(config, &admin, conn)?;
        assert!(stored_json(conn).unwrap().is_none());
        Ok(())
    });
}

#[test]
fn a_file_that_cannot_sign_is_refused_and_nothing_is_saved() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(fcm_credentials::table).execute(conn).unwrap();
        let try_save = |conn: &mut crate::db_connection::PgPooledConnection, json: &str| fcm_config::save(&FcmConfig { service_account_json: json.into(), ..Default::default() }, conn).unwrap_err();

        assert_eq!(try_save(conn, "not json").message(), "fcm_service_account_not_json");
        // (What the app's own `google-services.json` looks like: no service account in it.)
        assert_eq!(try_save(conn, r#"{"project_info":{"project_id":"p"},"client":[]}"#).message(), "fcm_service_account_invalid");
        assert_eq!(try_save(conn, &service_account("p").replace("service_account", "authorized_user")).message(), "fcm_service_account_invalid");
        assert_eq!(try_save(conn, &service_account("rellm/test")).message(), "fcm_service_account_invalid", "a project id is part of a URL path");
        let bad_key = json!({ "type": "service_account", "project_id": "p", "client_email": "e@p", "private_key": "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----" });
        let refusal = try_save(conn, &bad_key.to_string());
        assert_eq!((refusal.code(), refusal.message()), (Code::InvalidArgument, "fcm_private_key_invalid"));
        assert_eq!(try_save(conn, &"x".repeat(17_000)).message(), "fcm_service_account_too_large");
        assert!(stored_json(conn).unwrap().is_none());
        Ok(())
    });
}

#[test]
fn only_a_real_change_reports_that_the_stored_key_changed() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        diesel::delete(fcm_credentials::table).execute(conn).unwrap();
        let file = service_account("rellm-one");
        let config = |json: &str, clear: bool| FcmConfig { service_account_json: json.into(), clear_service_account: clear, ..Default::default() };
        assert!(fcm_config::save(&config(&file, false), conn)?, "a first key is a change");
        assert!(!fcm_config::save(&config(&file, false), conn)?, "the same file again is not");
        assert!(!fcm_config::save(&config("", false), conn)?, "a blank one keeps it");
        assert!(fcm_config::save(&config(&service_account("rellm-two"), false), conn)?, "another file is");
        assert!(fcm_config::save(&config("", true), conn)?, "removing one is");
        assert!(!fcm_config::save(&config("", true), conn)?, "removing none is not");
        Ok(())
    });
}

#[test]
fn a_saved_key_replaces_the_environment_variable_entirely() {
    let env = service_account("from-env");
    let saved = service_account("from-db");
    // (Only the saved file is looked at when there is one: a saved key that no longer parses sends nothing rather than falling back.)
    assert_eq!(credentials_for(Some(&saved)).unwrap().project_id(), "from-db");
    assert!(credentials_for(Some("not json")).is_none());
    assert!(FcmCredentials::parse(&env).is_ok());
}
