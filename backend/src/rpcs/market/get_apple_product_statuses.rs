use std::time::SystemTime;

use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::app_store_connect::{self, AppStoreConnectApi, ConnectCredentials, HttpApi};
use crate::logic::app_store_status::{self, ProductToCheck};
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validate_permission;

/// Everything `GetAppleProductStatuses` needs from the database, so Apple is called without holding a pooled connection.
#[derive(Debug, Clone)]
pub struct AppleStatusPlan {
    pub credentials: ConnectCredentials,
    pub bundle_id: String,
    pub products: Vec<ProductToCheck>,
}

/// *Authenticated*, requires `Permission::Admin`: reads what the calls to Apple need.
pub fn plan_apple_statuses(current_user: &models::User, conn: &mut PgPooledConnection) -> Result<AppleStatusPlan, Status> {
    validate_permission(&Some(current_user), Permission::Admin)?;
    let apple = crate::logic::apple_purchases::usable_server_apple_config(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "apple_not_configured"))?;
    let credentials = app_store_connect::server_connect_credentials(conn)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_connect_not_configured"))?;
    let products = models::get_market_products(true, conn)?
        .into_iter()
        .map(|product| MarshalableMarketProduct(product).to_proto())
        .filter(|product| !product.apple_product_id.is_empty())
        .map(|product| ProductToCheck {
            is_subscription: product.period() != PurchasePeriod::Indefinite,
            market_product_id: product.id,
            apple_product_id: product.apple_product_id,
        })
        .collect();
    Ok(AppleStatusPlan { credentials, bundle_id: apple.apple_bundle_id.trim().to_string(), products })
}

/// Asks Apple through `api` (no database).
pub fn apply_apple_status_plan(plan: &AppleStatusPlan, api: &dyn AppStoreConnectApi) -> Result<GetAppleProductStatusesResponse, Status> {
    Ok(GetAppleProductStatusesResponse { statuses: app_store_status::product_statuses(api, &plan.bundle_id, &plan.products)? })
}

/// `apply_apple_status_plan` against Apple's real API (blocking).
pub fn run_apple_status_plan(plan: &AppleStatusPlan) -> Result<GetAppleProductStatusesResponse, Status> {
    let token = app_store_connect::bearer_token(&plan.credentials, SystemTime::now())?;
    apply_apple_status_plan(plan, &HttpApi { token })
}
