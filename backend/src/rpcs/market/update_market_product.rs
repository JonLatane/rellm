use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::market::create_market_product::{validate_details_match_type, validated_apple_product_id};
use crate::rpcs::validate_permission;
use crate::schema::market_products;

/// *Authenticated*, requires `Permission::Admin`. `type`/`period` are immutable after creation --
/// silently ignored if the request's copy differs from what's already stored (see this RPC's own
/// proto doc) rather than erroring, since a real client always fetches-then-mutates a
/// `MarketProduct` it already has and would otherwise have to carefully avoid touching those two
/// fields itself.
pub fn update_market_product(
    request: MarketProduct,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<MarketProduct, Status> {
    validate_permission(&Some(current_user), Permission::Admin)?;

    let product_id = request.id.to_db_id_or_err("id")?;
    let existing = models::get_market_product(product_id, conn)?;
    let purchase_type = existing
        .product_type
        .to_owned()
        .to_proto_purchase_type()
        .unwrap_or(PurchaseType::MediaStorage);

    if request.amount == 0 {
        return Err(Status::new(Code::InvalidArgument, "amount_required"));
    }
    if request.currency == 0 {
        return Err(Status::new(Code::InvalidArgument, "currency_required"));
    }
    validate_details_match_type(purchase_type, &request.details)?;
    let apple_product_id = validated_apple_product_id(&request.apple_product_id, Some(existing.id), conn)?;

    // Per `MarketProduct.delisted_at`'s own doc: presence, not the client-supplied timestamp, is what matters -- delisting
    // always stamps the server's own current time -- and only `relist` puts a product back on sale.
    let delisted_at = match (request.relist, request.delisted_at) {
        (true, _) => None,
        (false, Some(_)) => Some(SystemTime::now()),
        (false, None) => existing.delisted_at,
    };
    // Column by column: a changeset struct skips a `None`, which would leave a relisted product delisted. `sold_count` is
    // server-managed only (see its own doc on `models::MarketProduct`) -- silently ignored here, same treatment
    // `type`/`period` already get above.
    let updated = diesel::update(market_products::table.filter(market_products::id.eq(existing.id)))
        .set((
            market_products::amount.eq(request.amount as i32),
            market_products::currency.eq(request.currency as i32),
            market_products::details.eq(product_details_to_json(&request.details)),
            market_products::available_count.eq(request.available_count as i32),
            market_products::delisted_at.eq(delisted_at),
            market_products::apple_product_id.eq(apple_product_id),
        ))
        .get_result::<models::MarketProduct>(conn)
        .map_err(|e| {
            log::error!("Failed to update market product: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_update_product")
        })?;

    Ok(MarshalableMarketProduct(updated).to_proto())
}
