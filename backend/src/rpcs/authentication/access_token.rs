use std::ops::Add;
use std::time::Duration;
use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::auth::*;
use crate::db_connection::*;
use crate::protos::*;
use crate::schema::user_refresh_tokens;

/// How long a replacement refresh token (see [`RefreshAction::Renew`]) lives.
pub const LIFETIME_DAYS: u64 = 14;
/// An expiring refresh token that has less than this long left is swapped for a fresh one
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
    /// Mint an access token *and* a replacement refresh token -- the client stores the new one.
    /// The old one keeps working until its own expiry, so a client that misses the response (a
    /// dropped connection, a second tab, a request already in flight) isn't signed out.
    Renew,
}

/// A refresh token with no expiry (the default; clients have to ask for one at login) is never
/// rotated: rotating it would hand clients a new secret to lose and buy no safety, since the old
/// one would have to stay valid for the stragglers anyway.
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
    let refresh_token = &request.refresh_token;
    let token_user_expiry: Result<(i64, i64, Option<SystemTime>), _> = user_refresh_tokens::table
        .select((
            user_refresh_tokens::id,
            user_refresh_tokens::user_id,
            user_refresh_tokens::expires_at,
        ))
        .filter(user_refresh_tokens::token.eq(refresh_token))
        .first::<(i64, i64, Option<SystemTime>)>(conn);

    let Ok((refresh_token_id, user_id, refresh_token_expires_at)) = token_user_expiry else {
        log::warn!("Refresh token not found.");
        return Err(Status::new(Code::Unauthenticated, "not_authorized"));
    };

    match refresh_action(refresh_token_expires_at, SystemTime::now()) {
        RefreshAction::Reject => {
            // (No user_id in these: it comes from a lookup keyed by the secret token, and the refresh
            // token's own id says everything a log reader needs.)
            log::warn!(
                "Attempt to use expired refresh token. refresh_token_id={}",
                refresh_token_id
            );
            Err(Status::new(Code::Unauthenticated, "not_authorized"))
        }
        RefreshAction::Renew => {
            log::info!(
                "Renewing refresh token and generating access token for refresh_token_id={}...",
                refresh_token_id
            );
            let new_expiry =
                SystemTime::now().add(Duration::from_secs(60 * 60 * 24 * LIFETIME_DAYS));
            let new_token_pair =
                generate_refresh_and_access_token(user_id, conn, &Some(new_expiry.into()));
            Ok(AccessTokenResponse {
                access_token: new_token_pair.access_token,
                refresh_token: new_token_pair.refresh_token,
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
