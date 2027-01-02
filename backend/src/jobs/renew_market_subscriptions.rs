//! Renews every due `market_subscriptions` row (`ANNUAL`/`MONTHLY` only -- an `INDEFINITE`
//! subscription's own `renews_at` is always unset, so it never matches the "due" query at all --
//! see `PurchasePeriod.PURCHASE_PERIOD_INDEFINITE`'s own doc) across all 4 `PurchaseType`s in one
//! pass -- one binary rather than four, unlike most
//! other background jobs in this file, since the four types share one table
//! (`market_subscriptions.product_type` distinguishes them) and the exact same renewal logic
//! (`logic::market::market_renewal::renew_subscriptions_of_type`), just filtered differently. Also
//! terminates (revokes the entitlement of) every subscription whose cancellation has actually
//! taken effect via `terminate_subscriptions_of_type` -- see that function's own doc.

use crate::db_connection::PgPooledConnection;
use crate::logic::{renew_subscriptions_of_type, terminate_subscriptions_of_type};
use crate::marshaling::ALL_PURCHASE_TYPES;

pub fn run(conn: &mut PgPooledConnection) {
    for purchase_type in ALL_PURCHASE_TYPES {
        log::info!("Renewing due {:?} subscriptions...", purchase_type);
        match renew_subscriptions_of_type(purchase_type, conn) {
            Ok(()) => log::info!("Done renewing {:?} subscriptions.", purchase_type),
            Err(e) => log::error!(
                "Failed to renew {:?} subscriptions: {:?}. Proceeding to next PurchaseType.",
                purchase_type,
                crate::logic::log_redaction::safe_error(&e)
            ),
        }
        log::info!("Terminating lapsed-canceled {:?} subscriptions...", purchase_type);
        match terminate_subscriptions_of_type(purchase_type, conn) {
            Ok(()) => log::info!("Done terminating {:?} subscriptions.", purchase_type),
            Err(e) => log::error!(
                "Failed to terminate {:?} subscriptions: {:?}. Proceeding to next PurchaseType.",
                purchase_type,
                crate::logic::log_redaction::safe_error(&e)
            ),
        }
    }
    log::info!("Done Renewing Market Subscriptions.");
}
