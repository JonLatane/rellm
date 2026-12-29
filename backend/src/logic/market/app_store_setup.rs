//! Setting the App Store up through the App Store Connect API, so an admin does as little as possible by hand there:
//! connecting this server to its app (`list_apps`, `point_notifications_here`; `rpcs::market::set_up_app_store`) and
//! creating a Market product's in-app purchase (`create_product`; `rpcs::market::create_apple_product`).
//!
//! `create_product` is safe to repeat: every step first looks for what an earlier call (or a person) already made and only
//! adds what is missing, so a call that failed halfway is finished by the next one, and nothing an admin set by hand is
//! overwritten. What the API leaves to App Store Connect itself: the App Review screenshot, and submitting the product
//! with a version of the app.
//!
//! Written from Apple's published API specification (4.6.1). `create_product` has made a real subscription, prices in every
//! territory included; the rest hasn't been seen to run against Apple's servers. `tests/app_store_setup_tests.rs` covers it against a fake API. A refusal names the step it happened at (`at_step`).

use chrono::Utc;
use std::collections::BTreeSet;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

use serde_json::{Value, json};
use tonic::{Code, Status};

use super::app_store_connect::{
    AppStoreConnectApi, BASE_TERRITORY, ConnectError, cheapest_at_least, endpoint, find_app, find_in_app_purchase, find_subscription, first_id,
    paged, price_points, set_in_app_purchase_price,
};
use crate::protos::{AppStoreApp, ExternalCdnConfig, MarketProduct, PurchasePeriod, market_product};

/// How many prices are sent to Apple at a time: a subscription needs one request per territory (about 175).
const PRICE_WORKERS: usize = 6;

/// `result`, with a refusal by Apple saying at which step and with which HTTP status it happened, then Apple's reason
/// (`app_store_connect_rejected:subscription_price:409 ENTITY_ERROR...`).
fn at_step<T>(step: &str, result: Result<T, ConnectError>) -> Result<T, Status> {
    result.map_err(|error| match error {
        ConnectError::Status(code, reason) if code != 429 => {
            Status::new(Code::FailedPrecondition, format!("app_store_connect_rejected:{step}:{code} {reason}").trim_end())
        }
        other => other.into(),
    })
}

pub(super) fn text(value: &Value, pointer: &str) -> String {
    value.pointer(pointer).and_then(Value::as_str).unwrap_or_default().to_string()
}

/// `{"data": {"type": .., "id": ..}}`, how a request names a related resource.
fn related(kind: &str, id: &str) -> Value {
    json!({"data": {"type": kind, "id": id}})
}

// --- the app -----------------------------------------------------------------------------------------------------------

/// The address App Store Server Notifications for this server go to: its backend host's `/webhooks/apple` -- the configured
/// backend host, else the frontend host, else the host the request was addressed to -- or `None` when that isn't a name Apple
/// could reach (`localhost`, an IP address, a local network's name).
pub fn notification_url(cdn: Option<&ExternalCdnConfig>, request_host: Option<&str>) -> Option<String> {
    public_host(cdn, request_host).map(|host| format!("https://{host}/webhooks/apple"))
}

/// This server's public host name, as `notification_url` uses it.
pub fn public_host(cdn: Option<&ExternalCdnConfig>, request_host: Option<&str>) -> Option<String> {
    let host = [cdn.map(|c| c.backend_host.as_str()), cdn.map(|c| c.frontend_host.as_str()), request_host]
        .into_iter()
        .flatten()
        .map(|host| host.trim().trim_end_matches('.').to_ascii_lowercase())
        .find(|host| !host.is_empty())?;
    let host = match host.rsplit_once(':') {
        Some((name, port)) if port.chars().all(|c| c.is_ascii_digit()) => name.to_string(),
        _ => host,
    };
    let labels: Vec<&str> = host.split('.').collect();
    let is_name = labels.len() >= 2
        && labels.iter().all(|l| !l.is_empty() && !l.starts_with('-') && !l.ends_with('-') && l.chars().all(|c| c.is_ascii_alphanumeric() || c == '-'));
    let top = labels.last().copied().unwrap_or_default();
    let is_public = !top.chars().all(|c| c.is_ascii_digit()) && !["local", "localhost", "internal", "lan", "home", "test"].contains(&top);
    (is_name && is_public).then_some(host)
}

fn app_proto(app: &Value) -> AppStoreApp {
    AppStoreApp {
        app_id: text(app, "/id"),
        name: text(app, "/attributes/name"),
        bundle_id: text(app, "/attributes/bundleId"),
        notification_url: text(app, "/attributes/subscriptionStatusUrl"),
        sandbox_notification_url: text(app, "/attributes/subscriptionStatusUrlForSandbox"),
    }
}

/// The apps the API key can see.
pub fn list_apps(api: &dyn AppStoreConnectApi) -> Result<Vec<AppStoreApp>, Status> {
    Ok(paged(api, endpoint("/v1/apps", &[("limit", "200")]))?.iter().map(app_proto).collect())
}

/// Points the production and sandbox App Store Server Notifications (version 2) of the app `bundle_id` at `url`, and returns
/// every app as it is afterwards. An address that goes somewhere else is only replaced when `replace` says so: the server it
/// belongs to would stop hearing of its subscribers' renewals and refunds.
pub fn point_notifications_here(api: &dyn AppStoreConnectApi, bundle_id: &str, url: &str, replace: bool) -> Result<Vec<AppStoreApp>, Status> {
    let mut apps = list_apps(api)?;
    let app = apps
        .iter_mut()
        .find(|app| app.bundle_id == bundle_id)
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_app_not_found"))?;
    let elsewhere = |current: &str| !current.is_empty() && !current.trim_end_matches('/').eq_ignore_ascii_case(url);
    if !replace && (elsewhere(&app.notification_url) || elsewhere(&app.sandbox_notification_url)) {
        return Err(Status::new(Code::FailedPrecondition, "app_store_notification_url_in_use"));
    }
    // Sent even when both addresses are right already: the version may not be.
    let change = json!({"data": {
        "type": "apps",
        "id": app.app_id,
        "attributes": {
            "subscriptionStatusUrl": url,
            "subscriptionStatusUrlVersion": "V2",
            "subscriptionStatusUrlForSandbox": url,
            "subscriptionStatusUrlVersionForSandbox": "V2",
        },
    }});
    at_step("notification_url", api.patch(&format!("/v1/apps/{}", app.app_id), &change))?;
    app.notification_url = url.to_string();
    app.sandbox_notification_url = url.to_string();
    Ok(apps)
}

// --- a product ---------------------------------------------------------------------------------------------------------

/// What an in-app purchase is made from.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProductListing {
    pub apple_product_id: String,
    pub period: PurchasePeriod,
    /// Shown to the team in App Store Connect only (at most 64 characters).
    pub reference_name: String,
    /// Shown to buyers: 2 to 30 characters.
    pub display_name: String,
    /// Shown to buyers: at most 45 characters.
    pub description: String,
    pub requested_cents: i64,
}

/// What `create_product` did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProductCreated {
    pub app_id: String,
    pub already_existed: bool,
    /// US cents; `None` when the product already had a price, which was left alone.
    pub price: Option<i64>,
}

/// The first `max` characters of `text`, cut at a space where there is one, with nothing App Store Connect refuses in a
/// name (it takes no control characters, emoji or diacritics).
fn fitted(text: &str, max: usize) -> String {
    let plain: String = text.chars().map(|c| if c.is_ascii_graphic() && !matches!(c, '<' | '>') { c } else { ' ' }).collect();
    let mut fitted = String::new();
    for word in plain.split_whitespace() {
        let space = usize::from(!fitted.is_empty());
        if fitted.len() + space + word.len() > max {
            if fitted.is_empty() {
                fitted.push_str(&word[..max]);
            }
            break;
        }
        if space == 1 {
            fitted.push(' ');
        }
        fitted.push_str(word);
    }
    fitted
}

/// The listing of `product`, under the ID it has or else `default_product_id`.
pub fn listing_of(product: &MarketProduct, default_product_id: &str) -> ProductListing {
    use market_product::Details::*;
    let description = match &product.details {
        Some(MediaStorageSubscriptionDetails(_)) => "More room for your photos and videos",
        Some(AiGrantSubscriptionDetails(_)) => "Tokens for making images with AI",
        Some(RellmHostingSubscriptionDetails(_)) => "Your own Rellm server, hosted for you",
        Some(PermissionsAccessSubscriptionDetails(_)) => "More features for your account",
        Some(SubdomainSubscriptionDetails(_)) => "Your profile as a website of its own",
        None => "A product of this server's Market",
    };
    let mut display_name = fitted(&super::market_product_name(product), 30);
    if display_name.len() < 2 {
        display_name = "Market Product".to_string();
    }
    let length = match product.period() {
        PurchasePeriod::Monthly => "monthly",
        PurchasePeriod::Annual => "yearly",
        PurchasePeriod::Indefinite => "one-time",
    };
    let apple_product_id = match product.apple_product_id.trim() {
        "" => default_product_id.to_string(),
        own => own.to_string(),
    };
    ProductListing {
        apple_product_id,
        period: product.period(),
        reference_name: format!("{display_name} {length} ({})", product.id).chars().take(64).collect(),
        display_name,
        description: description.to_string(),
        requested_cents: i64::from(super::apple_price(product.amount)),
    }
}

/// The product ID a Market product gets when the admin chose none: the app's bundle ID, this server's host (several servers
/// can sell through one app) and the product's own ID. Product IDs can never be reused within an app, so it has to be the same
/// on every try and different for every product. Apple takes letters, digits, underscores and periods (it refuses hyphens, whatever
/// its help pages say), at most 100 of them; anything else becomes an underscore.
pub fn default_product_id(bundle_id: &str, host: &str, market_product_id: &str) -> String {
    let allowed = |c: char| if c.is_ascii_alphanumeric() || c == '.' { c } else { '_' };
    let tail = format!(".{market_product_id}");
    let head: String = format!("{bundle_id}.{host}").chars().map(allowed).take(100 - tail.len().min(100)).collect();
    format!("{head}{tail}")
}

/// Creates (or finishes creating) `listing`'s in-app purchase in the app `bundle_id`.
pub fn create_product(api: &dyn AppStoreConnectApi, bundle_id: &str, listing: &ProductListing) -> Result<ProductCreated, Status> {
    let app = find_app(api, bundle_id)?.ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_app_not_found"))?;
    let app_id = text(&app, "/id");
    let locale = Some(text(&app, "/attributes/primaryLocale")).filter(|l| !l.is_empty()).unwrap_or_else(|| "en-US".to_string());
    let (already_existed, price) = match apple_period(listing.period) {
        Some(period) => create_subscription(api, &app_id, &locale, period, listing)?,
        None => create_in_app_purchase(api, &app_id, &locale, listing)?,
    };
    Ok(ProductCreated { app_id, already_existed, price })
}

fn mismatch() -> Status {
    Status::new(Code::FailedPrecondition, "app_store_product_mismatch")
}

fn apple_period(period: PurchasePeriod) -> Option<&'static str> {
    match period {
        PurchasePeriod::Monthly => Some("ONE_MONTH"),
        PurchasePeriod::Annual => Some("ONE_YEAR"),
        PurchasePeriod::Indefinite => None,
    }
}

/// The ID of what a `POST` just made.
fn created_id(step: &str, response: Result<Value, ConnectError>) -> Result<String, Status> {
    let id = text(&at_step(step, response)?, "/data/id");
    // (Apple answers every creation with the new resource; without its ID there is nothing to go on with.)
    if id.is_empty() { Err(ConnectError::Unreachable.into()) } else { Ok(id) }
}

/// Where a kind of product keeps the name and description buyers see: on a *version* of it, the draft App Review looks at.
struct Localized {
    /// The product's own path and type.
    parent_path: &'static str,
    parent_type: &'static str,
    /// What a version calls its product.
    parent_relationship: &'static str,
    version_type: &'static str,
    localization_type: &'static str,
}

const SUBSCRIPTION_GROUP: Localized = Localized {
    parent_path: "/v1/subscriptionGroups",
    parent_type: "subscriptionGroups",
    parent_relationship: "subscriptionGroup",
    version_type: "subscriptionGroupVersions",
    localization_type: "subscriptionGroupLocalizations",
};
const SUBSCRIPTION: Localized = Localized {
    parent_path: "/v1/subscriptions",
    parent_type: "subscriptions",
    parent_relationship: "subscription",
    version_type: "subscriptionVersions",
    localization_type: "subscriptionLocalizations",
};
const IN_APP_PURCHASE: Localized = Localized {
    parent_path: "/v2/inAppPurchases",
    parent_type: "inAppPurchases",
    parent_relationship: "inAppPurchase",
    version_type: "inAppPurchaseVersions",
    localization_type: "inAppPurchaseLocalizations",
};

/// Gives the product `id` a name (and description) in `locale`, unless it has any already.
fn name_it(api: &dyn AppStoreConnectApi, kind: &Localized, id: &str, locale: &str, name: &str, description: Option<&str>) -> Result<(), Status> {
    let versions = paged(api, endpoint(&format!("{}/{id}/versions", kind.parent_path), &[("limit", "200")]))?;
    let draft = versions.iter().find(|v| text(v, "/attributes/state") == "PREPARE_FOR_SUBMISSION");
    let version = match draft {
        Some(draft) => text(draft, "/id"),
        // Already with App Review, or past it: it was named then.
        None if !versions.is_empty() => return Ok(()),
        None => {
            let mut relationships = json!({});
            relationships[kind.parent_relationship] = related(kind.parent_type, id);
            let body = json!({"data": {"type": kind.version_type, "relationships": relationships}});
            created_id(kind.version_type, api.post(&format!("/v1/{}", kind.version_type), &body))?
        }
    };
    if !paged(api, endpoint(&format!("/v1/{}/{version}/localizations", kind.version_type), &[("limit", "200")]))?.is_empty() {
        return Ok(());
    }
    let mut attributes = json!({"locale": locale, "name": name});
    if let Some(description) = description {
        attributes["description"] = json!(description);
    }
    let body = json!({"data": {
        "type": kind.localization_type,
        "attributes": attributes,
        "relationships": {"version": related(kind.version_type, &version)},
    }});
    at_step(kind.localization_type, api.post(&format!("/v2/{}", kind.localization_type), &body))?;
    Ok(())
}

/// Every territory of the App Store, as a relationship's `data`.
fn all_territories(api: &dyn AppStoreConnectApi) -> Result<Vec<Value>, Status> {
    let territories: Vec<Value> = paged(api, endpoint("/v1/territories", &[("limit", "200")]))?
        .iter()
        .map(|t| text(t, "/id"))
        .filter(|id| !id.is_empty())
        .map(|id| json!({"type": "territories", "id": id}))
        .collect();
    if territories.is_empty() { Err(ConnectError::Unreachable.into()) } else { Ok(territories) }
}

/// Whether a one-to-one related resource exists: Apple answers `404`, or a null `data`, for one that doesn't.
pub(super) fn related_id(api: &dyn AppStoreConnectApi, path: &str) -> Result<Option<String>, Status> {
    match api.get(&endpoint(path, &[])) {
        Ok(answer) => Ok(Some(text(&answer, "/data/id")).filter(|id| !id.is_empty())),
        Err(ConnectError::Status(404, _)) => Ok(None),
        Err(e) => Err(e.into()),
    }
}

fn create_subscription(
    api: &dyn AppStoreConnectApi,
    app: &str,
    locale: &str,
    period: &str,
    listing: &ProductListing,
) -> Result<(bool, Option<i64>), Status> {
    let found = find_subscription(api, app, &listing.apple_product_id)?;
    let already_existed = found.is_some();
    let (group, subscription) = match found {
        Some((group, subscription)) => {
            // (A subscription begun by hand may have no length yet.)
            let existing = text(&subscription, "/attributes/subscriptionPeriod");
            if !existing.is_empty() && existing != period {
                return Err(mismatch());
            }
            (group, text(&subscription, "/id"))
        }
        None => {
            // The same ID can't be both kinds of product.
            if find_in_app_purchase(api, app, &listing.apple_product_id)?.is_some() {
                return Err(mismatch());
            }
            // A group of its own: a person can hold only one subscription per group. Named after the product ID, so a try
            // that got no further than the group finds it again. (Reference names take 64 characters; the end is the part
            // that tells products apart.)
            let id = &listing.apple_product_id;
            let group_name = &id[id.len().saturating_sub(64)..];
            let groups = paged(api, endpoint(&format!("/v1/apps/{app}/subscriptionGroups"), &[("limit", "200")]))?;
            let group = match groups.iter().find(|g| text(g, "/attributes/referenceName") == group_name) {
                Some(group) => text(group, "/id"),
                None => created_id(
                    "subscription_group",
                    api.post(
                        "/v1/subscriptionGroups",
                        &json!({"data": {
                            "type": "subscriptionGroups",
                            "attributes": {"referenceName": group_name},
                            "relationships": {"app": related("apps", app)},
                        }}),
                    ),
                )?,
            };
            let subscription = created_id(
                "subscription",
                api.post(
                    "/v1/subscriptions",
                    &json!({"data": {
                        "type": "subscriptions",
                        "attributes": {
                            "name": listing.reference_name,
                            "productId": listing.apple_product_id,
                            "subscriptionPeriod": period,
                            "familySharable": false,
                        },
                        "relationships": {"group": related("subscriptionGroups", &group)},
                    }}),
                ),
            )?;
            (group, subscription)
        }
    };
    name_it(api, &SUBSCRIPTION_GROUP, &group, locale, &listing.display_name, None)?;
    name_it(api, &SUBSCRIPTION, &subscription, locale, &listing.display_name, Some(&listing.description))?;

    if paged(api, endpoint(&format!("/v1/subscriptions/{subscription}/planAvailabilities"), &[("limit", "200")]))?.is_empty() {
        at_step(
            "subscription_availability",
            api.post(
                "/v1/subscriptionPlanAvailabilities",
                &json!({"data": {
                    "type": "subscriptionPlanAvailabilities",
                    // `UPFRONT` is the ordinary plan: each period is paid for when it starts.
                    "attributes": {"availableInNewTerritories": true, "planType": "UPFRONT"},
                    "relationships": {
                        "subscription": related("subscriptions", &subscription),
                        "availableTerritories": {"data": all_territories(api)?},
                    },
                }}),
            ),
        )?;
    }
    let price = price_everywhere(api, &subscription, listing.requested_cents)?;
    Ok((already_existed, price))
}

/// Gives the subscription a price in every territory that has none: the US one, and what Apple equates with it elsewhere. A US
/// price that is there already (set by hand, or by an earlier attempt at what the product cost then) is what the rest follows, so
/// one product is never priced from two. Answers the US price if it set one.
fn price_everywhere(api: &dyn AppStoreConnectApi, subscription: &str, requested_cents: i64) -> Result<Option<i64>, Status> {
    let prices = paged(
        api,
        endpoint(
            &format!("/v1/subscriptions/{subscription}/prices"),
            &[("filter[planType]", "UPFRONT"), ("include", "territory,subscriptionPricePoint"), ("limit", "200")],
        ),
    )?;
    let priced: BTreeSet<String> = prices.iter().map(|price| text(price, "/relationships/territory/data/id")).collect();
    if all_territories(api)?.iter().all(|territory| priced.contains(&text(territory, "/id"))) {
        return Ok(None);
    }
    let base_is_new = !priced.contains(BASE_TERRITORY);
    let (base_point, cents) = if base_is_new {
        let points = price_points(
            api,
            endpoint(&format!("/v1/subscriptions/{subscription}/pricePoints"), &[("filter[territory]", BASE_TERRITORY), ("limit", "200")]),
        )?;
        let (point, cents) = cheapest_at_least(&points, requested_cents)?;
        (point, Some(cents))
    } else {
        (current_base_point(&prices, &Utc::now().date_naive().to_string()).ok_or(ConnectError::Unreachable)?, None)
    };
    let elsewhere: Vec<(String, String)> =
        paged(api, endpoint(&format!("/v1/subscriptionPricePoints/{base_point}/equalizations"), &[("include", "territory"), ("limit", "200")]))?
            .iter()
            .map(|point| (text(point, "/relationships/territory/data/id"), text(point, "/id")))
            .filter(|(territory, point)| !territory.is_empty() && !point.is_empty() && territory != BASE_TERRITORY && !priced.contains(territory))
            .collect();
    let set = |territory: &str, point: &str| {
        at_step(
            "subscription_price",
            api.post(
                "/v1/subscriptionPrices",
                &json!({"data": {
                    "type": "subscriptionPrices",
                    "relationships": {
                        "subscription": related("subscriptions", subscription),
                        "subscriptionPricePoint": related("subscriptionPricePoints", point),
                        "territory": related("territories", territory),
                    },
                }}),
            ),
        )
        .map(|_| ())
    };
    if base_is_new {
        set(BASE_TERRITORY, &base_point)?;
    }
    // One request per territory is what Apple documents, so a few go out at once. The first failure ends it; a later call goes
    // on from there, since what is priced by then is skipped.
    let next = AtomicUsize::new(0);
    let failure: Mutex<Option<Status>> = Mutex::new(None);
    std::thread::scope(|scope| {
        for _ in 0..PRICE_WORKERS.min(elsewhere.len()) {
            scope.spawn(|| {
                while failure.lock().unwrap().is_none() {
                    let Some((territory, point)) = elsewhere.get(next.fetch_add(1, Ordering::Relaxed)) else { break };
                    if let Err(e) = set(territory, point) {
                        failure.lock().unwrap().get_or_insert(e);
                    }
                }
            });
        }
    });
    match failure.into_inner().unwrap() {
        Some(e) => Err(e),
        None => Ok(cents),
    }
}

/// The price point new buyers in the US pay `today` (`YYYY-MM-DD`, as Apple writes a price's start): of the prices that have begun
/// the latest, else the first to come. One `preserved` for earlier subscribers isn't it.
fn current_base_point(prices: &[Value], today: &str) -> Option<String> {
    let base: Vec<&Value> = prices.iter().filter(|price| text(price, "/relationships/territory/data/id") == BASE_TERRITORY).collect();
    current_point(&base, "subscriptionPricePoint", today)
}

/// `current_base_point` of prices that are all the US's; `relationship` is what a price calls its price point.
fn current_point(prices: &[&Value], relationship: &str, today: &str) -> Option<String> {
    let starts = price_starts(prices, relationship);
    let begun = starts.iter().rev().find(|(start, _)| start.as_str() <= today);
    begun.or(starts.first()).map(|(_, point)| point.clone())
}

/// When each of `prices` begins (blank: from the beginning) and its price point, the earliest first, for new buyers: without
/// those `preserved` for earlier subscribers.
pub(super) fn price_starts(prices: &[&Value], relationship: &str) -> Vec<(String, String)> {
    let mut starts: Vec<(String, String)> = prices
        .iter()
        .filter(|price| price.pointer("/attributes/preserved").and_then(Value::as_bool) != Some(true))
        .map(|price| (text(price, "/attributes/startDate"), text(price, &format!("/relationships/{relationship}/data/id"))))
        .filter(|(_, point)| !point.is_empty())
        .collect();
    starts.sort();
    starts
}

fn create_in_app_purchase(api: &dyn AppStoreConnectApi, app: &str, locale: &str, listing: &ProductListing) -> Result<(bool, Option<i64>), Status> {
    let found = find_in_app_purchase(api, app, &listing.apple_product_id)?;
    let already_existed = found.is_some();
    let purchase = match found {
        Some(purchase) => {
            if text(&purchase, "/attributes/inAppPurchaseType") != "NON_CONSUMABLE" {
                return Err(mismatch());
            }
            text(&purchase, "/id")
        }
        None => {
            if find_subscription(api, app, &listing.apple_product_id)?.is_some() {
                return Err(mismatch());
            }
            created_id(
                "in_app_purchase",
                api.post(
                    "/v2/inAppPurchases",
                    &json!({"data": {
                        "type": "inAppPurchases",
                        "attributes": {
                            "name": listing.reference_name,
                            "productId": listing.apple_product_id,
                            "inAppPurchaseType": "NON_CONSUMABLE",
                            "familySharable": false,
                        },
                        "relationships": {"app": related("apps", app)},
                    }}),
                ),
            )?
        }
    };
    name_it(api, &IN_APP_PURCHASE, &purchase, locale, &listing.display_name, Some(&listing.description))?;

    if related_id(api, &format!("/v2/inAppPurchases/{purchase}/inAppPurchaseAvailability"))?.is_none() {
        at_step(
            "in_app_purchase_availability",
            api.post(
                "/v1/inAppPurchaseAvailabilities",
                &json!({"data": {
                    "type": "inAppPurchaseAvailabilities",
                    "attributes": {"availableInNewTerritories": true},
                    "relationships": {
                        "inAppPurchase": related("inAppPurchases", &purchase),
                        "availableTerritories": {"data": all_territories(api)?},
                    },
                }}),
            ),
        )?;
    }
    // Setting a price replaces the whole schedule, so only a product with no price at all gets one here.
    let has_price = match related_id(api, &format!("/v2/inAppPurchases/{purchase}/iapPriceSchedule"))? {
        Some(schedule) => {
            first_id(&api.get(&endpoint(&format!("/v1/inAppPurchasePriceSchedules/{schedule}/manualPrices"), &[("limit", "1")]))?).is_some()
        }
        None => false,
    };
    let price = if has_price { None } else { Some(set_in_app_purchase_price(api, &purchase, listing.requested_cents)?.price) };
    Ok((already_existed, price))
}
