//! Shared logic behind `bin/renew_market_subscriptions.rs`, which loops over all 4 `PurchaseType`s
//! calling `renew_subscriptions_of_type`/`terminate_subscriptions_of_type` for each.

use std::time::SystemTime;

use chrono::{DateTime, Months, Utc};
use diesel::*;
use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::logic::{fulfill_purchase, stripe_payments, terminate_entitlement};
use crate::marshaling::{ToProtoId, ToStringPurchaseType};
use crate::models;
use crate::protos::*;
use crate::schema::market_subscriptions;

/// Renews every `market_subscriptions` row of `purchase_type` that's due (`canceled_at IS NULL
/// AND renews_at <= NOW()`): charges the saved Stripe Customer/PaymentMethod off-session; on
/// success, records a new `Purchase` + `Payment`, advances `renews_at` by the subscription's own
/// `period`, and re-applies the entitlement via `fulfill_purchase`; on any failure (no saved
/// payment method, unsupported currency, the charge itself failing), cancels the subscription
/// (`canceled_at = now()`) -- no retry/grace-period logic for this MVP -- and moves on to the next
/// one, so one bad subscription never blocks the rest of the batch. Note this only *cancels* the
/// subscription -- it doesn't revoke the entitlement, which stays in effect until
/// `terminate_subscriptions_of_type` runs and finds `renews_at` has also passed (see that
/// function's own doc, and `MarketSubscription.canceled_at`'s proto doc).
pub fn renew_subscriptions_of_type(
    purchase_type: PurchaseType,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    renew_subscriptions_of_type_at(stripe_payments::DEFAULT_BASE_URL, purchase_type, conn)
}

/// `stripe_url` is only ever something else than Stripe's own in specs.
pub fn renew_subscriptions_of_type_at(
    stripe_url: &str,
    purchase_type: PurchaseType,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let (apple_billed, due): (Vec<_>, Vec<_>) =
        models::get_due_market_subscriptions(&purchase_type.to_string_purchase_type(), conn)?
            .into_iter()
            .partition(|s| s.apple_original_transaction_id.is_some());
    // The App Store renews its own subscriptions (and tells the server, through the app and its notifications): nothing to
    // charge here. One whose renewal never arrived within the grace period is taken as lapsed.
    for subscription in apple_billed {
        if super::apple_purchases::apple_subscription_lapsed(&subscription, SystemTime::now()) {
            log::warn!(
                "App Store subscription {} (buyer {}) is overdue with no renewal reported -- ending subscription",
                subscription.id,
                subscription.buyer_id
            );
            if let Some(original) = &subscription.apple_original_transaction_id
                && let Err(e) = super::apple_purchases::end_lapsed_apple_subscription(original, SystemTime::now(), conn)
            {
                log::error!("Failed to end App Store subscription {}: {:?}", subscription.id, crate::logic::log_redaction::safe_error(&e));
            }
        }
    }
    if due.is_empty() {
        return Ok(());
    }

    // `usable_server_stripe_config`, not `get_server_configuration_proto(conn)?.stripe_config` --
    // see `rpcs::market::make_market_purchase`'s identical comment: the proto form always blanks
    // `stripe_secret_key`.
    let Some(stripe_config) = stripe_payments::usable_server_stripe_config(conn) else {
        log::warn!(
            "{} subscriptions due to renew, but Stripe isn't configured -- ending them all",
            due.len()
        );
        for subscription in due {
            end_subscription(&subscription, conn);
        }
        return Ok(());
    };

    for subscription in due {
        if let Err(e) = renew_one(stripe_url, purchase_type, &subscription, &stripe_config, conn) {
            log::error!(
                "Failed to renew market subscription {} (buyer {}): {:?} -- ending subscription",
                subscription.id,
                subscription.buyer_id,
                crate::logic::log_redaction::safe_error(&e)
            );
            end_subscription(&subscription, conn);
        }
    }
    Ok(())
}

fn renew_one(
    stripe_url: &str,
    purchase_type: PurchaseType,
    subscription: &models::MarketSubscription,
    stripe_config: &StripeConfig,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let customer_id = subscription
        .stripe_customer_id
        .clone()
        .ok_or_else(|| Status::new(tonic::Code::FailedPrecondition, "no_stripe_customer_on_file"))?;
    let payment_method_id = subscription
        .stripe_payment_method_id
        .clone()
        .ok_or_else(|| Status::new(tonic::Code::FailedPrecondition, "no_stripe_payment_method_on_file"))?;
    let currency = stripe_payments::currency_code(subscription.currency as u32)?;

    let result = stripe_payments::create_off_session_payment_intent_at(
        stripe_url,
        &stripe_config.stripe_secret_key,
        stripe_payments::OffSessionPaymentIntentParams {
            customer_id,
            payment_method_id: payment_method_id.clone(),
            currency,
            amount: subscription.amount as u32,
            metadata: vec![
                ("rellm_subscription_id".to_string(), subscription.id.to_proto_id()),
                ("rellm_user_id".to_string(), subscription.buyer_id.to_proto_id()),
            ],
        },
    )?;
    // Best-effort -- a card lookup failure shouldn't fail an otherwise-successful renewal charge,
    // it just means this MarketPayment's `method` goes unset (same as any other resolution
    // failure -- see `marshaling::method_json_to_market_payment_method`'s own doc).
    let method_json = stripe_payments::get_payment_method_card_at(
        stripe_url,
        &stripe_config.stripe_secret_key,
        &payment_method_id,
    )
    .ok()
    .flatten()
    .map(|card| crate::marshaling::card_details_to_json(&card));

    let purchase = models::insert_market_purchase(
        &models::NewMarketPurchase {
            buyer_id: subscription.buyer_id,
            product_id: subscription.product_id,
            subscription_id: Some(subscription.id),
            product_type: subscription.product_type.clone(),
            // Renewals repeat the same entitlement the subscription was created with.
            details: if purchase_type == PurchaseType::Subdomain {
                crate::logic::subdomains::subdomain_purchase_details_json_for_buyer(subscription.buyer_id, conn)?
            } else {
                subscription.details.clone()
            },
            stripe_checkout_session_id: None,
            stripe_payment_intent_id: Some(result.id.clone()),
        },
        conn,
    )?;
    models::insert_market_payment(
        &models::NewMarketPayment {
            purchase_id: purchase.id,
            amount: subscription.amount,
            currency: subscription.currency,
            stripe_payment_intent_id: Some(result.id),
            stripe_refund_id: None,
            method: method_json,
        },
        conn,
    )?;

    let renews_at = advance_by_period(subscription.renews_at.unwrap_or(SystemTime::now()), &subscription.period);
    diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
        .set(market_subscriptions::renews_at.eq(renews_at))
        .execute(conn)
        .map_err(|e| {
            log::error!("Failed to advance renews_at for subscription {}: {:?}", subscription.id, crate::logic::log_redaction::safe_error(&e));
            Status::new(tonic::Code::Internal, "failed_to_advance_renewal")
        })?;

    fulfill_purchase(purchase_type, subscription.buyer_id, &purchase.details, conn)
}

/// Also used by `web::stripe_webhook` to set the first `renews_at` on a freshly-created
/// `MarketSubscription`.
pub fn advance_by_period(from: SystemTime, period: &str) -> SystemTime {
    let months = if period.eq_ignore_ascii_case("PURCHASE_PERIOD_ANNUAL") {
        12
    } else {
        1
    };
    let from: DateTime<Utc> = from.into();
    from.checked_add_months(Months::new(months))
        .map(SystemTime::from)
        .unwrap_or_else(|| from.into())
}

/// Cancels `subscription` (a failed/impossible renewal) -- the same transition as
/// `CancelMarketSubscription`, so it frees the product's slot too (`MarketProduct.sold_count`), and
/// like it only the call that actually flips `canceled_at` does so. The paid-for period it was
/// being renewed *from* has already ended (`renews_at <= now` is what made it due), so this lands
/// straight in `SUBSCRIPTION_CANCELED`, never `SUBSCRIPTION_ACTIVE_BUT_CANCELED`.
fn end_subscription(subscription: &models::MarketSubscription, conn: &mut PgPooledConnection) {
    if let Err(e) =
        models::cancel_market_subscription_and_release_slot(subscription.id, subscription.product_id, conn)
    {
        log::error!("Failed to end market subscription {}: {:?}", subscription.id, crate::logic::log_redaction::safe_error(&e));
    }
}

/// Revokes the entitlement of every `market_subscriptions` row of `purchase_type` whose
/// cancellation has actually taken effect (`canceled_at IS NOT NULL AND service_terminated_at IS
/// NULL AND canceled_at <= NOW() AND (renews_at IS NULL OR renews_at <= NOW())` -- see
/// `models::get_terminable_market_subscriptions`'s own doc for the exact filter and why a `NULL
/// renews_at` counts as past-due rather than being excluded). This is the delayed second half of
/// cancellation: `CancelMarketSubscription`/a failed renewal charge only ever sets `canceled_at`,
/// leaving the entitlement (media storage quota, granted permissions) in effect until whichever
/// is later of `renews_at`/`canceled_at` has passed -- this function is what actually claws the
/// entitlement back, via `logic::market::market_fulfillment::terminate_entitlement`, once that's true, and
/// stamps `service_terminated_at` so it's never reprocessed. Same "one bad row never blocks the
/// batch" philosophy as `renew_subscriptions_of_type`: a `terminate_entitlement` failure for one
/// subscription is logged and skipped (its `service_terminated_at` stays unset, so it's retried
/// next run), rather than aborting the whole pass.
pub fn terminate_subscriptions_of_type(
    purchase_type: PurchaseType,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let terminable =
        models::get_terminable_market_subscriptions(&purchase_type.to_string_purchase_type(), conn)?;
    for subscription in terminable {
        // An Apple-billed subscription can be restored (a refund reversed) at any moment: it is ended under the same lock
        // those changes take, after re-checking that it is still due.
        if let Some(original_transaction_id) = subscription.apple_original_transaction_id.as_deref() {
            if let Err(e) = crate::logic::apple_purchases::terminate_apple_subscription(
                &subscription,
                original_transaction_id,
                purchase_type,
                SystemTime::now(),
                conn,
            ) {
                log::error!(
                    "Failed to terminate entitlement for apple market subscription {} (buyer {}): {:?} -- leaving service_terminated_at unset for retry",
                    subscription.id,
                    subscription.buyer_id,
                    crate::logic::log_redaction::safe_error(&e)
                );
            }
            continue;
        }
        if let Err(e) = terminate_entitlement(purchase_type, subscription.buyer_id, &subscription.details, conn) {
            log::error!(
                "Failed to terminate entitlement for market subscription {} (buyer {}): {:?} -- \
                 leaving service_terminated_at unset for retry",
                subscription.id,
                subscription.buyer_id,
                crate::logic::log_redaction::safe_error(&e)
            );
            continue;
        }
        if let Err(e) = diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
            .set(market_subscriptions::service_terminated_at.eq(SystemTime::now()))
            .execute(conn)
        {
            log::error!(
                "Failed to stamp service_terminated_at for market subscription {}: {:?}",
                subscription.id,
                crate::logic::log_redaction::safe_error(&e)
            );
        }
    }
    Ok(())
}
