use std::time::SystemTime;

use diesel::prelude::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::app_store_connect::{self, AppStoreConnectApi, ConnectCredentials, HttpApi};
use crate::logic::app_store_setup::{self, ProductCreated, ProductListing};
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::market::create_market_product::validated_apple_product_id;
use crate::rpcs::{get_server_configuration_proto, validate_permission};
use crate::schema::market_products;

/// ISO 4217 numeric code of the US dollar: the base territory's currency.
const USD: i32 = 840;

/// Everything `CreateAppleProduct` needs from the database, so Apple is called without holding a pooled connection.
#[derive(Debug, Clone)]
pub struct AppleProductPlan {
    pub credentials: ConnectCredentials,
    pub bundle_id: String,
    pub market_product_id: i64,
    /// The `apple_product_id` the product had when this was planned.
    pub previous_apple_product_id: Option<String>,
    pub listing: ProductListing,
}

/// *Authenticated*, requires `Permission::Admin`: checks the request and reads what the calls to Apple need.
pub fn plan_apple_product(
    request: &CreateAppleProductRequest,
    request_host: Option<&str>,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<AppleProductPlan, Status> {
    validate_permission(&Some(current_user), Permission::Admin)?;
    let product = models::get_market_product(request.market_product_id.to_db_id_or_err("market_product_id")?, conn)?;
    let apple = crate::logic::apple_purchases::usable_server_apple_config(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "apple_not_configured"))?;
    let credentials = app_store_connect::server_connect_credentials(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_connect_not_configured"))?;
    if product.currency != USD {
        return Err(Status::new(Code::FailedPrecondition, "apple_price_needs_usd"));
    }
    let cdn = get_server_configuration_proto(conn)?.external_cdn_config;
    // The site's own host reads best in the ID; its backend's will do.
    let host = cdn
        .as_ref()
        .map(|c| c.frontend_host.trim().to_ascii_lowercase())
        .filter(|h| !h.is_empty())
        .or_else(|| app_store_setup::public_host(cdn.as_ref(), request_host))
        .unwrap_or_else(|| "market".to_string());
    let bundle_id = apple.apple_bundle_id.trim().to_string();
    let (market_product_id, previous_apple_product_id) = (product.id, product.apple_product_id.clone());
    let product = MarshalableMarketProduct(product).to_proto();
    let listing = app_store_setup::listing_of(&product, &app_store_setup::default_product_id(&bundle_id, &host, &product.id));
    validated_apple_product_id(&listing.apple_product_id, Some(market_product_id), conn)?;
    Ok(AppleProductPlan { credentials, bundle_id, market_product_id, previous_apple_product_id, listing })
}

/// Calls Apple through `api` (no database).
pub fn apply_apple_product_plan(plan: &AppleProductPlan, api: &dyn AppStoreConnectApi) -> Result<ProductCreated, Status> {
    app_store_setup::create_product(api, &plan.bundle_id, &plan.listing)
}

/// `apply_apple_product_plan` against Apple's real API (blocking).
pub fn run_apple_product_plan(plan: &AppleProductPlan) -> Result<ProductCreated, Status> {
    let token = app_store_connect::bearer_token(&plan.credentials, SystemTime::now())?;
    apply_apple_product_plan(plan, &HttpApi { token })
}

/// Saves the product's App Store ID, unless an admin gave it another one while Apple was being called
/// (`apple_product_id_changed`).
pub fn finish_apple_product(
    plan: &AppleProductPlan,
    created: ProductCreated,
    conn: &mut PgPooledConnection,
) -> Result<CreateAppleProductResponse, Status> {
    let product = diesel::update(
        market_products::table
            .filter(market_products::id.eq(plan.market_product_id))
            .filter(market_products::apple_product_id.is_not_distinct_from(&plan.previous_apple_product_id)),
    )
    .set(market_products::apple_product_id.eq(&plan.listing.apple_product_id))
    .get_result::<models::MarketProduct>(conn)
    .optional()
    .map_err(|e| {
        log::error!("Failed to save an App Store product ID: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_update_product")
    })?
    .ok_or_else(|| Status::new(Code::Aborted, "apple_product_id_changed"))?;
    Ok(CreateAppleProductResponse {
        is_subscription: plan.listing.period != PurchasePeriod::Indefinite,
        market_product: Some(MarshalableMarketProduct(product).to_proto()),
        app_id: created.app_id,
        already_existed: created.already_existed,
        price: created.price.unwrap_or(0),
        requested_price: plan.listing.requested_cents,
    })
}
