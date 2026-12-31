//! One-time codes that stand for a completed sign-in: how one site (or a native app) signs in to an account on another server
//! without a token ever being in a URL. Works like OAuth's authorization code with PKCE (RFC 7636, `S256` only):
//!
//! 1. The client that wants the session makes a secret, the *verifier*, and sends the person to this server's sign-in page
//!    with the verifier's SHA-256 hash, the *challenge*.
//! 2. The page's `Login` carries the challenge, so it answers a code ([`issue`]) instead of tokens. No session exists yet.
//! 3. The page sends the code back to the client, which redeems it ([`redeem`]) with the verifier for a session of its own.
//!
//! Whoever reads the links has the challenge and the code, neither of which is any use without the verifier. A code works once
//! and for [`CODE_LIFETIME`], and whatever signs the user's other devices out revokes it ([`revoke_all`]).

use std::time::{Duration, SystemTime};

use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine;
use diesel::*;
use ring::digest::{digest, SHA256};
use ring::rand::{SecureRandom, SystemRandom};
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::protos::SignInCode;
use crate::schema::{sign_in_codes, users};

/// How long a code can be redeemed for. A web page redeems it at once, but a person signing in to a native app has to notice and
/// tap the button that opens it.
pub const CODE_LIFETIME: Duration = Duration::from_secs(5 * 60);

/// What a redeemed code signs in.
#[derive(Debug, PartialEq, Eq)]
pub struct Redeemed {
    pub user_id: i64,
    /// The expiry the login asked for the session's refresh token (`None`: never).
    pub refresh_token_expires_at: Option<SystemTime>,
}

fn sha256(text: &str) -> String {
    URL_SAFE_NO_PAD.encode(digest(&SHA256, text.as_bytes()))
}

/// The one answer to a code that can't be redeemed, whatever the reason: unknown, used, expired, revoked, or not this client's.
fn invalid() -> Status {
    Status::new(Code::InvalidArgument, "sign_in_code_invalid")
}

fn internal(what: &str, e: &diesel::result::Error) -> Status {
    log::error!("Failed to {} sign-in code: {:?}", what, crate::logic::log_redaction::safe_error(e));
    Status::new(Code::Internal, "internal_error")
}

/// Refuses a challenge that isn't an unpadded base64url SHA-256 hash, which nothing could ever match.
pub fn validate_challenge(challenge: &str) -> Result<(), Status> {
    match URL_SAFE_NO_PAD.decode(challenge) {
        Ok(hash) if hash.len() == 32 => Ok(()),
        _ => Err(Status::new(Code::InvalidArgument, "code_challenge_invalid")),
    }
}

/// RFC 7636's `code_verifier`: 43 to 128 unreserved characters. (Too short a one could be guessed from its challenge.)
fn is_verifier(text: &str) -> bool {
    (43..=128).contains(&text.len()) && text.bytes().all(|b| b.is_ascii_alphanumeric() || b"-._~".contains(&b))
}

/// Makes a code for `user_id`, who has just proven who they are, that only the client behind `challenge` can redeem.
pub fn issue(
    user_id: i64,
    challenge: &str,
    refresh_token_expires_at: Option<SystemTime>,
    conn: &mut PgPooledConnection,
) -> Result<SignInCode, Status> {
    let mut random = [0u8; 32];
    SystemRandom::new()
        .fill(&mut random)
        .map_err(|_| Status::new(Code::Internal, "internal_error"))?;
    let code = URL_SAFE_NO_PAD.encode(random);
    let expires_at = SystemTime::now() + CODE_LIFETIME;
    insert_into(sign_in_codes::table)
        .values((
            sign_in_codes::user_id.eq(user_id),
            sign_in_codes::code_hash.eq(sha256(&code)),
            sign_in_codes::challenge.eq(challenge),
            sign_in_codes::refresh_token_expires_at.eq(refresh_token_expires_at),
            sign_in_codes::expires_at.eq(expires_at),
        ))
        .execute(conn)
        .map_err(|e| internal("save", &e))?;
    Ok(SignInCode { code, expires_at: Some(expires_at.into()) })
}

/// Uses `code` up, if `verifier` is the secret behind its challenge, and calls `sign_in` with what it was for, all in one transaction. A
/// wrong verifier leaves the code alone, so someone who only saw it can't spoil it for the client it belongs to.
pub fn redeem<T>(
    code: &str,
    verifier: &str,
    conn: &mut PgPooledConnection,
    sign_in: impl FnOnce(Redeemed, &mut PgPooledConnection) -> Result<T, Status>,
) -> Result<T, Status> {
    if !is_verifier(verifier) {
        return Err(invalid());
    }
    /// So `?` can roll the transaction back for either kind of failure.
    enum Failure {
        Refused(Status),
        Database(diesel::result::Error),
    }
    impl From<diesel::result::Error> for Failure {
        fn from(e: diesel::result::Error) -> Self {
            Failure::Database(e)
        }
    }
    conn.transaction::<T, Failure, _>(|conn| {
        let (id, user_id) = sign_in_codes::table
            .filter(sign_in_codes::code_hash.eq(sha256(code)))
            .filter(sign_in_codes::challenge.eq(sha256(verifier)))
            .filter(sign_in_codes::expires_at.gt(diesel::dsl::now))
            .select((sign_in_codes::id, sign_in_codes::user_id))
            .first::<(i64, i64)>(conn)?;
        // The same lock `AccessToken` takes: waits out a password reset (or a sign-out of the other devices) that is under way, which
        // revokes codes as it does sessions, so the delete below then finds none -- and makes one that starts later wait for the
        // session made here, and end it.
        users::table.find(user_id).select(users::id).for_share().first::<i64>(conn)?;
        // Of several redemptions at once, one deletes the row.
        let refresh_token_expires_at = delete(sign_in_codes::table.find(id))
            .returning(sign_in_codes::refresh_token_expires_at)
            .get_result::<Option<SystemTime>>(conn)?;
        sign_in(Redeemed { user_id, refresh_token_expires_at }, conn).map_err(Failure::Refused)
    })
    .map_err(|failure| match failure {
        Failure::Refused(status) => status,
        Failure::Database(diesel::result::Error::NotFound) => invalid(),
        Failure::Database(e) => internal("redeem", &e),
    })
}

/// Revokes the user's outstanding codes. For whatever ends their other sessions, in the same transaction and once it holds a lock on
/// the user's row: a code is a session about to begin.
pub fn revoke_all(user_id: i64, conn: &mut PgPooledConnection) -> QueryResult<usize> {
    delete(sign_in_codes::table.filter(sign_in_codes::user_id.eq(user_id))).execute(conn)
}

/// Sweeps codes nobody redeemed in time (`delete_expired_tokens`). They stopped working on their own.
pub fn prune_expired(conn: &mut PgConnection) -> usize {
    delete(sign_in_codes::table.filter(sign_in_codes::expires_at.lt(diesel::dsl::now)))
        .execute(conn)
        .unwrap_or(0)
}
