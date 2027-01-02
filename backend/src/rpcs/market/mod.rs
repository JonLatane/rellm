//! RPCs backing `protos/market.proto`'s Rellm Marketplace -- see that file's own header comment
//! and `logic::market::market_fulfillment`/`logic::market::market_renewal`/`logic::stripe_payments`/
//! `web::stripe_webhook` for the fulfillment/renewal/Stripe side of the feature.

mod get_market_products;
pub use get_market_products::get_market_products;

mod create_market_product;
pub use create_market_product::create_market_product;

mod sync_apple_price;
pub use sync_apple_price::{PricePlan, apply_price_plan, plan_apple_price, run_price_plan};

mod set_up_app_store;
pub use set_up_app_store::{AppStorePlan, apply_app_store_plan, finish_app_store_setup, plan_app_store_setup, run_app_store_plan};

mod create_apple_product;
pub use create_apple_product::{
    AppleProductPlan, apply_apple_product_plan, finish_apple_product, plan_apple_product, run_apple_product_plan,
};

mod get_apple_product_statuses;
pub use get_apple_product_statuses::{AppleStatusPlan, apply_apple_status_plan, plan_apple_statuses, run_apple_status_plan};

mod update_market_product;
pub use update_market_product::update_market_product;

mod get_market_subscriptions;
pub use get_market_subscriptions::get_market_subscriptions;

mod cancel_market_subscription;
pub use cancel_market_subscription::cancel_market_subscription;

mod update_market_subscription;
pub use update_market_subscription::{update_market_subscription, update_market_subscription_and_notify};


mod make_market_purchase;
pub use make_market_purchase::{make_market_purchase, make_market_purchase_at};

mod mark_fulfillment_notes_read;
pub use mark_fulfillment_notes_read::mark_fulfillment_notes_read;

mod redeem_apple_transaction;
pub use redeem_apple_transaction::{redeem_apple_transaction, redeem_apple_transaction_with};
