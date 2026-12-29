//! Specs for setting the App Store up through the App Store Connect API (`logic::market::app_store_setup`,
//! `rpcs::market::set_up_app_store`, `rpcs::market::create_apple_product`). `FakeStore` keeps what is posted to it and
//! answers from that, as App Store Connect would by Apple's API specification; none of this has met the real service.

use std::sync::Mutex;

use base64::prelude::BASE64_STANDARD;
use base64::Engine;
use diesel::*;
use serde_json::{json, Value};

use crate::logic::app_store_connect::{save_connect_credentials, AppStoreConnectApi, ConnectError, BASE_URL};
use crate::logic::app_store_status::{product_statuses, ProductToCheck};
use crate::logic::app_store_setup::{self, create_product, default_product_id, listing_of, ProductListing};
use crate::marshaling::{ToProtoId, ToStringPurchasePeriod, ToStringPurchaseType};
use crate::models;
use crate::protos::*;
use crate::rpcs::{
    apply_app_store_plan, apply_apple_product_plan, configure_server, finish_app_store_setup, finish_apple_product, get_server_configuration,
    apply_apple_status_plan, plan_app_store_setup, plan_apple_product, plan_apple_statuses,
};
use crate::schema::market_products;
use crate::tests::factories::*;

/// An App Store Connect holding two apps and whatever was created in it.
struct FakeStore {
    apps: Mutex<Vec<Value>>,
    resources: Mutex<Vec<Value>>,
    /// `(path, body)` of every change, in order.
    changes: Mutex<Vec<(String, Value)>>,
    /// Refuses the POST to `.0` once `.1` of them have been taken, with status `.2`.
    refuse: Mutex<Option<(&'static str, usize, u16)>>,
}

impl FakeStore {
    fn new() -> Self {
        let app = |id: &str, name: &str, bundle: &str| {
            json!({"type": "apps", "id": id, "attributes": {"name": name, "bundleId": bundle, "primaryLocale": "en-GB"}})
        };
        Self {
            // The longer bundle ID comes first: Apple's filter is not promised to be exact.
            apps: Mutex::new(vec![app("9", "Rellm Beta", "org.rellm.test.beta"), app("1", "Rellm", "org.rellm.test")]),
            resources: Mutex::default(),
            changes: Mutex::default(),
            refuse: Mutex::default(),
        }
    }
    fn refusing(self, path: &'static str, after: usize, status: u16) -> Self {
        *self.refuse.lock().unwrap() = Some((path, after, status));
        self
    }
    fn posted(&self, path: &str) -> Vec<Value> {
        self.changes.lock().unwrap().iter().filter(|(p, _)| p == path).map(|(_, body)| body["data"].clone()).collect()
    }
    fn add(&self, resource: Value) {
        self.resources.lock().unwrap().push(resource);
    }
}

fn belongs_to(resource: &Value, parent: &str) -> bool {
    resource["relationships"].as_object().is_some_and(|r| r.values().any(|v| v["data"]["id"] == parent))
}

const TERRITORIES: [&str; 5] = ["AFG", "CAN", "FRA", "JPN", "USA"];

impl AppStoreConnectApi for FakeStore {
    fn get(&self, url: &str) -> Result<Value, ConnectError> {
        let path = url.strip_prefix(BASE_URL).unwrap().split('?').next().unwrap().to_string();
        let parts: Vec<&str> = path.split('/').skip(2).collect();
        // Points are priced alike here; only the US ones are asked for by price.
        let point = |id: &str, price: &str, territory: &str| {
            json!({"id": id, "attributes": {"customerPrice": price}, "relationships": {"territory": {"data": {"id": territory}}}})
        };
        let of_type = |kind: &str, parent: &str| -> Vec<Value> {
            self.resources.lock().unwrap().iter().filter(|r| r["type"] == kind && belongs_to(r, parent)).cloned().collect()
        };
        let list = match parts.as_slice() {
            ["apps"] => self.apps.lock().unwrap().clone(),
            ["territories"] => TERRITORIES.iter().map(|t| json!({"type": "territories", "id": t})).collect(),
            [_, _, "pricePoints"] => vec![point("us-1299", "12.99", "USA"), point("us-1179", "11.79", "USA"), point("us-999", "9.99", "USA")],
            ["subscriptionPricePoints", id, "equalizations"] => {
                TERRITORIES.iter().map(|t| point(&format!("{t}={id}"), "1", t)).collect()
            }
            ["apps", app, "inAppPurchasesV2"] => of_type("inAppPurchases", app),
            ["apps", app, "subscriptionGroups"] => of_type("subscriptionGroups", app),
            ["subscriptionGroups", id, "subscriptions"] => of_type("subscriptions", id),
            ["subscriptions", id, "prices"] => of_type("subscriptionPrices", id),
            ["subscriptions", id, "planAvailabilities"] => of_type("subscriptionPlanAvailabilities", id),
            ["subscriptionGroups", id, "versions"] => of_type("subscriptionGroupVersions", id),
            ["subscriptions", id, "versions"] => of_type("subscriptionVersions", id),
            ["inAppPurchases", id, "versions"] => of_type("inAppPurchaseVersions", id),
            ["subscriptionGroupVersions", id, "localizations"] => of_type("subscriptionGroupLocalizations", id),
            ["subscriptionVersions", id, "localizations"] => of_type("subscriptionLocalizations", id),
            ["inAppPurchaseVersions", id, "localizations"] => of_type("inAppPurchaseLocalizations", id),
            [_, id, one @ ("inAppPurchaseAvailability" | "iapPriceSchedule" | "appStoreReviewScreenshot")] => {
                let kind = match *one {
                    "iapPriceSchedule" => "inAppPurchasePriceSchedules",
                    "inAppPurchaseAvailability" => "inAppPurchaseAvailabilities",
                    _ => "appStoreReviewScreenshots",
                };
                let found = of_type(kind, id).first().cloned();
                return found.map(|r| json!({"data": r})).ok_or(ConnectError::Status(404, String::new()));
            }
            ["inAppPurchasePriceSchedules", id, "manualPrices"] => {
                // What was posted has its prices in `included`, which the fake doesn't keep: a price added by itself stands in.
                let own = of_type("inAppPurchasePrices", id);
                if own.is_empty() { vec![json!({"id": "price"})] } else { own }
            }
            ["inAppPurchasePriceSchedules", id, "automaticPrices"] => of_type("automaticPrices", id),
            other => panic!("unexpected GET {other:?}"),
        };
        let included = match url.split_once('?').map(|(_, query)| query).unwrap_or_default() {
            query if query.contains("include=subscriptions") => {
                self.resources.lock().unwrap().iter().filter(|r| r["type"] == "subscriptions" && r["hidden"].is_null()).cloned().collect()
            }
            query if query.contains("PricePoint") => {
                vec![point("us-1299", "12.99", "USA"), point("us-1179", "11.79", "USA"), point("us-999", "9.99", "USA")]
            }
            _ => vec![],
        };
        // `filter[territory]`, as the prices are asked for.
        let list: Vec<Value> = if url.contains("territory%5D=USA") && !url.contains("pricePoints") {
            list.into_iter().filter(|r| r["relationships"]["territory"]["data"]["id"] == "USA").collect()
        } else {
            list
        };
        Ok(json!({"data": list, "included": included}))
    }

    fn post(&self, path: &str, body: &Value) -> Result<Value, ConnectError> {
        // Counted and added under one lock: prices are posted from several threads.
        let mut changes = self.changes.lock().unwrap();
        let taken = changes.iter().filter(|(posted, _)| posted == path).count();
        if let Some((refused, after, status)) = *self.refuse.lock().unwrap() {
            if refused == path && taken >= after {
                return Err(ConnectError::Status(status, "ENTITY_ERROR: No.".to_string()));
            }
        }
        changes.push((path.to_string(), body.clone()));
        drop(changes);
        let mut resource = body["data"].clone();
        let kind = resource["type"].as_str().unwrap().to_string();
        assert_eq!(path.rsplit('/').next().unwrap(), kind, "a resource is posted to its own collection");
        let mut resources = self.resources.lock().unwrap();
        resource["id"] = json!(format!("{kind}-{}", resources.len()));
        if kind.ends_with("Versions") {
            resource["attributes"] = json!({"state": "PREPARE_FOR_SUBMISSION"});
        }
        resources.push(resource.clone());
        Ok(json!({"data": resource}))
    }

    fn patch(&self, path: &str, body: &Value) -> Result<Value, ConnectError> {
        self.changes.lock().unwrap().push((path.to_string(), body.clone()));
        let id = path.strip_prefix("/v1/apps/").expect("only apps are patched");
        let mut apps = self.apps.lock().unwrap();
        let app = apps.iter_mut().find(|a| a["id"] == id).ok_or(ConnectError::Status(404, String::new()))?;
        for (name, value) in body["data"]["attributes"].as_object().unwrap() {
            app["attributes"][name] = value.clone();
        }
        Ok(json!({"data": app}))
    }
}

fn listing(period: PurchasePeriod) -> ProductListing {
    ProductListing {
        apple_product_id: "org.rellm.test.site.7".into(),
        period,
        reference_name: "10GB Media Storage monthly (7)".into(),
        display_name: "10GB Media Storage".into(),
        description: "More room".into(),
        requested_cents: 1100,
    }
}

fn cdn(backend: &str, frontend: &str) -> ExternalCdnConfig {
    ExternalCdnConfig { backend_host: backend.into(), frontend_host: frontend.into(), ..Default::default() }
}

const HERE: &str = "https://backend.rellm.test-site.org/webhooks/apple";

#[test]
fn notifications_go_to_the_servers_public_backend_host() {
    let url = |c: Option<&ExternalCdnConfig>, host: Option<&str>| app_store_setup::notification_url(c, host);
    let both = cdn("Backend.rellm.org", "rellm.org");
    assert_eq!(url(Some(&both), Some("rellm.org")).as_deref(), Some("https://backend.rellm.org/webhooks/apple"));
    assert_eq!(url(Some(&cdn("", "rellm.org")), None).as_deref(), Some("https://rellm.org/webhooks/apple"));
    assert_eq!(url(None, Some("oakcity.social:443")).as_deref(), Some("https://oakcity.social/webhooks/apple"));
    for unreachable in ["localhost", "localhost:8000", "192.168.1.5", "10.0.0.1:80", "[::1]:80", "server.local", "db", "a_b.org", ""] {
        assert_eq!(url(None, Some(unreachable)), None, "{unreachable}");
    }
    assert_eq!(url(None, None), None);
}

#[test]
fn the_apps_notifications_are_pointed_here_for_both_environments() {
    let store = FakeStore::new();
    let apps = app_store_setup::point_notifications_here(&store, "org.rellm.test", HERE, false).unwrap();
    let app = apps.iter().find(|a| a.app_id == "1").unwrap();
    assert_eq!((app.notification_url.as_str(), app.sandbox_notification_url.as_str()), (HERE, HERE));
    let changes = store.changes.lock().unwrap().clone();
    assert_eq!(changes.len(), 1);
    assert_eq!(changes[0].0, "/v1/apps/1");
    let sent = &changes[0].1["data"]["attributes"];
    assert_eq!((&sent["subscriptionStatusUrlVersion"], &sent["subscriptionStatusUrlVersionForSandbox"]), (&json!("V2"), &json!("V2")));
    // Again is fine: the address is this server's own.
    assert!(app_store_setup::point_notifications_here(&store, "org.rellm.test", HERE, false).is_ok());
    assert_eq!(
        app_store_setup::point_notifications_here(&store, "org.rellm.none", HERE, false).unwrap_err().message(),
        "app_store_app_not_found"
    );
}

#[test]
fn another_servers_notifications_are_only_replaced_when_asked_to() {
    for attribute in ["subscriptionStatusUrl", "subscriptionStatusUrlForSandbox"] {
        let store = FakeStore::new();
        store.apps.lock().unwrap()[1]["attributes"][attribute] = json!("https://other.example/webhooks/apple");
        let e = app_store_setup::point_notifications_here(&store, "org.rellm.test", HERE, false).unwrap_err();
        assert_eq!(e.message(), "app_store_notification_url_in_use");
        assert!(store.changes.lock().unwrap().is_empty());
        assert!(app_store_setup::point_notifications_here(&store, "org.rellm.test", HERE, true).is_ok());
        assert_eq!(store.apps.lock().unwrap()[1]["attributes"][attribute], HERE);
    }
}

#[test]
fn a_subscription_is_created_complete_in_a_group_of_its_own() {
    let store = FakeStore::new();
    let made = create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap();
    assert_eq!((made.app_id.as_str(), made.already_existed, made.price), ("1", false, Some(1179)));

    let groups = store.posted("/v1/subscriptionGroups");
    assert_eq!(groups.len(), 1);
    assert_eq!(groups[0]["attributes"]["referenceName"], "org.rellm.test.site.7");
    assert_eq!(groups[0]["relationships"]["app"]["data"]["id"], "1");
    let subscription = &store.posted("/v1/subscriptions")[0];
    assert_eq!(subscription["attributes"]["productId"], "org.rellm.test.site.7");
    assert_eq!(subscription["attributes"]["subscriptionPeriod"], "ONE_MONTH");
    // Named in the app's own language, the group and the subscription both.
    let names = [&store.posted("/v2/subscriptionGroupLocalizations")[0], &store.posted("/v2/subscriptionLocalizations")[0]].map(|l| l["attributes"].clone());
    assert_eq!(names[0], json!({"locale": "en-GB", "name": "10GB Media Storage"}));
    assert_eq!(names[1], json!({"locale": "en-GB", "name": "10GB Media Storage", "description": "More room"}));
    let availability = &store.posted("/v1/subscriptionPlanAvailabilities")[0];
    assert_eq!(availability["attributes"], json!({"availableInNewTerritories": true, "planType": "UPFRONT"}));
    assert_eq!(availability["relationships"]["availableTerritories"]["data"].as_array().unwrap().len(), TERRITORIES.len());
    // One price per territory, each a point equated with the US one.
    let mut prices: Vec<(String, String)> = store
        .posted("/v1/subscriptionPrices")
        .iter()
        .map(|p| {
            let id = |r: &str| p["relationships"][r]["data"]["id"].as_str().unwrap().to_string();
            (id("territory"), id("subscriptionPricePoint"))
        })
        .collect();
    assert_eq!(prices[0], ("USA".to_string(), "us-1179".to_string()), "the base price comes first");
    prices.sort();
    let expected: Vec<(String, String)> = TERRITORIES
        .iter()
        .map(|t| (t.to_string(), if *t == "USA" { "us-1179".to_string() } else { format!("{t}=us-1179") }))
        .collect();
    assert_eq!(prices, expected);
}

#[test]
fn creating_a_product_again_changes_nothing() {
    for period in [PurchasePeriod::Annual, PurchasePeriod::Indefinite] {
        let store = FakeStore::new();
        create_product(&store, "org.rellm.test", &listing(period)).unwrap();
        let before = store.changes.lock().unwrap().len();
        let again = create_product(&store, "org.rellm.test", &listing(period)).unwrap();
        assert_eq!((again.already_existed, again.price), (true, None));
        assert_eq!(store.changes.lock().unwrap().len(), before);
    }
}

#[test]
fn a_creation_that_failed_at_any_step_is_finished_by_the_next() {
    let steps = [
        ("/v1/subscriptionGroups", 0),
        ("/v1/subscriptions", 0),
        ("/v1/subscriptionGroupVersions", 0),
        ("/v2/subscriptionGroupLocalizations", 0),
        ("/v1/subscriptionVersions", 0),
        ("/v2/subscriptionLocalizations", 0),
        ("/v1/subscriptionPlanAvailabilities", 0),
        ("/v1/subscriptionPrices", 0),
        ("/v1/subscriptionPrices", 1),
        ("/v1/subscriptionPrices", 3),
    ];
    for (path, after) in steps {
        let store = FakeStore::new().refusing(path, after, 409);
        let e = create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap_err();
        assert!(e.message().starts_with("app_store_connect_rejected:") && e.message().ends_with(":409 ENTITY_ERROR: No."), "{path}: {}", e.message());
        *store.refuse.lock().unwrap() = None;
        create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap();
        for once in [
            "/v1/subscriptionGroups",
            "/v1/subscriptions",
            "/v2/subscriptionGroupLocalizations",
            "/v2/subscriptionLocalizations",
            "/v1/subscriptionPlanAvailabilities",
        ] {
            assert_eq!(store.posted(once).len(), 1, "{once} after a failure at {path}");
        }
        assert_eq!(store.posted("/v1/subscriptionPrices").len(), TERRITORIES.len(), "after a failure at {path}");
    }
    let busy = FakeStore::new().refusing("/v1/subscriptionPrices", 2, 429);
    let e = create_product(&busy, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap_err();
    assert_eq!((e.code(), e.message()), (tonic::Code::Unavailable, "app_store_connect_busy"));
}

#[test]
fn missing_prices_follow_the_us_price_that_is_there() {
    let store = FakeStore::new().refusing("/v1/subscriptionPrices", 1, 409);
    create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap_err();
    *store.refuse.lock().unwrap() = None;
    // Since then: a price of old that earlier subscribers keep, one still to come, and a dearer Market price.
    let id = store.resources.lock().unwrap().iter().find(|r| r["type"] == "subscriptions").unwrap()["id"].clone();
    for (point, attributes) in [("us-999", json!({"startDate": "2020-01-01", "preserved": true})), ("us-1299", json!({"startDate": "2999-01-01"}))] {
        store.add(json!({"type": "subscriptionPrices", "id": point, "attributes": attributes, "relationships": {
            "subscription": {"data": {"id": id}},
            "territory": {"data": {"id": "USA"}},
            "subscriptionPricePoint": {"data": {"id": point}},
        }}));
    }
    let dearer = ProductListing { requested_cents: 1250, ..listing(PurchasePeriod::Monthly) };
    assert_eq!(create_product(&store, "org.rellm.test", &dearer).unwrap().price, None, "the US price is left alone");
    let posted = store.posted("/v1/subscriptionPrices");
    assert_eq!(posted.len(), TERRITORIES.len());
    for price in &posted[1..] {
        let point = price["relationships"]["subscriptionPricePoint"]["data"]["id"].as_str().unwrap();
        assert!(point.ends_with("=us-1179"), "{point}");
    }
}

#[test]
fn a_one_time_product_is_a_non_consumable_with_one_base_price() {
    let store = FakeStore::new();
    let made = create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Indefinite)).unwrap();
    assert_eq!((made.already_existed, made.price), (false, Some(1179)));
    let purchase = &store.posted("/v2/inAppPurchases")[0];
    assert_eq!(purchase["attributes"]["inAppPurchaseType"], "NON_CONSUMABLE");
    assert_eq!(store.posted("/v2/inAppPurchaseLocalizations")[0]["attributes"]["description"], "More room");
    assert_eq!(store.posted("/v1/inAppPurchaseAvailabilities")[0]["relationships"]["availableTerritories"]["data"].as_array().unwrap().len(), 5);
    let schedule = &store.posted("/v1/inAppPurchasePriceSchedules")[0];
    assert_eq!(schedule["relationships"]["baseTerritory"]["data"]["id"], "USA");
    assert!(store.posted("/v1/subscriptionGroups").is_empty());
}

#[test]
fn a_product_of_another_kind_or_length_under_the_same_id_is_left_alone() {
    let store = FakeStore::new();
    create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap();
    let before = store.changes.lock().unwrap().len();
    for other in [PurchasePeriod::Annual, PurchasePeriod::Indefinite] {
        assert_eq!(create_product(&store, "org.rellm.test", &listing(other)).unwrap_err().message(), "app_store_product_mismatch");
    }
    assert_eq!(store.changes.lock().unwrap().len(), before);

    let once = FakeStore::new();
    create_product(&once, "org.rellm.test", &listing(PurchasePeriod::Indefinite)).unwrap();
    assert_eq!(create_product(&once, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap_err().message(), "app_store_product_mismatch");
}

#[test]
fn a_product_app_review_already_has_keeps_its_name() {
    let store = FakeStore::new();
    store.add(json!({"type": "inAppPurchases", "id": "iap", "relationships": {"app": {"data": {"id": "1"}}},
        "attributes": {"productId": "org.rellm.test.site.7", "inAppPurchaseType": "NON_CONSUMABLE"}}));
    store.add(json!({"type": "inAppPurchaseVersions", "id": "v", "relationships": {"inAppPurchase": {"data": {"id": "iap"}}},
        "attributes": {"state": "APPROVED"}}));
    let made = create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Indefinite)).unwrap();
    assert!(made.already_existed);
    assert!(store.posted("/v1/inAppPurchaseVersions").is_empty() && store.posted("/v2/inAppPurchaseLocalizations").is_empty());
}

#[test]
fn listings_fit_what_apple_takes() {
    let product = |details: market_product::Details| MarketProduct {
        id: "Ab3".into(),
        amount: 999,
        currency: 840,
        period: PurchasePeriod::Annual as i32,
        details: Some(details),
        ..Default::default()
    };
    let storage = listing_of(
        &product(market_product::Details::MediaStorageSubscriptionDetails(MediaStorageSubscriptionDetails {
            allocation_bytes: 10 * 1024 * 1024 * 1024,
            ..Default::default()
        })),
        "org.x.7",
    );
    assert_eq!((storage.display_name.as_str(), storage.reference_name.as_str()), ("10GB Media Storage", "10GB Media Storage yearly (Ab3)"));
    assert_eq!((storage.apple_product_id.as_str(), storage.requested_cents), ("org.x.7", 1179));

    let named = |name: &str| {
        let details = PermissionsAccessSubscriptionDetails { name: name.into(), ..Default::default() };
        listing_of(&product(market_product::Details::PermissionsAccessSubscriptionDetails(details)), "d").display_name
    };
    assert_eq!(named("Sync Events and Posts to Facebook Pages"), "Sync Events and Posts to");
    assert_eq!(named("🎉 <b>Café</b>\nAccess"), "b Caf /b Access");
    assert_eq!(named("🎉"), "Market Product");
    assert_eq!(named(&"x".repeat(50)).len(), 30);

    assert_eq!(default_product_id("org.rellm.oakcity", "oakcity.social", "Ab3"), "org.rellm.oakcity.oakcity.social.Ab3");
    // Apple refuses hyphens (`ENTITY_ERROR.ATTRIBUTE.INVALID`), which bundle IDs and hosts may have.
    assert_eq!(default_product_id("org.my-app", "my-site.example:8000", "Ab3"), "org.my_app.my_site.example_8000.Ab3");
    let long = default_product_id(&"b".repeat(90), "rellm.org", "Ab3");
    assert!(long.len() == 100 && long.ends_with(".Ab3"));
}

fn admin(conn: &mut crate::db_connection::PgPooledConnection, name: &str) -> models::User {
    let user = create_user(conn, name);
    grant_permissions(conn, &user, vec![Permission::Admin])
}

fn save_key(conn: &mut crate::db_connection::PgPooledConnection) {
    let body = BASE64_STANDARD.encode(crate::web_push::test_key::p256_pkcs8());
    save_connect_credentials("issuer", "KEY0000001", &format!("-----BEGIN PRIVATE KEY-----\n{body}\n-----END PRIVATE KEY-----"), conn).unwrap();
}

#[test]
fn an_admin_connects_the_server_to_its_app() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        configure_market(conn, true);
        let (admin, user) = (admin(conn, "app_setup_admin"), create_user(conn, "app_setup_user"));
        let choose = |bundle: &str| SetUpAppStoreRequest { bundle_id: bundle.into(), replace_notification_url: false };
        let refused = |r: Result<_, tonic::Status>| r.map(|_: crate::rpcs::AppStorePlan| ()).unwrap_err().message().to_string();
        let host = Some("site.example.org");
        assert_eq!(refused(plan_app_store_setup(&choose(""), host, &user, conn)), "permission_ADMIN_required");
        assert_eq!(refused(plan_app_store_setup(&choose(""), host, &admin, conn)), "app_store_connect_not_configured");
        save_key(conn);
        let mut config = get_server_configuration((), &Some(&admin), conn)?;
        config.external_cdn_config = None;
        configure_server(config, &admin, conn)?;
        assert_eq!(refused(plan_app_store_setup(&choose("org.rellm.test"), Some("localhost"), &admin, conn)), "app_store_needs_public_host");

        // Listing changes nothing, and works from anywhere.
        let store = FakeStore::new();
        let listed = apply_app_store_plan(&plan_app_store_setup(&choose(""), Some("localhost"), &admin, conn)?, &store)?;
        let listed = finish_app_store_setup(listed, &admin, conn)?;
        assert_eq!((listed.apps.len(), listed.configured_bundle_id.as_str()), (2, ""));
        assert!(store.changes.lock().unwrap().is_empty());
        let apple = |conn: &mut _| get_server_configuration((), &None, conn).unwrap().market_settings.unwrap().apple_config;
        assert!(apple(conn).is_none_or(|a| !a.apple_enabled));

        let done = apply_app_store_plan(&plan_app_store_setup(&choose(" org.rellm.test "), host, &admin, conn)?, &store)?;
        assert_eq!(done.notification_url, "https://site.example.org/webhooks/apple");
        finish_app_store_setup(done, &admin, conn)?;
        let saved = apple(conn).unwrap();
        assert!(saved.apple_enabled && !saved.apple_allow_sandbox);
        assert_eq!((saved.apple_bundle_id.as_str(), saved.apple_app_id.as_str()), ("org.rellm.test", "1"));
        // The rest of the Market's settings, and the key, are as they were.
        assert!(get_server_configuration((), &None, conn)?.market_settings.unwrap().enabled);
        assert!(crate::logic::app_store_connect::server_connect_credentials(conn).is_some());

        // Typing another bundle ID drops the first one's app ID.
        let mut config = get_server_configuration((), &Some(&admin), conn)?;
        config.market_settings.as_mut().unwrap().apple_config.as_mut().unwrap().apple_bundle_id = "org.rellm.other".into();
        configure_server(config, &admin, conn)?;
        assert_eq!(apple(conn).unwrap().apple_app_id, "");
        Ok(())
    });
}

fn product(conn: &mut crate::db_connection::PgPooledConnection, currency: i32) -> models::MarketProduct {
    let details = MediaStorageSubscriptionDetails { allocation_bytes: 1024 * 1024 * 1024, ..Default::default() };
    diesel::insert_into(market_products::table)
        .values(&models::NewMarketProduct {
            product_type: PurchaseType::MediaStorage.to_string_purchase_type(),
            period: PurchasePeriod::Monthly.to_string_purchase_period(),
            amount: 999,
            currency,
            details: serde_json::to_value(details).unwrap(),
            available_count: 0,
        })
        .get_result(conn)
        .unwrap()
}

#[test]
fn an_admin_creates_a_products_in_app_purchase() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        configure_market(conn, true);
        let (admin, user) = (admin(conn, "app_product_admin"), create_user(conn, "app_product_user"));
        let (dollars, euros) = (product(conn, 840), product(conn, 978));
        let asking = |p: &models::MarketProduct| CreateAppleProductRequest { market_product_id: p.id.to_proto_id() };
        let refused = |r: Result<_, tonic::Status>| r.map(|_: crate::rpcs::AppleProductPlan| ()).unwrap_err().message().to_string();
        let host = Some("site.example.org");
        assert_eq!(refused(plan_apple_product(&asking(&dollars), host, &user, conn)), "permission_ADMIN_required");
        assert_eq!(refused(plan_apple_product(&asking(&dollars), host, &admin, conn)), "apple_not_configured");
        configure_apple(conn, "org.rellm.test", false);
        assert_eq!(refused(plan_apple_product(&asking(&dollars), host, &admin, conn)), "app_store_connect_not_configured");
        save_key(conn);
        assert_eq!(refused(plan_apple_product(&asking(&euros), host, &admin, conn)), "apple_price_needs_usd");
        let mut config = get_server_configuration((), &Some(&admin), conn)?;
        config.external_cdn_config = Some(cdn("backend.example.org", "example.org"));
        configure_server(config, &admin, conn)?;

        let store = FakeStore::new();
        let plan = plan_apple_product(&asking(&dollars), host, &admin, conn)?;
        let created = apply_apple_product_plan(&plan, &store)?;
        let response = finish_apple_product(&plan, created.clone(), conn)?;
        let id = format!("org.rellm.test.example.org.{}", dollars.id.to_proto_id());
        let saved = response.market_product.unwrap();
        assert_eq!((saved.apple_product_id.as_str(), saved.apple_amount), (id.as_str(), 1179));
        assert_eq!((response.app_id.as_str(), response.price, response.requested_price), ("1", 1179, 1179));
        assert!(response.is_subscription && !response.already_existed);

        // Again keeps the ID it has, and finds everything there.
        let plan_again = plan_apple_product(&asking(&dollars), host, &admin, conn)?;
        let again = apply_apple_product_plan(&plan_again, &store)?;
        let again = finish_apple_product(&plan_again, again, conn)?;
        assert_eq!((again.already_existed, again.price), (true, 0));
        // The first plan is out of date by now: an ID given meanwhile isn't overwritten.
        assert_eq!(finish_apple_product(&plan, created, conn).unwrap_err().message(), "apple_product_id_changed");
        Ok(())
    });
}

fn to_check(id: &str, is_subscription: bool) -> ProductToCheck {
    ProductToCheck { market_product_id: format!("m-{id}"), apple_product_id: id.into(), is_subscription }
}

/// Adds a resource of `kind` belonging to `parent`.
fn child(store: &FakeStore, kind: &str, id: &str, parent: &str, attributes: Value, others: Value) {
    let mut relationships = json!({"parent": {"data": {"id": parent}}});
    for (name, other) in others.as_object().unwrap() {
        relationships[name] = json!({"data": {"id": other}});
    }
    store.add(json!({"type": kind, "id": id, "attributes": attributes, "relationships": relationships}));
}

#[test]
fn a_subscriptions_status_says_what_it_lacks_and_costs() {
    let store = FakeStore::new();
    create_product(&store, "org.rellm.test", &listing(PurchasePeriod::Monthly)).unwrap();
    let subscription = |change: &dyn Fn(&mut Value)| -> String {
        let mut resources = store.resources.lock().unwrap();
        let found = resources.iter_mut().find(|r| r["type"] == "subscriptions").unwrap();
        change(found);
        found["id"].as_str().unwrap().to_string()
    };
    let id = subscription(&|s| s["attributes"]["state"] = json!("MISSING_METADATA"));
    let changes = store.changes.lock().unwrap().len();
    let check = || product_statuses(&store, "org.rellm.test", &[to_check("org.rellm.test.none", true), to_check("org.rellm.test.site.7", true)]).unwrap();
    let statuses = check();
    assert_eq!((statuses[0].state.as_str(), statuses[0].price), ("", None), "one Apple doesn't have");
    assert_eq!(statuses[1].market_product_id, "m-org.rellm.test.site.7");
    assert_eq!((statuses[1].state.as_str(), statuses[1].has_review_screenshot, statuses[1].price), ("MISSING_METADATA", Some(false), Some(1179)));
    assert_eq!(store.changes.lock().unwrap().len(), changes, "looking changes nothing");

    child(&store, "appStoreReviewScreenshots", "shot", &id, json!({}), json!({}));
    assert_eq!(check()[1].has_review_screenshot, Some(true));

    // Neither what earlier subscribers keep paying nor a price still to come is today's; a later one that has begun is.
    let price = |name: &str, point: &str, attributes: Value| {
        child(&store, "subscriptionPrices", name, &id, attributes, json!({"territory": "USA", "subscriptionPricePoint": point}));
    };
    price("kept", "us-999", json!({"startDate": "2021-01-01", "preserved": true}));
    price("coming", "us-999", json!({"startDate": "2999-01-01"}));
    let status = check().remove(1);
    assert_eq!((status.price, status.next_price, status.next_price_starts.as_deref()), (Some(1179), Some(999), Some("2999-01-01")));
    price("begun", "us-1299", json!({"startDate": "2020-01-01"}));
    // Found all the same when its group's list left it out.
    subscription(&|s| {
        s["attributes"]["state"] = json!("APPROVED");
        s["hidden"] = json!(true);
    });
    let status = check().remove(1);
    assert_eq!((status.state.as_str(), status.has_review_screenshot, status.price), ("APPROVED", None, Some(1299)));
}

#[test]
fn a_one_time_products_status_has_its_us_price() {
    let store = FakeStore::new();
    let attributes = json!({"productId": "once", "inAppPurchaseType": "NON_CONSUMABLE", "state": "READY_TO_SUBMIT"});
    child(&store, "inAppPurchases", "iap", "1", attributes, json!({}));
    let status = || product_statuses(&store, "org.rellm.test", &[to_check("once", false)]).unwrap().remove(0);
    let price = || status().price;
    assert_eq!(price(), None);
    child(&store, "inAppPurchasePriceSchedules", "schedule", "iap", json!({}), json!({}));
    let add = |kind: &str, point: &str, attributes: Value| {
        child(&store, kind, point, "schedule", attributes, json!({"territory": "USA", "inAppPurchasePricePoint": point}));
    };
    // Priced from another country, then for a while by hand, then by hand for good.
    add("automaticPrices", "us-999", json!({}));
    assert_eq!(price(), Some(999));
    add("inAppPurchasePrices", "us-1299", json!({"startDate": "2020-01-01", "endDate": "2021-01-01"}));
    assert_eq!(price(), Some(999));
    // One by hand still to come isn't today's price: the one Apple derives is, until then.
    add("inAppPurchasePrices", "us-1299", json!({"startDate": "2999-01-01"}));
    assert_eq!((price(), status().next_price, status().next_price_starts.as_deref()), (Some(999), Some(1299), Some("2999-01-01")));
    // One by hand for now: then Apple's again, until that later one.
    add("inAppPurchasePrices", "us-1179", json!({"startDate": "2020-01-01", "endDate": "2998-01-01"}));
    assert_eq!((price(), status().next_price, status().next_price_starts.as_deref()), (Some(1179), Some(999), Some("2998-01-01")));
    add("inAppPurchasePrices", "us-1179", json!({"startDate": "2021-01-01"}));
    assert_eq!(price(), Some(1179));
    // A subscription's ID isn't a one-time product's.
    assert_eq!(product_statuses(&store, "org.rellm.test", &[to_check("once", true)]).unwrap()[0].state, "");
    assert_eq!(product_statuses(&store, "org.rellm.none", &[to_check("once", false)]).unwrap_err().message(), "app_store_app_not_found");
}

#[test]
fn only_an_admin_sees_app_store_statuses() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        configure_market(conn, true);
        let (admin, user) = (admin(conn, "app_status_admin"), create_user(conn, "app_status_user"));
        let refused = |r: Result<_, tonic::Status>| r.map(|_: crate::rpcs::AppleStatusPlan| ()).unwrap_err().message().to_string();
        assert_eq!(refused(plan_apple_statuses(&user, conn)), "permission_ADMIN_required");
        assert_eq!(refused(plan_apple_statuses(&admin, conn)), "apple_not_configured");
        configure_apple(conn, "org.rellm.test", false);
        assert_eq!(refused(plan_apple_statuses(&admin, conn)), "app_store_connect_not_configured");
        save_key(conn);
        diesel::update(market_products::table).set(market_products::apple_product_id.eq(None::<String>)).execute(conn).unwrap();
        // None is in the App Store: nothing to ask Apple.
        product(conn, 840);
        let sold = product(conn, 840);
        assert!(apply_apple_status_plan(&plan_apple_statuses(&admin, conn)?, &FakeStore::new())?.statuses.is_empty());
        diesel::update(market_products::table.find(sold.id))
            .set((market_products::apple_product_id.eq("org.rellm.test.sold"), market_products::delisted_at.eq(diesel::dsl::now)))
            .execute(conn)
            .unwrap();
        let statuses = apply_apple_status_plan(&plan_apple_statuses(&admin, conn)?, &FakeStore::new())?.statuses;
        assert_eq!(statuses.len(), 1);
        assert_eq!((statuses[0].market_product_id.clone(), statuses[0].state.as_str()), (sold.id.to_proto_id(), ""));
        Ok(())
    });
}
