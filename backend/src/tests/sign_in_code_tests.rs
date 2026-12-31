//! Specs for one-time sign-in codes (`logic::sign_in_codes`): `Login` with a `code_challenge`, and `RedeemSignInCode`.

use std::sync::LazyLock;
use std::time::{Duration, SystemTime};

use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine;
use diesel::prelude::*;
use diesel::Connection;
use tonic::{Code, Request, Status};

use crate::auth::{generate_refresh_and_access_token, get_auth_user_and_session, get_auth_user_id};
use crate::logic::sign_in_codes::{issue, redeem as redeem_code, prune_expired, CODE_LIFETIME};
use crate::protos::*;
use crate::rpcs::{delete_refresh_tokens, login, redeem_sign_in_code, reset_password_keeping_session};
use crate::schema::{sign_in_codes, user_access_tokens, user_refresh_tokens, users};
use crate::tests::factories::*;

type Conn = crate::db_connection::PgPooledConnection;

/// Random, so the specs hold no password of their own.
static PASSWORD: LazyLock<String> = LazyLock::new(|| uuid::Uuid::new_v4().to_string());
static WRONG_PASSWORD: LazyLock<String> = LazyLock::new(|| uuid::Uuid::new_v4().to_string());
/// RFC 7636, appendix B: a verifier, and its `S256` challenge.
const VERIFIER: &str = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
const CHALLENGE: &str = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";
const OTHER_VERIFIER: &str = "0123456789012345678901234567890123456789012";

fn user_with_password(conn: &mut Conn, name: &str) -> crate::models::User {
    let user = create_user(conn, name);
    diesel::update(users::table.find(user.id))
        .set((users::password_salted_hash.eq(bcrypt::hash(PASSWORD.as_str(), 4).unwrap()), users::has_password.eq(true)))
        .execute(conn)
        .unwrap();
    users::table.select(crate::models::USER_COLUMNS).find(user.id).first(conn).unwrap()
}

fn log_in(conn: &mut Conn, name: &str, password: &str, challenge: Option<&str>, expires_at: Option<SystemTime>) -> Result<RefreshTokenResponse, Status> {
    login(
        LoginRequest {
            request: Some(login_request::Request::UsernamePassword(UsernamePasswordLoginRequest {
                username: name.to_string(),
                password: password.to_string(),
                expires_at: expires_at.map(Into::into),
                device_name: Some("The sign-in page".to_string()),
                user_id: None,
            })),
            code_challenge: challenge.map(str::to_string),
        },
        conn,
    )
}

fn code_for(conn: &mut Conn, name: &str) -> String {
    log_in(conn, name, &PASSWORD, Some(CHALLENGE), None).unwrap().sign_in_code.unwrap().code
}

fn redeem(conn: &mut Conn, code: &str, verifier: &str) -> Result<RefreshTokenResponse, Status> {
    redeem_sign_in_code(
        RedeemSignInCodeRequest {
            code: code.to_string(),
            code_verifier: verifier.to_string(),
            device_name: Some("The app".to_string()),
        },
        conn,
    )
}

fn assert_invalid(result: Result<RefreshTokenResponse, Status>) {
    let status = result.expect_err("the code must be refused");
    assert_eq!((status.code(), status.message()), (Code::InvalidArgument, "sign_in_code_invalid"));
}

fn sessions(conn: &mut Conn, user_id: i64) -> i64 {
    user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(user_id)).count().get_result(conn).unwrap()
}

fn authed(conn: &mut Conn, token: &str) -> Option<i64> {
    let mut request = Request::new(());
    request.metadata_mut().insert("authorization", token.parse().unwrap());
    get_auth_user_id(&request, conn).unwrap()
}

#[test]
fn a_login_with_a_challenge_answers_a_code_and_makes_no_session() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = user_with_password(conn, "code_login");
        let response = log_in(conn, "code_login", &PASSWORD, Some(CHALLENGE), None).unwrap();

        assert!(response.refresh_token.is_none() && response.access_token.is_none());
        assert_eq!(response.user.unwrap().username, "code_login");
        assert_eq!(sessions(conn, user.id), 0);
        let code = response.sign_in_code.unwrap();
        // 32 random bytes; no `.`, which joins it to the server's name in a link.
        assert_eq!(URL_SAFE_NO_PAD.decode(&code.code).unwrap().len(), 32);
        let expires_at = SystemTime::try_from(code.expires_at.unwrap()).unwrap();
        let left = expires_at.duration_since(SystemTime::now()).unwrap();
        assert!(left <= CODE_LIFETIME && left > CODE_LIFETIME - Duration::from_secs(30));

        let stored: String = sign_in_codes::table.select(sign_in_codes::code_hash).filter(sign_in_codes::user_id.eq(user.id)).first(conn).unwrap();
        assert_ne!(stored, code.code, "only its hash is kept");
        Ok(())
    });
}

#[test]
fn a_login_without_a_challenge_is_as_before_and_a_wrong_password_gets_no_code() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = user_with_password(conn, "code_plain");
        let response = log_in(conn, "code_plain", &PASSWORD, None, None).unwrap();
        assert!(response.refresh_token.is_some() && response.access_token.is_some() && response.sign_in_code.is_none());

        let refused = log_in(conn, "code_plain", &WRONG_PASSWORD, Some(CHALLENGE), None).unwrap_err();
        assert_eq!(refused.code(), Code::PermissionDenied);
        assert_eq!(sign_in_codes::table.filter(sign_in_codes::user_id.eq(user.id)).count().get_result::<i64>(conn).unwrap(), 0);
        Ok(())
    });
}

#[test]
fn the_code_and_the_verifier_make_a_session_named_for_whoever_redeems_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = user_with_password(conn, "code_redeem");
        let expiry = SystemTime::now() + Duration::from_secs(30 * 24 * 60 * 60);
        let code = log_in(conn, "code_redeem", &PASSWORD, Some(CHALLENGE), Some(expiry)).unwrap().sign_in_code.unwrap().code;

        let response = redeem(conn, &code, VERIFIER).unwrap();

        assert_eq!(response.user.unwrap().username, "code_redeem");
        assert_eq!(authed(conn, &response.access_token.unwrap().token), Some(user.id));
        let (name, expires_at): (Option<String>, Option<SystemTime>) = user_refresh_tokens::table
            .filter(user_refresh_tokens::token.eq(response.refresh_token.unwrap().token))
            .select((user_refresh_tokens::device_name, user_refresh_tokens::expires_at))
            .first(conn)
            .unwrap();
        assert_eq!(name.as_deref(), Some("The app"));
        let off = expires_at.unwrap().duration_since(expiry).unwrap_or_else(|e| e.duration());
        assert!(off < Duration::from_secs(1), "the expiry the login asked for");
        Ok(())
    });
}

#[test]
fn a_code_works_once() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = user_with_password(conn, "code_once");
        let code = code_for(conn, "code_once");
        redeem(conn, &code, VERIFIER).unwrap();
        assert_invalid(redeem(conn, &code, VERIFIER));
        assert_eq!(sessions(conn, user.id), 1);
        Ok(())
    });
}

#[test]
fn a_code_without_its_verifier_is_refused_and_not_used_up() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        user_with_password(conn, "code_stolen");
        let code = code_for(conn, "code_stolen");
        // What someone who read both links has: the code and the challenge.
        for verifier in [CHALLENGE, OTHER_VERIFIER, "", "short", &"x".repeat(200)] {
            assert_invalid(redeem(conn, &code, verifier));
        }
        assert_invalid(redeem(conn, "no-such-code", VERIFIER));
        assert!(redeem(conn, &code, VERIFIER).is_ok());
        Ok(())
    });
}

#[test]
fn an_expired_code_is_refused_and_swept() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = user_with_password(conn, "code_expired");
        let expired = code_for(conn, "code_expired");
        // Only this user's: another spec commits a code of its own while this one runs.
        diesel::update(sign_in_codes::table.filter(sign_in_codes::user_id.eq(user.id)))
            .set(sign_in_codes::expires_at.eq(SystemTime::now() - Duration::from_secs(60)))
            .execute(conn)
            .unwrap();
        let live = code_for(conn, "code_expired");

        assert_invalid(redeem(conn, &expired, VERIFIER));
        assert_eq!(prune_expired(conn), 1);
        assert!(redeem(conn, &live, VERIFIER).is_ok());
        Ok(())
    });
}

#[test]
fn a_malformed_challenge_is_refused_before_the_password_is_looked_at() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        user_with_password(conn, "code_malformed");
        for challenge in ["", "abc", "not base64url at all, but 43 characters long", &format!("{CHALLENGE}=")] {
            let status = log_in(conn, "code_malformed", &WRONG_PASSWORD, Some(challenge), None).unwrap_err();
            assert_eq!((status.code(), status.message()), (Code::InvalidArgument, "code_challenge_invalid"));
        }
        Ok(())
    });
}

#[test]
fn resetting_the_password_or_signing_out_other_devices_revokes_codes() {
    let mut conn = test_conn();
    conn.test_transaction::<_, Status, _>(|conn| {
        let user = user_with_password(conn, "code_revoked");
        let tokens = generate_refresh_and_access_token(user.id, conn, &None, None);
        let mut request = Request::new(());
        request.metadata_mut().insert("authorization", tokens.access_token.unwrap().token.parse().unwrap());
        let (_, session) = get_auth_user_and_session(&request, conn)?.unwrap();

        let code = code_for(conn, "code_revoked");
        delete_refresh_tokens(DeleteRefreshTokensRequest { ids: vec![], others: true }, &user, Some(session), conn)?;
        assert_invalid(redeem(conn, &code, VERIFIER));

        let code = code_for(conn, "code_revoked");
        reset_password_keeping_session(
            ResetPasswordRequest {
                user_id: None,
                password: "another long password".to_string(),
                current_password: Some(PASSWORD.to_string()),
                verification_code: None,
            },
            &user,
            Some(session),
            conn,
        )?;
        assert_invalid(redeem(conn, &code, VERIFIER));
        assert_eq!(sessions(conn, user.id), 1);
        Ok(())
    });
}

/// Really concurrent, so on connections of their own and with rows that are committed (and removed again).
#[test]
fn of_several_redemptions_at_once_one_gets_a_session() {
    let mut conn = test_conn();
    let name = format!("code_race_{}", uuid::Uuid::new_v4().simple()).chars().take(20).collect::<String>();
    let user = user_with_password(&mut conn, &name);
    // Not through the RPCs: marshaling the user would commit a server configuration, which other specs count on not being there.
    let code = issue(user.id, CHALLENGE, None, &mut conn).unwrap().code;
    drop(conn);

    let barrier = std::sync::Barrier::new(3);
    let signed_in = std::thread::scope(|scope| {
        let attempts: Vec<_> = (0..3)
            .map(|_| {
                scope.spawn(|| {
                    let mut conn = test_conn();
                    barrier.wait();
                    redeem_code(&code, VERIFIER, &mut conn, |redeemed, conn| {
                        Ok(generate_refresh_and_access_token(redeemed.user_id, conn, &None, None))
                    })
                    .is_ok()
                })
            })
            .collect();
        attempts.into_iter().map(|a| a.join().unwrap()).filter(|ok| *ok).count()
    });

    let mut conn = test_conn();
    let made = sessions(&mut conn, user.id);
    let own = user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(user.id)).select(user_refresh_tokens::id);
    diesel::delete(user_access_tokens::table.filter(user_access_tokens::refresh_token_id.eq_any(own))).execute(&mut conn).unwrap();
    diesel::delete(users::table.find(user.id)).execute(&mut conn).unwrap();
    assert_eq!((signed_in, made), (1, 1));
}
