//! How this server's Market products stand in App Store Connect: their App Review state and US price
//! (`rpcs::market::get_apple_product_statuses`). Reads only. `tests/app_store_setup_tests.rs` covers it against a fake API.

use chrono::Utc;
use serde_json::Value;
use std::collections::HashMap;
use tonic::{Code, Status};

use super::app_store_connect::{AppStoreConnectApi, BASE_TERRITORY, cents_of, endpoint, find_app, find_subscription, paged, whole_pages};
use super::app_store_setup::{price_starts, related_id, text};
use crate::protos::AppleProductStatus;

/// How many products are looked up at a time.
const WORKERS: usize = 6;

/// A Market product to look up.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProductToCheck {
    pub market_product_id: String,
    pub apple_product_id: String,
    pub is_subscription: bool,
}

/// One status per product of `products`, in the same order, from the app `bundle_id`.
pub fn product_statuses(api: &dyn AppStoreConnectApi, bundle_id: &str, products: &[ProductToCheck]) -> Result<Vec<AppleProductStatus>, Status> {
    if products.is_empty() {
        return Ok(vec![]);
    }
    let app = find_app(api, bundle_id)?.ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_app_not_found"))?;
    let app = text(&app, "/id");
    let subscriptions = if products.iter().any(|p| p.is_subscription) { subscriptions(api, &app)? } else { HashMap::new() };
    let purchases = if products.iter().any(|p| !p.is_subscription) {
        by_product_id(paged(api, endpoint(&format!("/v1/apps/{app}/inAppPurchasesV2"), &[("limit", "200")]))?)
    } else {
        HashMap::new()
    };
    let today = Utc::now().date_naive().to_string();
    let status = |product: &ProductToCheck| -> Result<AppleProductStatus, Status> {
        let found = if product.is_subscription {
            match subscriptions.get(&product.apple_product_id) {
                Some(found) => Some(found.clone()),
                // A group's list came with at most 50 of its subscriptions: this one may be past them.
                None => find_subscription(api, &app, &product.apple_product_id)?.map(|(_, subscription)| subscription),
            }
        } else {
            purchases.get(&product.apple_product_id).cloned()
        };
        let mut status = AppleProductStatus {
            market_product_id: product.market_product_id.clone(),
            apple_product_id: product.apple_product_id.clone(),
            ..Default::default()
        };
        let Some(found) = found else { return Ok(status) };
        let path = format!("{}/{}", if product.is_subscription { "/v1/subscriptions" } else { "/v2/inAppPurchases" }, text(&found, "/id"));
        status.state = match text(&found, "/attributes/state") {
            // (Blank means it isn't there, and it is.)
            state if state.is_empty() => "UNKNOWN".to_string(),
            state => state,
        };
        if status.state == "MISSING_METADATA" {
            status.has_review_screenshot = Some(related_id(api, &format!("{path}/appStoreReviewScreenshot"))?.is_some());
        }
        let prices = if product.is_subscription { subscription_prices(api, &path, &today)? } else { purchase_prices(api, &path, &today)? };
        status.price = prices.now;
        (status.next_price_starts, status.next_price) = prices.next.unzip();
        Ok(status)
    };
    let mut statuses = vec![];
    for some in products.chunks(WORKERS) {
        let answers: Vec<Result<AppleProductStatus, Status>> = std::thread::scope(|scope| {
            let running: Vec<_> = some.iter().map(|product| scope.spawn(|| status(product))).collect();
            running
                .into_iter()
                .map(|thread| thread.join().unwrap_or_else(|_| Err(Status::new(Code::Internal, "app_store_status_failed"))))
                .collect()
        });
        for answer in answers {
            statuses.push(answer?);
        }
    }
    Ok(statuses)
}

fn by_product_id(resources: Vec<Value>) -> HashMap<String, Value> {
    resources.into_iter().map(|resource| (text(&resource, "/attributes/productId"), resource)).collect()
}

/// The app's subscriptions by product ID. They come along with their groups, which saves a request per group.
fn subscriptions(api: &dyn AppStoreConnectApi, app: &str) -> Result<HashMap<String, Value>, Status> {
    let url = endpoint(&format!("/v1/apps/{app}/subscriptionGroups"), &[("include", "subscriptions"), ("limit[subscriptions]", "50"), ("limit", "200")]);
    let included = whole_pages(api, url)?.iter().flat_map(included).filter(|r| text(r, "/type") == "subscriptions").collect();
    Ok(by_product_id(included))
}

fn included(answer: &Value) -> Vec<Value> {
    answer.get("included").and_then(Value::as_array).cloned().unwrap_or_default()
}

/// The US price in cents today, and the next one scheduled with the day it begins.
#[derive(Default)]
struct UsPrices {
    now: Option<i64>,
    next: Option<(String, i64)>,
}

fn subscription_prices(api: &dyn AppStoreConnectApi, path: &str, today: &str) -> Result<UsPrices, Status> {
    let url = endpoint(
        &format!("{path}/prices"),
        &[("filter[planType]", "UPFRONT"), ("filter[territory]", BASE_TERRITORY), ("include", "subscriptionPricePoint"), ("limit", "200")],
    );
    Ok(us_prices(&whole_pages(api, url)?, "subscriptionPricePoint", today))
}

fn purchase_prices(api: &dyn AppStoreConnectApi, path: &str, today: &str) -> Result<UsPrices, Status> {
    let Some(schedule) = related_id(api, &format!("{path}/iapPriceSchedule"))? else { return Ok(UsPrices::default()) };
    let prices = |kind: &str| -> Result<UsPrices, Status> {
        let url = endpoint(
            &format!("/v1/inAppPurchasePriceSchedules/{schedule}/{kind}"),
            &[("filter[territory]", BASE_TERRITORY), ("include", "inAppPurchasePricePoint"), ("limit", "200")],
        );
        Ok(us_prices(&whole_pages(api, url)?, "inAppPurchasePricePoint", today))
    };
    // A price of its own for the US goes before the one Apple derives from another base territory.
    let manual = prices("manualPrices")?;
    if manual.now.is_some() {
        return Ok(manual);
    }
    let automatic = prices("automaticPrices")?;
    Ok(UsPrices { now: automatic.now, next: [manual.next, automatic.next].into_iter().flatten().min() })
}

/// What new buyers pay, by a list of US prices and the price points that came with it.
fn us_prices(pages: &[Value], relationship: &str, today: &str) -> UsPrices {
    let ended = |price: &&Value| {
        let end = text(price, "/attributes/endDate");
        !end.is_empty() && end.as_str() <= today
    };
    let prices: Vec<&Value> =
        pages.iter().filter_map(|page| page.get("data").and_then(Value::as_array)).flatten().filter(|price| !ended(price)).collect();
    let points: Vec<Value> = pages.iter().flat_map(included).collect();
    let cents = |point: &str| points.iter().find(|p| text(p, "/id") == point).and_then(|p| cents_of(&text(p, "/attributes/customerPrice")));
    let (begun, coming): (Vec<_>, Vec<_>) = price_starts(&prices, relationship).into_iter().partition(|(start, _)| start.as_str() <= today);
    UsPrices {
        now: begun.last().and_then(|(_, point)| cents(point)),
        next: coming.into_iter().next().and_then(|(start, point)| Some((start, cents(&point)?))),
    }
}
