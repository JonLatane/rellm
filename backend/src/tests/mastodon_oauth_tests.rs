//! Specs for `ExchangeMastodonCode`: which instances the server will finish a sign-in for (`registered_mastodon_app`), and
//! what it sends to and makes of the instance's `/oauth/token` (`mastodon_oauth::exchange_code_at`, against a local mock).

use diesel::Connection;
use tonic::Code;

use crate::db_connection::PgPooledConnection;
use crate::logic::mastodon_oauth::exchange_code_at;
use crate::protos::*;
use crate::rpcs::{
    configure_server, get_server_configuration_proto, registered_mastodon_app, MastodonApp,
};
use crate::tests::factories::*;

const REDIRECT_URI: &str = "https://rellm.test/oauth-callback.html";

fn app() -> MastodonApp {
    MastodonApp {
        domain: "mastodon.test".to_string(),
        app_id: "the-id".to_string(),
        app_secret: "the-secret".to_string(),
    }
}

fn request() -> ExchangeMastodonCodeRequest {
    ExchangeMastodonCodeRequest {
        instance_host: "mastodon.test".to_string(),
        code: "the-code".to_string(),
        code_verifier: "the-verifier".to_string(),
        redirect_uri: REDIRECT_URI.to_string(),
    }
}

#[test]
fn the_code_is_exchanged_with_the_apps_secret() {
    let (base_url, captured) = serve_capturing(|_, _| {
        ("HTTP/1.1 200 OK", serde_json::json!({ "access_token": "a-token", "token_type": "Bearer" }))
    });

    let response = exchange_code_at(&base_url, &app(), &request()).expect("exchange should succeed");
    assert_eq!(response.access_token, "a-token");
    assert_eq!(response.refresh_token, None);

    let sent = captured.lock().unwrap().join("\n");
    assert!(sent.starts_with("POST /oauth/token "), "{sent}");
    for field in [
        "grant_type=authorization_code",
        "client_id=the-id",
        "client_secret=the-secret",
        "code=the-code",
        "code_verifier=the-verifier",
        "redirect_uri=https%3A%2F%2Frellm.test%2Foauth-callback.html",
    ] {
        assert!(sent.contains(field), "{field} missing from {sent}");
    }
}

#[test]
fn a_refusal_says_whether_the_app_or_the_code_was_at_fault() {
    for (error, expected) in [
        ("invalid_client", "mastodon_app_rejected"),
        ("invalid_grant", "mastodon_code_rejected"),
        ("something_else", "mastodon_request_failed"),
    ] {
        let (base_url, _) =
            serve_capturing(move |_, _| ("HTTP/1.1 401 Unauthorized", serde_json::json!({ "error": error })));
        let status = exchange_code_at(&base_url, &app(), &request()).unwrap_err();
        assert_eq!(status.code(), Code::FailedPrecondition);
        assert_eq!(status.message(), expected);
    }
}

#[test]
fn an_answer_with_no_token_is_a_failure() {
    let (base_url, _) = serve_capturing(|_, _| ("HTTP/1.1 200 OK", serde_json::json!({})));
    let status = exchange_code_at(&base_url, &app(), &request()).unwrap_err();
    assert_eq!(status.message(), "mastodon_request_failed");
}

fn register(conn: &mut PgPooledConnection, app_id: &str, app_secret: &str) {
    let admin = create_user(conn, "mastodon_oauth_admin");
    let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
    let mut config = get_server_configuration_proto(conn).expect("base config");
    config.federation_info.get_or_insert_with(Default::default).mastodon_servers = vec![MastodonServer {
        domain: "mastodon.test".to_string(),
        app_id: app_id.to_string(),
        app_secret: app_secret.to_string(),
        ..Default::default()
    }];
    configure_server(config, &admin, conn).expect("configure should succeed");
}

#[test]
fn only_an_instance_the_admin_registered_is_called() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        register(conn, "the-id", "the-secret");

        let app = registered_mastodon_app("mastodon.test", conn).expect("registered");
        assert_eq!((app.app_id.as_str(), app.app_secret.as_str()), ("the-id", "the-secret"));

        let unknown = registered_mastodon_app("169.254.169.254", conn).err().expect("not registered");
        assert_eq!(unknown.message(), "mastodon_server_not_configured");
        Ok(())
    });
}

#[test]
fn an_app_without_its_secret_says_so() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        register(conn, "the-id", "");
        let status = registered_mastodon_app("mastodon.test", conn).err().expect("no secret");
        assert_eq!(status.message(), "mastodon_app_secret_missing");
        Ok(())
    });
}
