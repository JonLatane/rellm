//! Market purchases made through the App Store (`PAYMENT_PROVIDER_APPLE`, bought with StoreKit in the native app).
//!
//! Stripe is the other provider and works the other way round: the server asks Stripe to bill the buyer. Here Apple does all
//! of the billing, renewing, canceling and refunding, and the server only *follows* what Apple signed: a transaction the app
//! hands to `RedeemAppleTransaction`, or a notification Apple POSTs to `/webhooks/apple`. Both end up in
//! [`process_transaction`] (a purchase or a renewal) or one of the `apply_*` functions (cancel/resume/expire/refund), all of
//! which are idempotent -- the app and Apple tell the server about the same event, usually more than once.
//!
//! What ties a transaction to *who bought what*:
//!
//! * `MakeMarketPurchase` (Apple) records a purchase attempt (`apple_purchase_intents`: buyer, product, hosting details) and
//!   returns its random UUID. The app passes it to StoreKit as the purchase's `appAccountToken`, which Apple repeats on every
//!   transaction of that purchase -- renewals included -- and which is signed along with the rest. A transaction without a token
//!   the server issued is none of its business, and one redeemed by a different account than the token was issued to is refused.
//! * The product must be the one the transaction is for (`apple_product_id`), and the bundle identifier the configured app's.
//!
//! The first transaction creates the `MarketSubscription` (like Stripe's `checkout.session.completed`, including the one for
//! a one-time purchase); its `apple_original_transaction_id` is what every later transaction and notification finds it by.
//! Prices: `MarketProduct.apple_amount` is what the product should cost in App Store Connect (`amount` + 18%, covering Apple's
//! 15% cut); the payment recorded is what Apple says was actually charged.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use diesel::*;
use serde_json::Value;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::apple_jws::AppleVerifier;
use crate::logic::{fulfill_purchase, stripe_payments};
use crate::marshaling::{
    app_store_method_json, rellm_hosting_details_to_json, ToProtoPurchasePeriod, ToProtoPurchaseType,
};
use crate::models;
use crate::protos::*;
use crate::rpcs::get_server_configuration_proto;
use crate::schema::{apple_purchase_intents, apple_renewal_settings, apple_revoked_transactions, market_payments, market_purchases, market_subscriptions};

/// How much dearer a product is in the App Store than on the web, as a percent -- Apple keeps 15% of what the buyer pays
/// (the Small Business Program rate), so a price `p` nets `0.85 p`; 18% over the web price nets just over the web price
/// (`1.18 * 0.85 = 1.003`).
pub const APPLE_PRICE_UPLIFT_PERCENT: u64 = 18;

/// `amount` (smallest unit of its currency) plus [`APPLE_PRICE_UPLIFT_PERCENT`], rounded up -- see
/// `MarketProduct.apple_amount`.
pub fn apple_price(amount: u32) -> u32 {
    let uplifted = (u64::from(amount) * (100 + APPLE_PRICE_UPLIFT_PERCENT)).div_ceil(100);
    u32::try_from(uplifted).unwrap_or(u32::MAX)
}

/// A subscription Apple bills whose renewal date passed this long ago with no renewal told to the server (by the app or by
/// Apple's notification) is taken as lapsed. Apple retries a failed charge for up to 60 days, but its notifications -- and the
/// renewal itself -- have long since arrived by then in the ordinary case; this only covers a missed delivery.
const APPLE_RENEWAL_GRACE: Duration = Duration::from_secs(30 * 24 * 60 * 60);

/// The configured `AppleConfig`, when the App Store can be used (`apple_enabled` with a bundle identifier).
pub fn usable_server_apple_config(conn: &mut PgPooledConnection) -> Option<AppleConfig> {
    get_server_configuration_proto(conn)
        .ok()
        .and_then(|c| c.market_settings)
        .and_then(|m| m.apple_config)
        .filter(|c| c.apple_enabled && !c.apple_bundle_id.trim().is_empty())
}

/// The fields of Apple's `JWSTransactionDecodedPayload` this server uses.
#[derive(Debug, Clone, PartialEq)]
pub struct AppleTransaction {
    pub transaction_id: String,
    /// The same on every transaction of a subscription: what identifies it.
    pub original_transaction_id: String,
    pub bundle_id: String,
    pub product_id: String,
    /// The purchase attempt's token (`appAccountToken`), lower-cased.
    pub app_account_token: Option<String>,
    /// `Production`, `Sandbox`, or (development) `Xcode`/`LocalTesting`.
    pub environment: String,
    /// When Apple made the purchase (or renewal).
    pub purchased_at: Option<SystemTime>,
    /// When the paid-for period ends (subscriptions only).
    pub expires_at: Option<SystemTime>,
    /// When Apple refunded/revoked it, if it did.
    pub revoked_at: Option<SystemTime>,
    /// The price charged, in milliunits of `currency` (Apple's own unit: 1/1000).
    pub price_milli: Option<i64>,
    /// ISO 4217 alpha code of `currency`.
    pub currency: Option<String>,
}

impl AppleTransaction {
    pub fn from_payload(payload: &Value) -> Result<Self, Status> {
        let text = |key: &str| payload.get(key).and_then(Value::as_str).filter(|v| !v.is_empty()).map(str::to_string);
        let millis = |key: &str| {
            payload
                .get(key)
                .and_then(Value::as_i64)
                .filter(|ms| *ms >= 0)
                .map(|ms| UNIX_EPOCH + Duration::from_millis(ms as u64))
        };
        let invalid = || Status::new(Code::InvalidArgument, "apple_transaction_invalid");
        Ok(AppleTransaction {
            transaction_id: text("transactionId").ok_or_else(invalid)?,
            original_transaction_id: text("originalTransactionId").ok_or_else(invalid)?,
            bundle_id: text("bundleId").ok_or_else(invalid)?,
            product_id: text("productId").ok_or_else(invalid)?,
            app_account_token: text("appAccountToken").map(|t| t.to_ascii_lowercase()),
            environment: text("environment").unwrap_or_default(),
            purchased_at: millis("purchaseDate"),
            expires_at: millis("expiresDate"),
            revoked_at: millis("revocationDate"),
            price_milli: payload.get("price").and_then(Value::as_i64),
            currency: text("currency"),
        })
    }

    /// What Apple actually charged, in `MarketProduct.amount`'s unit and `currency`'s ISO 4217 numeric code -- `None` when Apple
    /// sent no price, or in a currency the Market has no code for (the caller then records the product's own price).
    pub fn paid(&self) -> Option<(i32, i32)> {
        let numeric = stripe_payments::currency_numeric_code(self.currency.as_deref()?)?;
        // Milliunits -> the smallest unit: a hundredth of a unit for most currencies, the unit itself for zero-decimal ones.
        let divisor = if stripe_payments::is_zero_decimal_currency(numeric) { 1000 } else { 10 };
        let amount = i32::try_from(self.price_milli?.checked_div(divisor)?).ok().filter(|a| *a >= 0)?;
        Some((amount, i32::try_from(numeric).ok()?))
    }
}

/// Checks `payload` came from this server's app, in an environment it accepts, and parses it.
pub fn accept_transaction(payload: &Value, config: &AppleConfig) -> Result<AppleTransaction, Status> {
    let transaction = AppleTransaction::from_payload(payload)?;
    if transaction.bundle_id != config.apple_bundle_id.trim() {
        return Err(Status::new(Code::InvalidArgument, "apple_transaction_wrong_app"));
    }
    if transaction.environment != "Production" && !config.apple_allow_sandbox {
        return Err(Status::new(Code::FailedPrecondition, "apple_sandbox_not_accepted"));
    }
    Ok(transaction)
}

/// Verifies a StoreKit transaction's JWS (see [`AppleVerifier`]) and [`accept_transaction`]s it.
pub fn verify_transaction(
    verifier: &AppleVerifier,
    signed_transaction: &str,
    config: &AppleConfig,
    now: SystemTime,
) -> Result<AppleTransaction, Status> {
    let payload = verifier
        .verify(signed_transaction, now)
        .map_err(|e| Status::new(Code::InvalidArgument, e.code()))?;
    accept_transaction(&payload, config)
}

/// `conn.transaction`'s error type: it must absorb Diesel's errors (a rollback goes through them) while carrying the `Status`
/// every step here returns.
struct TxError(Status);

impl From<diesel::result::Error> for TxError {
    fn from(error: diesel::result::Error) -> Self {
        log::error!("App Store transaction failed: {:?}", crate::logic::log_redaction::safe_error(&error));
        TxError(Status::new(Code::Internal, "db_error"))
    }
}

impl From<Status> for TxError {
    fn from(status: Status) -> Self {
        TxError(status)
    }
}

fn locked<T>(
    original_transaction_id: &str,
    conn: &mut PgPooledConnection,
    body: impl FnOnce(&mut PgPooledConnection) -> Result<T, TxError>,
) -> Result<T, Status> {
    let result = conn
        .transaction::<T, TxError, _>(|conn| {
            // One event at a time per subscription: a redelivery (or the app and Apple's notification at once) waits, then
            // sees what the first recorded.
            // A replaced subscription (`retire_holder`) takes the same lock as the one that replaced it.
            let key = base_original_id(original_transaction_id);
            diesel::sql_query("SELECT pg_advisory_xact_lock(hashtext($1))")
                .bind::<diesel::sql_types::Text, _>(key.to_string())
                .execute(conn)?;
            body(conn)
        })
        .map_err(|e| e.0);
    // A new or ended subdomain subscription changes what its host resolves to -- forgotten only *after* the commit.
    crate::logic::subdomains::invalidate_cache();
    result
}

fn set_apple_ids(
    purchase_id: i64,
    payment_id: i64,
    transaction: &AppleTransaction,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let transaction_id = &transaction.transaction_id;
    let fail = |e: diesel::result::Error| {
        log::error!("Failed to record apple transaction ids: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "db_error")
    };
    diesel::update(market_purchases::table.filter(market_purchases::id.eq(purchase_id)))
        .set((
            market_purchases::apple_transaction_id.eq(transaction_id),
            market_purchases::apple_purchased_at.eq(transaction.purchased_at),
        ))
        .execute(conn)
        .map_err(fail)?;
    diesel::update(market_payments::table.filter(market_payments::id.eq(payment_id)))
        .set(market_payments::apple_transaction_id.eq(transaction_id))
        .execute(conn)
        .map_err(fail)?;
    Ok(())
}

/// Records and fulfills what a transaction paid for: a new subscription for the first transaction of a purchase, an extension
/// of the existing one for a renewal (or buying again after a lapse). `expected_buyer` is the signed-in account redeeming it
/// (`None` for Apple's own notification, which is trusted to say it for whoever the purchase attempt was for). Returns the
/// subscription's id.
///
/// Errors: `NotFound`/`apple_purchase_unknown` -- no purchase attempt of this server's has this transaction's token (it was
/// made for another server, or never through `MakeMarketPurchase`); `PermissionDenied`/`apple_transaction_not_yours`;
/// `FailedPrecondition`/`apple_product_mismatch`/`apple_transaction_expired`/`apple_transaction_revoked`. Nothing is recorded on
/// any error.
pub fn process_transaction(
    transaction: &AppleTransaction,
    expected_buyer: Option<i64>,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<i64, Status> {
    process_transaction_as(transaction, expected_buyer, now, false, conn)
}

/// `process_transaction`; with `historical` a first transaction whose period has already ended is still *recorded* (billing
/// history, an already-ended subscription, no entitlement) instead of refused -- for a refund Apple reversed after the period
/// ran out, where the charge stands but there is nothing left to grant.
fn process_transaction_as(
    transaction: &AppleTransaction,
    expected_buyer: Option<i64>,
    now: SystemTime,
    historical: bool,
    conn: &mut PgPooledConnection,
) -> Result<i64, Status> {
    locked(&transaction.original_transaction_id, conn, |conn| {
        if transaction.revoked_at.is_some() {
            return apply_refund(transaction, expected_buyer, now, conn).map_err(TxError::from);
        }
        // Apple refunded this very transaction (the receipt it signed earlier is still valid): it never counts as paid.
        if is_revoked(&transaction.transaction_id, conn)? {
            return Err(Status::new(Code::FailedPrecondition, "apple_transaction_revoked").into());
        }
        if let Some(purchase) = models::get_market_purchase_by_apple_transaction_id(&transaction.transaction_id, conn)? {
            // Already recorded (the app and Apple's notification both reporting it, or a redelivery).
            let subscription_id = purchase
                .subscription_id
                .ok_or_else(|| Status::new(Code::Internal, "purchase_without_subscription"))?;
            check_buyer(expected_buyer, purchase.buyer_id)?;
            return Ok(subscription_id);
        }
        match subscription_for(&transaction.original_transaction_id, transaction.app_account_token.as_deref(), conn)? {
            Some(subscription) => {
                check_buyer(expected_buyer, subscription.buyer_id)?;
                link_open_attempt(transaction, &subscription, conn)?;
                Ok(record_renewal(transaction, &subscription, now, conn)?)
            }
            None => {
                retire_holder(transaction, now, conn)?;
                Ok(record_first_purchase(transaction, expected_buyer, now, historical, conn)?)
            }
        }
    })
}

/// Separates Apple's original transaction ID (digits) from the row's own id in the `apple_original_transaction_id` of a
/// subscription that another one has replaced -- see `retire_holder`.
const REPLACED_SEPARATOR: char = ':';

/// Apple's own original transaction ID, out of a stored one.
fn base_original_id(stored: &str) -> &str {
    stored.split(REPLACED_SEPARATOR).next().unwrap_or(stored)
}

/// Whether another subscription has replaced this one (`retire_holder`): it is over for good, whatever arrives late about it.
fn is_replaced(subscription: &models::MarketSubscription) -> bool {
    subscription.apple_original_transaction_id.as_deref().is_some_and(|id| id.contains(REPLACED_SEPARATOR))
}

/// The subscription a transaction (or a notice about one) belongs to, `None` if it is a purchase not recorded here yet.
///
/// Apple's original transaction ID alone doesn't say: Apple keeps *one* per Apple Account and subscription group, for good. If
/// someone's subscription ends and the same Apple Account later pays for a different Rellm account (a household sharing a phone,
/// or an admin trying things out), or for another product of the group, the new transactions carry the old original ID with the
/// *new* attempt's token. So the token decides where there is one, and the original ID only when there isn't.
///
/// Nor does the token alone: an open attempt is reused across the buyer's devices, so two devices on different Apple Accounts can
/// both pay with one token. Those are two subscriptions at Apple (two original IDs), so they are two here: a token only names the
/// subscription it became for that subscription's own original ID.
fn subscription_for(
    original_transaction_id: &str,
    app_account_token: Option<&str>,
    conn: &mut PgPooledConnection,
) -> Result<Option<models::MarketSubscription>, Status> {
    let holder = models::get_market_subscription_by_apple_original_transaction_id(original_transaction_id, conn)?;
    let Some(token) = app_account_token else {
        return Ok(holder);
    };
    // A token this server doesn't know is not the holder's: attempts that became a subscription are kept for as long as their buyer's
    // account is. (It can be a deleted account's, whose Apple Account someone else here has since paid with.)
    let Some(attempt) = models::get_apple_intent(token, conn)? else {
        return Ok(None);
    };
    if let Some(id) = attempt.subscription_id {
        let linked = models::get_market_subscription(id, conn)?;
        if linked.apple_original_transaction_id.as_deref().map(base_original_id) == Some(original_transaction_id) {
            return Ok(Some(linked));
        }
    }
    // The same buyer paying for the same product again takes their old subscription up again.
    Ok(holder.filter(|s| s.buyer_id == attempt.buyer_id && s.product_id == attempt.product_id))
}

/// The subscription a transaction that may be recorded already is of: the one it was recorded on, whoever holds its original ID by now.
fn subscription_of(transaction: &AppleTransaction, conn: &mut PgPooledConnection) -> Result<Option<models::MarketSubscription>, Status> {
    let recorded = models::get_market_purchase_by_apple_transaction_id(&transaction.transaction_id, conn)?.and_then(|p| p.subscription_id);
    match recorded {
        Some(id) => models::get_market_subscription(id, conn).map(Some),
        None => subscription_for(&transaction.original_transaction_id, transaction.app_account_token.as_deref(), conn),
    }
}

/// Buying the same product again after a lapse is a new attempt with a new token: once paid it belongs to the subscription it
/// brought back (and no longer holds a slot as an open one).
fn link_open_attempt(
    transaction: &AppleTransaction,
    subscription: &models::MarketSubscription,
    conn: &mut PgPooledConnection,
) -> Result<(), TxError> {
    if let Some(token) = transaction.app_account_token.as_deref() {
        diesel::update(
            apple_purchase_intents::table
                .filter(apple_purchase_intents::token.eq(token.to_ascii_lowercase()))
                .filter(apple_purchase_intents::subscription_id.is_null()),
        )
        .set(apple_purchase_intents::subscription_id.eq(subscription.id))
        .execute(conn)?;
    }
    Ok(())
}

/// Before `transaction` starts a subscription of its own: if another one still holds its original transaction ID (see
/// `subscription_for`), Apple no longer bills that one. It is ended, and gives up the ID -- keeping it with its own row id
/// appended, since the column is unique and is also what marks a subscription as Apple's. What it entitled its buyer to is taken
/// back here, *before* the new one grants its own: left to the termination job, that would undo the new grant when both are the
/// same buyer's. (All of it is undone with the rest of the transaction if `record_first_purchase` then refuses, for someone else's
/// receipt say.)
fn retire_holder(
    transaction: &AppleTransaction,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<(), TxError> {
    let original = &transaction.original_transaction_id;
    let Some(holder) = models::get_market_subscription_by_apple_original_transaction_id(original, conn)? else {
        return Ok(());
    };
    // Only a payment that is still running and newer than the holder's takes over; a late report of an old one must not end what is
    // paid for now, even if the period it paid for would nominally still run.
    let superseded = match (transaction.purchased_at, models::latest_apple_purchase_time(holder.id, conn)?) {
        (Some(purchased), Some(latest)) => purchased <= latest,
        _ => false,
    };
    if superseded || transaction.expires_at.is_some_and(|end| end <= now) {
        return Err(Status::new(Code::FailedPrecondition, "apple_transaction_expired").into());
    }
    end_now(&holder, now, conn)?;
    diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(holder.id)))
        .set(market_subscriptions::apple_original_transaction_id.eq(format!("{original}{REPLACED_SEPARATOR}{}", holder.id)))
        .execute(conn)?;
    if holder.service_terminated_at.is_none() {
        let purchase_type = holder.product_type.clone().to_proto_purchase_type().unwrap_or(PurchaseType::MediaStorage);
        // Moving between two subdomain products keeps the label: released, it would be claimed anew from the current username.
        if !(purchase_type == PurchaseType::Subdomain && buys_subdomain(transaction, holder.buyer_id, conn)?) {
            crate::logic::terminate_entitlement(purchase_type, holder.buyer_id, &holder.details, conn)?;
        }
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(holder.id)))
            .set(market_subscriptions::service_terminated_at.eq(now))
            .execute(conn)?;
    }
    Ok(())
}

/// Whether `transaction`'s purchase attempt is `buyer_id`'s, for a subdomain product.
fn buys_subdomain(transaction: &AppleTransaction, buyer_id: i64, conn: &mut PgPooledConnection) -> Result<bool, Status> {
    let Some(token) = transaction.app_account_token.as_deref() else {
        return Ok(false);
    };
    let Some(attempt) = models::get_apple_intent(token, conn)?.filter(|attempt| attempt.buyer_id == buyer_id) else {
        return Ok(false);
    };
    let product = models::get_market_product(attempt.product_id, conn)?;
    Ok(product.product_type.to_proto_purchase_type() == Some(PurchaseType::Subdomain))
}

fn check_buyer(expected: Option<i64>, actual: i64) -> Result<(), Status> {
    match expected {
        Some(expected) if expected != actual => {
            Err(Status::new(Code::PermissionDenied, "apple_transaction_not_yours"))
        }
        _ => Ok(()),
    }
}

/// The product a transaction is for, checked against the App Store product it must be: `expected_apple_product_id`, which is what
/// was promised when the attempt began (the intent), not whatever the catalog maps today -- an admin may edit or clear the
/// mapping while a purchase is open or a subscription is running, and Apple can still collect payment for the old product.
fn product_for(
    transaction: &AppleTransaction,
    product_id: i64,
    expected_apple_product_id: Option<&str>,
    conn: &mut PgPooledConnection,
) -> Result<models::MarketProduct, Status> {
    let product = models::get_market_product(product_id, conn)?;
    let expected = expected_apple_product_id
        .filter(|id| !id.is_empty())
        .or(product.apple_product_id.as_deref());
    if expected != Some(transaction.product_id.as_str()) {
        return Err(Status::new(Code::FailedPrecondition, "apple_product_mismatch"));
    }
    Ok(product)
}

/// The App Store product a renewal of `subscription` must be for: the one its purchase attempt (found by the transaction's token)
/// recorded, else -- an attempt from before that was recorded, or a transaction without a token -- what the catalog maps now.
fn renewal_apple_product_id(
    transaction: &AppleTransaction,
    subscription: &models::MarketSubscription,
    conn: &mut PgPooledConnection,
) -> Result<Option<String>, Status> {
    let Some(token) = transaction.app_account_token.as_deref() else {
        return Ok(None);
    };
    Ok(models::get_apple_intent(token, conn)?
        .filter(|intent| intent.buyer_id == subscription.buyer_id && intent.product_id == subscription.product_id)
        .map(|intent| intent.apple_product_id))
}

fn record_first_purchase(
    transaction: &AppleTransaction,
    expected_buyer: Option<i64>,
    now: SystemTime,
    historical: bool,
    conn: &mut PgPooledConnection,
) -> Result<i64, Status> {
    let token = transaction
        .app_account_token
        .as_deref()
        .ok_or_else(|| Status::new(Code::NotFound, "apple_purchase_unknown"))?;
    let intent = models::get_apple_intent(token, conn)?
        .ok_or_else(|| Status::new(Code::NotFound, "apple_purchase_unknown"))?;
    check_buyer(expected_buyer, intent.buyer_id)?;
    let product = product_for(transaction, intent.product_id, Some(&intent.apple_product_id), conn)?;
    let purchase_type = product.product_type.clone().to_proto_purchase_type().unwrap_or(PurchaseType::MediaStorage);
    let period = product.period.clone().to_proto_purchase_period().unwrap_or(PurchasePeriod::Indefinite);

    let renews_at = if period == PurchasePeriod::Indefinite {
        None
    } else {
        let expires_at = transaction.expires_at.ok_or_else(|| Status::new(Code::InvalidArgument, "apple_transaction_invalid"))?;
        if expires_at <= now && !historical {
            return Err(Status::new(Code::FailedPrecondition, "apple_transaction_expired"));
        }
        Some(expires_at)
    };
    // A reinstated charge whose period is over: recorded for the books, but there is nothing to grant.
    let already_over = historical && renews_at.is_some_and(|end| end <= now);

    // What the buyer entered / what the product grants, as the Stripe webhook builds them.
    let (purchase_details, subscription_details) = match purchase_type {
        PurchaseType::RellmHosting => {
            let product_details: RellmHostingSubscriptionDetails =
                serde_json::from_value(product.details.clone()).unwrap_or_default();
            let entered: RellmHostingPurchaseDetails = intent
                .hosting_details
                .clone()
                .and_then(|d| serde_json::from_value(d).ok())
                .ok_or_else(|| Status::new(Code::FailedPrecondition, "rellm_hosting_details_required"))?;
            let details = rellm_hosting_details_to_json(&RellmHostingPurchaseDetails {
                db_size_bytes: 0,
                object_storage_size_bytes: 0,
                additional_description: product_details.additional_description,
                ..entered
            });
            (details.clone(), details)
        }
        PurchaseType::Subdomain if already_over => (
            // No label is claimed for a period that is over.
            crate::logic::subdomains::subdomain_purchase_details_json_for_label(""),
            crate::logic::subdomains::new_subscription_details_json(),
        ),
        PurchaseType::Subdomain => {
            // The label was free when the attempt started; two buyers can race, and Apple has already charged. There is no
            // refund to issue from here (Apple refunds on the buyer's request), so the transaction is refused and left for
            // the buyer to request one -- a plain error rather than a half-created purchase.
            let buyer = models::get_user(intent.buyer_id, conn)?;
            let label = crate::logic::subdomains::validate_label_available(&buyer, conn)?;
            (
                crate::logic::subdomains::subdomain_purchase_details_json_for_label(&label),
                crate::logic::subdomains::new_subscription_details_json(),
            )
        }
        _ => (product.details.clone(), product.details.clone()),
    };

    let (amount, currency) = transaction.paid().unwrap_or((product.amount, product.currency));
    let subscription = models::insert_market_subscription(
        &models::NewMarketSubscription {
            buyer_id: intent.buyer_id,
            product_id: product.id,
            product_type: product.product_type.clone(),
            period: product.period.clone(),
            amount,
            currency,
            details: subscription_details,
            renews_at,
            stripe_customer_id: None,
            stripe_payment_method_id: None,
        },
        conn,
    )?;
    diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
        .set(market_subscriptions::apple_original_transaction_id.eq(&transaction.original_transaction_id))
        .execute(conn)
        .map_err(|e| {
            log::error!("Failed to mark subscription as apple-billed: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })?;
    insert_billing_event(transaction, intent.buyer_id, &product, &subscription, purchase_details.clone(), amount, currency, conn)?;
    // (An attempt paid for by a second Apple Account stays linked to the first's subscription, see `subscription_for`.)
    link_open_attempt(transaction, &subscription, conn).map_err(|e| e.0)?;
    if already_over {
        // Ended already, as of the moment its paid period did: no slot was taken and nothing is entitled.
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
            .set((
                market_subscriptions::canceled_at.eq(renews_at),
                market_subscriptions::service_terminated_at.eq(now),
            ))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to end a historical apple subscription: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "db_error")
            })?;
        return Ok(subscription.id);
    }
    models::increment_market_product_sold_count(product.id, conn);
    // The buyer turned auto-renew off before this was redeemed: it starts out canceled (still paid up to the end of its period).
    if turned_off_since(transaction, true, now, conn).map_err(|e| e.0)? {
        models::cancel_market_subscription_and_release_slot(subscription.id, product.id, conn)?;
    }
    fulfill_purchase(purchase_type, intent.buyer_id, &purchase_details, conn)?;
    Ok(subscription.id)
}

/// One `market_purchases` + `market_payments` pair for `transaction` on `subscription`.
#[allow(clippy::too_many_arguments)]
fn insert_billing_event(
    transaction: &AppleTransaction,
    buyer_id: i64,
    product: &models::MarketProduct,
    subscription: &models::MarketSubscription,
    details: Value,
    amount: i32,
    currency: i32,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let purchase = models::insert_market_purchase(
        &models::NewMarketPurchase {
            buyer_id,
            product_id: product.id,
            subscription_id: Some(subscription.id),
            product_type: product.product_type.clone(),
            details,
            stripe_checkout_session_id: None,
            stripe_payment_intent_id: None,
        },
        conn,
    )?;
    let payment = models::insert_market_payment(
        &models::NewMarketPayment {
            purchase_id: purchase.id,
            amount,
            currency,
            stripe_payment_intent_id: None,
            stripe_refund_id: None,
            method: Some(app_store_method_json()),
        },
        conn,
    )?;
    set_apple_ids(purchase.id, payment.id, transaction, conn)
}

/// A later transaction of an existing subscription: the next period, or buying again after it lapsed or was canceled.
fn record_renewal(
    transaction: &AppleTransaction,
    subscription: &models::MarketSubscription,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<i64, Status> {
    let expected = renewal_apple_product_id(transaction, subscription, conn)?;
    let product = product_for(transaction, subscription.product_id, expected.as_deref(), conn)?;
    let purchase_type = subscription.product_type.clone().to_proto_purchase_type().unwrap_or(PurchaseType::MediaStorage);
    let details = if purchase_type == PurchaseType::Subdomain {
        crate::logic::subdomains::subdomain_purchase_details_json_for_buyer(subscription.buyer_id, conn)?
    } else {
        subscription.details.clone()
    };
    let (amount, currency) = transaction.paid().unwrap_or((subscription.amount, subscription.currency));
    insert_billing_event(transaction, subscription.buyer_id, &product, subscription, details.clone(), amount, currency, conn)?;
    // Another subscription has taken this one's place: the late charge belongs in its history, but nothing brings it back.
    if is_replaced(subscription) {
        return Ok(subscription.id);
    }

    // The paid-for period only ever moves forward: an old transaction arriving late is recorded but changes nothing else.
    let current_end = subscription.renews_at;
    let new_end = match (transaction.expires_at, current_end) {
        (Some(expires), Some(current)) => Some(expires.max(current)),
        (Some(expires), None) => Some(expires),
        (None, current) => current,
    };
    let still_paid_for = new_end.is_some_and(|end| end > now);
    if new_end != current_end {
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
            .set(market_subscriptions::renews_at.eq(new_end))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to extend subscription: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "db_error")
            })?;
    }
    // Paying for another period (a renewal, or buying again after canceling/lapsing) brings the subscription back.
    // Only a transaction that extends the paid-for period does so; an older receipt turning up late changes nothing.
    let extended = new_end != current_end;
    // (If auto-renew was turned off after that payment, it is paid up but stays canceled, holding no slot. Asked of an active one too:
    // that is what remembers the payment, so an "off" from before it that is still on its way doesn't cancel what it paid for.)
    let stays_canceled = extended && turned_off_since(transaction, false, now, conn).map_err(|e| e.0)?;
    if still_paid_for && extended && subscription.canceled_at.is_some() {
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
            .set((
                market_subscriptions::canceled_at.eq(subscription.canceled_at.filter(|_| stays_canceled)),
                market_subscriptions::service_terminated_at.eq(None::<SystemTime>),
            ))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to revive subscription: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "db_error")
            })?;
        // Canceling freed the product's slot; coming back takes one again.
        if !stays_canceled {
            models::increment_market_product_sold_count(subscription.product_id, conn);
        }
    }
    // The entitlement is (re)granted only when this transaction extended the paid-for period: an older receipt arriving late must
    // not reset what the current period's grant has already used.
    if still_paid_for && extended {
        fulfill_purchase(purchase_type, subscription.buyer_id, &details, conn)?;
    }
    Ok(subscription.id)
}

/// Whether a notice about the period ending at `notice_period_end` is about the subscription's *current* paid-for period (or a
/// later one), as opposed to an older period a renewal has since replaced. A refund or expiry of an old period is recorded but must
/// not end what a newer payment still covers. Unknown ends count as current.
fn concerns_current_period(notice_period_end: Option<SystemTime>, subscription: &models::MarketSubscription) -> bool {
    match (notice_period_end, subscription.renews_at) {
        (Some(notice), Some(current)) => notice >= current,
        _ => true,
    }
}

/// Apple refunded or revoked `transaction`: records the refund and, when it is the current period that was refunded, ends the
/// subscription now (the termination job then takes the entitlement back). Idempotent. Returns the subscription's id.
///
/// `expected_buyer` is the account redeeming the receipt (`None` for Apple's own notification): someone else's revoked receipt
/// changes nothing. A revocation that arrives before the purchase was ever redeemed is remembered on its attempt, so that
/// transaction's receipt can't fulfill it afterwards (`REFUND_REVERSED` forgets it again) -- from the notification only (a
/// redeeming app has nothing to remember it with).
fn apply_refund(
    transaction: &AppleTransaction,
    expected_buyer: Option<i64>,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<i64, Status> {
    let Some(subscription) = subscription_of(transaction, conn)? else {
        let intent = transaction
            .app_account_token
            .as_deref()
            .map(|token| models::get_apple_intent(token, conn))
            .transpose()?
            .flatten()
            .ok_or_else(|| Status::new(Code::NotFound, "apple_purchase_unknown"))?;
        check_buyer(expected_buyer, intent.buyer_id)?;
        if expected_buyer.is_some() {
            return Err(Status::new(Code::FailedPrecondition, "apple_transaction_revoked"));
        }
        mark_revoked(transaction, conn)?;
        return Ok(0);
    };
    check_buyer(expected_buyer, subscription.buyer_id)?;
    mark_revoked(transaction, conn)?;
    let ends_current_period = concerns_current_period(transaction.expires_at, &subscription);
    let Some(purchase) = models::get_market_purchase_by_apple_transaction_id(&transaction.transaction_id, conn)? else {
        // Refund of a transaction the server never recorded (e.g. an older period): nothing to give back; the subscription is
        // ended below only if the refunded period is the one it is running on.
        if ends_current_period {
            end_now(&subscription, now, conn)?;
        }
        return Ok(subscription.id);
    };
    let already_refunded = market_payments::table
        .filter(market_payments::purchase_id.eq(purchase.id))
        .filter(market_payments::amount.lt(0))
        .count()
        .get_result::<i64>(conn)
        .map_err(|e| {
            log::error!("Failed to look up refunds: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })?
        > 0;
    if !already_refunded {
        let payment = market_payments::table
            .filter(market_payments::purchase_id.eq(purchase.id))
            .filter(market_payments::amount.ge(0))
            .first::<models::MarketPayment>(conn)
            .map_err(|e| {
                log::error!("Failed to load payment to refund: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "db_error")
            })?;
        let refund = models::insert_market_payment(
            &models::NewMarketPayment {
                purchase_id: purchase.id,
                amount: -payment.amount,
                currency: payment.currency,
                stripe_payment_intent_id: None,
                stripe_refund_id: None,
                method: Some(app_store_method_json()),
            },
            conn,
        )?;
        diesel::update(market_payments::table.filter(market_payments::id.eq(refund.id)))
            .set(market_payments::apple_transaction_id.eq(&transaction.transaction_id))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to record refund: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "db_error")
            })?;
    }
    if ends_current_period {
        end_now(&subscription, now, conn)?;
    }
    Ok(subscription.id)
}

/// Remembers that Apple revoked `transaction`, whether or not it was ever recorded here (`is_revoked`).
fn mark_revoked(transaction: &AppleTransaction, conn: &mut PgPooledConnection) -> Result<(), Status> {
    diesel::insert_into(apple_revoked_transactions::table)
        .values((
            apple_revoked_transactions::transaction_id.eq(&transaction.transaction_id),
            apple_revoked_transactions::original_transaction_id.eq(&transaction.original_transaction_id),
        ))
        .on_conflict_do_nothing()
        .execute(conn)
        .map(|_| ())
        .map_err(|e| {
            log::error!("Failed to record revocation: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })
}

fn is_revoked(transaction_id: &str, conn: &mut PgPooledConnection) -> Result<bool, Status> {
    diesel::select(diesel::dsl::exists(
        apple_revoked_transactions::table.filter(apple_revoked_transactions::transaction_id.eq(transaction_id)),
    ))
    .get_result(conn)
    .map_err(|e| {
        log::error!("Failed to look up revocation: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "db_error")
    })
}

/// Cancels `subscription` (releasing its slot, once) and makes its paid-for period over as of `now`, so the next termination run
/// revokes the entitlement.
fn end_now(subscription: &models::MarketSubscription, now: SystemTime, conn: &mut PgPooledConnection) -> Result<(), Status> {
    models::cancel_market_subscription_and_release_slot(subscription.id, subscription.product_id, conn)?;
    if subscription.renews_at.is_none_or(|end| end > now) {
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
            .set(market_subscriptions::renews_at.eq(now))
            .execute(conn)
            .map_err(|e| {
                log::error!("Failed to end subscription: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "db_error")
            })?;
    }
    Ok(())
}

/// What a notification says about a subscription's renewal setting or end, beyond a new transaction.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SubscriptionChange {
    /// The buyer turned auto-renew off (the paid-for period still runs).
    AutoRenewOff,
    /// The buyer turned auto-renew back on.
    AutoRenewOn,
    /// The subscription ran out (not renewed, or billing never recovered).
    Expired,
}

/// Remembers whether auto-renew is off for Apple's subscription `original_transaction_id`, as of `at`. `false`: something newer is
/// known already, and nothing changed.
fn keep_renewal_setting(original_transaction_id: &str, off: bool, at: SystemTime, conn: &mut PgPooledConnection) -> Result<bool, TxError> {
    let values = (apple_renewal_settings::auto_renew_off.eq(off), apple_renewal_settings::signed_at.eq(at));
    let upsert = diesel::insert_into(apple_renewal_settings::table)
        .values((apple_renewal_settings::original_transaction_id.eq(base_original_id(original_transaction_id)), values))
        .on_conflict(apple_renewal_settings::original_transaction_id)
        .do_update()
        .set(values);
    // (`QueryDsl::filter` is for selects only: an upsert's condition has to be asked for by its own trait.)
    let kept = diesel::query_dsl::methods::FilterDsl::filter(upsert, apple_renewal_settings::signed_at.le(at)).execute(conn)?;
    Ok(kept > 0)
}

/// Whether auto-renew is off for Apple's subscription, and since when that is known.
fn renewal_setting(original_transaction_id: &str, conn: &mut PgPooledConnection) -> Result<Option<(bool, SystemTime)>, TxError> {
    Ok(apple_renewal_settings::table
        .find(base_original_id(original_transaction_id))
        .select((apple_renewal_settings::auto_renew_off, apple_renewal_settings::signed_at))
        .first(conn)
        .optional()?)
}

/// Whether the buyer turned auto-renew off *after* making the purchase `transaction` is. Buying turns it on, so an older "off" says
/// nothing about this purchase, and is forgotten here: a notice of it that is still on its way then changes nothing either.
/// `unknown`: the answer if Apple didn't say when the purchase was made.
fn turned_off_since(transaction: &AppleTransaction, unknown: bool, now: SystemTime, conn: &mut PgPooledConnection) -> Result<bool, TxError> {
    let original = &transaction.original_transaction_id;
    let setting = renewal_setting(original, conn)?;
    let (off, stamp) = match (transaction.purchased_at, setting) {
        (Some(purchased), setting) => {
            // (A renewal can be dated at the start of its period, a little ahead of the charge.)
            let purchased = purchased.min(now);
            (setting.is_some_and(|(off, at)| off && at >= purchased), Some(purchased))
        }
        (None, Some((off, at))) => (off && unknown, Some(at)),
        (None, None) => (false, None),
    };
    if let (false, Some(stamp)) = (off, stamp) {
        keep_renewal_setting(original, false, stamp, conn)?;
    }
    Ok(off)
}

/// Applies `change` to the subscription `original_transaction_id` names, if the server has it (a notification for a purchase
/// made against another server, or not yet redeemed, is simply not ours to act on).
pub fn apply_change(
    original_transaction_id: &str,
    app_account_token: Option<&str>,
    change: SubscriptionChange,
    expires_at: Option<SystemTime>,
    signed_at: Option<SystemTime>,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    locked(original_transaction_id, conn, |conn| {
        let subscription = subscription_for(original_transaction_id, app_account_token, conn)?;
        // Renewal-setting notices can arrive out of order: the one Apple signed last wins, before and after the first redemption
        // alike. (Nothing is kept about a purchase that isn't this server's: other servers can share the app.)
        let setting = match change {
            SubscriptionChange::AutoRenewOff => Some(true),
            SubscriptionChange::AutoRenewOn => Some(false),
            SubscriptionChange::Expired => None,
        };
        if let Some(off) = setting {
            let ours = subscription.is_some()
                || app_account_token.map(|token| models::get_apple_intent(token, conn)).transpose()?.flatten().is_some();
            if !ours || !keep_renewal_setting(original_transaction_id, off, signed_at.unwrap_or(now), conn)? {
                return Ok(());
            }
        }
        let Some(subscription) = subscription else {
            // Not redeemed yet: the setting is kept (above) and applied when the purchase is created. (Expiry of something never
            // created needs nothing.)
            return Ok(());
        };
        match change {
            SubscriptionChange::AutoRenewOff => {
                models::cancel_market_subscription_and_release_slot(subscription.id, subscription.product_id, conn)?;
            }
            SubscriptionChange::AutoRenewOn => {
                if subscription.canceled_at.is_some() && subscription.service_terminated_at.is_none() && !is_replaced(&subscription) {
                    models::resume_market_subscription_and_claim_slot(subscription.id, subscription.product_id, conn)?;
                }
            }
            SubscriptionChange::Expired => {
                // A late notice about an older period doesn't end what a newer renewal already paid for.
                if concerns_current_period(expires_at, &subscription) {
                    // Apple's own expiry moment, when it gave one (the period can end before the server last heard).
                    let ended_at = expires_at.map_or(now, |end| end.min(now));
                    end_now(&subscription, ended_at, conn)?;
                }
            }
        }
        Ok(())
    })
}

/// Ends an Apple-billed subscription the renewal job found overdue -- under the same lock redemptions take, re-reading it first, so
/// a renewal that was redeemed after the job listed it isn't canceled. Returns whether it was ended.
pub fn end_lapsed_apple_subscription(
    original_transaction_id: &str,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<bool, Status> {
    locked(original_transaction_id, conn, |conn| {
        let Some(subscription) = models::get_market_subscription_by_apple_original_transaction_id(original_transaction_id, conn)? else {
            return Ok(false);
        };
        if subscription.canceled_at.is_some() || !apple_subscription_lapsed(&subscription, now) {
            return Ok(false);
        }
        models::cancel_market_subscription_and_release_slot(subscription.id, subscription.product_id, conn)?;
        Ok(true)
    })
}

/// Claws back the entitlement of an Apple-billed subscription the termination job found due -- under the same lock redemptions
/// and notifications take, re-reading the row first, so a refund reversal (or renewal) that committed after the job listed it
/// isn't undone. Returns whether the entitlement was ended.
pub fn terminate_apple_subscription(
    subscription: &models::MarketSubscription,
    original_transaction_id: &str,
    purchase_type: PurchaseType,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<bool, Status> {
    locked(original_transaction_id, conn, |conn| {
        let fresh = models::get_market_subscription(subscription.id, conn)?;
        let due = fresh.canceled_at.is_some_and(|at| at <= now)
            && fresh.service_terminated_at.is_none()
            && fresh.renews_at.is_none_or(|end| end <= now);
        if !due {
            return Ok(false);
        }
        crate::logic::terminate_entitlement(purchase_type, fresh.buyer_id, &fresh.details, conn)?;
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(fresh.id)))
            .set(market_subscriptions::service_terminated_at.eq(now))
            .execute(conn)?;
        Ok(true)
    })
}

/// What a due Apple-billed subscription should do in the renewal job: nothing yet (Apple renews it itself, and tells the server),
/// or end it because the renewal never reached the server.
pub fn apple_subscription_lapsed(subscription: &models::MarketSubscription, now: SystemTime) -> bool {
    subscription.renews_at.is_some_and(|due| now.duration_since(due).is_ok_and(|late| late >= APPLE_RENEWAL_GRACE))
}

/// Handles one App Store Server Notification V2 (`signedPayload`): verifies it (and the transaction inside it) like any other Apple
/// payload, then follows it -- a new or renewed transaction is recorded, a renewal-setting change, expiry or refund applied. A
/// notification about a purchase this server has no record of (made against another server sharing the app, or not redeemed yet)
/// is quietly acknowledged: the app redeems it the next time it runs, and renewals of it follow from there.
///
/// An `Err` whose code is `Internal` is the server's own failure (Apple should redeliver); any other is about the notification
/// itself and redelivering it would change nothing.
pub fn handle_notification(
    verifier: &AppleVerifier,
    signed_payload: &str,
    config: &AppleConfig,
    now: SystemTime,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let payload = verifier
        .verify(signed_payload, now)
        .map_err(|e| Status::new(Code::InvalidArgument, e.code()))?;
    let notification_type = payload.get("notificationType").and_then(Value::as_str).unwrap_or_default();
    let subtype = payload.get("subtype").and_then(Value::as_str).unwrap_or_default();
    let Some(signed_transaction) = payload.pointer("/data/signedTransactionInfo").and_then(Value::as_str) else {
        // `TEST` (Apple's "send test notification") and anything else without a transaction: nothing to follow.
        return Ok(());
    };
    let transaction = verify_transaction(verifier, signed_transaction, config, now)?;
    log::info!("App Store notification {} {} for transaction {}", notification_type, subtype, transaction.transaction_id);

    let token = transaction.app_account_token.as_deref();
    let signed_at = payload
        .get("signedDate")
        .and_then(Value::as_i64)
        .and_then(|ms| u64::try_from(ms).ok())
        .map(|ms| SystemTime::UNIX_EPOCH + Duration::from_millis(ms));
    let outcome = match (notification_type, subtype) {
        ("SUBSCRIBED" | "DID_RENEW" | "ONE_TIME_CHARGE" | "OFFER_REDEEMED", _) => {
            process_transaction(&transaction, None, now, conn).map(|_| ())
        }
        // Moving up to another product of the same subscription group is charged at once; moving down (`DOWNGRADE`) changes
        // nothing until the next renewal.
        ("DID_CHANGE_RENEWAL_PREF", "UPGRADE") => process_transaction(&transaction, None, now, conn).map(|_| ()),
        ("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED") => {
            apply_change(&transaction.original_transaction_id, token, SubscriptionChange::AutoRenewOff, None, signed_at, now, conn)
        }
        ("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED") => {
            apply_change(&transaction.original_transaction_id, token, SubscriptionChange::AutoRenewOn, None, signed_at, now, conn)
        }
        ("EXPIRED" | "GRACE_PERIOD_EXPIRED", _) => apply_change(
            &transaction.original_transaction_id,
            token,
            SubscriptionChange::Expired,
            transaction.expires_at,
            signed_at,
            now,
            conn,
        ),
        ("REFUND_REVERSED", _) => reverse_refund(&transaction, now, conn).and_then(|()| {
            // A refund that arrived before the charge was ever recorded left nothing to restore: the reinstated charge is
            // recorded now, as a notice of the charge itself would have (a no-op when it is already known).
            match models::get_market_purchase_by_apple_transaction_id(&transaction.transaction_id, conn)? {
                Some(_) => Ok(()),
                None => process_transaction_as(&transaction, None, now, true, conn).map(|_| ()),
            }
        }),
        ("REFUND" | "REVOKE", _) => {
            let revoked = AppleTransaction { revoked_at: transaction.revoked_at.or(Some(now)), ..transaction.clone() };
            process_transaction(&revoked, None, now, conn).map(|_| ())
        }
        _ => Ok(()),
    };
    match outcome {
        // Not this server's purchase (or not redeemed yet): acknowledged, see above.
        Err(e) if e.code() == Code::NotFound && e.message() == "apple_purchase_unknown" => Ok(()),
        other => other,
    }
}

/// Apple reversed a refund of `transaction`: the revocation is forgotten, and if the server had recorded the refund and ended the
/// subscription for it, the refund entry is removed and, when the transaction still covers the current period, the subscription
/// is paid up and entitled again. Idempotent, under the same lock as everything else on this subscription.
fn reverse_refund(transaction: &AppleTransaction, now: SystemTime, conn: &mut PgPooledConnection) -> Result<(), Status> {
    locked(&transaction.original_transaction_id, conn, |conn| {
        diesel::delete(apple_revoked_transactions::table.filter(apple_revoked_transactions::transaction_id.eq(&transaction.transaction_id)))
            .execute(conn)?;
        let Some(subscription) = subscription_of(transaction, conn)? else {
            return Ok(());
        };
        let Some(purchase) = models::get_market_purchase_by_apple_transaction_id(&transaction.transaction_id, conn)? else {
            return Ok(());
        };
        let removed = diesel::delete(
            market_payments::table
                .filter(market_payments::purchase_id.eq(purchase.id))
                .filter(market_payments::amount.lt(0))
                .filter(market_payments::apple_transaction_id.eq(&transaction.transaction_id)),
        )
        .execute(conn)?;
        // Nothing was refunded here, or the subscription has since moved on to a later paid period: leave it be.
        // A one-time purchase has no period end: reversing its refund restores it outright. A subscription period is restored only
        // while it is still running and no later period has been paid for.
        let covers = match transaction.expires_at {
            Some(expires) => expires > now && !subscription.renews_at.is_some_and(|end| end >= expires),
            None => true,
        };
        if removed == 0 || !covers || is_replaced(&subscription) {
            return Ok(());
        }
        // A buyer who turned auto-renew off before the refund keeps that: the period is restored, the cancellation (and the
        // slot it released) is not undone.
        let renewal_off = renewal_setting(&transaction.original_transaction_id, conn)?.is_some_and(|(off, _)| off);
        let canceled_at = if renewal_off { subscription.canceled_at.or(Some(now)) } else { None };
        diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(subscription.id)))
            .set((
                market_subscriptions::renews_at.eq(transaction.expires_at),
                market_subscriptions::canceled_at.eq(canceled_at),
                market_subscriptions::service_terminated_at.eq(None::<SystemTime>),
            ))
            .execute(conn)?;
        if !renewal_off && subscription.canceled_at.is_some() {
            models::increment_market_product_sold_count(subscription.product_id, conn);
        }
        let purchase_type = subscription.product_type.clone().to_proto_purchase_type().unwrap_or(PurchaseType::MediaStorage);
        fulfill_purchase(purchase_type, subscription.buyer_id, &purchase.details, conn)?;
        Ok(())
    })
}
