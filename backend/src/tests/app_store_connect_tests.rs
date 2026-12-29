//! Specs for setting App Store prices through the App Store Connect API (`logic::market::app_store_connect`,
//! `rpcs::market::sync_apple_price`, the credentials in `ConfigureServer`/`GetServerConfiguration`). Apple's servers aren't
//! reachable from specs, so the API is a fake that answers by URL and records what was posted; the request shapes are as
//! documented by Apple but have never met the real service.

use std::sync::Mutex;
use std::time::{Duration, UNIX_EPOCH};

use base64::prelude::{BASE64_STANDARD, BASE64_URL_SAFE_NO_PAD};
use base64::Engine;
use diesel::*;
use ring::signature::{KeyPair, UnparsedPublicKey, ECDSA_P256_SHA256_FIXED};
use serde_json::{json, Value};
use tonic::Code;

use crate::logic::app_store_connect::{
    self, bearer_token, cents_of, is_apple_url, save_connect_credentials, server_connect_credentials, AppStoreConnectApi, ConnectCredentials,
    ConnectError,
};
use crate::marshaling::ToProtoId;
use crate::models;
use crate::protos::*;
use crate::rpcs::{apply_price_plan, configure_server, get_server_configuration, plan_apple_price};
use crate::schema::market_products;
use crate::tests::factories::*;

/// A throwaway P-256 key the specs generate (`web_push::test_key`), as a `.p8`'s PEM text.

fn pem() -> String {
    let body = BASE64_STANDARD.encode(crate::web_push::test_key::p256_pkcs8());
    let lines: Vec<String> = body.as_bytes().chunks(64).map(|c| String::from_utf8_lossy(c).to_string()).collect();
    format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"))
}

fn credentials() -> ConnectCredentials {
    ConnectCredentials { issuer_id: "69a6de70-0000-0000-0000-000000000000".into(), key_id: "2X9R4HXF34".into(), private_key: pem() }
}

/// Answers a `GET` with the first canned response whose pattern the URL contains; records every `POST`.
#[derive(Default)]
struct FakeApi {
    answers: Vec<(String, Result<Value, ConnectError>)>,
    gets: Mutex<Vec<String>>,
    posts: Mutex<Vec<(String, Value)>>,
}

impl FakeApi {
    fn answer(mut self, pattern: &str, response: Value) -> Self {
        self.answers.push((pattern.to_string(), Ok(response)));
        self
    }
    fn fail(mut self, pattern: &str, error: ConnectError) -> Self {
        self.answers.push((pattern.to_string(), Err(error)));
        self
    }
}

impl AppStoreConnectApi for FakeApi {
    fn get(&self, url: &str) -> Result<Value, ConnectError> {
        self.gets.lock().unwrap().push(url.to_string());
        self.answers.iter().find(|(pattern, _)| url.contains(pattern)).map(|(_, r)| r.clone()).unwrap_or(Ok(json!({"data": []})))
    }
    fn post(&self, path: &str, body: &Value) -> Result<Value, ConnectError> {
        self.posts.lock().unwrap().push((path.to_string(), body.clone()));
        Ok(json!({}))
    }
    fn patch(&self, _path: &str, _body: &Value) -> Result<Value, ConnectError> {
        unreachable!("setting a price patches nothing")
    }
}

fn points(prices: &[(&str, &str)]) -> Value {
    json!({"data": prices.iter().map(|(id, p)| json!({"id": id, "attributes": {"customerPrice": p}})).collect::<Vec<_>>()})
}

fn app_found() -> FakeApi {
    FakeApi::default().answer("/v1/apps?", json!({"data": [{"id": "app1"}]}))
}

/// Answers for an app with one subscription group holding two subscriptions.
fn with_subscription_catalog(api: FakeApi) -> FakeApi {
    api.answer("/v1/apps/app1/subscriptionGroups", json!({"data": [{"id": "group1"}]})).answer(
        "/v1/subscriptionGroups/group1/subscriptions",
        json!({"data": [
            {"type": "subscriptions", "id": "other", "attributes": {"productId": "org.rellm.other"}},
            {"type": "subscriptions", "id": "sub1", "attributes": {"productId": "org.rellm.monthly"}},
        ]}),
    )
}

#[test]
fn prices_are_read_as_exact_cents() {
    assert_eq!(cents_of("9.99"), Some(999));
    assert_eq!(cents_of("10"), Some(1000));
    assert_eq!(cents_of("0.5"), Some(50));
    assert_eq!(cents_of("0.05"), Some(5));
    assert_eq!(cents_of(".99"), Some(99));
    assert_eq!(cents_of(" 1.10 "), Some(110));
    for bad in ["", ".", "1.234", "-1", "1,50", "abc", "1.2.3"] {
        assert_eq!(cents_of(bad), None, "{bad:?}");
    }
}

#[test]
fn the_bearer_token_is_an_es256_jwt_apple_would_accept() {
    let now = UNIX_EPOCH + Duration::from_secs(1_800_000_000);
    let token = bearer_token(&credentials(), now).unwrap();
    let parts: Vec<&str> = token.split('.').collect();
    assert_eq!(parts.len(), 3);
    let decode = |s: &str| -> Value { serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(s).unwrap()).unwrap() };
    let header = decode(parts[0]);
    assert_eq!(header["alg"], "ES256");
    assert_eq!(header["kid"], "2X9R4HXF34");
    assert_eq!(header["typ"], "JWT");
    let payload = decode(parts[1]);
    assert_eq!(payload["iss"], "69a6de70-0000-0000-0000-000000000000");
    assert_eq!(payload["aud"], "appstoreconnect-v1");
    assert_eq!(payload["iat"], 1_800_000_000u64);
    // Apple refuses a token valid for more than 20 minutes.
    let lifetime = payload["exp"].as_u64().unwrap() - payload["iat"].as_u64().unwrap();
    assert!(lifetime > 0 && lifetime <= 20 * 60);
    // And the signature is the key's.
    let rng = ring::rand::SystemRandom::new();
    let key = ring::signature::EcdsaKeyPair::from_pkcs8(&ring::signature::ECDSA_P256_SHA256_FIXED_SIGNING, &crate::web_push::test_key::p256_pkcs8(), &rng).unwrap();
    let signature = BASE64_URL_SAFE_NO_PAD.decode(parts[2]).unwrap();
    UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, key.public_key().as_ref())
        .verify(format!("{}.{}", parts[0], parts[1]).as_bytes(), &signature)
        .expect("signed by the configured key");

    let bad = ConnectCredentials { private_key: "not a key".into(), ..credentials() };
    assert_eq!(bearer_token(&bad, now).unwrap_err().message(), "app_store_connect_key_invalid");
}

#[test]
fn a_subscription_gets_the_cheapest_price_point_at_or_above_the_request() {
    let api = with_subscription_catalog(app_found()).answer(
        "/v1/subscriptions/sub1/pricePoints",
        points(&[("p499", "4.99"), ("p1499", "14.99"), ("p1179", "11.79"), ("p999", "9.99")]),
    );
    let set = app_store_connect::set_price(&api, "org.rellm.test", "org.rellm.monthly", true, 1179).unwrap();
    assert_eq!((set.price, set.is_subscription), (1179, true));
    // Territory and bundle are filtered server-side, and the other subscription isn't touched.
    let gets = api.gets.lock().unwrap();
    assert!(gets[0].contains("filter%5BbundleId%5D=org.rellm.test"), "{}", gets[0]);
    assert!(gets.iter().any(|u| u.contains("pricePoints") && u.contains("filter%5Bterritory%5D=USA")));
    let posts = api.posts.lock().unwrap();
    assert_eq!(posts.len(), 1);
    assert_eq!(posts[0].0, "/v1/subscriptionPrices");
    let data = &posts[0].1["data"];
    assert_eq!(data["type"], "subscriptionPrices");
    assert_eq!(data["attributes"]["preserveCurrentPrice"], true);
    assert_eq!(data["relationships"]["subscription"]["data"]["id"], "sub1");
    assert_eq!(data["relationships"]["subscriptionPricePoint"]["data"]["id"], "p1179");
    assert_eq!(data["relationships"]["territory"]["data"]["id"], "USA");
}

#[test]
fn a_request_between_price_points_rounds_up_and_one_above_them_all_is_refused() {
    let make = || {
        with_subscription_catalog(app_found()).answer("/v1/subscriptions/sub1/pricePoints", points(&[("p999", "9.99"), ("p1499", "14.99")]))
    };
    let api = make();
    assert_eq!(app_store_connect::set_price(&api, "b", "org.rellm.monthly", true, 1000).unwrap().price, 1499);
    let api = make();
    let refused = app_store_connect::set_price(&api, "b", "org.rellm.monthly", true, 1500).unwrap_err();
    assert_eq!((refused.code(), refused.message()), (Code::FailedPrecondition, "app_store_price_unavailable"));
    assert!(api.posts.lock().unwrap().is_empty(), "nothing is posted when no price point fits");
}

#[test]
fn price_points_are_read_across_pages() {
    let first = json!({
        "data": [{"id": "p999", "attributes": {"customerPrice": "9.99"}}],
        "links": {"next": "https://api.appstoreconnect.apple.com/v1/subscriptions/sub1/pricePoints?cursor=page2"},
    });
    let api = with_subscription_catalog(app_found())
        .answer("cursor=page2", points(&[("p1179", "11.79")]))
        .answer("/v1/subscriptions/sub1/pricePoints", first);
    assert_eq!(app_store_connect::set_price(&api, "b", "org.rellm.monthly", true, 1100).unwrap().price, 1179);
}

#[test]
fn a_one_time_purchase_gets_a_price_schedule_in_the_base_territory() {
    let api = app_found()
        .answer("/v1/apps/app1/inAppPurchasesV2", json!({"data": [{"id": "iap1"}]}))
        .answer("/v2/inAppPurchases/iap1/pricePoints", points(&[("p1", "0.99"), ("p2", "1.99")]));
    let set = app_store_connect::set_price(&api, "b", "org.rellm.once", false, 150).unwrap();
    assert_eq!((set.price, set.is_subscription), (199, false));
    let posts = api.posts.lock().unwrap();
    assert_eq!(posts.len(), 1);
    assert_eq!(posts[0].0, "/v1/inAppPurchasePriceSchedules");
    let body = &posts[0].1;
    assert_eq!(body["data"]["relationships"]["inAppPurchase"]["data"]["id"], "iap1");
    assert_eq!(body["data"]["relationships"]["baseTerritory"]["data"]["id"], "USA");
    let included = &body["included"][0];
    assert_eq!(included["relationships"]["inAppPurchasePricePoint"]["data"]["id"], "p2");
    assert_eq!(included["relationships"]["inAppPurchaseV2"]["data"]["id"], "iap1");
    // The schedule's manual price points at the included price by its local id.
    assert_eq!(body["data"]["relationships"]["manualPrices"]["data"][0]["id"], included["id"]);
}

#[test]
fn an_unknown_app_or_product_is_reported_and_apples_failures_become_statuses() {
    let none = FakeApi::default();
    assert_eq!(app_store_connect::set_price(&none, "b", "p", true, 100).unwrap_err().message(), "app_store_product_not_found");

    let no_such_subscription = with_subscription_catalog(app_found());
    let e = app_store_connect::set_price(&no_such_subscription, "b", "org.rellm.missing", true, 100).unwrap_err();
    assert_eq!((e.code(), e.message()), (Code::FailedPrecondition, "app_store_product_not_found"));

    let no_such_iap = app_found();
    assert_eq!(app_store_connect::set_price(&no_such_iap, "b", "org.rellm.missing", false, 100).unwrap_err().message(), "app_store_product_not_found");

    let rejected = FakeApi::default().fail("/v1/apps?", ConnectError::Status(401, String::new()));
    let e = app_store_connect::set_price(&rejected, "b", "p", true, 100).unwrap_err();
    assert_eq!((e.code(), e.message()), (Code::FailedPrecondition, "app_store_connect_rejected"));
    let down = FakeApi::default().fail("/v1/apps?", ConnectError::Unreachable);
    let e = app_store_connect::set_price(&down, "b", "p", true, 100).unwrap_err();
    assert_eq!((e.code(), e.message()), (Code::Unavailable, "app_store_connect_unreachable"));
}

#[test]
fn a_subscription_in_a_later_group_or_page_is_found_with_only_page_sizes_apple_allows() {
    let groups_page_1 = json!({
        "data": [{"id": "group1"}],
        "links": {"next": "https://api.appstoreconnect.apple.com/v1/apps/app1/subscriptionGroups?cursor=g2"},
    });
    let group2_page_1 = json!({
        "data": [{"id": "other", "attributes": {"productId": "org.rellm.other"}}],
        "links": {"next": "https://api.appstoreconnect.apple.com/v1/subscriptionGroups/group2/subscriptions?cursor=s2"},
    });
    let api = app_found()
        .answer("cursor=g2", json!({"data": [{"id": "group2"}]}))
        .answer("/v1/apps/app1/subscriptionGroups", groups_page_1)
        .answer("/v1/subscriptionGroups/group1/subscriptions", json!({"data": [{"id": "x", "attributes": {"productId": "org.rellm.x"}}]}))
        .answer("cursor=s2", json!({"data": [{"id": "sub9", "attributes": {"productId": "org.rellm.annual"}}]}))
        .answer("/v1/subscriptionGroups/group2/subscriptions", group2_page_1)
        .answer("/v1/subscriptions/sub9/pricePoints", points(&[("p1", "49.99")]));
    let set = app_store_connect::set_price(&api, "b", "org.rellm.annual", true, 4000).unwrap();
    assert_eq!(set.price, 4999);
    assert_eq!(api.posts.lock().unwrap()[0].1["data"]["relationships"]["subscription"]["data"]["id"], "sub9");
    // Apple refuses page sizes over 200 (and over 50 for an included resource): none is ever asked for.
    for url in api.gets.lock().unwrap().iter() {
        assert!(!url.contains("limit%5B"), "{url}");
        let limit = url.split("limit=").nth(1).and_then(|l| l.split('&').next()).and_then(|l| l.parse::<u32>().ok());
        assert!(limit.is_none_or(|l| l <= 200), "{url}");
    }
}

#[test]
fn a_subscription_found_on_an_early_page_does_not_need_the_later_pages() {
    let api = app_found()
        .answer("/v1/apps/app1/subscriptionGroups", json!({"data": [{"id": "group1"}]}))
        .fail("cursor=s2", ConnectError::Unreachable)
        .answer(
            "/v1/subscriptionGroups/group1/subscriptions",
            json!({
                "data": [{"id": "sub1", "attributes": {"productId": "org.rellm.monthly"}}],
                "links": {"next": "https://api.appstoreconnect.apple.com/v1/subscriptionGroups/group1/subscriptions?cursor=s2"},
            }),
        )
        .answer("/v1/subscriptions/sub1/pricePoints", points(&[("p1", "9.99")]));
    let set = app_store_connect::set_price(&api, "b", "org.rellm.monthly", true, 900).unwrap();
    assert_eq!(set.price, 999);
    assert!(!api.gets.lock().unwrap().iter().any(|url| url.contains("cursor=s2")));
}

#[test]
fn only_urls_on_apples_own_origin_get_the_bearer_token() {
    for good in [
        "https://api.appstoreconnect.apple.com/v1/apps?limit=1",
        "https://api.appstoreconnect.apple.com:443/v1/apps",
        "https://API.appstoreconnect.apple.com/v1/apps",
    ] {
        assert!(is_apple_url(good), "{good}");
    }
    for bad in [
        // Each of these *starts with* the base URL's text.
        "https://api.appstoreconnect.apple.com.evil.example/v1/apps",
        "https://api.appstoreconnect.apple.com@evil.example/v1/apps",
        "https://api.appstoreconnect.apple.com:8443/v1/apps",
        "https://api.appstoreconnect.apple.comevil.example/",
        "http://api.appstoreconnect.apple.com/v1/apps",
        "https://evil.example/https://api.appstoreconnect.apple.com/",
        "//api.appstoreconnect.apple.com/v1/apps",
        "/v1/apps",
        "",
    ] {
        assert!(!is_apple_url(bad), "{bad}");
    }
}

// --- credentials -------------------------------------------------------------------------------------------------------

#[test]
fn credentials_are_stored_once_and_a_blank_key_keeps_the_stored_one() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        assert!(server_connect_credentials(conn).is_none());
        assert!(app_store_connect::connect_config_proto(conn).is_none());

        save_connect_credentials(" issuer-1 ", " KEY0000001 ", &pem(), conn)?;
        let stored = server_connect_credentials(conn).unwrap();
        assert_eq!((stored.issuer_id.as_str(), stored.key_id.as_str()), ("issuer-1", "KEY0000001"));
        assert_eq!(stored.private_key.trim(), pem().trim());

        // Changing the IDs with a blank key keeps the key.
        save_connect_credentials("issuer-2", "KEY0000002", "", conn)?;
        let stored = server_connect_credentials(conn).unwrap();
        assert_eq!(stored.issuer_id, "issuer-2");
        assert_eq!(stored.private_key.trim(), pem().trim());

        // What an admin reads back never includes the key.
        let shown = app_store_connect::connect_config_proto(conn).unwrap();
        assert_eq!(shown.connect_issuer_id, "issuer-2");
        assert_eq!(shown.connect_key_id, "KEY0000002");
        assert_eq!(shown.connect_private_key, "");
        assert!(shown.connect_private_key_set);

        // A key that can't sign is refused, as are missing IDs, and neither changes what is stored.
        assert_eq!(save_connect_credentials("issuer-3", "K", "junk", conn).unwrap_err().message(), "app_store_connect_key_invalid");
        assert_eq!(save_connect_credentials("", "K", "", conn).unwrap_err().message(), "app_store_connect_ids_required");
        assert_eq!(server_connect_credentials(conn).unwrap().issuer_id, "issuer-2");

        // All blank clears it, and a blank key with nothing stored is refused.
        save_connect_credentials("", "", "", conn)?;
        assert!(server_connect_credentials(conn).is_none());
        assert_eq!(save_connect_credentials("i", "k", "", conn).unwrap_err().message(), "app_store_connect_key_required");
        Ok(())
    });
}

#[test]
fn only_admins_see_the_credentials_in_the_server_configuration_and_saving_it_keeps_the_key() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        let admin = create_user(conn, "connect_cfg_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let other = create_user(conn, "connect_cfg_other");

        let mut config = get_server_configuration((), &Some(&admin), conn)?;
        assert!(config.app_store_connect_config.is_none());
        config.app_store_connect_config = Some(AppStoreConnectConfig {
            connect_issuer_id: "issuer".into(),
            connect_key_id: "KEY0000001".into(),
            connect_private_key: pem(),
            ..Default::default()
        });
        let saved = configure_server(config.clone(), &admin, conn)?;
        let shown = saved.app_store_connect_config.expect("the saving admin sees it");
        assert_eq!((shown.connect_private_key.as_str(), shown.connect_private_key_set), ("", true));

        let as_admin = get_server_configuration((), &Some(&admin), conn)?;
        assert_eq!(as_admin.app_store_connect_config.unwrap().connect_key_id, "KEY0000001");
        assert!(get_server_configuration((), &Some(&other), conn)?.app_store_connect_config.is_none());
        assert!(get_server_configuration((), &None, conn)?.app_store_connect_config.is_none());

        // Saving the configuration again with the key left blank keeps it; an unset message leaves everything alone.
        config.app_store_connect_config =
            Some(AppStoreConnectConfig { connect_issuer_id: "issuer".into(), connect_key_id: "KEY0000009".into(), ..Default::default() });
        configure_server(config.clone(), &admin, conn)?;
        let stored = server_connect_credentials(conn).unwrap();
        assert_eq!(stored.key_id, "KEY0000009");
        assert_eq!(stored.private_key.trim(), pem().trim());
        config.app_store_connect_config = None;
        configure_server(config, &admin, conn)?;
        assert_eq!(server_connect_credentials(conn).unwrap().key_id, "KEY0000009");
        Ok(())
    });
}

#[test]
fn the_environments_key_needs_all_three_variables_and_takes_escaped_line_breaks() {
    let of = |vars: &[(&str, &str)]| {
        let vars: Vec<(String, String)> = vars.iter().map(|(k, v)| (format!("APP_STORE_CONNECT_{k}"), v.to_string())).collect();
        ConnectCredentials::from_vars(&move |name| vars.iter().find(|(k, _)| k == name).map(|(_, v)| v.clone()))
    };
    let one_line = pem().trim().replace('\n', "\\n");
    let key = of(&[("ISSUER_ID", " issuer \n"), ("KEY_ID", "KEY0000001"), ("PRIVATE_KEY", &one_line)]).expect("all three are set");
    assert_eq!((key.issuer_id.as_str(), key.key_id.as_str()), ("issuer", "KEY0000001"));
    assert_eq!(key.private_key, pem().trim());
    assert!(bearer_token(&key, UNIX_EPOCH + Duration::from_secs(1_700_000_000)).is_ok());
    assert!(of(&[]).is_none());
    assert!(of(&[("ISSUER_ID", "issuer"), ("KEY_ID", "KEY0000001")]).is_none());
    assert!(of(&[("ISSUER_ID", "issuer"), ("KEY_ID", " "), ("PRIVATE_KEY", &one_line)]).is_none());
}

#[test]
fn a_saved_key_replaces_the_environments_which_is_only_reported_as_in_use() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        let used = |conn: &mut _| app_store_connect::connect_credentials_or(Some(credentials()), conn);
        assert_eq!(used(conn), Some(credentials()));
        let shown = app_store_connect::connect_config_proto_or(Some(credentials()), conn).unwrap();
        assert_eq!(shown, AppStoreConnectConfig { using_environment: true, ..Default::default() });
        // Echoing that back asks for nothing.
        app_store_connect::save_connect_config(&shown, conn)?;
        assert_eq!(used(conn), Some(credentials()));
        // IDs alone can't be saved over it: the environment's key is never paired with other IDs.
        let ids = AppStoreConnectConfig { connect_issuer_id: "i".into(), connect_key_id: "k".into(), ..shown.clone() };
        assert_eq!(app_store_connect::save_connect_config(&ids, conn).unwrap_err().message(), "app_store_connect_key_required");

        save_connect_credentials("saved", "KEY0000002", &pem(), conn)?;
        assert_eq!(used(conn).unwrap().issuer_id, "saved");
        let now = app_store_connect::connect_config_proto_or(Some(credentials()), conn).unwrap();
        assert_eq!((now.connect_issuer_id.as_str(), now.using_environment), ("saved", false));
        // A stale echo, from before that key was saved, doesn't clear it; blank fields without the flag do.
        app_store_connect::save_connect_config(&shown, conn)?;
        assert_eq!(used(conn).unwrap().issuer_id, "saved");
        app_store_connect::save_connect_config(&AppStoreConnectConfig::default(), conn)?;
        assert_eq!(used(conn), Some(credentials()));
        Ok(())
    });
}

// --- the RPC -----------------------------------------------------------------------------------------------------------

fn product(conn: &mut crate::db_connection::PgPooledConnection, apple_id: Option<&str>, period: PurchasePeriod, currency: i32) -> models::MarketProduct {
    use crate::marshaling::ToStringPurchasePeriod;
    let created = diesel::insert_into(market_products::table)
        .values(&models::NewMarketProduct {
            product_type: crate::marshaling::ToStringPurchaseType::to_string_purchase_type(&PurchaseType::MediaStorage),
            period: period.to_string_purchase_period(),
            amount: 999,
            currency,
            details: serde_json::to_value(MediaStorageSubscriptionDetails { allocation_bytes: 1, ..Default::default() }).unwrap(),
            available_count: 0,
        })
        .get_result::<models::MarketProduct>(conn)
        .unwrap();
    diesel::update(market_products::table.filter(market_products::id.eq(created.id)))
        .set(market_products::apple_product_id.eq(apple_id))
        .get_result(conn)
        .unwrap()
}

fn request(product: &models::MarketProduct) -> SyncApplePriceRequest {
    SyncApplePriceRequest { market_product_id: product.id.to_proto_id() }
}

#[test]
fn syncing_a_price_needs_an_admin_and_everything_it_sets_prices_from() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        without_saved_connect_credentials(conn);
        configure_market(conn, true);
        let admin = create_user(conn, "connect_sync_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let user = create_user(conn, "connect_sync_user");
        let monthly = product(conn, Some("org.rellm.monthly"), PurchasePeriod::Monthly, 840);

        let code = |r: Result<_, tonic::Status>| -> (Code, String) {
            let e: tonic::Status = r.map(|_: app_store_connect_plan::Plan| ()).unwrap_err();
            (e.code(), e.message().to_string())
        };
        assert_eq!(code(plan_apple_price(&request(&monthly), &user, conn)).1, "permission_ADMIN_required");

        let unsold = product(conn, None, PurchasePeriod::Monthly, 840);
        assert_eq!(code(plan_apple_price(&request(&unsold), &admin, conn)).1, "product_not_sold_in_app_store");
        assert_eq!(code(plan_apple_price(&request(&monthly), &admin, conn)).1, "apple_not_configured");
        configure_apple(conn, "org.rellm.test", false);
        assert_eq!(code(plan_apple_price(&request(&monthly), &admin, conn)).1, "app_store_connect_not_configured");
        save_connect_credentials("issuer", "KEY0000001", &pem(), conn)?;

        let euros = product(conn, Some("org.rellm.eur"), PurchasePeriod::Monthly, 978);
        assert_eq!(code(plan_apple_price(&request(&euros), &admin, conn)).1, "apple_price_needs_usd");

        let plan = plan_apple_price(&request(&monthly), &admin, conn)?;
        assert_eq!(plan.bundle_id, "org.rellm.test");
        assert_eq!(plan.apple_product_id, "org.rellm.monthly");
        assert!(plan.is_subscription);
        // $9.99 on the web is $11.79 in the app.
        assert_eq!(plan.requested_cents, 1179);
        assert_eq!(plan.credentials.key_id, "KEY0000001");

        let once = product(conn, Some("org.rellm.once"), PurchasePeriod::Indefinite, 840);
        assert!(!plan_apple_price(&request(&once), &admin, conn)?.is_subscription);

        // The plan runs against the API without a database.
        let api = with_subscription_catalog(app_found())
            .answer("/v1/subscriptions/sub1/pricePoints", points(&[("p1179", "11.79"), ("p1299", "12.99")]));
        let response = apply_price_plan(&plan, &api)?;
        assert_eq!(response.apple_product_id, "org.rellm.monthly");
        assert_eq!((response.price, response.requested_price), (1179, 1179));
        assert_eq!(response.territory, "USA");
        assert!(response.is_subscription && response.existing_subscribers_keep_price);
        Ok(())
    });
}

/// `Result<_, Status>`'s `Ok` type is `PricePlan`; this alias keeps the closure above readable.
mod app_store_connect_plan {
    pub use crate::rpcs::PricePlan as Plan;
}

#[test]
fn a_refusal_says_why_and_its_log_line_leaves_out_what_was_sent() {
    let answer = json!({"errors": [
        {"id": "x", "status": "409", "code": "ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE", "title": "Already used.",
         "detail": "The name 'Gold Plan'\nof 'Gold' is taken, ask jon@example.com.", "source": {"pointer": "/data/attributes/name"}},
        {"id": "y", "status": "409", "code": "ENTITY_ERROR.NOT_ALLOWED", "title": "Not allowed."},
    ]});
    let reason = app_store_connect::refusal_reason(&answer);
    assert_eq!(
        reason,
        "ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE (/data/attributes/name): The name 'Gold Plan' of 'Gold' is taken, ask jon@example.com.; \
         ENTITY_ERROR.NOT_ALLOWED: Not allowed."
    );
    let sent = json!({"data": {"type": "subscriptions", "attributes": {"name": "Gold", "productId": "Gold Plan", "familySharable": false}}});
    assert_eq!(
        app_store_connect::loggable_reason(&answer, &sent).0,
        "ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE (/data/attributes/name): The name '<sent>' of '<sent>' is taken, ask <redacted> \
         ENTITY_ERROR.NOT_ALLOWED: Not allowed."
    );
    // A text sent with odd spacing, and one the 600-character cut would fall inside of, are still taken out whole.
    let sent = json!({"data": {"attributes": {"name": "Gold\n  Plan for Jon"}}});
    let echo = |before: usize| json!({"errors": [{"code": "E", "detail": format!("{}Gold\n  Plan for Jon", "a ".repeat(before))}]});
    for before in [0, 295] {
        let logged = app_store_connect::loggable_reason(&echo(before), &sent).0;
        assert!(logged.contains("<sen") && !logged.contains("Gold"), "{logged}");
    }
    for silent in [json!(null), json!("<html>"), json!({"errors": []}), json!({"errors": [{}]})] {
        assert_eq!(app_store_connect::refusal_reason(&silent), "");
    }
    let refused = FakeApi::default().fail("/v1/apps?", ConnectError::Status(403, "FORBIDDEN_ERROR: Sign it.".to_string()));
    assert_eq!(
        app_store_connect::set_price(&refused, "b", "p", true, 100).unwrap_err().message(),
        "app_store_connect_rejected FORBIDDEN_ERROR: Sign it."
    );
}
