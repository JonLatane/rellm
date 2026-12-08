use std::time::SystemTime;

use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::apple_jws::AppleVerifier;
use crate::logic::apple_purchases;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;

/// *Authenticated*. Records the purchase (or renewal) a StoreKit transaction paid for and returns its subscription -- see the
/// RPC's own doc and `logic::market::apple_purchases`. The signature and certificate chain are checked against Apple's root,
/// the transaction must be for this server's configured app and a purchase attempt `MakeMarketPurchase` issued to the caller,
/// and redeeming one already recorded just returns its subscription.
pub fn redeem_apple_transaction(
    request: RedeemAppleTransactionRequest,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<MarketSubscription, Status> {
    redeem_apple_transaction_with(&AppleVerifier::production(), request, current_user, SystemTime::now(), conn)
}

/// `redeem_apple_transaction` with the verifier and clock given (specs build their own certificate chain).
pub fn redeem_apple_transaction_with(
    verifier: &AppleVerifier,
    request: RedeemAppleTransactionRequest,
    current_user: &models::User,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<MarketSubscription, Status> {
    let config = apple_purchases::usable_server_apple_config(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "apple_not_configured"))?;
    let transaction = apple_purchases::verify_transaction(verifier, &request.signed_transaction, &config, now)?;
    // A token that isn't any attempt of this server's reads as "not yours" here rather than the webhook's quiet "not ours":
    // the caller is asking for *this* server to honor it.
    let subscription_id =
        apple_purchases::process_transaction(&transaction, Some(current_user.id), now, conn)?;

    let mut by_buyer = build_subscriptions_for_buyers(&[current_user.id], conn)?;
    by_buyer
        .remove(&current_user.id)
        .unwrap_or_default()
        .into_iter()
        .find(|s| s.id == subscription_id.to_proto_id())
        .ok_or_else(|| Status::new(Code::Internal, "failed_to_load_subscription"))
}
