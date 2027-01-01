//! Deletes what has expired: sessions, codes, and the ledgers that only count for so long.

use diesel::*;

use crate::schema::contact_verification_sends::dsl as contact_verification_sends;
use crate::schema::pending_contact_verifications::dsl as pending_contact_verifications;
use crate::schema::user_access_tokens::dsl as user_access_tokens;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;

pub fn run(conn: &mut PgConnection) {
    log::info!("Cleaning Expired Tokens...");
    log::info!("Deleting Expired Access Tokens...");
    delete(
        user_access_tokens::user_access_tokens
            .filter(user_access_tokens::expires_at.lt(diesel::dsl::now)),
    )
    .execute(conn)
    .unwrap_or(0);
    log::info!("Deleting Expired Refresh Tokens...");
    delete(
        user_refresh_tokens::user_refresh_tokens
            .filter(user_refresh_tokens::expires_at.lt(diesel::dsl::now)),
    )
    .execute(conn)
    .unwrap_or(0);
    log::info!("Deleting Expired Sign-In Codes...");
    crate::logic::sign_in_codes::prune_expired(conn);
    log::info!("Deleting Expired Pending Contact Verifications...");
    // Codes expire after `CODE_TTL`; anything sent longer ago than that is dead weight (and no
    // longer counts toward CreateAccount's hourly send cap either way).
    delete(
        pending_contact_verifications::pending_contact_verifications.filter(
            pending_contact_verifications::sent_at
                .lt(std::time::SystemTime::now() - crate::logic::CODE_TTL),
        ),
    )
    .execute(conn)
    .unwrap_or(0);
    // The send ledger only matters for the hourly abuse caps.
    delete(
        contact_verification_sends::contact_verification_sends.filter(
            contact_verification_sends::sent_at
                .lt(std::time::SystemTime::now() - std::time::Duration::from_secs(60 * 60)),
        ),
    )
    .execute(conn)
    .unwrap_or(0);
    // The ledger of attempts at passwords and codes (`logic::auth_throttle`): nothing in it counts for longer than a couple of days.
    log::info!("Deleting Old Authentication Attempts...");
    while crate::logic::auth_throttle::prune_old_attempts(conn, 10_000) > 0 {}
    log::info!("Deleting Old Server Failures...");
    crate::failures::prune(conn).unwrap_or(0);
    // Push registrations from before they belonged to sessions (`refresh_token_id` NULL) that no app has bound in months (native ones only: they
    // are never sent to after a fortnight, see `UNBOUND_PUSH_GRACE`; a browser's row is kept as its opt-in record).
    log::info!("Deleting Old Unbound Push Registrations...");
    let pruned = crate::models::prune_unbound_push_registrations(conn);
    log::info!("Deleted {} Unbound Push Registrations.", pruned);
    log::info!("Done Cleaning Expired Tokens.");
}
