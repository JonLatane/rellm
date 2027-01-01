extern crate diesel;
extern crate rellm;
use diesel::*;
use rellm::schema::contact_verification_sends::dsl as contact_verification_sends;
use rellm::schema::pending_contact_verifications::dsl as pending_contact_verifications;
use rellm::schema::user_access_tokens::dsl as user_access_tokens;
use rellm::schema::user_refresh_tokens::dsl as user_refresh_tokens;
use rellm::{db_connection, init_bin_logging, init_crypto};

pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Cleaning Expired Tokens...");
    log::info!("Connecting to DB...");
    let mut conn = db_connection::establish_connection();
    log::info!("Deleting Expired Access Tokens...");
    delete(
        user_access_tokens::user_access_tokens
            .filter(user_access_tokens::expires_at.lt(diesel::dsl::now)),
    )
    .execute(&mut conn)
    .unwrap_or(0);
    log::info!("Deleting Expired Refresh Tokens...");
    delete(
        user_refresh_tokens::user_refresh_tokens
            .filter(user_refresh_tokens::expires_at.lt(diesel::dsl::now)),
    )
    .execute(&mut conn)
    .unwrap_or(0);
    log::info!("Deleting Expired Sign-In Codes...");
    rellm::logic::sign_in_codes::prune_expired(&mut conn);
    log::info!("Deleting Expired Pending Contact Verifications...");
    // Codes expire after `CODE_TTL`; anything sent longer ago than that is dead weight (and no
    // longer counts toward CreateAccount's hourly send cap either way).
    delete(
        pending_contact_verifications::pending_contact_verifications.filter(
            pending_contact_verifications::sent_at
                .lt(std::time::SystemTime::now() - rellm::logic::CODE_TTL),
        ),
    )
    .execute(&mut conn)
    .unwrap_or(0);
    // The send ledger only matters for the hourly abuse caps.
    delete(
        contact_verification_sends::contact_verification_sends.filter(
            contact_verification_sends::sent_at
                .lt(std::time::SystemTime::now() - std::time::Duration::from_secs(60 * 60)),
        ),
    )
    .execute(&mut conn)
    .unwrap_or(0);
    // The ledger of attempts at passwords and codes (`logic::auth_throttle`): nothing in it counts for longer than a couple of days.
    log::info!("Deleting Old Authentication Attempts...");
    while rellm::logic::auth_throttle::prune_old_attempts(&mut conn, 10_000) > 0 {}
    log::info!("Deleting Old Server Failures...");
    rellm::failures::prune(&mut conn).unwrap_or(0);
    // Push registrations from before they belonged to sessions (`refresh_token_id` NULL) that no app has bound in months (native ones only: they
    // are never sent to after a fortnight, see `UNBOUND_PUSH_GRACE`; a browser's row is kept as its opt-in record).
    log::info!("Deleting Old Unbound Push Registrations...");
    let pruned = rellm::models::prune_unbound_push_registrations(&mut conn);
    log::info!("Deleted {} Unbound Push Registrations.", pruned);
    log::info!("Done Cleaning Expired Tokens.");
}
