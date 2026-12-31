//! Specs for the access/refresh token flow: `AccessToken` (`rpcs::access_token`) and the
//! request-time check that turns an `authorization` access token into a user
//! (`auth::get_auth_user_id`, shared with the media endpoints via `user_id_for_access_token`).

use std::time::{Duration, SystemTime};

use diesel::prelude::*;
use diesel::Connection;
use tonic::{Code, Request, Status};

use crate::auth::{generate_access_token, generate_refresh_and_access_token, get_auth_user_and_session, get_auth_user_id};
use crate::protos::*;
use crate::rpcs::{access_token, login_at};
use crate::schema::{user_access_tokens, user_refresh_tokens, users};
use crate::tests::factories::*;

const DAY: Duration = Duration::from_secs(60 * 60 * 24);

type Conn = crate::db_connection::PgPooledConnection;

/// A refresh token for `user_id` expiring at `expires_at` (`None` = never), and its access token.
fn login(conn: &mut Conn, user_id: i64, expires_at: Option<SystemTime>) -> RefreshTokenResponse {
    generate_refresh_and_access_token(user_id, conn, &expires_at.map(Into::into), None)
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
            device_name: None,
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
fn an_expiring_refresh_token_nearing_its_end_is_renewed_in_place() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "renewing");
        let tokens = login(conn, user.id, Some(SystemTime::now() + DAY * 5));
        let token = tokens.refresh_token.unwrap().token;

        let response = refresh(conn, &token).unwrap();
        // Same secret, new expiry: the client stores what comes back, and there is still exactly one refresh
        // token for this device -- nothing for a sign-out to miss.
        let renewed = response.refresh_token.expect("the refresh token, with its new expiration");
        assert_eq!(renewed.token, token);
        let new_expiry: SystemTime = renewed.expires_at.unwrap().try_into().unwrap();
        assert!(new_expiry > SystemTime::now() + DAY * 13);
        assert_eq!(count_refresh_tokens(conn, user.id), 1);
        let stored: Option<SystemTime> = user_refresh_tokens::table
            .filter(user_refresh_tokens::token.eq(&token))
            .select(user_refresh_tokens::expires_at)
            .first(conn)
            .unwrap();
        assert!(stored.unwrap() > SystemTime::now() + DAY * 13);
        let access = response.access_token.unwrap();
        assert_eq!(authed(conn, &access.token).unwrap(), Some(user.id));

        // And it keeps working: now with plenty of life, so no further renewal.
        let again = refresh(conn, &token).unwrap();
        assert!(again.refresh_token.is_none());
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

#[test]
fn the_user_and_their_session_come_from_one_lookup_and_a_vanished_session_is_an_error() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "one_lookup");
        let tokens = login(conn, user.id, None);
        let session_id = refresh_token_id(conn, &tokens.refresh_token.as_ref().unwrap().token);
        let request_with = |token: &str| {
            let mut request = Request::new(());
            request.metadata_mut().insert("authorization", token.parse().unwrap());
            request
        };

        let (found, session) = get_auth_user_and_session(&request_with(&tokens.access_token.as_ref().unwrap().token), conn).unwrap().unwrap();
        assert_eq!((found.id, session), (user.id, session_id));
        assert!(get_auth_user_and_session(&Request::new(()), conn).unwrap().is_none(), "anonymous");

        // The session ends: the request is refused outright. There is no "a user, but no session" for the checks that depend
        // on the session to be skipped for.
        diesel::delete(user_refresh_tokens::table.find(session_id)).execute(conn).unwrap();
        let error = get_auth_user_and_session(&request_with(&tokens.access_token.as_ref().unwrap().token), conn).unwrap_err();
        assert_eq!((error.code(), error.message()), (Code::Unauthenticated, "invalid_auth_token"));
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
    current_password: Option<&str>,
    password: &str,
) -> Result<(), Status> {
    use crate::marshaling::ToProtoId;
    crate::rpcs::reset_password_keeping_session(
        ResetPasswordRequest {
            user_id: target.map(|id| id.to_proto_id()),
            password: password.to_string(),
            current_password: current_password.map(str::to_string),
            verification_code: None,
        },
        caller,
        keep_session,
        conn,
    )
}

/// A fresh random password for each use -- never a literal (see `sms_email_auth_tests::test_password`).
fn rename_session(
    conn: &mut Conn,
    user: &crate::models::User,
    session: Option<i64>,
    id: Option<i64>,
    device_name: &str,
) -> Result<RefreshTokenMetadata, Status> {
    crate::rpcs::update_refresh_token(
        UpdateRefreshTokenRequest { id: id.map(|id| id as u64), device_name: device_name.to_string() },
        user,
        session,
        conn,
    )
}

fn listed_device_name(conn: &mut Conn, user: &crate::models::User, id: i64) -> Option<String> {
    crate::rpcs::get_current_user_refresh_tokens((), user, None, conn)
        .unwrap()
        .refresh_tokens
        .into_iter()
        .find(|t| t.id == id as u64)
        .unwrap()
        .device_name
}

#[test]
fn a_login_records_the_device_it_names_and_leaves_an_unnamed_one_unnamed() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "login_device_name");
        let password = uuid::Uuid::new_v4().simple().to_string();
        diesel::update(users::table.find(user.id))
            .set((users::password_salted_hash.eq(bcrypt::hash(&password, 4).unwrap()), users::has_password.eq(true)))
            .execute(conn)
            .unwrap();
        let sign_in = |conn: &mut Conn, device_name: Option<&str>| {
            login_at(
                None,
                LoginRequest {
                    request: Some(login_request::Request::UsernamePassword(UsernamePasswordLoginRequest {
                        username: "login_device_name".to_string(),
                        password: password.clone(),
                        expires_at: None,
                        device_name: device_name.map(str::to_string),
                        user_id: None,
                    })),
                    code_challenge: None,
                },
                conn,
            )
            .unwrap()
        };
        let named = sign_in(conn, Some("  Rellm Tamagui App \u{202E}on Chrome "));
        let unnamed = sign_in(conn, None);
        let long = sign_in(conn, Some(&"x".repeat(500)));

        let device_name_of = |conn: &mut Conn, response: &RefreshTokenResponse| {
            let token = &response.refresh_token.as_ref().unwrap().token;
            user_refresh_tokens::table
                .filter(user_refresh_tokens::token.eq(token))
                .filter(user_refresh_tokens::user_id.eq(user.id))
                .select(user_refresh_tokens::device_name)
                .first::<Option<String>>(conn)
                .unwrap()
        };
        assert_eq!(device_name_of(conn, &named).as_deref(), Some("Rellm Tamagui App on Chrome"));
        assert_eq!(device_name_of(conn, &unnamed), None);
        assert_eq!(device_name_of(conn, &long).unwrap().chars().count(), 100, "cut to length, not refused");
        Ok(())
    });
}

#[test]
fn an_account_created_with_a_device_name_records_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "create_account_device");
        let tokens = generate_refresh_and_access_token(user.id, conn, &None, Some("Rellm Flutter App on Android"));
        let id = refresh_token_id(conn, &tokens.refresh_token.as_ref().unwrap().token);
        assert_eq!(listed_device_name(conn, &user, id).as_deref(), Some("Rellm Flutter App on Android"));
        Ok(())
    });
}

#[test]
fn the_current_session_is_renamed_by_default_and_the_list_shows_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "rename_self");
        let here = login(conn, user.id, None);
        let elsewhere = login(conn, user.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);
        let elsewhere_id = refresh_token_id(conn, &elsewhere.refresh_token.as_ref().unwrap().token);

        let renamed = rename_session(conn, &user, Some(here_id), None, "  Kitchen laptop ").unwrap();
        assert_eq!((renamed.id, renamed.is_this_device), (here_id as u64, true));
        assert_eq!(renamed.device_name.as_deref(), Some("Kitchen laptop"));
        assert_eq!(listed_device_name(conn, &user, here_id).as_deref(), Some("Kitchen laptop"));
        assert_eq!(listed_device_name(conn, &user, elsewhere_id), None, "no other session is touched");

        // An empty name clears it again.
        assert_eq!(rename_session(conn, &user, Some(here_id), None, "   ").unwrap().device_name, None);
        assert_eq!(listed_device_name(conn, &user, here_id), None);
        Ok(())
    });
}

/// `AccessToken` as a client that now says what device it is.
fn refresh_as(conn: &mut Conn, refresh_token: &str, device_name: Option<&str>) -> Result<AccessTokenResponse, Status> {
    access_token(
        AccessTokenRequest {
            refresh_token: refresh_token.to_string(),
            expires_at: None,
            device_name: device_name.map(str::to_string),
        },
        conn,
    )
}

#[test]
fn getting_an_access_token_keeps_the_device_name_current() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "refresh_names_device");
        let tokens = generate_refresh_and_access_token(user.id, conn, &None, Some("Safari 17 on iOS 17"));
        let refresh_token = tokens.refresh_token.as_ref().unwrap().token.clone();
        let id = refresh_token_id(conn, &refresh_token);

        // The device updated: the next refresh says so, and the session's name follows.
        refresh_as(conn, &refresh_token, Some("Safari 18 on iOS 18"))?;
        assert_eq!(listed_device_name(conn, &user, id).as_deref(), Some("Safari 18 on iOS 18"));
        // Saying the same thing again, or nothing at all, changes nothing -- a client that can't say never un-names its session.
        refresh_as(conn, &refresh_token, Some("Safari 18 on iOS 18"))?;
        refresh_as(conn, &refresh_token, None)?;
        refresh_as(conn, &refresh_token, Some("   "))?;
        assert_eq!(listed_device_name(conn, &user, id).as_deref(), Some("Safari 18 on iOS 18"));
        // A session that started with no name is named by the first refresh that has one.
        let unnamed = generate_refresh_and_access_token(user.id, conn, &None, None);
        let unnamed_id = refresh_token_id(conn, &unnamed.refresh_token.as_ref().unwrap().token);
        assert_eq!(listed_device_name(conn, &user, unnamed_id), None);
        refresh_as(conn, &unnamed.refresh_token.as_ref().unwrap().token, Some("  Firefox 128 on Linux "))?;
        assert_eq!(listed_device_name(conn, &user, unnamed_id).as_deref(), Some("Firefox 128 on Linux"));
        Ok(())
    });
}

#[test]
fn a_name_the_user_chose_is_not_overwritten_by_a_refresh() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "refresh_keeps_chosen_name");
        let tokens = generate_refresh_and_access_token(user.id, conn, &None, Some("Safari 17 on iOS 17"));
        let refresh_token = tokens.refresh_token.as_ref().unwrap().token.clone();
        let id = refresh_token_id(conn, &refresh_token);

        rename_session(conn, &user, Some(id), None, "Jon's phone")?;
        refresh_as(conn, &refresh_token, Some("Safari 18 on iOS 18"))?;
        assert_eq!(listed_device_name(conn, &user, id).as_deref(), Some("Jon's phone"));

        // Clearing the name is a choice too: the session stays unnamed rather than being named again.
        rename_session(conn, &user, Some(id), None, "")?;
        refresh_as(conn, &refresh_token, Some("Safari 18 on iOS 18"))?;
        assert_eq!(listed_device_name(conn, &user, id), None);

        // Only that session: another of the same user's still follows its device.
        let other = generate_refresh_and_access_token(user.id, conn, &None, Some("Chrome 126 on Windows"));
        let other_id = refresh_token_id(conn, &other.refresh_token.as_ref().unwrap().token);
        refresh_as(conn, &other.refresh_token.as_ref().unwrap().token, Some("Chrome 127 on Windows"))?;
        assert_eq!(listed_device_name(conn, &user, other_id).as_deref(), Some("Chrome 127 on Windows"));
        Ok(())
    });
}

#[test]
fn a_refresh_that_is_refused_changes_no_name() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "refresh_refused_names_nothing");
        let tokens = generate_refresh_and_access_token(user.id, conn, &None, Some("Before"));
        let refresh_token = tokens.refresh_token.as_ref().unwrap().token.clone();
        let id = refresh_token_id(conn, &refresh_token);
        set_refresh_expiry(conn, &refresh_token, Some(SystemTime::now() - Duration::from_secs(5)));

        assert_eq!(refresh_as(conn, &refresh_token, Some("After")).unwrap_err().message(), "not_authorized");
        let name: Option<String> = user_refresh_tokens::table.find(id).select(user_refresh_tokens::device_name).first(conn).unwrap();
        assert_eq!(name.as_deref(), Some("Before"), "an expired token can't be used to rename its session");
        Ok(())
    });
}

fn set_last_active(conn: &mut Conn, token: &str, at: SystemTime) {
    diesel::update(user_refresh_tokens::table.filter(user_refresh_tokens::token.eq(token)))
        .set(user_refresh_tokens::last_active_at.eq(at))
        .execute(conn)
        .unwrap();
}

fn last_active(conn: &mut Conn, user: &crate::models::User, id: i64) -> SystemTime {
    let session = crate::rpcs::get_current_user_refresh_tokens((), user, None, conn)
        .unwrap()
        .refresh_tokens
        .into_iter()
        .find(|t| t.id == id as u64)
        .unwrap();
    SystemTime::try_from(session.last_active_at.expect("every session has a last active time")).unwrap()
}

#[test]
fn a_session_is_active_when_an_access_token_is_minted_for_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "last_active_minted");
        let tokens = login(conn, user.id, None);
        let refresh_token = tokens.refresh_token.as_ref().unwrap().token.clone();
        let id = refresh_token_id(conn, &refresh_token);
        let a_day_ago = SystemTime::now() - DAY;
        set_last_active(conn, &refresh_token, a_day_ago);
        let before = last_active(conn, &user, id);
        assert!(a_day_ago.duration_since(before).unwrap_or_default() < Duration::from_secs(1) && before <= a_day_ago + Duration::from_secs(1));

        refresh(conn, &refresh_token)?;
        let after = last_active(conn, &user, id);
        assert!(after > SystemTime::now() - Duration::from_secs(60), "refreshing the session made it active now");
        Ok(())
    });
}

#[test]
fn a_new_session_is_active_from_the_moment_it_signs_in() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "last_active_new");
        let tokens = login(conn, user.id, None);
        let id = refresh_token_id(conn, &tokens.refresh_token.as_ref().unwrap().token);
        let listed = crate::rpcs::get_current_user_refresh_tokens((), &user, Some(id), conn).unwrap().refresh_tokens;
        let session = &listed[0];
        let (created, active) = (SystemTime::try_from(session.created_at.clone().unwrap()).unwrap(), SystemTime::try_from(session.last_active_at.clone().unwrap()).unwrap());
        assert!(active >= created - Duration::from_secs(1), "{created:?} vs {active:?}");
        assert!(active <= SystemTime::now() + Duration::from_secs(1));
        Ok(())
    });
}

#[test]
fn the_sessions_list_is_most_recently_active_first() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "list_by_activity");
        let oldest = login(conn, user.id, None);
        let newest = login(conn, user.id, None);
        let middle = login(conn, user.id, None);
        let now = SystemTime::now();
        set_last_active(conn, &oldest.refresh_token.as_ref().unwrap().token, now - DAY * 3);
        set_last_active(conn, &middle.refresh_token.as_ref().unwrap().token, now - DAY);
        set_last_active(conn, &newest.refresh_token.as_ref().unwrap().token, now - Duration::from_secs(60));
        let ids: Vec<u64> = crate::rpcs::get_current_user_refresh_tokens((), &user, None, conn).unwrap().refresh_tokens.iter().map(|t| t.id).collect();
        let expected: Vec<u64> = [&newest, &middle, &oldest].iter().map(|t| refresh_token_id(conn, &t.refresh_token.as_ref().unwrap().token) as u64).collect();
        assert_eq!(ids, expected);
        Ok(())
    });
}

fn account_sessions(conn: &mut Conn, admin: &crate::models::User, session: Option<i64>, limit: Option<u32>) -> Result<GetAccountSessionsResponse, Status> {
    crate::rpcs::get_account_sessions(GetAccountSessionsRequest { limit }, admin, session, conn)
}

#[test]
fn only_an_admin_can_list_every_accounts_sessions() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "list_all_not_admin");
        let tokens = login(conn, user.id, None);
        let id = refresh_token_id(conn, &tokens.refresh_token.as_ref().unwrap().token);
        let error = account_sessions(conn, &user, Some(id), None).unwrap_err();
        assert_eq!((error.code(), error.message()), (Code::InvalidArgument, "permission_ADMIN_required"));
        Ok(())
    });
}

#[test]
fn an_admin_sees_every_account_with_sessions_most_recently_active_first() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let admin = create_user(conn, "list_all_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let quiet = create_user(conn, "list_all_quiet");
        let busy = create_user(conn, "list_all_busy");
        let _never_signed_in = create_user(conn, "list_all_never");
        // (Specs share the database and a few commit real rows, so everything here is made the most recently active there is, and
        // only this spec's own accounts are looked at.)
        let now = SystemTime::now() + DAY * 3650;

        let admin_session = login(conn, admin.id, None);
        let quiet_old = login(conn, quiet.id, None);
        let quiet_new = login(conn, quiet.id, None);
        let busy_session = login(conn, busy.id, None);
        let expired = login(conn, busy.id, Some(SystemTime::now() + DAY));
        set_refresh_expiry(conn, &expired.refresh_token.as_ref().unwrap().token, Some(SystemTime::now() - Duration::from_secs(5)));
        // Pin down when everyone was last active (everything above was minted just now).
        set_last_active(conn, &admin_session.refresh_token.as_ref().unwrap().token, now - Duration::from_secs(10));
        set_last_active(conn, &busy_session.refresh_token.as_ref().unwrap().token, now - Duration::from_secs(2 * 60));
        set_last_active(conn, &quiet_new.refresh_token.as_ref().unwrap().token, now - DAY);
        set_last_active(conn, &quiet_old.refresh_token.as_ref().unwrap().token, now - DAY * 9);
        let admin_session_id = refresh_token_id(conn, &admin_session.refresh_token.as_ref().unwrap().token);

        let response = account_sessions(conn, &admin, Some(admin_session_id), None)?;
        let names: Vec<_> = response.accounts.iter().filter_map(|a| a.user.as_ref().unwrap().username.clone()).filter(|n| n.starts_with("list_all_")).collect();
        assert_eq!(names, vec!["list_all_admin", "list_all_busy", "list_all_quiet"], "never-signed-in and expired-only accounts have nothing to list");

        let quiet_listing = &response.accounts[2];
        assert_eq!(quiet_listing.sessions.len(), 2);
        assert!(quiet_listing.sessions[0].last_active_at.as_ref().unwrap().seconds > quiet_listing.sessions[1].last_active_at.as_ref().unwrap().seconds, "an account's sessions are most recently active first");
        assert_eq!(quiet_listing.last_active_at, quiet_listing.sessions[0].last_active_at, "an account is as active as its most recently active session");
        assert_eq!(response.accounts[1].sessions.len(), 1, "an expired session isn't listed");
        // The admin's own session is marked; no one else's is.
        let marked: Vec<u64> = response.accounts.iter().flat_map(|a| a.sessions.iter().filter(|s| s.is_this_device).map(|s| s.id)).collect();
        assert_eq!(marked, vec![admin_session_id as u64]);
        // Everything an admin needs to show an account.
        let author = response.accounts[1].user.as_ref().unwrap();
        assert_eq!(author.real_name.as_deref(), Some("list_all_busy"));
        assert!(!author.user_id.is_empty());
        Ok(())
    });
}

#[test]
fn listing_every_accounts_sessions_is_capped_and_says_when_it_left_some_out() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let admin = create_user(conn, "list_cap_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let now = SystemTime::now() + DAY * 3650; // (see the spec above)
        for (i, name) in ["list_cap_a", "list_cap_b", "list_cap_c"].iter().enumerate() {
            let user = create_user(conn, name);
            let tokens = login(conn, user.id, None);
            set_last_active(conn, &tokens.refresh_token.as_ref().unwrap().token, now - Duration::from_secs(60 * (i as u64 + 1)));
        }
        let own = login(conn, admin.id, None);
        set_last_active(conn, &own.refresh_token.as_ref().unwrap().token, now);
        let own_id = refresh_token_id(conn, &own.refresh_token.as_ref().unwrap().token);
        let two = account_sessions(conn, &admin, Some(own_id), Some(2))?;
        let names: Vec<_> = two.accounts.iter().map(|a| a.user.as_ref().unwrap().username.clone().unwrap()).collect();
        assert_eq!(names, vec!["list_cap_admin", "list_cap_a"]);
        assert!(two.has_more);
        let all = account_sessions(conn, &admin, Some(own_id), Some(500))?;
        assert!(all.accounts.len() >= 4);
        assert_eq!(all.has_more, false);
        // A limit of 0 isn't "none": at least one account is returned.
        assert_eq!(account_sessions(conn, &admin, Some(own_id), Some(0))?.accounts.len(), 1);
        Ok(())
    });
}

#[test]
fn another_session_can_be_renamed_by_id_but_only_your_own() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "rename_by_id");
        let stranger = create_user(conn, "rename_by_id_stranger");
        let here = login(conn, user.id, None);
        let target = login(conn, user.id, None);
        let theirs = login(conn, stranger.id, None);
        let expired = login(conn, user.id, Some(SystemTime::now() + DAY));
        set_refresh_expiry(conn, &expired.refresh_token.as_ref().unwrap().token, Some(SystemTime::now() - Duration::from_secs(5)));
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);
        let target_id = refresh_token_id(conn, &target.refresh_token.as_ref().unwrap().token);
        let theirs_id = refresh_token_id(conn, &theirs.refresh_token.as_ref().unwrap().token);
        let expired_id = refresh_token_id(conn, &expired.refresh_token.as_ref().unwrap().token);

        let renamed = rename_session(conn, &user, Some(here_id), Some(target_id), "Old tablet").unwrap();
        assert_eq!((renamed.id, renamed.is_this_device), (target_id as u64, false));
        assert_eq!(listed_device_name(conn, &user, target_id).as_deref(), Some("Old tablet"));

        for id in [theirs_id, expired_id, i64::MAX] {
            let error = rename_session(conn, &user, Some(here_id), Some(id), "Mine now").unwrap_err();
            assert_eq!((error.code(), error.message()), (Code::NotFound, "refresh_token_not_found"), "id {id}");
        }
        assert_eq!(listed_device_name(conn, &stranger, theirs_id), None, "a stranger's session is untouched");
        Ok(())
    });
}

#[test]
fn a_rename_that_is_too_long_is_refused_and_changes_nothing() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "rename_too_long");
        let here = login(conn, user.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);
        rename_session(conn, &user, Some(here_id), None, "Before").unwrap();

        let error = rename_session(conn, &user, Some(here_id), None, &"x".repeat(101)).unwrap_err();
        assert_eq!((error.code(), error.message()), (Code::InvalidArgument, "device_name_too_long_max_100"));
        assert_eq!(listed_device_name(conn, &user, here_id).as_deref(), Some("Before"));
        assert!(rename_session(conn, &user, Some(here_id), None, &"x".repeat(100)).is_ok());
        Ok(())
    });
}

fn new_password() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

/// A user with a real (bcrypt, minimum cost -- the specs hash a lot) password, and that password: what a self-reset
/// must present as `current_password`.
fn user_with_password(conn: &mut Conn, username: &str) -> (crate::models::User, String) {
    let password = new_password();
    let hash = bcrypt::hash(&password, 4).unwrap();
    let user = create_user(conn, username);
    let user = diesel::update(crate::schema::users::table.find(user.id))
        .set((
            crate::schema::users::password_salted_hash.eq(hash),
            crate::schema::users::has_password.eq(true),
        ))
        .returning(crate::models::USER_COLUMNS)
        .get_result::<crate::models::User>(conn)
        .unwrap();
    (user, password)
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
        let (user, password) = user_with_password(conn, "pw_self");
        let bystander = create_user(conn, "pw_self_bystander");
        let here = login(conn, user.id, None);
        let stolen = login(conn, user.id, None);
        let expiring = login(conn, user.id, Some(SystemTime::now() + DAY * 5));
        let other_users = login(conn, bystander.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);

        reset(conn, &user, None, Some(here_id), Some(&password), &new_password()).unwrap();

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
        let (user, password) = user_with_password(conn, "pw_no_session");
        login(conn, user.id, None);
        login(conn, user.id, None);

        // `rpcs::reset_password` (no session known) -- e.g. a caller that isn't a client session.
        crate::rpcs::reset_password(
            ResetPasswordRequest { user_id: None, password: new_password(), current_password: Some(password), verification_code: None },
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

        // (An Admin resetting someone else's password doesn't need to know the old one.)
        reset(conn, &admin, Some(victim.id), Some(admin_id), None, &new_password()).unwrap();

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
        let (user, password) = user_with_password(conn, "pw_rejected");
        let other = create_user(conn, "pw_rejected_other");
        let session = login(conn, user.id, None);
        let target_session = login(conn, other.id, None);

        // Too short to be a password.
        let too_short = "x".repeat(3);
        assert_eq!(reset(conn, &user, None, None, Some(&password), &too_short).unwrap_err().code(), Code::InvalidArgument);
        // Not an Admin, so not allowed to reset someone else's.
        assert!(reset(conn, &user, Some(other.id), None, Some(&password), &new_password()).is_err());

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
    let (user, mut password) = user_with_password(&mut setup, &format!("pw_race_{}", uuid::Uuid::new_v4().simple()));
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
        let next_password = new_password();
        // (Reloaded each round, as the server does per request: the previous round changed the password hash.)
        let current_user = crate::schema::users::table
            .find(user.id)
            .select(crate::models::USER_COLUMNS)
            .first::<crate::models::User>(&mut conn)
            .unwrap();
        reset(&mut conn, &current_user, None, None, Some(&password), &next_password).unwrap();
        password = next_password;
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

// ---------------------------------------------------------------------------------------------
// Proving who is changing a password
// ---------------------------------------------------------------------------------------------

fn password_matches(conn: &mut Conn, user_id: i64, password: &str) -> bool {
    let hash: String = crate::schema::users::table
        .find(user_id)
        .select(crate::schema::users::password_salted_hash)
        .first(conn)
        .unwrap();
    bcrypt::verify(password, &hash).unwrap_or(false)
}

#[test]
fn changing_your_own_password_requires_the_current_one() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "pw_current");
        let other_session = login(conn, user.id, None);
        let session = login(conn, user.id, None);
        let session_id = refresh_token_id(conn, &session.refresh_token.as_ref().unwrap().token);

        // A thief holding only an access token: no current password, or the wrong one.
        let missing = reset(conn, &user, None, Some(session_id), None, &new_password()).unwrap_err();
        assert_eq!((missing.code(), missing.message()), (Code::InvalidArgument, "current_password_required"));
        let blank = String::new();
        let empty = reset(conn, &user, None, Some(session_id), Some(&blank), &new_password()).unwrap_err();
        assert_eq!(empty.message(), "current_password_required");
        let wrong = reset(conn, &user, None, Some(session_id), Some(&new_password()), &new_password()).unwrap_err();
        assert_eq!((wrong.code(), wrong.message()), (Code::PermissionDenied, "incorrect_current_password"));

        // Nothing changed: the password is the old one, and nobody was signed out.
        assert!(password_matches(conn, user.id, &password));
        assert!(session_alive(conn, &other_session.refresh_token.as_ref().unwrap().token));
        assert_eq!(count_refresh_tokens(conn, user.id), 2);

        // The owner, who knows it, can.
        let new = new_password();
        reset(conn, &user, None, Some(session_id), Some(&password), &new).unwrap();
        assert!(password_matches(conn, user.id, &new));
        assert!(!session_alive(conn, &other_session.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn guessing_the_current_password_is_limited() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "pw_guessing");
        let other_session = login(conn, user.id, None);
        let session = login(conn, user.id, None);
        let session_id = refresh_token_id(conn, &session.refresh_token.as_ref().unwrap().token);

        // Five wrong guesses are answered as such...
        for _ in 0..5 {
            let wrong = reset(conn, &user, None, Some(session_id), Some(&new_password()), &new_password()).unwrap_err();
            assert_eq!(wrong.message(), "incorrect_current_password");
        }
        // ...then the account stops answering, and even the right password is refused for a while -- someone holding a
        // copied access token can't just keep guessing.
        let refused = reset(conn, &user, None, Some(session_id), Some(&password), &new_password()).unwrap_err();
        assert_eq!((refused.code(), refused.message()), (Code::ResourceExhausted, "too_many_attempts"));
        assert!(password_matches(conn, user.id, &password), "nothing changed");
        assert!(session_alive(conn, &other_session.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn the_guess_limit_lifts_once_its_window_has_passed_and_is_kept_in_the_database() {
    use crate::schema::auth_attempts;
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, password) = user_with_password(conn, "pw_guess_window");
        for _ in 0..5 {
            reset(conn, &user, None, None, Some(&new_password()), &new_password()).unwrap_err();
        }
        // The count lives in `auth_attempts` (so it holds across replicas and restarts), one row per attempt.
        let recorded: i64 = auth_attempts::table
            .filter(auth_attempts::user_id.eq(user.id))
            .filter(auth_attempts::kind.eq("current_password"))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(recorded, 5);
        assert_eq!(reset(conn, &user, None, None, Some(&password), &new_password()).unwrap_err().message(), "too_many_attempts");

        // Fifteen minutes on, the short window no longer counts them (the day-long one allows twenty).
        diesel::update(auth_attempts::table.filter(auth_attempts::user_id.eq(user.id)))
            .set(auth_attempts::attempted_at.eq(SystemTime::now() - Duration::from_secs(16 * 60)))
            .execute(conn)
            .unwrap();
        assert_eq!(
            reset(conn, &user, None, None, Some(&new_password()), &new_password()).unwrap_err().message(),
            "incorrect_current_password"
        );
        assert!(reset(conn, &user, None, None, Some(&password), &new_password()).is_ok());
        Ok(())
    });
}

#[test]
fn a_right_password_starts_the_count_again() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let (user, mut password) = user_with_password(conn, "pw_guessing_reset");
        for _ in 0..4 {
            reset(conn, &user, None, None, Some(&new_password()), &new_password()).unwrap_err();
        }
        // The owner gets it right on the fifth try; that clears the count, so a typo later isn't held against them.
        let next = new_password();
        reset(conn, &user, None, None, Some(&password), &next).unwrap();
        password = next;
        let user = crate::schema::users::table
            .find(user.id)
            .select(crate::models::USER_COLUMNS)
            .first::<crate::models::User>(conn)
            .unwrap();
        for _ in 0..4 {
            assert_eq!(reset(conn, &user, None, None, Some(&new_password()), &new_password()).unwrap_err().message(), "incorrect_current_password");
        }
        assert!(reset(conn, &user, None, None, Some(&password), &new_password()).is_ok());
        Ok(())
    });
}

// ---------------------------------------------------------------------------------------------
// Listing and ending sessions
// ---------------------------------------------------------------------------------------------

fn delete_tokens(
    conn: &mut Conn,
    user: &crate::models::User,
    session: Option<i64>,
    ids: &[i64],
    others: bool,
) -> Result<(), Status> {
    crate::rpcs::delete_refresh_tokens(
        DeleteRefreshTokensRequest { ids: ids.iter().map(|id| *id as u64).collect(), others },
        user,
        session,
        conn,
    )
}

#[test]
fn the_sessions_list_shows_your_live_refresh_tokens_and_marks_this_one() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "list_sessions");
        let stranger = create_user(conn, "list_sessions_other");
        let first = login(conn, user.id, None);
        let second = login(conn, user.id, Some(SystemTime::now() + DAY * 5));
        let expired = login(conn, user.id, Some(SystemTime::now() + DAY));
        set_refresh_expiry(conn, &expired.refresh_token.as_ref().unwrap().token, Some(SystemTime::now() - Duration::from_secs(5)));
        login(conn, stranger.id, None);
        let first_id = refresh_token_id(conn, &first.refresh_token.as_ref().unwrap().token);
        let second_id = refresh_token_id(conn, &second.refresh_token.as_ref().unwrap().token);

        let listed = crate::rpcs::get_current_user_refresh_tokens((), &user, Some(first_id), conn).unwrap().refresh_tokens;
        let mut ids: Vec<u64> = listed.iter().map(|t| t.id).collect();
        ids.sort();
        assert_eq!(ids, vec![first_id as u64, second_id as u64], "only this user's unexpired sessions");
        let this: Vec<_> = listed.iter().filter(|t| t.is_this_device).collect();
        assert_eq!(this.len(), 1);
        assert_eq!(this[0].id, first_id as u64);
        assert!(listed.iter().all(|t| t.created_at.is_some()));
        assert!(listed.iter().find(|t| t.id == first_id as u64).unwrap().expires_at.is_none());
        assert!(listed.iter().find(|t| t.id == second_id as u64).unwrap().expires_at.is_some());
        Ok(())
    });
}

#[test]
fn signing_out_ends_this_session_and_only_this_one() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "sign_out_self");
        let here = login(conn, user.id, None);
        let elsewhere = login(conn, user.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);

        delete_tokens(conn, &user, Some(here_id), &[], false).unwrap();

        // The copy of this session's tokens -- the point of signing out -- is dead, refresh and access alike.
        assert_eq!(refresh(conn, &here.refresh_token.as_ref().unwrap().token).unwrap_err().message(), "not_authorized");
        assert_eq!(authed(conn, &here.access_token.as_ref().unwrap().token).unwrap_err().message(), "invalid_auth_token");
        assert!(session_alive(conn, &elsewhere.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn a_session_can_be_ended_by_id_but_only_your_own() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "sign_out_by_id");
        let stranger = create_user(conn, "sign_out_by_id_stranger");
        let here = login(conn, user.id, None);
        let target = login(conn, user.id, None);
        let theirs = login(conn, stranger.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);
        let target_id = refresh_token_id(conn, &target.refresh_token.as_ref().unwrap().token);
        let theirs_id = refresh_token_id(conn, &theirs.refresh_token.as_ref().unwrap().token);

        let error = delete_tokens(conn, &user, Some(here_id), &[theirs_id], false).unwrap_err();
        assert_eq!((error.code(), error.message()), (Code::NotFound, "refresh_token_not_found"));
        assert!(session_alive(conn, &theirs.refresh_token.as_ref().unwrap().token));
        assert_eq!(delete_tokens(conn, &user, Some(here_id), &[i64::MAX], false).unwrap_err().code(), Code::NotFound);

        delete_tokens(conn, &user, Some(here_id), &[target_id], false).unwrap();
        assert!(!session_alive(conn, &target.refresh_token.as_ref().unwrap().token));
        assert!(session_alive(conn, &here.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn several_sessions_can_be_ended_in_one_call() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "sign_out_several");
        let stranger = create_user(conn, "sign_out_several_stranger");
        let sessions: Vec<_> = (0..4).map(|_| login(conn, user.id, None)).collect();
        let theirs = login(conn, stranger.id, None);
        let ids: Vec<i64> = sessions.iter().map(|s| refresh_token_id(conn, &s.refresh_token.as_ref().unwrap().token)).collect();
        let theirs_id = refresh_token_id(conn, &theirs.refresh_token.as_ref().unwrap().token);
        let alive = |conn: &mut Conn| -> Vec<bool> {
            sessions.iter().map(|s| session_alive(conn, &s.refresh_token.as_ref().unwrap().token)).collect()
        };

        delete_tokens(conn, &user, Some(ids[0]), &[ids[1], ids[2]], false).unwrap();
        assert_eq!(alive(conn), [true, false, false, true], "those two and no others");

        // One that is already gone and one that is someone else's don't stop the rest, and theirs is untouched.
        delete_tokens(conn, &user, Some(ids[0]), &[ids[1], theirs_id, ids[3]], false).unwrap();
        assert_eq!(alive(conn), [true, false, false, false]);
        assert!(session_alive(conn, &theirs.refresh_token.as_ref().unwrap().token));

        let none = delete_tokens(conn, &user, Some(ids[0]), &[ids[1], theirs_id], false).unwrap_err();
        assert_eq!((none.code(), none.message()), (Code::NotFound, "refresh_token_not_found"));
        assert_eq!(alive(conn), [true, false, false, false], "never taken to mean the caller's own");
        Ok(())
    });
}

#[test]
fn every_other_session_can_be_ended_at_once() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "sign_out_others");
        let stranger = create_user(conn, "sign_out_others_stranger");
        let here = login(conn, user.id, None);
        let a = login(conn, user.id, None);
        let b = login(conn, user.id, Some(SystemTime::now() + DAY * 5));
        let theirs = login(conn, stranger.id, None);
        let here_id = refresh_token_id(conn, &here.refresh_token.as_ref().unwrap().token);

        delete_tokens(conn, &user, Some(here_id), &[], true).unwrap();

        assert!(session_alive(conn, &here.refresh_token.as_ref().unwrap().token));
        assert!(!session_alive(conn, &a.refresh_token.as_ref().unwrap().token));
        assert!(!session_alive(conn, &b.refresh_token.as_ref().unwrap().token));
        assert!(session_alive(conn, &theirs.refresh_token.as_ref().unwrap().token));

        // Asking for both at once is a mistake, and nothing happens; nor does "others" without knowing which one is "this".
        let both = delete_tokens(conn, &user, Some(here_id), &[here_id], true).unwrap_err();
        assert_eq!((both.code(), both.message()), (Code::InvalidArgument, "ids_and_others_are_mutually_exclusive"));
        assert_eq!(delete_tokens(conn, &user, None, &[], true).unwrap_err().code(), Code::FailedPrecondition);
        assert!(session_alive(conn, &here.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

#[test]
fn signing_out_without_knowing_which_session_is_an_error_not_a_silent_no_op() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = create_user(conn, "sign_out_unknown");
        let session = login(conn, user.id, None);
        let error = delete_tokens(conn, &user, None, &[], false).unwrap_err();
        assert_eq!((error.code(), error.message()), (Code::FailedPrecondition, "current_session_unknown"));
        assert!(session_alive(conn, &session.refresh_token.as_ref().unwrap().token));
        Ok(())
    });
}

/// Signing out while the same session is being renewed (and used) over and over must end it cleanly: the sign-out
/// waits for a renewal that is under way, nothing it does can be left behind, and the renewal loop never trips over
/// a token deleted from under it (which, without the lock, an access token inserted for a vanished refresh token would).
#[test]
fn signing_out_while_the_session_is_being_renewed_ends_it_cleanly() {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    struct DeleteUserOnDrop(i64);
    impl Drop for DeleteUserOnDrop {
        fn drop(&mut self) {
            let _ = diesel::delete(crate::schema::users::table.find(self.0)).execute(&mut test_conn());
        }
    }

    let mut setup = test_conn();
    let user = create_user(&mut setup, &format!("so_race_{}", uuid::Uuid::new_v4().simple()));
    let _cleanup = DeleteUserOnDrop(user.id);
    for _ in 0..25 {
        let session = login(&mut setup, user.id, Some(SystemTime::now() + DAY * 5));
        let token = session.refresh_token.unwrap().token;
        let session_id = refresh_token_id(&mut setup, &token);
        let done = Arc::new(AtomicBool::new(false));

        let renewals = {
            let (done, token) = (done.clone(), token.clone());
            std::thread::spawn(move || {
                let mut conn = test_conn();
                let mut renewed = 0;
                while !done.load(Ordering::SeqCst) {
                    if refresh(&mut conn, &token).is_ok() {
                        renewed += 1;
                    }
                }
                renewed
            })
        };
        std::thread::sleep(Duration::from_millis(30));
        let mut conn = test_conn();
        delete_tokens(&mut conn, &user, Some(session_id), &[], false).unwrap();
        done.store(true, Ordering::SeqCst);
        renewals.join().expect("renewing never panicked, even as the session was signed out under it");

        assert_eq!(count_refresh_tokens(&mut setup, user.id), 0, "the session survived its sign-out");
        assert!(!session_alive(&mut setup, &token));
    }
}
