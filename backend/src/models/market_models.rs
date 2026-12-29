//! DB models backing `protos/market.proto`'s Rellm Marketplace -- see
//! `migrations/2026-09-16-000000_create_market_tables/up.sql`'s own header comment for the overall
//! shape (mirrors `ai_providers`/`ai_provider_grants`' two-table(+JSONB) pattern). Named
//! `Market*` (not bare `Product`/`Subscription`/`Purchase`/`Payment`) to avoid colliding with the
//! identically-named proto types these get marshaled into (see `marshaling::market_marshaling`).

use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::ToStringPurchaseType;
use crate::protos::PurchaseType;
use crate::schema::{apple_purchase_intents, market_payments, market_products, market_purchases, market_subscriptions, users};

#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
#[diesel(table_name = market_products)]
pub struct MarketProduct {
    pub id: i64,
    /// `PurchaseType.as_str_name()` (e.g. `"PURCHASE_TYPE_MEDIA_STORAGE"`) -- see
    /// `marshaling::market_enum_marshaling`.
    pub product_type: String,
    /// `PurchasePeriod.as_str_name()`.
    pub period: String,
    pub amount: i32,
    pub currency: i32,
    /// `{"<snake_case_variant>": {...fields...}}`, mirroring `ai_providers.configuration` -- see
    /// `marshaling::market_marshaling::product_details_to_proto`/`product_details_to_json`.
    pub details: serde_json::Value,
    pub created_at: SystemTime,
    pub delisted_at: Option<SystemTime>,
    /// Admin-set cap on how many subscriptions/purchases of this product can ever be sold -- `0`
    /// means no cap (every product created before this field existed keeps behaving exactly as
    /// before). See `sold_count`'s own doc.
    pub available_count: i32,
    /// Server-managed -- incremented when a purchase/subscription is created (the Stripe webhook,
    /// on `checkout.session.completed`) and decremented when a subscription is canceled
    /// (`CancelMarketSubscription`), which is what frees a slot for someone else to buy. Never
    /// settable directly by a client (see `rpcs::market::update_market_product`, which silently
    /// ignores any `sold_count` a request sends, same treatment as `type`/`period`).
    pub sold_count: i32,
    /// The in-app purchase identifier in App Store Connect (`MarketProduct.apple_product_id`); `None` = not sold there.
    pub apple_product_id: Option<String>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = market_products)]
pub struct NewMarketProduct {
    pub product_type: String,
    pub period: String,
    pub amount: i32,
    pub currency: i32,
    pub details: serde_json::Value,
    /// `sold_count` isn't included here -- every new product starts at the column's own `DEFAULT 0`.
    pub available_count: i32,
}

#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
#[diesel(table_name = market_subscriptions)]
pub struct MarketSubscription {
    pub id: i64,
    pub buyer_id: i64,
    pub product_id: i64,
    pub product_type: String,
    pub period: String,
    pub amount: i32,
    pub currency: i32,
    pub details: serde_json::Value,
    pub created_at: SystemTime,
    pub renews_at: Option<SystemTime>,
    pub canceled_at: Option<SystemTime>,
    /// Stripe bookkeeping only -- never marshaled into a proto type.
    pub stripe_customer_id: Option<String>,
    pub stripe_payment_method_id: Option<String>,
    pub service_terminated_at: Option<SystemTime>,
    /// Apple's id of the subscription's first transaction (the same on every renewal): set = billed by the App Store.
    pub apple_original_transaction_id: Option<String>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = market_subscriptions)]
pub struct NewMarketSubscription {
    pub buyer_id: i64,
    pub product_id: i64,
    pub product_type: String,
    pub period: String,
    pub amount: i32,
    pub currency: i32,
    pub details: serde_json::Value,
    pub renews_at: Option<SystemTime>,
    pub stripe_customer_id: Option<String>,
    pub stripe_payment_method_id: Option<String>,
}

#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
#[diesel(table_name = market_purchases)]
pub struct MarketPurchase {
    pub id: i64,
    pub buyer_id: i64,
    pub product_id: i64,
    pub subscription_id: Option<i64>,
    pub product_type: String,
    pub details: serde_json::Value,
    pub created_at: SystemTime,
    /// Stripe bookkeeping only -- never marshaled into a proto type.
    pub stripe_checkout_session_id: Option<String>,
    pub stripe_payment_intent_id: Option<String>,
    /// The App Store transaction this billing event is (one per purchase or renewal).
    pub apple_transaction_id: Option<String>,
    /// When Apple made that purchase, whenever it was reported.
    pub apple_purchased_at: Option<SystemTime>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = market_purchases)]
pub struct NewMarketPurchase {
    pub buyer_id: i64,
    pub product_id: i64,
    pub subscription_id: Option<i64>,
    pub product_type: String,
    pub details: serde_json::Value,
    pub stripe_checkout_session_id: Option<String>,
    pub stripe_payment_intent_id: Option<String>,
}

/// Backs both `MarketPayment` and `MarketRefund` (positive `amount` = MarketPayment, negative =
/// MarketRefund) -- see `migrations/2026-09-16-000000_create_market_tables/up.sql`'s own header
/// comment. `method` (added by `migrations/2026-09-16-000300_add_method_to_market_payments`)
/// stores the card summary (brand/last4/expiry) marshaled into `MarketPaymentMethod`/
/// `MarketRefundMethod` -- unlike the `stripe_*` id columns here, its *contents* are meant to
/// reach a client.
#[derive(Debug, Queryable, Identifiable, AsChangeset, Clone)]
#[diesel(table_name = market_payments)]
pub struct MarketPayment {
    pub id: i64,
    pub purchase_id: i64,
    pub amount: i32,
    pub currency: i32,
    pub created_at: SystemTime,
    pub stripe_payment_intent_id: Option<String>,
    pub stripe_refund_id: Option<String>,
    pub method: Option<serde_json::Value>,
    pub apple_transaction_id: Option<String>,
}

#[derive(Debug, Insertable)]
#[diesel(table_name = market_payments)]
pub struct NewMarketPayment {
    pub purchase_id: i64,
    pub amount: i32,
    pub currency: i32,
    pub stripe_payment_intent_id: Option<String>,
    pub stripe_refund_id: Option<String>,
    pub method: Option<serde_json::Value>,
}

pub fn get_market_product(id: i64, conn: &mut PgPooledConnection) -> Result<MarketProduct, Status> {
    market_products::table
        .filter(market_products::id.eq(id))
        .first::<MarketProduct>(conn)
        .map_err(|_| Status::new(Code::NotFound, "product_not_found"))
}

/// Called once a purchase/subscription is actually created (`web::stripe_webhook`, on
/// `checkout.session.completed`) -- see `MarketProduct.sold_count`'s own doc. A plain SQL-side
/// `+1` (not a Rust-side read-then-write) so two near-simultaneous webhook deliveries can't lose an
/// increment to a race -- matches this feature's established "no heavier concurrency handling than
/// it needs" MVP philosophy elsewhere (see e.g. `logic::market::market_renewal`'s own doc).
pub fn increment_market_product_sold_count(product_id: i64, conn: &mut PgConnection) {
    if let Err(e) = diesel::update(market_products::table.filter(market_products::id.eq(product_id)))
        .set(market_products::sold_count.eq(market_products::sold_count + 1))
        .execute(conn)
    {
        log::error!("Failed to increment sold_count for market product {}: {:?}", product_id, crate::logic::log_redaction::safe_error(&e));
    }
}

/// Called once a subscription is canceled (`rpcs::market::cancel_market_subscription`) -- frees the
/// slot it held (see `MarketProduct.sold_count`'s own doc). Clamped at `0` (`GREATEST`, SQL-side)
/// since `sold_count` is a `NOT NULL` `i32`, not a signed count that's meaningful going negative.
pub fn decrement_market_product_sold_count(product_id: i64, conn: &mut PgConnection) {
    if let Err(e) = diesel::update(market_products::table.filter(market_products::id.eq(product_id)))
        .set(
            market_products::sold_count
                .eq(diesel::dsl::sql::<diesel::sql_types::Integer>("GREATEST(sold_count - 1, 0)")),
        )
        .execute(conn)
    {
        log::error!("Failed to decrement sold_count for market product {}: {:?}", product_id, crate::logic::log_redaction::safe_error(&e));
    }
}

/// Every `MarketProduct` -- `include_delisted` false for the public (non-admin) `GetProducts`
/// listing, true for admins (see `rpcs::market::get_products`).
pub fn get_market_products(
    include_delisted: bool,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketProduct>, Status> {
    let mut query = market_products::table.into_boxed();
    if !include_delisted {
        query = query.filter(market_products::delisted_at.is_null());
    }
    query
        .order(market_products::created_at.asc())
        .load::<MarketProduct>(conn)
        .map_err(|e| {
            log::error!("Failed to load market products: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_products")
        })
}

/// Every `MarketProduct` in `ids`, in no particular order -- batched lookup used by
/// `marshaling::market_marshaling::build_subscriptions_for_buyers`.
pub fn get_market_products_by_ids(
    ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketProduct>, Status> {
    if ids.is_empty() {
        return Ok(vec![]);
    }
    market_products::table
        .filter(market_products::id.eq_any(ids))
        .load::<MarketProduct>(conn)
        .map_err(|e| {
            log::error!("Failed to load market products {:?}: {:?}", ids, crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_products")
        })
}

/// The most recently created `stripe_customer_id` on file for `buyer_id`, if any -- looked up from
/// the buyer's own `market_subscriptions` so a repeat purchase reuses the same Stripe Customer
/// (and its saved PaymentMethod) rather than creating a new one every time. Used by
/// `rpcs::market::make_market_purchase`.
pub fn get_market_customer_id_for_buyer(
    buyer_id: i64,
    conn: &mut PgPooledConnection,
) -> Option<String> {
    market_subscriptions::table
        .filter(market_subscriptions::buyer_id.eq(buyer_id))
        .filter(market_subscriptions::stripe_customer_id.is_not_null())
        .order(market_subscriptions::created_at.desc())
        .select(market_subscriptions::stripe_customer_id)
        .first::<Option<String>>(conn)
        .ok()
        .flatten()
}

pub fn get_market_subscription(
    id: i64,
    conn: &mut PgPooledConnection,
) -> Result<MarketSubscription, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::id.eq(id))
        .first::<MarketSubscription>(conn)
        .map_err(|_| Status::new(Code::NotFound, "subscription_not_found"))
}

/// Every `MarketSubscription` belonging to `buyer_id`, most recent first -- backs
/// `GetSubscriptions`' self-scoped listing (see `rpcs::market::get_subscriptions`).
pub fn get_market_subscriptions_for_buyer(
    buyer_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketSubscription>, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::buyer_id.eq(buyer_id))
        .order(market_subscriptions::created_at.desc())
        .load::<MarketSubscription>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load market subscriptions for buyer {}: {:?}",
                buyer_id,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_subscriptions")
        })
}

/// Batched variant of `get_market_subscriptions_for_buyer` -- used by `user_marshaling` to attach
/// `User.subscriptions` across many users at once (mirrors `get_ai_provider_grants_for_grantees`).
pub fn get_market_subscriptions_for_buyers(
    buyer_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketSubscription>, Status> {
    if buyer_ids.is_empty() {
        return Ok(vec![]);
    }
    market_subscriptions::table
        .filter(market_subscriptions::buyer_id.eq_any(buyer_ids))
        .order(market_subscriptions::created_at.desc())
        .load::<MarketSubscription>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load market subscriptions for buyers {:?}: {:?}",
                buyer_ids,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_subscriptions")
        })
}

/// Every `MarketSubscription` of `product_type`, across every buyer, regardless of
/// canceled/renewal state -- used by `marshaling::market_marshaling::build_fulfillment_subscriptions`
/// (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN`). Unlike `get_due_market_subscriptions`
/// (which only cares about ones still eligible to renew), an admin fulfilling orders needs to see
/// every one ever made, fulfilled or not.
pub fn get_market_subscriptions_by_product_type(
    product_type: &str,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketSubscription>, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::product_type.eq(product_type))
        .load::<MarketSubscription>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load market subscriptions of type {}: {:?}",
                product_type,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_subscriptions")
        })
}

/// Every `MarketSubscription`, of every type and every buyer -- backs
/// `GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN` (see `marshaling::market_marshaling::build_all_subscriptions`).
pub fn get_all_market_subscriptions(conn: &mut PgPooledConnection) -> Result<Vec<MarketSubscription>, Status> {
    market_subscriptions::table.load::<MarketSubscription>(conn).map_err(|e| {
        log::error!("Failed to load all market subscriptions: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_load_subscriptions")
    })
}

/// Every `MarketSubscription` of `product_type` that's due to renew (`canceled_at IS NULL AND
/// renews_at <= NOW()`) -- used by `logic::market::market_renewal::renew_subscriptions_of_type`.
pub fn get_due_market_subscriptions(
    product_type: &str,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketSubscription>, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::product_type.eq(product_type))
        .filter(market_subscriptions::canceled_at.is_null())
        .filter(market_subscriptions::renews_at.le(diesel::dsl::now))
        .order(market_subscriptions::renews_at.asc())
        .load::<MarketSubscription>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load due market subscriptions of type {}: {:?}",
                product_type,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_subscriptions")
        })
}

/// Every `MarketSubscription` of `product_type` that's due to have its entitlement actually
/// revoked (`canceled_at IS NOT NULL AND service_terminated_at IS NULL AND canceled_at <= NOW()
/// AND (renews_at IS NULL OR renews_at <= NOW())`) -- mirrors
/// `idx_market_subscriptions_terminable`'s filter shape (that index doesn't cover `product_type`,
/// so it's applied here as a plain additional filter, same as `get_due_market_subscriptions`
/// does). A `NULL renews_at` is treated as "already past" rather than excluded -- a canceled
/// non-recurring subscription (or any edge case that never got a `renews_at`) should still become
/// terminable rather than being stranded forever. Used by
/// `logic::market::market_renewal::terminate_subscriptions_of_type`.
pub fn get_terminable_market_subscriptions(
    product_type: &str,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketSubscription>, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::product_type.eq(product_type))
        .filter(market_subscriptions::canceled_at.is_not_null())
        .filter(market_subscriptions::service_terminated_at.is_null())
        .filter(market_subscriptions::canceled_at.le(diesel::dsl::now))
        .filter(
            market_subscriptions::renews_at
                .is_null()
                .or(market_subscriptions::renews_at.le(diesel::dsl::now)),
        )
        .order(market_subscriptions::canceled_at.asc())
        .load::<MarketSubscription>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load terminable market subscriptions of type {}: {:?}",
                product_type,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_subscriptions")
        })
}

/// The buyer's `SUBSCRIPTION_ACTIVE_BUT_CANCELED` subscription to `product_id`, if any -- i.e. canceled
/// (`canceled_at IS NOT NULL`), not yet revoked (`service_terminated_at IS NULL`), and with the
/// paid-for period still running (`renews_at > now`; a `NULL renews_at` never matches, since a
/// canceled non-recurring subscription ends immediately -- see
/// `logic::market::market_subscription_state::service_ends_at`). Mirrors
/// `logic::subscription_state`'s `ActiveButCanceled` arm exactly, as a SQL filter. What
/// `MakeMarketPurchase` resumes instead of starting a second subscription; if (unusually) several
/// match, the one that runs longest wins.
pub fn get_resumable_market_subscription(
    buyer_id: i64,
    product_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<Option<MarketSubscription>, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::buyer_id.eq(buyer_id))
        .filter(market_subscriptions::product_id.eq(product_id))
        // The App Store bills its own subscriptions: there is nothing for the server to resume (buying again through
        // StoreKit is what re-subscribes -- `logic::market::apple_purchases`).
        .filter(market_subscriptions::apple_original_transaction_id.is_null())
        .filter(market_subscriptions::canceled_at.is_not_null())
        .filter(market_subscriptions::service_terminated_at.is_null())
        .filter(market_subscriptions::renews_at.gt(SystemTime::now()))
        .order(market_subscriptions::renews_at.desc())
        .first::<MarketSubscription>(conn)
        .optional()
        .map_err(|e| {
            log::error!(
                "Failed to look up resumable market subscription for buyer {} product {}: {:?}",
                buyer_id,
                product_id,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_subscriptions")
        })
}

/// Marks `subscription_id` canceled as of now, *only if* it isn't already -- returns whether this
/// call is the one that did it. The conditional `WHERE canceled_at IS NULL` is what makes the
/// cancel->`sold_count` decrement pair race-free: two concurrent cancels (or a cancel racing the
/// renewal job's own `end_subscription`) can't both see "not yet canceled" and both free the slot.
pub fn cancel_market_subscription_row(
    subscription_id: i64,
    conn: &mut PgConnection,
) -> Result<bool, Status> {
    diesel::update(
        market_subscriptions::table
            .filter(market_subscriptions::id.eq(subscription_id))
            .filter(market_subscriptions::canceled_at.is_null()),
    )
    .set(market_subscriptions::canceled_at.eq(SystemTime::now()))
    .execute(conn)
    .map(|rows| rows > 0)
    .map_err(|e| {
        log::error!("Failed to cancel market subscription {}: {:?}", subscription_id, crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_cancel_subscription")
    })
}

/// Un-cancels `subscription_id` (`canceled_at = NULL`), *only if* it's still resumable -- same
/// condition as `get_resumable_market_subscription` -- returning whether this call did it. The
/// same race-freedom argument as `cancel_market_subscription_row` applies to the matching
/// `sold_count` increment, and the `renews_at`/`service_terminated_at` guards close the window
/// where the paid-for period ends (or the termination job runs) between the caller's lookup and
/// this write: resuming a subscription whose entitlement is already gone would just resurrect a
/// zombie.
pub fn resume_market_subscription_row(
    subscription_id: i64,
    conn: &mut PgConnection,
) -> Result<bool, Status> {
    diesel::update(
        market_subscriptions::table
            .filter(market_subscriptions::id.eq(subscription_id))
            .filter(market_subscriptions::canceled_at.is_not_null())
            .filter(market_subscriptions::service_terminated_at.is_null())
            .filter(market_subscriptions::renews_at.gt(SystemTime::now())),
    )
    .set(market_subscriptions::canceled_at.eq(None::<SystemTime>))
    .execute(conn)
    .map(|rows| rows > 0)
    .map_err(|e| {
        log::error!("Failed to resume market subscription {}: {:?}", subscription_id, crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_resume_subscription")
    })
}

/// Error type for this file's `conn.transaction` closures: diesel's own errors (the row lock) plus the
/// `Status` the helpers inside already return.
enum TxError {
    Db(diesel::result::Error),
    Status(Status),
}

impl From<diesel::result::Error> for TxError {
    fn from(e: diesel::result::Error) -> Self {
        TxError::Db(e)
    }
}

impl TxError {
    fn into_status(self, what: &str) -> Status {
        match self {
            TxError::Status(status) => status,
            TxError::Db(e) => {
                log::error!("Transaction failed ({}): {:?}", what, crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "transaction_failed")
            }
        }
    }
}

/// Cancels `subscription_id` and releases its `sold_count` slot as one unit -- returns whether this call
/// was the one that canceled it. Locks the product row first (`SELECT ... FOR UPDATE`), always
/// *before* the subscription row: `resume_market_subscription_and_claim_slot` takes the same order,
/// so a cancel racing a resume (or another cancel) serializes instead of both reading the same
/// `sold_count`.
pub fn cancel_market_subscription_and_release_slot(
    subscription_id: i64,
    product_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<bool, Status> {
    conn.transaction::<bool, TxError, _>(|conn| {
        market_products::table
            .filter(market_products::id.eq(product_id))
            .for_update()
            .first::<MarketProduct>(conn)?;
        let canceled = cancel_market_subscription_row(subscription_id, conn).map_err(TxError::Status)?;
        if canceled {
            decrement_market_product_sold_count(product_id, conn);
        }
        Ok(canceled)
    })
    .map_err(|e| e.into_status("cancel subscription"))
}

/// What `resume_market_subscription_and_claim_slot` found.
#[derive(Debug, PartialEq, Eq)]
pub enum ResumeOutcome {
    /// This call cleared `canceled_at` and claimed the slot.
    Resumed,
    /// Someone else (a concurrent request) already resumed it -- nothing to charge or claim.
    AlreadyActive,
    /// The paid-for period ran out (or it was terminated) -- a fresh purchase is needed.
    NotResumable,
    /// Resuming would exceed `MarketProduct.available_count`.
    SoldOut,
}

/// Resumes a canceled-but-paid-up subscription and claims its slot as one unit: under the product row's
/// lock (same order as `cancel_market_subscription_and_release_slot`), re-checks capacity against the
/// *locked* `sold_count`, then conditionally clears `canceled_at` (see
/// `resume_market_subscription_row`) and increments `sold_count` only if that update took effect.
pub fn resume_market_subscription_and_claim_slot(
    subscription_id: i64,
    product_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<ResumeOutcome, Status> {
    conn.transaction::<ResumeOutcome, TxError, _>(|conn| {
        let product = market_products::table
            .filter(market_products::id.eq(product_id))
            .for_update()
            .first::<MarketProduct>(conn)?;
        let subscription = market_subscriptions::table
            .filter(market_subscriptions::id.eq(subscription_id))
            .first::<MarketSubscription>(conn)?;
        if subscription.canceled_at.is_none() && subscription.service_terminated_at.is_none() {
            return Ok(ResumeOutcome::AlreadyActive);
        }
        if product.available_count > 0 && product.sold_count >= product.available_count {
            return Ok(ResumeOutcome::SoldOut);
        }
        if resume_market_subscription_row(subscription_id, conn).map_err(TxError::Status)? {
            increment_market_product_sold_count(product_id, conn);
            Ok(ResumeOutcome::Resumed)
        } else {
            Ok(ResumeOutcome::NotResumable)
        }
    })
    .map_err(|e| e.into_status("resume subscription"))
}

/// Every `MarketPurchase` for `subscription_id`, most recent first -- backs
/// `Subscription.billing_history`.
pub fn get_market_purchases_for_subscription(
    subscription_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketPurchase>, Status> {
    market_purchases::table
        .filter(market_purchases::subscription_id.eq(subscription_id))
        .order(market_purchases::created_at.desc())
        .load::<MarketPurchase>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load market purchases for subscription {}: {:?}",
                subscription_id,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_purchases")
        })
}

/// Batched variant of `get_market_purchases_for_subscription`, across every subscription in
/// `subscription_ids` at once.
pub fn get_market_purchases_for_subscriptions(
    subscription_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketPurchase>, Status> {
    if subscription_ids.is_empty() {
        return Ok(vec![]);
    }
    market_purchases::table
        .filter(market_purchases::subscription_id.eq_any(subscription_ids))
        .order(market_purchases::created_at.desc())
        .load::<MarketPurchase>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load market purchases for subscriptions {:?}: {:?}",
                subscription_ids,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_purchases")
        })
}

/// Every `MarketPayment`/`Refund` row for `purchase_ids` at once -- batched the same way
/// `get_market_purchases_for_subscriptions` is.
pub fn get_market_payments_for_purchases(
    purchase_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarketPayment>, Status> {
    if purchase_ids.is_empty() {
        return Ok(vec![]);
    }
    market_payments::table
        .filter(market_payments::purchase_id.eq_any(purchase_ids))
        .order(market_payments::created_at.asc())
        .load::<MarketPayment>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load market payments for purchases {:?}: {:?}",
                purchase_ids,
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "failed_to_load_payments")
        })
}

pub fn insert_market_subscription(
    new_subscription: &NewMarketSubscription,
    conn: &mut PgPooledConnection,
) -> Result<MarketSubscription, Status> {
    insert_into(market_subscriptions::table)
        .values(new_subscription)
        .get_result::<MarketSubscription>(conn)
        .map_err(|e| {
            log::error!("Failed to create market subscription: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_create_subscription")
        })
}

pub fn insert_market_purchase(
    new_purchase: &NewMarketPurchase,
    conn: &mut PgPooledConnection,
) -> Result<MarketPurchase, Status> {
    insert_into(market_purchases::table)
        .values(new_purchase)
        .get_result::<MarketPurchase>(conn)
        .map_err(|e| {
            log::error!("Failed to create market purchase: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_create_purchase")
        })
}

pub fn insert_market_payment(
    new_payment: &NewMarketPayment,
    conn: &mut PgPooledConnection,
) -> Result<MarketPayment, Status> {
    insert_into(market_payments::table)
        .values(new_payment)
        .get_result::<MarketPayment>(conn)
        .map_err(|e| {
            log::error!("Failed to create market payment: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_create_payment")
        })
}


/// A purchase attempt `MakeMarketPurchase` handed out for the App Store (`apple_purchase_intents`): `token` is what the app
/// gives StoreKit as the purchase's `appAccountToken`.
#[derive(Debug, Queryable, Identifiable, Clone)]
#[diesel(table_name = apple_purchase_intents, primary_key(token))]
pub struct AppleIntent {
    pub token: String,
    pub buyer_id: i64,
    pub product_id: i64,
    /// `RellmHostingPurchaseDetails` JSON, for a hosting product.
    pub hosting_details: Option<serde_json::Value>,
    /// The subscription a transaction made of it (`None` while still open).
    pub subscription_id: Option<i64>,
    pub created_at: SystemTime,
    /// The App Store product the attempt was made for (what the catalog said then, whatever it says now).
    pub apple_product_id: String,
    /// The buyer turned auto-renew off before the first transaction was redeemed.
    pub auto_renew_off: bool,
    /// When Apple signed the notice `auto_renew_off` came from: an older notice arriving late never overrides a newer one.
    pub auto_renew_signed_at: Option<SystemTime>,
}

/// Open attempts older than this are forgotten. Long, because a deferred purchase (Ask to Buy) or an app that was offline
/// can be settled well after it began, and a forgotten attempt turns a paid transaction into one nobody can match.
const APPLE_INTENT_OPEN_FOR: std::time::Duration = std::time::Duration::from_secs(60 * 24 * 60 * 60);

/// A fresh attempt holds one of a limited product's slots for this long (see `count_open_apple_intents`): long enough to finish
/// a purchase, short enough that an abandoned one doesn't keep a slot from anyone.
pub const APPLE_INTENT_HOLDS_SLOT_FOR: std::time::Duration = std::time::Duration::from_secs(60 * 60);

/// Starts a purchase attempt: a fresh random UUID token for `buyer_id` buying `product_id`. Also forgets the
/// buyer's own abandoned attempts past `APPLE_INTENT_OPEN_FOR`, so the table stays small without a job.
pub fn insert_apple_intent(
    buyer_id: i64,
    product_id: i64,
    apple_product_id: &str,
    hosting_details: Option<serde_json::Value>,
    conn: &mut PgPooledConnection,
) -> Result<AppleIntent, Status> {
    // Starts by one buyer for one product (two devices tapping at once) run one at a time, so both can't find nothing to reuse
    // and each insert a hold of their own.
    conn.transaction::<AppleIntent, TxError, _>(|conn| {
        diesel::sql_query("SELECT pg_advisory_xact_lock(hashtext($1))")
            .bind::<diesel::sql_types::Text, _>(format!("apple-intent:{buyer_id}:{product_id}"))
            .execute(conn)?;
        insert_apple_intent_locked(buyer_id, product_id, apple_product_id, hosting_details, conn).map_err(TxError::Status)
    })
    .map_err(|e| e.into_status("start apple purchase"))
}

fn insert_apple_intent_locked(
    buyer_id: i64,
    product_id: i64,
    apple_product_id: &str,
    hosting_details: Option<serde_json::Value>,
    conn: &mut PgPooledConnection,
) -> Result<AppleIntent, Status> {
    // One open attempt per buyer and product holds its slot: trying again (after closing the App Store's sheet, say) takes the
    // same attempt up again, so repeated starts can't pile up holds against other buyers.
    let reusable = apple_purchase_intents::table
        .filter(apple_purchase_intents::buyer_id.eq(buyer_id))
        .filter(apple_purchase_intents::product_id.eq(product_id))
        .filter(apple_purchase_intents::apple_product_id.eq(apple_product_id))
        .filter(apple_purchase_intents::subscription_id.is_null())
        .filter(apple_purchase_intents::created_at.gt(SystemTime::now() - APPLE_INTENT_HOLDS_SLOT_FOR))
        .order(apple_purchase_intents::created_at.desc())
        .load::<AppleIntent>(conn)
        .map_err(|e| {
            log::error!("Failed to look up open apple purchase intent: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_start_purchase")
        })?
        // Only an attempt with the *same* hosting details is taken up again: a token already handed to the App Store may be paid
        // at any moment, and that payment must fulfill what it was started for, not a later checkout's different domain/contact.
        .into_iter()
        .find(|open| open.hosting_details == hosting_details);
    if let Some(open) = reusable {
        return diesel::update(apple_purchase_intents::table.filter(apple_purchase_intents::token.eq(&open.token)))
            // Retrying renews the hold: the sheet the buyer is about to see must not outlive the slot it is paying for.
            .set(apple_purchase_intents::created_at.eq(SystemTime::now()))
            .get_result::<AppleIntent>(conn)
            .map_err(|e| {
                log::error!("Failed to update apple purchase intent: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "failed_to_start_purchase")
            });
    }
    let _ = diesel::delete(
        apple_purchase_intents::table
            .filter(apple_purchase_intents::buyer_id.eq(buyer_id))
            .filter(apple_purchase_intents::subscription_id.is_null())
            .filter(apple_purchase_intents::created_at.lt(SystemTime::now() - APPLE_INTENT_OPEN_FOR)),
    )
    .execute(conn);
    insert_into(apple_purchase_intents::table)
        .values((
            apple_purchase_intents::token.eq(uuid::Uuid::new_v4().to_string()),
            apple_purchase_intents::buyer_id.eq(buyer_id),
            apple_purchase_intents::product_id.eq(product_id),
            apple_purchase_intents::apple_product_id.eq(apple_product_id),
            apple_purchase_intents::hosting_details.eq(hosting_details),
        ))
        .get_result::<AppleIntent>(conn)
        .map_err(|e| {
            log::error!("Failed to create apple purchase intent: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_start_purchase")
        })
}

/// How many attempts for `product_id` are still open and recent enough to be holding a slot: not yet redeemed, begun within
/// `APPLE_INTENT_HOLDS_SLOT_FOR`. Counted against a limited product's remaining stock when a new attempt starts, so that
/// several buyers can't all start paying for the last slot. Counted per buyer: a buyer's several attempts hold one slot. `except_buyer_id`'s own earlier attempts don't count: someone who
/// closed the App Store sheet and tries again isn't competing with themself.
pub fn count_open_apple_intents(product_id: i64, except_buyer_id: i64, conn: &mut PgConnection) -> Result<i64, Status> {
    apple_purchase_intents::table
        .filter(apple_purchase_intents::product_id.eq(product_id))
        .filter(apple_purchase_intents::buyer_id.ne(except_buyer_id))
        .filter(apple_purchase_intents::subscription_id.is_null())
        .filter(apple_purchase_intents::created_at.gt(SystemTime::now() - APPLE_INTENT_HOLDS_SLOT_FOR))
        // One hold per buyer, however many attempts (different hosting details each get a token) they have open.
        .select(diesel::dsl::count_distinct(apple_purchase_intents::buyer_id))
        .get_result::<i64>(conn)
        .map_err(|e| {
            log::error!("Failed to count open apple purchase intents: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_start_purchase")
        })
}

/// Usernames of the buyers (other than `except_user_id`) with a recent, still-open Apple attempt at a *subdomain* product -- people
/// who may be paying for their subdomain right now. Their label is softly held for `APPLE_INTENT_HOLDS_SLOT_FOR` (see
/// `logic::subdomains::check_label_for`), so a competing purchase can't take it between the attempt and its settlement, when Apple
/// has already charged and there is nothing to refund from here.
pub fn open_apple_subdomain_buyer_usernames(except_user_id: i64, conn: &mut PgConnection) -> Result<Vec<String>, Status> {
    let product_ids = market_products::table
        .filter(market_products::product_type.eq(PurchaseType::Subdomain.to_string_purchase_type()))
        .select(market_products::id);
    let buyer_ids = apple_purchase_intents::table
        .filter(apple_purchase_intents::product_id.eq_any(product_ids))
        .filter(apple_purchase_intents::buyer_id.ne(except_user_id))
        .filter(apple_purchase_intents::subscription_id.is_null())
        .filter(apple_purchase_intents::created_at.gt(SystemTime::now() - APPLE_INTENT_HOLDS_SLOT_FOR))
        .select(apple_purchase_intents::buyer_id);
    users::table
        .filter(users::id.eq_any(buyer_ids))
        .select(users::username)
        .load::<String>(conn)
        .map_err(|e| {
            log::error!("Failed to list open subdomain purchase attempts: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })
}

/// The attempt `token` (lower-cased: Apple writes UUIDs in either case) names, if the server ever issued it.
pub fn get_apple_intent(token: &str, conn: &mut PgConnection) -> Result<Option<AppleIntent>, Status> {
    apple_purchase_intents::table
        .filter(apple_purchase_intents::token.eq(token.to_ascii_lowercase()))
        .first::<AppleIntent>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to look up apple purchase intent: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })
}

/// The subscription Apple's `original_transaction_id` belongs to, if one was recorded.
pub fn get_market_subscription_by_apple_original_transaction_id(
    original_transaction_id: &str,
    conn: &mut PgConnection,
) -> Result<Option<MarketSubscription>, Status> {
    market_subscriptions::table
        .filter(market_subscriptions::apple_original_transaction_id.eq(original_transaction_id))
        .first::<MarketSubscription>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to look up apple subscription: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })
}

/// When the newest App Store purchase recorded for `subscription_id` was made, if Apple said.
pub fn latest_apple_purchase_time(subscription_id: i64, conn: &mut PgConnection) -> Result<Option<SystemTime>, Status> {
    market_purchases::table
        .filter(market_purchases::subscription_id.eq(subscription_id))
        .select(diesel::dsl::max(market_purchases::apple_purchased_at))
        .get_result::<Option<SystemTime>>(conn)
        .map_err(|e| {
            log::error!("Failed to look up the newest apple purchase: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })
}

/// The purchase recorded for Apple's `transaction_id`, if any.
pub fn get_market_purchase_by_apple_transaction_id(
    transaction_id: &str,
    conn: &mut PgConnection,
) -> Result<Option<MarketPurchase>, Status> {
    market_purchases::table
        .filter(market_purchases::apple_transaction_id.eq(transaction_id))
        .first::<MarketPurchase>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to look up apple purchase: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "db_error")
        })
}
