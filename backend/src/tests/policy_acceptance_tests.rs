//! Specs for policy versions (`ConfigureServer`) and their acceptance (`logic::policies`).

use diesel::Connection;

use crate::db_connection::PgPooledConnection;
use crate::protos::*;
use crate::rpcs::{
    accept_policies, configure_server, create_account, get_current_user, get_server_configuration_proto,
};
use crate::tests::factories::*;

fn admin(conn: &mut PgPooledConnection) -> crate::models::User {
    let user = create_user(conn, "policy_admin");
    grant_permissions(conn, &user, vec![Permission::Admin]);
    crate::models::get_user(user.id, conn).expect("admin")
}

fn save(conn: &mut PgPooledConnection, admin: &crate::models::User, privacy: &str, media: &str) -> ServerInfo {
    let mut config = get_server_configuration_proto(conn).expect("config");
    let info = config.server_info.get_or_insert_default();
    info.privacy_policy = Some(privacy.to_string());
    info.media_policy = Some(media.to_string());
    // Whatever a client claims is ignored.
    info.privacy_policy_updated_at = Some(Default::default());
    configure_server(config, admin, conn).expect("configure").server_info.expect("server_info")
}

fn pending(conn: &mut PgPooledConnection, user: &crate::models::User) -> Option<PendingPolicies> {
    get_current_user((), user, conn).expect("current user").pending_policies
}

#[test]
fn a_policy_gets_a_new_version_only_when_its_text_changes() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let admin = admin(conn);
        let first = save(conn, &admin, "Privacy.\nLine two.", "Media.");
        let privacy = first.privacy_policy_updated_at.expect("privacy version");
        let media = first.media_policy_updated_at.expect("media version");
        assert!(privacy.seconds > 0);

        let same = save(conn, &admin, "  Privacy.\r\nLine two.\n", "Media.");
        assert_eq!(same.privacy_policy_updated_at, Some(privacy));
        assert_eq!(same.media_policy_updated_at, Some(media));

        // Bare carriage returns are line endings too.
        let same = save(conn, &admin, "Privacy.\rLine two.", "Media.");
        assert_eq!(same.privacy_policy_updated_at, Some(privacy));

        let changed = save(conn, &admin, "New privacy.", "Media.");
        assert!(changed.privacy_policy_updated_at.expect("version").seconds > privacy.seconds);
        assert_eq!(changed.media_policy_updated_at, Some(media));
        Ok(())
    });
}

#[test]
fn a_changed_policy_is_pending_until_accepted() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let admin = admin(conn);
        let user = create_user(conn, "policy_reader");
        let first = save(conn, &admin, "Privacy.", "Media.");
        let asked = pending(conn, &user).expect("both pending");
        assert_eq!(asked.privacy_policy_updated_at, first.privacy_policy_updated_at);
        assert_eq!(asked.media_policy_updated_at, first.media_policy_updated_at);

        let answered = accept_policies(
            AcceptPoliciesRequest {
                privacy_policy_updated_at: asked.privacy_policy_updated_at,
                media_policy_updated_at: asked.media_policy_updated_at,
            },
            &user,
            conn,
        )?;
        assert_eq!(answered.pending_policies, None);

        let second = save(conn, &admin, "Privacy, revised.", "Media.");
        let asked = pending(conn, &user).expect("privacy pending");
        assert_eq!(asked.privacy_policy_updated_at, second.privacy_policy_updated_at);
        assert_eq!(asked.media_policy_updated_at, None);

        // The version they were shown before the change is refused.
        let stale = accept_policies(
            AcceptPoliciesRequest { privacy_policy_updated_at: first.privacy_policy_updated_at, media_policy_updated_at: None },
            &user,
            conn,
        );
        assert_eq!(stale.expect_err("stale").message(), "policy_changed");
        assert!(pending(conn, &user).is_some());

        // A removed policy leaves nothing to accept.
        save(conn, &admin, "", "Media.");
        assert_eq!(pending(conn, &user), None);
        Ok(())
    });
}

#[test]
fn a_signup_records_the_versions_it_echoes() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let admin = admin(conn);
        let info = save(conn, &admin, "Privacy.", "Media.");
        let signup = |name: &str, echo: bool| CreateAccountRequest {
            username: name.to_string(),
            password: "correct horse battery".to_string(),
            accepted_privacy_policy_updated_at: info.privacy_policy_updated_at.filter(|_| echo),
            accepted_media_policy_updated_at: info.media_policy_updated_at.filter(|_| echo),
            ..Default::default()
        };
        let accepted = create_account(signup("policy_signup", true), conn)?.user.expect("user");
        assert_eq!(accepted.pending_policies, None);

        // A client that predates this echoes nothing, and is asked later.
        let older = create_account(signup("policy_old_client", false), conn)?.user.expect("user");
        assert!(older.pending_policies.is_some());
        Ok(())
    });
}
