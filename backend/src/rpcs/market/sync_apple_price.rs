use std::time::SystemTime;

use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::app_store_connect::{self, AppStoreConnectApi, ConnectCredentials, HttpApi};
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validate_permission;

/// ISO 4217 numeric code of the US dollar: the base territory's currency.
const USD: i32 = 840;

/// Everything `SyncApplePrice` needs from the database, so the call to Apple can run without holding a pooled connection.
#[derive(Debug, Clone)]
pub struct PricePlan {
    pub credentials: ConnectCredentials,
    pub bundle_id: String,
    pub apple_product_id: String,
    pub is_subscription: bool,
    /// What the product asks to cost in the App Store (`MarketProduct.apple_amount`), in US cents.
    pub requested_cents: i64,
}

/// *Authenticated*, requires `Permission::Admin`: checks the request and reads what the call to Apple needs.
pub fn plan_apple_price(
    request: &SyncApplePriceRequest,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<PricePlan, Status> {
    validate_permission(&Some(current_user), Permission::Admin)?;
    let product = models::get_market_product(request.market_product_id.to_db_id_or_err("market_product_id")?, conn)?;
    let apple_product_id = product
        .apple_product_id
        .clone()
        .filter(|id| !id.is_empty())
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "product_not_sold_in_app_store"))?;
    let apple = crate::logic::apple_purchases::usable_server_apple_config(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "apple_not_configured"))?;
    let credentials = app_store_connect::server_connect_credentials(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_connect_not_configured"))?;
    // The base territory is the US: a product priced in another currency has no US price to derive.
    if product.currency != USD {
        return Err(Status::new(Code::FailedPrecondition, "apple_price_needs_usd"));
    }
    let is_subscription = product.period.to_owned().to_proto_purchase_period().unwrap_or(PurchasePeriod::Indefinite) != PurchasePeriod::Indefinite;
    Ok(PricePlan {
        credentials,
        bundle_id: apple.apple_bundle_id.trim().to_string(),
        apple_product_id,
        is_subscription,
        requested_cents: i64::from(crate::logic::apple_price(product.amount as u32)),
    })
}

/// Sets the price through `api` (no database).
pub fn apply_price_plan(plan: &PricePlan, api: &dyn AppStoreConnectApi) -> Result<SyncApplePriceResponse, Status> {
    let set = app_store_connect::set_price(api, &plan.bundle_id, &plan.apple_product_id, plan.is_subscription, plan.requested_cents)?;
    Ok(SyncApplePriceResponse {
        apple_product_id: plan.apple_product_id.clone(),
        price: set.price,
        requested_price: plan.requested_cents,
        territory: app_store_connect::BASE_TERRITORY.to_string(),
        is_subscription: set.is_subscription,
        existing_subscribers_keep_price: set.is_subscription,
    })
}

/// The whole RPC against Apple's real API (blocking: the service runs it off the async threads, after dropping its connection).
pub fn run_price_plan(plan: &PricePlan) -> Result<SyncApplePriceResponse, Status> {
    let token = app_store_connect::bearer_token(&plan.credentials, SystemTime::now())?;
    apply_price_plan(plan, &HttpApi { token })
}
