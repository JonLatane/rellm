//! Specs for the access/refresh token flow: `AccessToken` (`rpcs::access_token`) and the
//! request-time check that turns an `authorization` access token into a user
//! (`auth::get_auth_user_id`, shared with the media endpoints via `user_id_for_access_token`).

use std::time::{Duration, SystemTime};

use diesel::prelude::*;
use diesel::Connection;
use tonic::{Code, Request, Status};

use crate::auth::{generate_access_token, generate_refresh_and_access_token, get_auth_user_id};
use crate::protos::*;
use crate::rpcs::access_token;
use crate::schema::{user_access_tokens, user_refresh_tokens};
use crate::tests::factories::*;

const DAY: Duration = Duration::from_secs(60 * 60 * 24);

type Conn = crate::db_connection::PgPooledConnection;

/// A refresh token for `user_id` expiring at `expires_at` (`None` = never), and its access token.
fn login(conn: &mut Conn, user_id: i64, expires_at: Option<SystemTime>) -> RefreshTokenResponse {
    generate_refresh_and_access_token(user_id, conn, &expires_at.map(Into::into))
}

/// Backdates a refresh token's expiry (`generate_refresh_and_access_token` won't mint one that
/// has already expired... and neither would a real client; this is time passing).
fn set_refresh_expiry(conn: &mut Conn, token: &str, expires_at: Option<SystemTime>) {
    diesel::update(user_refresh_tokens::table.filter(user_refresh_tokens::token.eq(token)))
        .set(user_refresh_tokens::expires_at.eq(expires_at))
        .execute(conn)
        .unwrap();
}

fn refresh(conn: &mut Conn, refresh_token: &str) -> Result<AccessTokenResponse, Status> {
    access_token(
        AccessTokenRequest {
            refresh_token: refresh_token.to_string(),
            expires_at: None,
        },
        conn,
    )
}

fn authed(conn: &mut Conn, token: &str) -> Result<Option<i64>, Status> {
    let mut request = Request::new(());
    request
        .metadata_mut()
        .insert("authorization", token.parse().unwrap());
    get_auth_user_id(&request, conn)
}

fn count_refresh_tokens(conn: &mut Conn, user_id: i64) -> i64 {
    user_refresh_tokens::table
        .filter(user_refresh_tokens::user_id.eq(user_id))
        .count()
        .get_result(conn)
        .unwrap()
}

#[test]
fn a_non_expiring_refresh_token_is_never_rotated() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "no_rotation");
        let tokens = login(conn, user.id, None);
        let refresh_token = tokens.refresh_token.unwrap().token;

        // The old behavior rotated on roughly 1 call in 21 (and shortened the old token's life
        // to six minutes), so a good number of calls would have caught it.
        for _ in 0..100 {
            let response = refresh(conn, &refresh_token).unwrap();
            assert!(response.refresh_token.is_none());
            let access = response.access_token.unwrap();
            assert_eq!(authed(conn, &access.token).unwrap(), Some(user.id));
        }
        assert_eq!(count_refresh_tokens(conn, user.id), 1);
        let expiry: Option<SystemTime> = user_refresh_tokens::table
            .filter(user_refresh_tokens::token.eq(&refresh_token))
            .select(user_refresh_tokens::expires_at)
            .first(conn)
            .unwrap();
        assert_eq!(expiry, None);
        Ok(())
    });
}

#[test]
fn a_fresh_expiring_refresh_token_works_and_is_not_swapped() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "fresh_expiring");
        let tokens = login(conn, user.id, Some(SystemTime::now() + DAY * 14));
        let refresh_token = tokens.refresh_token.unwrap().token;

        // Used to be rejected with `not_authorized`: the expiry check was inverted.
        let response = refresh(conn, &refresh_token).unwrap();
        assert!(response.refresh_token.is_none());
        let access = response.access_token.unwrap();
        assert_eq!(authed(conn, &access.token).unwrap(), Some(user.id));
        assert_eq!(count_refresh_tokens(conn, user.id), 1);
        Ok(())
    });
}

#[test]
fn an_expiring_refresh_token_nearing_its_end_is_renewed_and_the_old_one_still_works() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "renewing");
        let tokens = login(conn, user.id, Some(SystemTime::now() + DAY * 5));
        let old_refresh_token = tokens.refresh_token.unwrap().token;

        let response = refresh(conn, &old_refresh_token).unwrap();
        let new_refresh_token = response.refresh_token.expect("a replacement refresh token");
        assert_ne!(new_refresh_token.token, old_refresh_token);
        // The replacement is good for the full lifetime.
        let new_expiry: SystemTime = new_refresh_token.expires_at.unwrap().try_into().unwrap();
        assert!(new_expiry > SystemTime::now() + DAY * 13);
        let access = response.access_token.unwrap();
        assert_eq!(authed(conn, &access.token).unwrap(), Some(user.id));

        // A client that never saw that response (lost connection, another tab) keeps working
        // with the token it has, rather than being signed out...
        assert!(refresh(conn, &old_refresh_token).is_ok());
        // ...and so does the new one.
        assert!(refresh(conn, &new_refresh_token.token).is_ok());
        Ok(())
    });
}

#[test]
fn an_expired_refresh_token_is_rejected_and_never_revived() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "expired_refresh");
        let tokens = login(conn, user.id, Some(SystemTime::now() + DAY));
        let refresh_token = tokens.refresh_token.unwrap().token;
        set_refresh_expiry(conn, &refresh_token, Some(SystemTime::now() - Duration::from_secs(60)));

        // Used to mint a brand-new 14-day pair: an expired token renewed itself forever.
        let error = refresh(conn, &refresh_token).unwrap_err();
        assert_eq!(error.code(), Code::Unauthenticated);
        assert_eq!(error.message(), "not_authorized");
        assert_eq!(count_refresh_tokens(conn, user.id), 1);
        Ok(())
    });
}

#[test]
fn an_unknown_refresh_token_is_rejected() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let error = refresh(conn, "not-a-token").unwrap_err();
        assert_eq!(error.code(), Code::Unauthenticated);
        assert_eq!(error.message(), "not_authorized");
        Ok(())
    });
}

#[test]
fn requests_with_no_authorization_are_anonymous() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let request = Request::new(());
        assert_eq!(get_auth_user_id(&request, conn).unwrap(), None);
        Ok(())
    });
}

#[test]
fn an_unknown_access_token_is_invalid() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let error = authed(conn, "not-a-token").unwrap_err();
        assert_eq!(error.code(), Code::Unauthenticated);
        assert_eq!(error.message(), "invalid_auth_token");
        Ok(())
    });
}

#[test]
fn an_expired_access_token_is_invalid_even_before_the_cleanup_job_runs() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "expired_access");
        let tokens = login(conn, user.id, None);
        let access = tokens.access_token.unwrap().token;
        assert_eq!(authed(conn, &access).unwrap(), Some(user.id));

        diesel::update(user_access_tokens::table.filter(user_access_tokens::token.eq(&access)))
            .set(user_access_tokens::expires_at.eq(SystemTime::now() - Duration::from_secs(1)))
            .execute(conn)
            .unwrap();
        let error = authed(conn, &access).unwrap_err();
        assert_eq!(error.code(), Code::Unauthenticated);
        assert_eq!(error.message(), "invalid_auth_token");
        Ok(())
    });
}

#[test]
fn an_access_token_of_an_expired_refresh_token_is_invalid() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "expired_parent");
        let tokens = login(conn, user.id, Some(SystemTime::now() + DAY));
        let refresh_token = tokens.refresh_token.unwrap().token;
        let access = tokens.access_token.unwrap().token;
        assert_eq!(authed(conn, &access).unwrap(), Some(user.id));

        set_refresh_expiry(conn, &refresh_token, Some(SystemTime::now() - Duration::from_secs(1)));
        assert_eq!(
            authed(conn, &access).unwrap_err().message(),
            "invalid_auth_token"
        );

        // A non-expiring refresh token's access tokens stay good.
        let other = login(conn, user.id, None);
        assert_eq!(
            authed(conn, &other.access_token.unwrap().token).unwrap(),
            Some(user.id)
        );
        Ok(())
    });
}

#[test]
fn an_access_token_minted_from_a_refresh_token_authenticates_its_user() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "mint_access");
        let other = create_user(conn, "mint_access_other");
        let tokens = login(conn, user.id, None);
        let refresh_token_id: i64 = user_refresh_tokens::table
            .filter(user_refresh_tokens::user_id.eq(user.id))
            .select(user_refresh_tokens::id)
            .first(conn)
            .unwrap();
        let access = generate_access_token(refresh_token_id, conn);
        assert_eq!(authed(conn, &access.token).unwrap(), Some(user.id));
        assert_ne!(authed(conn, &access.token).unwrap(), Some(other.id));
        drop(tokens);
        Ok(())
    });
}
