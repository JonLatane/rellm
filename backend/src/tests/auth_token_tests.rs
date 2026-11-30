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

// ---------------------------------------------------------------------------------------------
// Signing out on a password change
// ---------------------------------------------------------------------------------------------

/// Whether `refresh_token` still mints access tokens.
fn session_alive(conn: &mut Conn, refresh_token: &str) -> bool {
    refresh(conn, refresh_token).is_ok()
}

fn reset(
    conn: &mut Conn,
    caller: &crate::models::User,
    target: Option<i64>,
    keep_session: Option<i64>,
    password: &str,
) -> Result<(), Status> {
    use crate::marshaling::ToProtoId;
    crate::rpcs::reset_password_keeping_session(
        ResetPasswordRequest {
            user_id: target.map(|id| id.to_proto_id()),
            password: password.to_string(),
        },
        caller,
        keep_session,
        conn,
    )
}

/// A fresh random password for each use -- never a literal (see `sms_email_auth_tests::test_password`).
fn new_password() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

fn refresh_token_id(conn: &mut Conn, refresh_token: &str) -> i64 {
    user_refresh_tokens::table
        .filter(user_refresh_tokens::token.eq(refresh_token))
        .select(user_refresh_tokens::id)
        .first(conn)
        .unwrap()
}

#[test]
fn changing_your_own_password_signs_out_every_other_session_but_not_this_one() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "pw_self");
        let bystander = create_user(conn, "pw_self_bystander");
        let here = login(conn, user.id, None);
        let stolen = login(conn, user.id, None);
        let expiring = login(conn, user.id, Some(SystemTime::now() + DAY * 5));
        let other_users = login(conn, bystander.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);

        reset(conn, &user, None, Some(here_id), &new_password()).unwrap();

        // The session that asked is still signed in...
        assert!(session_alive(conn, &here.refresh_token.as_ref().unwrap().token));
        assert_eq!(authed(conn, &here.access_token.as_ref().unwrap().token).unwrap(), Some(user.id));
        // ...every other one is gone, refresh tokens and the access tokens they minted alike...
        for gone in [&stolen, &expiring] {
            let error = refresh(conn, &gone.refresh_token.as_ref().unwrap().token).unwrap_err();
            assert_eq!(error.message(), "not_authorized");
            let error = authed(conn, &gone.access_token.as_ref().unwrap().token).unwrap_err();
            assert_eq!(error.message(), "invalid_auth_token");
        }
        assert_eq!(count_refresh_tokens(conn, user.id), 1);
        // ...and nobody else's sessions were touched.
        assert!(session_alive(conn, &other_users.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn a_password_change_with_no_session_to_keep_signs_out_everything() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "pw_no_session");
        login(conn, user.id, None);
        login(conn, user.id, None);

        // `rpcs::reset_password` (no session known) -- e.g. a caller that isn't a client session.
        crate::rpcs::reset_password(
            ResetPasswordRequest { user_id: None, password: new_password() },
            &user,
            conn,
        )
        .unwrap();
        assert_eq!(count_refresh_tokens(conn, user.id), 0);
        Ok(())
    });
}

#[test]
fn an_admin_resetting_someone_elses_password_signs_that_user_out_everywhere() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let admin = create_user(conn, "pw_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let victim = create_user(conn, "pw_victim");
        let admin_session = login(conn, admin.id, None);
        let victim_a = login(conn, victim.id, None);
        let victim_b = login(conn, victim.id, None);
        // Even if the admin's own session id were (wrongly) passed as the one to keep, it isn't the victim's to keep.
        let admin_id = refresh_token_id(conn, &admin_session.refresh_token.as_ref().unwrap().token);

        reset(conn, &admin, Some(victim.id), Some(admin_id), &new_password()).unwrap();

        assert_eq!(count_refresh_tokens(conn, victim.id), 0);
        assert!(!session_alive(conn, &victim_a.refresh_token.as_ref().unwrap().token));
        assert!(!session_alive(conn, &victim_b.refresh_token.as_ref().unwrap().token));
        assert!(session_alive(conn, &admin_session.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn a_rejected_password_change_signs_nobody_out() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "pw_rejected");
        let other = create_user(conn, "pw_rejected_other");
        let session = login(conn, user.id, None);
        let target_session = login(conn, other.id, None);

        // Too short to be a password.
        let too_short = "x".repeat(3);
        assert_eq!(reset(conn, &user, None, None, &too_short).unwrap_err().code(), Code::InvalidArgument);
        // Not an Admin, so not allowed to reset someone else's.
        assert!(reset(conn, &user, Some(other.id), None, &new_password()).is_err());

        assert!(session_alive(conn, &session.refresh_token.as_ref().unwrap().token));
        assert!(session_alive(conn, &target_session.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

/// A renewal racing a password change must not leave a session behind: `AccessToken` reads the old
/// refresh token and inserts its replacement, while `ResetPassword` deletes the user's tokens. One
/// thread renews the old token over and over while another changes the password (hashing it takes
/// about a second -- a lone renewal would always finish first), on separate connections with real
/// commits (unlike the specs above, so the user is deleted at the end); whichever renewals land
/// before the reset's transaction or while it waits on them, nothing may survive it.
#[test]
fn a_renewal_racing_a_password_change_never_survives_it() {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    // The one spec here that can't run inside `test_transaction`: two connections have to see each other's commits. So
    // the user (whose deletion takes its tokens with it) is removed by a drop guard, which runs even if an assertion fails.
    struct DeleteUserOnDrop(i64);
    impl Drop for DeleteUserOnDrop {
        fn drop(&mut self) {
            let _ = diesel::delete(crate::schema::users::table.find(self.0)).execute(&mut test_conn());
        }
    }

    let mut setup = test_conn();
    let user = create_user(&mut setup, &format!("pw_race_{}", uuid::Uuid::new_v4().simple()));
    let _cleanup = DeleteUserOnDrop(user.id);
    let mut survivors = 0;
    for _ in 0..6 {
        // Expiring soon enough to be renewed (a replacement is *inserted*, which is what can slip past).
        let old = login(&mut setup, user.id, Some(SystemTime::now() + DAY * 5));
        let old_token = old.refresh_token.unwrap().token;
        let done = Arc::new(AtomicBool::new(false));

        let renewals = {
            let done = done.clone();
            std::thread::spawn(move || {
                let mut conn = test_conn();
                let mut renewed = 0;
                while !done.load(Ordering::SeqCst) {
                    if refresh(&mut conn, &old_token).is_ok() {
                        renewed += 1;
                    }
                }
                renewed
            })
        };
        let mut conn = test_conn();
        reset(&mut conn, &user, None, None, &new_password()).unwrap();
        done.store(true, Ordering::SeqCst);
        let renewed = renewals.join().unwrap();
        println!("round: {renewed} renewal(s) succeeded");

        survivors += count_refresh_tokens(&mut setup, user.id);
        // Start the next round from nothing.
        diesel::delete(user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(user.id)))
            .execute(&mut setup)
            .unwrap();
    }
    assert_eq!(survivors, 0, "{survivors} refresh token(s) survived a concurrent password change");
}
