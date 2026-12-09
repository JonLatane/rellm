use std::ops::Add;
use std::time::Duration;
use std::time::SystemTime;

use diesel::*;
use prost_wkt_types::Timestamp;
use tonic::{Code, Status};

use crate::auth::*;
use crate::db_connection::*;
use crate::protos::*;
use crate::schema::user_refresh_tokens;
use crate::schema::users;

/// How far out a renewed refresh token's expiry is pushed (see [`RefreshAction::Renew`]).
pub const LIFETIME_DAYS: u64 = 14;
/// An expiring refresh token that has less than this long left is renewed when used
/// (so one that's used at least every `RENEWAL_PERIOD_DAYS` days never lapses).
pub const RENEWAL_PERIOD_DAYS: u64 = 13;

const DAY: Duration = Duration::from_secs(60 * 60 * 24);

/// What `AccessToken` does with a refresh token, given only its expiry.
#[derive(Debug, PartialEq, Eq)]
pub enum RefreshAction {
    /// The refresh token has expired: reject it. Nothing revives an expired token.
    Reject,
    /// Mint an access token and leave the refresh token as it is.
    AccessTokenOnly,
    /// Mint an access token *and* push the refresh token's expiry out again (a sliding expiry): the same token is
    /// returned with its new expiration, which the client stores. Renewing in place -- rather than issuing a replacement
    /// token and leaving the old one valid -- keeps exactly one refresh token per signed-in device, so signing a device
    /// out (or listing devices) can't leave a second, still-valid token behind.
    Renew,
}

/// A refresh token with no expiry (the default; clients have to ask for one at login) is left
/// as it is. Even an expiring one keeps its secret when renewed: a replacement secret would hand
/// clients one more thing to lose -- and the old one would have to stay valid for the stragglers
/// anyway, a second live token for the same device that signing out would have to chase.
pub fn refresh_action(expires_at: Option<SystemTime>, now: SystemTime) -> RefreshAction {
    match expires_at {
        None => RefreshAction::AccessTokenOnly,
        Some(expires_at) if expires_at <= now => RefreshAction::Reject,
        Some(expires_at)
            if expires_at
                .checked_sub(DAY * RENEWAL_PERIOD_DAYS as u32)
                .is_none_or(|renew_after| renew_after < now) =>
        {
            RefreshAction::Renew
        }
        Some(_) => RefreshAction::AccessTokenOnly,
    }
}

pub fn access_token(
    request: AccessTokenRequest,
    conn: &mut PgPooledConnection,
) -> Result<AccessTokenResponse, Status> {
    log::info!("AccessToken called.");
    // One transaction, so the checks and the tokens minted from them can't be separated by a
    // `ResetPassword` (see `access_token_in_transaction`). The inner `Result` is the RPC's answer;
    // only the database failing makes the transaction itself fail.
    let device_name = request
        .device_name
        .as_deref()
        .and_then(crate::logic::device_names::clamp_device_name);
    conn.transaction::<_, diesel::result::Error, _>(|conn| {
        Ok(access_token_in_transaction(
            &request.refresh_token,
            device_name.as_deref(),
            conn,
        ))
    })
    .unwrap_or_else(|e| {
        log::error!(
            "AccessToken failed: {:?}",
            crate::logic::log_redaction::safe_error(&e)
        );
        Err(Status::new(Code::Internal, "internal_error"))
    })
}

/// Keeps a session's device name current: sets it to `device_name` -- what the client says it is now, or the request's `User-Agent`
/// described, e.g. after a browser or OS update -- unless the user named the session themself (`device_name_customized`, set by
/// `UpdateRefreshToken`) or it already is that. No name (the client sent none and the request isn't a browser's) leaves it alone, so
/// a session is never un-named by a client that can't say.
fn keep_device_name_current(
    refresh_token_id: i64,
    device_name: Option<&str>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let Some(device_name) = device_name else {
        return Ok(());
    };
    diesel::update(
        user_refresh_tokens::table
            .find(refresh_token_id)
            .filter(user_refresh_tokens::device_name_customized.eq(false))
            .filter(user_refresh_tokens::device_name.is_distinct_from(device_name)),
    )
    .set(user_refresh_tokens::device_name.eq(device_name))
    .execute(conn)
    .map(|_| ())
    .map_err(|e| {
        log::error!(
            "Failed to update device name: {:?}",
            crate::logic::log_redaction::safe_error(&e)
        );
        Status::new(Code::Internal, "internal_error")
    })
}

/// A database failure while looking the session up: logged without the payload, and `Internal` (retryable), never
/// `not_authorized`, which tells a client its session is over.
fn lookup_failed(error: &diesel::result::Error) -> Status {
    log::error!(
        "Failed to look up refresh token: {:?}",
        crate::logic::log_redaction::safe_error(error)
    );
    Status::new(Code::Internal, "internal_error")
}

fn access_token_in_transaction(
    refresh_token: &str,
    device_name: Option<&str>,
    conn: &mut PgPooledConnection,
) -> Result<AccessTokenResponse, Status> {
    let not_authorized = || Status::new(Code::Unauthenticated, "not_authorized");
    let token_user_expiry: Result<(i64, i64, Option<SystemTime>), _> = user_refresh_tokens::table
        .select((
            user_refresh_tokens::id,
            user_refresh_tokens::user_id,
            user_refresh_tokens::expires_at,
        ))
        .filter(user_refresh_tokens::token.eq(refresh_token))
        .first::<(i64, i64, Option<SystemTime>)>(conn);

    // Only a refresh token that really is absent ends the session (`not_authorized`: a client asks for a password).
    // Any other database failure is `Internal`, which a client just retries.
    let (refresh_token_id, user_id, refresh_token_expires_at) = match token_user_expiry {
        Ok(found) => found,
        Err(diesel::result::Error::NotFound) => {
            log::warn!("Refresh token not found.");
            return Err(not_authorized());
        }
        Err(e) => return Err(lookup_failed(&e)),
    };

    // `ResetPassword` signs a user out everywhere by deleting their refresh tokens, and updates the
    // user's row first. A share lock on that row waits out a reset that is already under way (and
    // makes the next one wait for this transaction), then re-checking the refresh token sees whether
    // the reset removed it -- without this, a renewal racing the reset could read the old token
    // just before it is deleted and then insert a fresh replacement just after, leaving the
    // session the password change was meant to end signed in.
    let user_locked = users::table
        .find(user_id)
        .select(users::id)
        .for_share()
        .first::<i64>(conn);
    let still_there = user_refresh_tokens::table
        .find(refresh_token_id)
        .select(user_refresh_tokens::id)
        .first::<i64>(conn);
    for lookup in [&user_locked, &still_there] {
        match lookup {
            Ok(_) => {}
            Err(diesel::result::Error::NotFound) => {
                log::warn!(
                    "Refresh token was removed while being used. refresh_token_id={}",
                    refresh_token_id
                );
                return Err(not_authorized());
            }
            Err(e) => return Err(lookup_failed(e)),
        }
    }

    let action = refresh_action(refresh_token_expires_at, SystemTime::now());
    if action != RefreshAction::Reject {
        keep_device_name_current(refresh_token_id, device_name, conn)?;
    }
    match action {
        RefreshAction::Reject => {
            // (No user_id in these: it comes from a lookup keyed by the secret token, and the refresh
            // token's own id says everything a log reader needs.)
            log::warn!(
                "Attempt to use expired refresh token. refresh_token_id={}",
                refresh_token_id
            );
            Err(not_authorized())
        }
        RefreshAction::Renew => {
            log::info!(
                "Renewing refresh token and generating access token for refresh_token_id={}...",
                refresh_token_id
            );
            let new_expiry =
                SystemTime::now().add(Duration::from_secs(60 * 60 * 24 * LIFETIME_DAYS));
            // The row can't have gone: this transaction holds a share lock on the user that anything deleting
            // their tokens needs (see above), and the check right after it saw the token.
            diesel::update(user_refresh_tokens::table.find(refresh_token_id))
                .set(user_refresh_tokens::expires_at.eq(new_expiry))
                .execute(conn)
                .map_err(|e| {
                    log::error!(
                        "Failed to renew refresh token: {:?}",
                        crate::logic::log_redaction::safe_error(&e)
                    );
                    Status::new(Code::Internal, "internal_error")
                })?;
            Ok(AccessTokenResponse {
                access_token: Some(generate_access_token(refresh_token_id, conn)),
                refresh_token: Some(ExpirableToken {
                    token: refresh_token.to_owned(),
                    expires_at: Some(Timestamp::from(new_expiry)),
                }),
            })
        }
        RefreshAction::AccessTokenOnly => {
            log::debug!(
                "Generating access token for refresh_token_id={}",
                refresh_token_id
            );
            Ok(AccessTokenResponse {
                access_token: Some(generate_access_token(refresh_token_id, conn)),
                refresh_token: None,
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn in_days(now: SystemTime, days: u64) -> SystemTime {
        now + DAY * days as u32
    }

    #[test]
    fn non_expiring_tokens_only_ever_get_an_access_token() {
        assert_eq!(
            refresh_action(None, SystemTime::now()),
            RefreshAction::AccessTokenOnly
        );
    }

    #[test]
    fn expired_tokens_are_rejected_not_renewed() {
        let now = SystemTime::now();
        assert_eq!(
            refresh_action(Some(now - Duration::from_secs(1)), now),
            RefreshAction::Reject
        );
        assert_eq!(refresh_action(Some(now), now), RefreshAction::Reject);
        assert_eq!(
            refresh_action(Some(now - DAY * 365), now),
            RefreshAction::Reject
        );
    }

    #[test]
    fn fresh_tokens_just_get_an_access_token() {
        let now = SystemTime::now();
        // A token issued a moment ago has ~14 days left; one with 13d + a bit left isn't due.
        assert_eq!(
            refresh_action(Some(in_days(now, LIFETIME_DAYS)), now),
            RefreshAction::AccessTokenOnly
        );
        assert_eq!(
            refresh_action(Some(in_days(now, RENEWAL_PERIOD_DAYS) + Duration::from_secs(60)), now),
            RefreshAction::AccessTokenOnly
        );
    }

    #[test]
    fn tokens_in_the_renewal_window_are_swapped_for_a_new_one() {
        let now = SystemTime::now();
        assert_eq!(
            refresh_action(Some(in_days(now, RENEWAL_PERIOD_DAYS) - Duration::from_secs(60)), now),
            RefreshAction::Renew
        );
        assert_eq!(
            refresh_action(Some(now + Duration::from_secs(60)), now),
            RefreshAction::Renew
        );
    }
}
