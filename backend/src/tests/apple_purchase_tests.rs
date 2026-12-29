//! Specs for App Store purchases (`logic::market::apple_jws`, `logic::market::apple_purchases`, `RedeemAppleTransaction`,
//! `MakeMarketPurchase` with `PAYMENT_PROVIDER_APPLE`, App Store Server Notifications). Apple's own signing keys obviously aren't
//! available, so the specs sign with a test chain (`fixtures/apple`, see its README) and have the verifier trust that chain's
//! root -- every check the production verifier does is the same.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::prelude::{BASE64_STANDARD, BASE64_URL_SAFE_NO_PAD};
use base64::Engine;
use diesel::*;
use ring::rand::SystemRandom;
use ring::signature::{EcdsaKeyPair, ECDSA_P256_SHA256_FIXED_SIGNING};
use serde_json::{json, Value};

use crate::logic::apple_jws::{AppleJwsError, AppleVerifier};
use crate::logic::apple_purchases::{self, apple_price};
use crate::logic::renew_subscriptions_of_type;
use crate::marshaling::{build_subscriptions_for_buyers, ToProtoId, ToStringPurchasePeriod, ToStringPurchaseType};
use crate::models;
use crate::protos::*;
use crate::rpcs::{
    cancel_market_subscription, create_market_product, make_market_purchase, redeem_apple_transaction_with,
    update_market_product,
};
use crate::schema::{apple_purchase_intents, market_payments, market_products, market_purchases, market_subscriptions};
use crate::tests::factories::*;

const ROOT: &[u8] = include_bytes!("fixtures/apple/root.der");
const INTERMEDIATE: &[u8] = include_bytes!("fixtures/apple/inter.der");
const LEAF: &[u8] = include_bytes!("fixtures/apple/leaf.der");
const LEAF_UNMARKED: &[u8] = include_bytes!("fixtures/apple/leaf_unmarked.der");
const EVIL_ROOT: &[u8] = include_bytes!("fixtures/apple/evil_root.der");
const LEAF_KEY: &[u8] = include_bytes!("fixtures/apple/leaf_key.pk8");

const BUNDLE: &str = "org.rellm.test";

fn verifier() -> AppleVerifier {
    AppleVerifier::with_root(ROOT.to_vec())
}

fn b64(bytes: &[u8]) -> String {
    BASE64_STANDARD.encode(bytes)
}

/// A compact ES256 JWS over `payload` signed by the test leaf key with `chain` in `x5c` (like Apple's).
fn sign_with(payload: &Value, chain: &[&[u8]], alg: &str) -> String {
    let header = json!({ "alg": alg, "x5c": chain.iter().map(|c| b64(c)).collect::<Vec<_>>() });
    let signing_input = format!(
        "{}.{}",
        BASE64_URL_SAFE_NO_PAD.encode(header.to_string()),
        BASE64_URL_SAFE_NO_PAD.encode(payload.to_string())
    );
    let rng = SystemRandom::new();
    let key = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, LEAF_KEY, &rng).unwrap();
    let signature = key.sign(&rng, signing_input.as_bytes()).unwrap();
    format!("{signing_input}.{}", BASE64_URL_SAFE_NO_PAD.encode(signature.as_ref()))
}

fn sign(payload: &Value) -> String {
    sign_with(payload, &[LEAF, INTERMEDIATE, ROOT], "ES256")
}

fn millis(t: SystemTime) -> i64 {
    t.duration_since(UNIX_EPOCH).unwrap().as_millis() as i64
}

fn in_days(days: u64) -> SystemTime {
    SystemTime::now() + Duration::from_secs(days * 24 * 3600)
}

/// What a StoreKit transaction for `product_id` looks like once decoded (Apple's field names).
fn transaction_payload(
    transaction_id: &str,
    original_transaction_id: &str,
    product_id: &str,
    token: &str,
    expires: Option<SystemTime>,
) -> Value {
    let mut payload = json!({
        "transactionId": transaction_id,
        "originalTransactionId": original_transaction_id,
        "bundleId": BUNDLE,
        "productId": product_id,
        "appAccountToken": token.to_ascii_uppercase(),
        "environment": "Production",
        "price": 11_990, // $11.99 in milliunits
        "currency": "USD",
    });
    if let Some(expires) = expires {
        payload["expiresDate"] = json!(millis(expires));
    }
    payload
}

fn a_product(
    conn: &mut crate::db_connection::PgPooledConnection,
    apple_product_id: Option<&str>,
    period: PurchasePeriod,
) -> models::MarketProduct {
    let product = diesel::insert_into(market_products::table)
        .values(&models::NewMarketProduct {
            product_type: PurchaseType::MediaStorage.to_string_purchase_type(),
            period: period.to_string_purchase_period(),
            amount: 999,
            currency: 840,
            details: serde_json::to_value(MediaStorageSubscriptionDetails {
                allocation_bytes: 5_368_709_120,
                ..Default::default()
            })
            .unwrap(),
            available_count: 0,
        })
        .get_result::<models::MarketProduct>(conn)
        .expect("failed to insert test product");
    diesel::update(market_products::table.filter(market_products::id.eq(product.id)))
        .set(market_products::apple_product_id.eq(apple_product_id))
        .get_result(conn)
        .expect("failed to set apple product id")
}

fn start(
    conn: &mut crate::db_connection::PgPooledConnection,
    buyer: &models::User,
    product: &models::MarketProduct,
) -> ApplePurchase {
    make_market_purchase(
        MakeMarketPurchaseRequest {
            market_product_id: product.id.to_proto_id(),
            payment_provider: PaymentProvider::Apple as i32,
            ..Default::default()
        },
        buyer,
        conn,
    )
    .expect("starting an apple purchase should succeed")
    .apple_purchase
    .expect("an apple purchase")
}

fn redeem(
    conn: &mut crate::db_connection::PgPooledConnection,
    buyer: &models::User,
    payload: &Value,
) -> Result<MarketSubscription, tonic::Status> {
    redeem_apple_transaction_with(
        &verifier(),
        RedeemAppleTransactionRequest { signed_transaction: sign(payload) },
        buyer,
        SystemTime::now(),
        conn,
    )
}

fn setup(conn: &mut crate::db_connection::PgPooledConnection) {
    configure_market(conn, true);
    configure_apple(conn, BUNDLE, false);
}

fn row(conn: &mut crate::db_connection::PgPooledConnection, id: &str) -> models::MarketSubscription {
    models::get_market_subscription(crate::marshaling::ToDbId::to_db_id_or_err(&id.to_string(), "id").unwrap(), conn).unwrap()
}

// --- the price ---------------------------------------------------------------------------------------------------

#[test]
fn apple_prices_are_eighteen_percent_higher_rounded_up() {
    assert_eq!(apple_price(1000), 1180);
    assert_eq!(apple_price(999), 1179); // 1178.82
    assert_eq!(apple_price(1), 2); // 1.18
    assert_eq!(apple_price(0), 0);
    assert_eq!(apple_price(u32::MAX), u32::MAX);
    // Netting at least the web price after Apple's 15%.
    for amount in [100, 499, 999, 1999, 12_345] {
        assert!(f64::from(apple_price(amount)) * 0.85 >= f64::from(amount));
    }
}

#[test]
fn a_product_shows_its_app_store_price_only_when_it_is_sold_there() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let with = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let without = a_product(conn, None, PurchasePeriod::Monthly);
        let with = crate::marshaling::MarshalableMarketProduct(with);
        let without = crate::marshaling::MarshalableMarketProduct(without);
        use crate::marshaling::ToProtoMarshalableMarketProduct;
        let with = with.to_proto();
        assert_eq!(with.apple_product_id, "org.rellm.test.storage");
        assert_eq!(with.apple_amount, 1179);
        let without = without.to_proto();
        assert_eq!(without.apple_product_id, "");
        assert_eq!(without.apple_amount, 0);
        Ok(())
    });
}

#[test]
fn an_admin_sets_and_clears_a_products_app_store_id_and_it_must_be_unique() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let admin = create_user(conn, "apple_admin");
        let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
        let base = MarketProduct {
            r#type: PurchaseType::MediaStorage as i32,
            period: PurchasePeriod::Monthly as i32,
            amount: 500,
            currency: 840,
            details: Some(market_product::Details::MediaStorageSubscriptionDetails(MediaStorageSubscriptionDetails {
                allocation_bytes: 1,
                ..Default::default()
            })),
            ..Default::default()
        };
        let first = create_market_product(
            MarketProduct { apple_product_id: " org.rellm.one ".to_string(), ..base.clone() },
            &admin,
            conn,
        )?;
        assert_eq!(first.apple_product_id, "org.rellm.one");
        assert_eq!(first.apple_amount, 590);

        let taken = create_market_product(
            MarketProduct { apple_product_id: "org.rellm.one".to_string(), ..base.clone() },
            &admin,
            conn,
        )
        .unwrap_err();
        assert_eq!(taken.message(), "apple_product_id_taken");
        let invalid = create_market_product(
            MarketProduct { apple_product_id: "not valid!".to_string(), ..base.clone() },
            &admin,
            conn,
        )
        .unwrap_err();
        assert_eq!(invalid.message(), "invalid_apple_product_id");

        // Keeping its own id on an update is fine; blanking clears it.
        let kept = update_market_product(first.clone(), &admin, conn)?;
        assert_eq!(kept.apple_product_id, "org.rellm.one");
        let cleared = update_market_product(MarketProduct { apple_product_id: String::new(), ..first }, &admin, conn)?;
        assert_eq!(cleared.apple_product_id, "");
        assert_eq!(cleared.apple_amount, 0);
        Ok(())
    });
}

// --- the signature -----------------------------------------------------------------------------------------------

#[test]
fn a_payload_signed_through_the_trusted_chain_verifies() {
    let payload = json!({ "hello": "world" });
    assert_eq!(verifier().verify(&sign(&payload), SystemTime::now()), Ok(payload.clone()));
    // Apple includes the root in `x5c`; leaving it out is fine too.
    assert_eq!(
        verifier().verify(&sign_with(&payload, &[LEAF, INTERMEDIATE], "ES256"), SystemTime::now()),
        Ok(payload)
    );
}

#[test]
fn a_tampered_payload_is_refused() {
    let jws = sign(&json!({ "price": 1 }));
    let mut parts: Vec<&str> = jws.split('.').collect();
    let forged = BASE64_URL_SAFE_NO_PAD.encode(json!({ "price": 0 }).to_string());
    parts[1] = &forged;
    assert_eq!(verifier().verify(&parts.join("."), SystemTime::now()), Err(AppleJwsError::BadSignature));
}

#[test]
fn a_chain_that_does_not_lead_to_the_trusted_root_is_refused() {
    let jws = sign(&json!({}));
    // The production verifier trusts only Apple's real root, which these test certificates are not issued by.
    assert_eq!(AppleVerifier::production().verify(&jws, SystemTime::now()), Err(AppleJwsError::BadCertificateChain));
    // Same name as the real test root, but not its key: the chain's own root differs from the trusted one.
    let evil = AppleVerifier::with_root(EVIL_ROOT.to_vec());
    assert_eq!(evil.verify(&jws, SystemTime::now()), Err(AppleJwsError::BadCertificateChain));
    assert_eq!(
        evil.verify(&sign_with(&json!({}), &[LEAF, INTERMEDIATE], "ES256"), SystemTime::now()),
        Err(AppleJwsError::BadCertificateChain)
    );
}

#[test]
fn a_leaf_without_apples_marker_extension_is_refused() {
    let jws = sign_with(&json!({}), &[LEAF_UNMARKED, INTERMEDIATE, ROOT], "ES256");
    assert_eq!(verifier().verify(&jws, SystemTime::now()), Err(AppleJwsError::BadCertificateChain));
}

#[test]
fn certificates_must_be_within_their_validity() {
    let jws = sign(&json!({}));
    let far_future = SystemTime::now() + Duration::from_secs(200 * 365 * 24 * 3600);
    assert_eq!(verifier().verify(&jws, far_future), Err(AppleJwsError::BadCertificateChain));
}

#[test]
fn other_algorithms_and_malformed_input_are_refused() {
    let payload = json!({});
    assert_eq!(
        verifier().verify(&sign_with(&payload, &[LEAF, INTERMEDIATE, ROOT], "none"), SystemTime::now()),
        Err(AppleJwsError::UnsupportedAlgorithm)
    );
    assert_eq!(verifier().verify("not.a.jws", SystemTime::now()), Err(AppleJwsError::Malformed));
    assert_eq!(verifier().verify("one.two", SystemTime::now()), Err(AppleJwsError::Malformed));
}

// --- starting a purchase -----------------------------------------------------------------------------------------

#[test]
fn starting_an_apple_purchase_needs_the_app_store_set_up_and_a_product_sold_there() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        configure_market(conn, true);
        let buyer = create_user(conn, "apple_start");
        let sold = a_product(conn, Some("org.rellm.test.a"), PurchasePeriod::Monthly);
        let unsold = a_product(conn, None, PurchasePeriod::Monthly);
        let request = |product: &models::MarketProduct| MakeMarketPurchaseRequest {
            market_product_id: product.id.to_proto_id(),
            payment_provider: PaymentProvider::Apple as i32,
            ..Default::default()
        };

        // The App Store isn't configured yet.
        assert_eq!(make_market_purchase(request(&sold), &buyer, conn).unwrap_err().message(), "apple_not_configured");

        configure_apple(conn, BUNDLE, false);
        assert_eq!(
            make_market_purchase(request(&unsold), &buyer, conn).unwrap_err().message(),
            "product_not_sold_in_app_store"
        );

        let response = make_market_purchase(request(&sold), &buyer, conn)?;
        assert_eq!(response.checkout_url, "");
        let purchase = response.apple_purchase.unwrap();
        assert_eq!(purchase.apple_product_id, "org.rellm.test.a");
        assert!(uuid::Uuid::parse_str(&purchase.app_account_token).is_ok());
        // Starting again takes the buyer's open attempt up again; another buyer gets a token of their own.
        assert_eq!(start(conn, &buyer, &sold).app_account_token, purchase.app_account_token);
        let other = create_user(conn, "apple_start_other");
        assert_ne!(start(conn, &other, &sold).app_account_token, purchase.app_account_token);
        Ok(())
    });
}

#[test]
fn a_retried_checkout_with_different_hosting_details_gets_its_own_token() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_details");
        let product = a_product(conn, Some("org.rellm.test.hosting"), PurchasePeriod::Monthly);
        let first = serde_json::json!({"domain": "one.example.com"});
        let second = serde_json::json!({"domain": "two.example.com"});
        let insert = |details: Option<Value>, conn: &mut crate::db_connection::PgPooledConnection| {
            models::insert_apple_intent(buyer.id, product.id, "org.rellm.test.hosting", details, conn)
        };

        let a = insert(Some(first.clone()), conn)?;
        // The same details take the attempt up again; different ones must not rewrite a token that may already be paid.
        assert_eq!(insert(Some(first.clone()), conn)?.token, a.token);
        let b = insert(Some(second.clone()), conn)?;
        assert_ne!(b.token, a.token);
        assert_eq!(b.hosting_details, Some(second));
        // The first token still carries what it was started for.
        assert_eq!(insert(Some(first.clone()), conn)?.token, a.token);
        assert_eq!(insert(Some(first.clone()), conn)?.hosting_details, Some(first));
        // However many attempts a buyer has open, they hold one slot against other buyers.
        assert_eq!(models::count_open_apple_intents(product.id, buyer.id + 1_000_000, conn)?, 1);
        Ok(())
    });
}

// --- redeeming ---------------------------------------------------------------------------------------------------

#[test]
fn redeeming_a_transaction_creates_the_subscription_applies_the_entitlement_and_is_idempotent() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_redeem");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let expires = in_days(30);
        let payload = transaction_payload("1001", "1000", "org.rellm.test.storage", &attempt.app_account_token, Some(expires));

        let subscription = redeem(conn, &buyer, &payload)?;
        assert_eq!(subscription.billed_by, PaymentProvider::Apple as i32);
        assert_eq!(subscription.state, MarketSubscriptionState::SubscriptionActive as i32);
        // What Apple charged ($11.99, in cents), not the product's web price ($9.99).
        assert_eq!((subscription.amount, subscription.currency), (1199, 840));
        assert_eq!(subscription.billing_history.len(), 1);
        let payment = &subscription.billing_history[0].market_payments[0];
        assert_eq!(payment.amount, 1199);
        assert!(payment.method.as_ref().unwrap().via_app_store);
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);
        let stored = row(conn, &subscription.id);
        assert_eq!(stored.apple_original_transaction_id.as_deref(), Some("1000"));
        assert!(stored.stripe_customer_id.is_none());
        assert!(stored.renews_at.unwrap().duration_since(expires).map_or_else(|e| e.duration(), |d| d) < Duration::from_secs(1));

        // The same transaction again (a retry, or Apple's notification as well): the same subscription, nothing more.
        let again = redeem(conn, &buyer, &payload)?;
        assert_eq!(again.id, subscription.id);
        assert_eq!(again.billing_history.len(), 1);
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);
        Ok(())
    });
}

#[test]
fn a_one_time_purchase_has_no_renewal_date() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_indefinite");
        let product = a_product(conn, Some("org.rellm.test.once"), PurchasePeriod::Indefinite);
        let attempt = start(conn, &buyer, &product);
        let payload = transaction_payload("2001", "2001", "org.rellm.test.once", &attempt.app_account_token, None);
        let subscription = redeem(conn, &buyer, &payload)?;
        assert!(subscription.renews_at.is_none());
        assert_eq!(subscription.state, MarketSubscriptionState::SubscriptionActive as i32);
        Ok(())
    });
}

#[test]
fn a_transaction_only_counts_for_the_account_its_purchase_attempt_was_issued_to() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_owner");
        let thief = create_user(conn, "apple_thief");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let payload = transaction_payload("3001", "3000", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));

        assert_eq!(redeem(conn, &thief, &payload).unwrap_err().message(), "apple_transaction_not_yours");
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);
        assert_eq!(models::get_user(thief.id, conn)?.media_storage_limit_bytes, None);
        // The owner still can.
        redeem(conn, &buyer, &payload)?;
        // And once recorded, the thief can't claim it by redeeming the same transaction either.
        assert_eq!(redeem(conn, &thief, &payload).unwrap_err().message(), "apple_transaction_not_yours");
        Ok(())
    });
}

#[test]
fn transactions_without_one_of_this_servers_tokens_are_refused() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_unknown");
        a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let unknown = transaction_payload("4001", "4000", "org.rellm.test.storage", &uuid::Uuid::new_v4().to_string(), Some(in_days(30)));
        let err = redeem(conn, &buyer, &unknown).unwrap_err();
        assert_eq!((err.code(), err.message()), (tonic::Code::NotFound, "apple_purchase_unknown"));
        let mut no_token = unknown.clone();
        no_token.as_object_mut().unwrap().remove("appAccountToken");
        assert_eq!(redeem(conn, &buyer, &no_token).unwrap_err().message(), "apple_purchase_unknown");
        Ok(())
    });
}

#[test]
fn the_transaction_must_be_for_the_configured_app_environment_and_the_attempts_product() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_checks");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let good = transaction_payload("5001", "5000", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));

        let mut other_app = good.clone();
        other_app["bundleId"] = json!("com.someone.else");
        assert_eq!(redeem(conn, &buyer, &other_app).unwrap_err().message(), "apple_transaction_wrong_app");

        let mut sandbox = good.clone();
        sandbox["environment"] = json!("Sandbox");
        assert_eq!(redeem(conn, &buyer, &sandbox).unwrap_err().message(), "apple_sandbox_not_accepted");

        let mut other_product = good.clone();
        other_product["productId"] = json!("org.rellm.test.something_else");
        assert_eq!(redeem(conn, &buyer, &other_product).unwrap_err().message(), "apple_product_mismatch");

        let mut expired = good.clone();
        expired["expiresDate"] = json!(millis(SystemTime::now() - Duration::from_secs(3600)));
        assert_eq!(redeem(conn, &buyer, &expired).unwrap_err().message(), "apple_transaction_expired");

        // A transaction that isn't Apple-signed is refused before anything else.
        let forged = RedeemAppleTransactionRequest { signed_transaction: format!("{}.x", sign(&good)) };
        assert!(redeem_apple_transaction_with(&verifier(), forged, &buyer, SystemTime::now(), conn).is_err());

        // None of that recorded anything; once the sandbox is allowed, the sandbox transaction goes through.
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);
        configure_apple(conn, BUNDLE, true);
        redeem(conn, &buyer, &sandbox)?;
        Ok(())
    });
}

#[test]
fn redeeming_needs_the_app_store_enabled() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        configure_market(conn, true);
        let buyer = create_user(conn, "apple_disabled");
        let payload = transaction_payload("6001", "6000", "x", &uuid::Uuid::new_v4().to_string(), None);
        assert_eq!(redeem(conn, &buyer, &payload).unwrap_err().message(), "apple_not_configured");
        Ok(())
    });
}

// --- renewals, cancellation and refunds ------------------------------------------------------------------------

fn subscribe(
    conn: &mut crate::db_connection::PgPooledConnection,
    buyer: &models::User,
    original: &str,
    expires: SystemTime,
) -> (models::MarketProduct, ApplePurchase, MarketSubscription) {
    subscribe_to(conn, buyer, original, expires, "org.rellm.test.storage")
}

fn subscribe_to(
    conn: &mut crate::db_connection::PgPooledConnection,
    buyer: &models::User,
    original: &str,
    expires: SystemTime,
    apple_product_id: &str,
) -> (models::MarketProduct, ApplePurchase, MarketSubscription) {
    let product = a_product(conn, Some(apple_product_id), PurchasePeriod::Monthly);
    let attempt = start(conn, buyer, &product);
    let payload = transaction_payload(original, original, apple_product_id, &attempt.app_account_token, Some(expires));
    let subscription = redeem(conn, buyer, &payload).expect("first transaction should redeem");
    (product, attempt, subscription)
}

/// The termination job compares with the database's `now()` (the start of the spec's transaction), so a subscription that ended
/// "just now" has to be moved back in time first.
fn backdate_end(conn: &mut crate::db_connection::PgPooledConnection, id: &str) {
    let hour_ago = SystemTime::now() - Duration::from_secs(3600);
    diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(row(conn, id).id)))
        .set((market_subscriptions::canceled_at.eq(hour_ago), market_subscriptions::renews_at.eq(hour_ago)))
        .execute(conn)
        .unwrap();
}

fn notification(kind: &str, subtype: &str, transaction: Option<&Value>) -> String {
    notification_signed_at(kind, subtype, transaction, millis(SystemTime::now()))
}

fn notification_signed_at(kind: &str, subtype: &str, transaction: Option<&Value>, signed_ms: i64) -> String {
    let mut payload = json!({
        "signedDate": signed_ms,
        "notificationType": kind,
        "subtype": subtype,
        "notificationUUID": uuid::Uuid::new_v4().to_string(),
        "data": { "bundleId": BUNDLE, "environment": "Production" },
    });
    if let Some(transaction) = transaction {
        payload["data"]["signedTransactionInfo"] = json!(sign(transaction));
    }
    sign(&payload)
}

fn deliver(conn: &mut crate::db_connection::PgPooledConnection, signed: &str) -> Result<(), tonic::Status> {
    let config = apple_purchases::usable_server_apple_config(conn).expect("configured");
    apple_purchases::handle_notification(&verifier(), signed, &config, SystemTime::now(), conn)
}

#[test]
fn a_renewal_extends_the_subscription_and_adds_to_the_billing_history() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_renew");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "7000", in_days(30));

        let next_end = in_days(60);
        let renewal = transaction_payload("7001", "7000", "org.rellm.test.storage", &attempt.app_account_token, Some(next_end));
        // Apple's notification arrives first (the app isn't running), then the app redeems the same transaction.
        deliver(conn, &notification("DID_RENEW", "", Some(&renewal)))?;
        let after = redeem(conn, &buyer, &renewal)?;
        assert_eq!(after.id, subscription.id);
        assert_eq!(after.billing_history.len(), 2);
        let renews_at = row(conn, &subscription.id).renews_at.unwrap();
        assert!(renews_at.duration_since(next_end).map_or_else(|e| e.duration(), |d| d) < Duration::from_secs(1));
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);

        // An older renewal arriving late is recorded but doesn't move the end back.
        let old = transaction_payload("7002", "7000", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(15)));
        redeem(conn, &buyer, &old)?;
        assert_eq!(row(conn, &subscription.id).renews_at.unwrap(), renews_at);
        Ok(())
    });
}

#[test]
fn turning_auto_renew_off_and_on_cancels_and_resumes_the_subscription() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_autorenew");
        let (product, _attempt, subscription) = subscribe(conn, &buyer, "8000", in_days(30));
        let any_transaction = transaction_payload("8000", "8000", "org.rellm.test.storage", "", Some(in_days(30)));

        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&any_transaction)))?;
        let canceled = row(conn, &subscription.id);
        assert!(canceled.canceled_at.is_some());
        // Still paid for, so the entitlement stays: canceled-but-active, and the slot is free again.
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        // Doing it twice changes nothing.
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&any_transaction)))?;
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);

        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", Some(&any_transaction)))?;
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);
        Ok(())
    });
}

#[test]
fn buying_again_after_canceling_brings_the_subscription_back() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_resubscribe");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "8500", in_days(30));
        let any_transaction = transaction_payload("8500", "8500", "org.rellm.test.storage", "", Some(in_days(30)));
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&any_transaction)))?;

        let resubscribe = transaction_payload("8501", "8500", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(60)));
        let revived = redeem(conn, &buyer, &resubscribe)?;
        assert_eq!(revived.id, subscription.id);
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);
        Ok(())
    });
}

#[test]
fn expiry_ends_the_subscription_and_the_termination_job_takes_the_entitlement_back() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_expire");
        let period_end = in_days(30);
        let (product, _attempt, subscription) = subscribe(conn, &buyer, "9000", period_end);
        // Apple's notice names the period that ended, which is the one the subscription is on.
        let expired = transaction_payload("9000", "9000", "org.rellm.test.storage", "", Some(period_end));

        deliver(conn, &notification("EXPIRED", "VOLUNTARY", Some(&expired)))?;
        let ended = row(conn, &subscription.id);
        assert!(ended.canceled_at.is_some());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);

        backdate_end(conn, &subscription.id);
        crate::logic::terminate_subscriptions_of_type(PurchaseType::MediaStorage, conn)?;
        assert!(row(conn, &subscription.id).service_terminated_at.is_some());
        assert_ne!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        Ok(())
    });
}

#[test]
fn a_refund_records_the_refund_and_ends_the_subscription_at_once() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_refund");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "9100", in_days(30));
        let mut refunded = transaction_payload("9100", "9100", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        refunded["revocationDate"] = json!(millis(SystemTime::now()));

        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?; // redelivered
        let subscription_row_id = row(conn, &subscription.id).id;
        let amounts: Vec<i32> = market_payments::table
            .inner_join(market_purchases::table)
            .filter(market_purchases::subscription_id.eq(subscription_row_id))
            .order(market_payments::id.asc())
            .select(market_payments::amount)
            .load(conn)
            .unwrap();
        assert_eq!(amounts, vec![1199, -1199]);
        let ended = row(conn, &subscription.id);
        assert!(ended.canceled_at.is_some());
        assert!(ended.renews_at.unwrap() <= SystemTime::now());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);
        backdate_end(conn, &subscription.id);
        crate::logic::terminate_subscriptions_of_type(PurchaseType::MediaStorage, conn)?;
        assert!(row(conn, &subscription.id).service_terminated_at.is_some());
        Ok(())
    });
}

#[test]
fn notifications_about_purchases_this_server_never_made_are_acknowledged_and_ignored() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let foreign = transaction_payload("9900", "9900", "org.rellm.test.storage", &uuid::Uuid::new_v4().to_string(), Some(in_days(30)));
        deliver(conn, &notification("SUBSCRIBED", "INITIAL_BUY", Some(&foreign)))?;
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&foreign)))?;
        deliver(conn, &notification("REFUND", "", Some(&foreign)))?;
        deliver(conn, &notification("TEST", "", None))?;
        let count: i64 = market_subscriptions::table.count().get_result(conn).unwrap();
        assert_eq!(count, market_subscriptions::table.filter(market_subscriptions::apple_original_transaction_id.is_null()).count().get_result::<i64>(conn).unwrap());
        // A notification that isn't Apple-signed is refused outright.
        let forged = format!("{}x", notification("TEST", "", None));
        assert!(deliver(conn, &forged).is_err());
        Ok(())
    });
}

#[test]
fn a_new_subscription_can_start_from_apples_notification_before_the_app_redeems_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_notified_first");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let first = transaction_payload("9200", "9200", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("SUBSCRIBED", "INITIAL_BUY", Some(&first)))?;
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        // The app's own redeem then finds it already recorded.
        let subscription = redeem(conn, &buyer, &first)?;
        assert_eq!(subscription.billing_history.len(), 1);
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);
        Ok(())
    });
}

#[test]
fn late_notices_about_an_older_period_never_end_what_a_renewal_already_paid_for() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_late_notice");
        let first_end = in_days(30);
        let (_product, attempt, subscription) = subscribe(conn, &buyer, "9300", first_end);
        let renewal = transaction_payload("9301", "9300", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(60)));
        redeem(conn, &buyer, &renewal)?;
        let renewed_until = row(conn, &subscription.id).renews_at.unwrap();

        // The first period's expiry and refund arrive after the renewal: they are about a period that is over anyway.
        let first = transaction_payload("9300", "9300", "org.rellm.test.storage", &attempt.app_account_token, Some(first_end));
        deliver(conn, &notification("EXPIRED", "VOLUNTARY", Some(&first)))?;
        let mut refunded_first = first.clone();
        refunded_first["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded_first)))?;

        let after = row(conn, &subscription.id);
        assert!(after.canceled_at.is_none(), "the renewed period is still paid for");
        assert_eq!(after.renews_at.unwrap(), renewed_until);
        // The first period's money was still given back.
        let amounts: Vec<i32> = market_payments::table
            .inner_join(market_purchases::table)
            .filter(market_purchases::subscription_id.eq(after.id))
            .order(market_payments::id.asc())
            .select(market_payments::amount)
            .load(conn)
            .unwrap();
        assert_eq!(amounts, vec![1199, 1199, -1199]);
        Ok(())
    });
}

#[test]
fn someone_elses_revoked_receipt_changes_nothing() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let owner = create_user(conn, "apple_refund_owner");
        let other = create_user(conn, "apple_refund_other");
        let (_product, attempt, subscription) = subscribe(conn, &owner, "9400", in_days(30));
        let mut revoked = transaction_payload("9400", "9400", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        revoked["revocationDate"] = json!(millis(SystemTime::now()));

        let err = redeem(conn, &other, &revoked).unwrap_err();
        assert_eq!(err.message(), "apple_transaction_not_yours");
        let after = row(conn, &subscription.id);
        assert!(after.canceled_at.is_none(), "another account's submission can't end the subscription");
        let refunds: i64 = market_payments::table.filter(market_payments::amount.lt(0)).count().get_result(conn).unwrap();
        assert_eq!(refunds, 0);
        Ok(())
    });
}

#[test]
fn a_refund_that_arrives_before_the_first_redemption_still_keeps_the_receipt_from_fulfilling() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_early_refund");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let mut revoked = transaction_payload("9500", "9500", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        revoked["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&revoked)))?;

        // The original receipt is still validly signed, and says nothing about the revocation.
        let original = transaction_payload("9500", "9500", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        let err = redeem(conn, &buyer, &original).unwrap_err();
        assert_eq!(err.message(), "apple_transaction_revoked");
        let subscriptions: i64 = market_subscriptions::table
            .filter(market_subscriptions::buyer_id.eq(buyer.id))
            .count()
            .get_result(conn)
            .unwrap();
        assert_eq!(subscriptions, 0, "nothing was created for a revoked purchase");
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);
        Ok(())
    });
}

#[test]
fn turning_auto_renew_off_before_the_first_redemption_starts_the_subscription_canceled() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_early_off");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let first = transaction_payload("9600", "9600", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&first)))?;

        let subscription = redeem(conn, &buyer, &first)?;
        let created = row(conn, &subscription.id);
        assert!(created.canceled_at.is_some(), "it must not renew");
        assert!(created.renews_at.is_some_and(|end| end > SystemTime::now()), "but it is paid up");
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0, "a canceled subscription holds no slot");
        Ok(())
    });
}

#[test]
fn editing_the_catalogs_app_store_id_does_not_strand_open_purchases_or_renewals() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_catalog_edit");
        let product = a_product(conn, Some("org.rellm.test.old"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        assert_eq!(attempt.apple_product_id, "org.rellm.test.old");
        // The admin remaps the product while the buyer is still in the App Store's sheet.
        diesel::update(market_products::table.filter(market_products::id.eq(product.id)))
            .set(market_products::apple_product_id.eq(Some("org.rellm.test.new")))
            .execute(conn)
            .unwrap();

        let first = transaction_payload("9700", "9700", "org.rellm.test.old", &attempt.app_account_token, Some(in_days(30)));
        let subscription = redeem(conn, &buyer, &first).expect("what was promised when the attempt began is what counts");
        // ... and so do its renewals.
        let renewal = transaction_payload("9701", "9700", "org.rellm.test.old", &attempt.app_account_token, Some(in_days(60)));
        assert_eq!(redeem(conn, &buyer, &renewal)?.id, subscription.id);
        // A receipt for any other product is still refused.
        let wrong = transaction_payload("9702", "9700", "org.rellm.test.other", &attempt.app_account_token, Some(in_days(90)));
        assert_eq!(redeem(conn, &buyer, &wrong).unwrap_err().message(), "apple_product_mismatch");
        Ok(())
    });
}

#[test]
fn open_purchase_attempts_hold_the_slots_of_a_limited_product() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let first = create_user(conn, "apple_last_slot_a");
        let second = create_user(conn, "apple_last_slot_b");
        let product = a_product(conn, Some("org.rellm.test.limited"), PurchasePeriod::Monthly);
        diesel::update(market_products::table.filter(market_products::id.eq(product.id)))
            .set(market_products::available_count.eq(1))
            .execute(conn)
            .unwrap();
        start(conn, &first, &product);
        let err = make_market_purchase(
            MakeMarketPurchaseRequest {
                market_product_id: product.id.to_proto_id(),
                payment_provider: PaymentProvider::Apple as i32,
                ..Default::default()
            },
            &second,
            conn,
        )
        .unwrap_err();
        assert_eq!(err.message(), "product_sold_out", "the last slot is spoken for while its buyer is paying");
        // The buyer who closed the App Store sheet and tries again isn't competing with themself.
        start(conn, &first, &product);
        Ok(())
    });
}

// --- what the server's own jobs and RPCs do with Apple-billed subscriptions -------------------------------------

#[test]
fn an_apple_billed_subscription_cannot_be_canceled_here() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_cancel");
        let (_product, _attempt, subscription) = subscribe(conn, &buyer, "9300", in_days(30));
        let err = cancel_market_subscription(subscription.clone(), &buyer, conn).unwrap_err();
        assert_eq!((err.code(), err.message()), (tonic::Code::FailedPrecondition, "manage_in_app_store"));
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        Ok(())
    });
}

#[test]
fn the_renewal_job_never_charges_apple_subscriptions_and_ends_ones_whose_renewal_never_arrived() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let recent = create_user(conn, "apple_job_recent");
        let overdue = create_user(conn, "apple_job_overdue");
        let (_p1, _a1, just_due) = subscribe_to(conn, &recent, "9400", in_days(30), "org.rellm.test.one");
        let (_p2, _a2, long_overdue) = subscribe_to(conn, &overdue, "9401", in_days(30), "org.rellm.test.two");
        // Make both due: one an hour ago (Apple will likely tell us shortly), one 45 days ago, well past the longest billing grace period Apple offers (it never did).
        for (id, ago) in [(&just_due.id, 3600), (&long_overdue.id, 45 * 24 * 3600)] {
            diesel::update(market_subscriptions::table.filter(market_subscriptions::id.eq(row(conn, id).id)))
                .set(market_subscriptions::renews_at.eq(SystemTime::now() - Duration::from_secs(ago)))
                .execute(conn)
                .unwrap();
        }
        renew_subscriptions_of_type(PurchaseType::MediaStorage, conn)?;
        assert!(row(conn, &just_due.id).canceled_at.is_none());
        assert!(row(conn, &long_overdue.id).canceled_at.is_some());
        Ok(())
    });
}

#[test]
fn the_built_in_root_is_apples_root_ca_g3() {
    use x509_parser::prelude::FromDer;
    let der = include_bytes!("../logic/market/apple_root_ca_g3.cer");
    let digest = ring::digest::digest(&ring::digest::SHA256, der);
    let hex: String = digest.as_ref().iter().map(|b| format!("{b:02x}")).collect();
    // https://www.apple.com/certificateauthority/ lists this fingerprint for "Apple Root CA - G3".
    assert_eq!(hex, "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179");
    let (_, cert) = x509_parser::certificate::X509Certificate::from_der(der).unwrap();
    assert!(cert.subject().to_string().contains("Apple Root CA - G3"));
    assert!(cert.validity().is_valid());
}

#[test]
fn settings_and_payment_methods_stored_before_the_app_store_still_read() {
    // `market_settings` as an older server wrote it: no `apple_*` keys.
    let old_settings: MarketSettings = serde_json::from_value(json!({ "enabled": true, "stripe_configured": true })).unwrap();
    assert!(old_settings.enabled);
    assert!(old_settings.apple_config.is_none());
    // A card as an older server recorded it: no `via_app_store`.
    let old_card = json!({ "card_brand": "visa", "card_last4": "4242", "card_exp_month": 12, "card_exp_year": 2030 });
    let method = crate::marshaling::method_json_to_market_payment_method(&Some(old_card.clone())).unwrap();
    assert_eq!((method.card_brand.as_str(), method.via_app_store), ("visa", false));
    assert!(crate::marshaling::method_json_to_market_refund_method(&Some(old_card)).is_some());
    // And the App Store's own marker reads back.
    let apple = crate::marshaling::method_json_to_market_payment_method(&Some(crate::marshaling::app_store_method_json())).unwrap();
    assert!(apple.via_app_store);
}


// --- review follow-ups: per-transaction revocation, ordering of renewal-setting notices, late receipts ----------

#[test]
fn an_early_refund_blocks_only_the_refunded_transaction_and_reversing_it_unblocks_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_early_refund_scope");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let token = attempt.app_account_token.clone();
        let mut refunded = transaction_payload("9800", "9800", "org.rellm.test.storage", &token, Some(in_days(30)));
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;

        // An older period was refunded; a different, still-paid period of the same subscription redeems fine.
        let renewal = transaction_payload("9801", "9800", "org.rellm.test.storage", &token, Some(in_days(30)));
        let subscription = redeem(conn, &buyer, &renewal)?;
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        Ok(())
    });
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_refund_reversed");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let token = attempt.app_account_token.clone();
        let paid = transaction_payload("9810", "9810", "org.rellm.test.storage", &token, Some(in_days(30)));
        let mut refunded = paid.clone();
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        assert_eq!(redeem(conn, &buyer, &paid).unwrap_err().message(), "apple_transaction_revoked");
        // Apple reverses the refund: the same receipt is good again.
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&paid)))?;
        redeem(conn, &buyer, &paid)?;
        Ok(())
    });
}

#[test]
fn the_renewal_setting_signed_last_wins_whatever_order_notices_arrive_in() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_notice_order");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let first = transaction_payload("9900", "9900", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        let now = millis(SystemTime::now());
        // Turned off at `now - 2000`, back on at `now - 1000`; the "off" notice is the one that arrives late.
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", Some(&first), now - 1000))?;
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&first), now - 2000))?;
        let subscription = redeem(conn, &buyer, &first)?;
        assert!(row(conn, &subscription.id).canceled_at.is_none(), "the later \"on\" stands");
        Ok(())
    });
}

#[test]
fn an_older_receipt_arriving_late_does_not_reapply_the_entitlement() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_late_receipt");
        let (_product, attempt, _subscription) = subscribe(conn, &buyer, "9950", in_days(60));
        // Something (a usage reduction, an admin) changed the buyer's grant after it was applied.
        diesel::update(crate::schema::users::table.filter(crate::schema::users::id.eq(buyer.id)))
            .set(crate::schema::users::media_storage_limit_bytes.eq(Some(1_i64)))
            .execute(conn)
            .unwrap();
        // The previous period's transaction turns up now: recorded, but it extends nothing and so grants nothing again.
        let older = transaction_payload("9949", "9950", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("DID_RENEW", "", Some(&older)))?;
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(1));
        Ok(())
    });
}

#[test]
fn a_refunded_transaction_never_counts_as_paid_whatever_arrives_first_or_after() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_refunds_many");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let token = attempt.app_account_token.clone();
        // Two periods refunded before anything was redeemed.
        for id in ["9960", "9961"] {
            let mut refunded = transaction_payload(id, "9960", "org.rellm.test.storage", &token, Some(in_days(30)));
            refunded["revocationDate"] = json!(millis(SystemTime::now()));
            deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        }
        // A third period is paid and starts the subscription.
        let paid = transaction_payload("9962", "9960", "org.rellm.test.storage", &token, Some(in_days(30)));
        redeem(conn, &buyer, &paid)?;
        // The refunded periods' original receipts are still validly signed, but neither redeems -- now a renewal, not a first purchase.
        for id in ["9960", "9961"] {
            let receipt = transaction_payload(id, "9960", "org.rellm.test.storage", &token, Some(in_days(60)));
            assert_eq!(redeem(conn, &buyer, &receipt).unwrap_err().message(), "apple_transaction_revoked");
            deliver(conn, &notification("DID_RENEW", "", Some(&receipt))).unwrap_err();
        }
        Ok(())
    });
}

#[test]
fn reversing_a_refund_restores_the_subscription_it_ended() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_refund_restored");
        let (product, _attempt, subscription) = subscribe(conn, &buyer, "9970", in_days(30));
        let id = subscription.id.clone();
        let mut refunded = transaction_payload("9970", "9970", "org.rellm.test.storage", &_attempt.app_account_token, Some(in_days(30)));
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        assert!(row(conn, &id).canceled_at.is_some());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);

        let paid = transaction_payload("9970", "9970", "org.rellm.test.storage", &_attempt.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&paid)))?;
        let restored = row(conn, &id);
        assert!(restored.canceled_at.is_none());
        assert!(restored.renews_at.is_some_and(|end| end > SystemTime::now()));
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1, "it holds its slot again");
        // A repeated reversal changes nothing.
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&paid)))?;
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);
        Ok(())
    });
}

#[test]
fn reversing_a_refund_keeps_a_cancellation_the_buyer_made_before_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_refund_canceled");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "9971", in_days(30));
        let id = subscription.id.clone();
        let paid = transaction_payload("9971", "9971", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&paid)))?;
        assert!(row(conn, &id).canceled_at.is_some());
        let sold_after_cancel = models::get_market_product(product.id, conn)?.sold_count;

        let mut refunded = paid.clone();
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&paid)))?;
        let restored = row(conn, &id);
        // The period is back, but the buyer's own cancellation still stands and the slot stays released.
        assert!(restored.canceled_at.is_some());
        assert!(restored.service_terminated_at.is_none());
        assert!(restored.renews_at.is_some_and(|end| end > SystemTime::now()));
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, sold_after_cancel);
        Ok(())
    });
}

#[test]
fn reversing_the_refund_of_a_renewal_never_recorded_records_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_refund_unrecorded");
        let (_product, attempt, subscription) = subscribe(conn, &buyer, "9972", in_days(30));
        let id = subscription.id.clone();
        let first_end = row(conn, &id).renews_at.unwrap();
        // The renewal is refunded before the server ever saw it charged, then the refund is reversed.
        let renewal = transaction_payload("9973", "9972", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(60)));
        let mut refunded = renewal.clone();
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&renewal)))?;
        let restored = row(conn, &id);
        assert!(restored.canceled_at.is_none());
        assert!(restored.renews_at.unwrap() > first_end, "the renewal's period is recorded");
        Ok(())
    });
}

#[test]
fn a_renewal_notice_without_an_account_token_is_still_remembered_for_a_later_refund_reversal() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_tokenless_notice");
        let (_product, attempt, subscription) = subscribe(conn, &buyer, "9974", in_days(30));
        let id = subscription.id.clone();
        let paid = transaction_payload("9974", "9974", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        let mut tokenless = paid.clone();
        tokenless.as_object_mut().unwrap().remove("appAccountToken");
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&tokenless)))?;
        assert!(row(conn, &id).canceled_at.is_some());

        let mut refunded = paid.clone();
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&paid)))?;
        assert!(row(conn, &id).canceled_at.is_some(), "the buyer's cancellation survives the refund and its reversal");
        Ok(())
    });
}

#[test]
fn renewal_setting_order_holds_across_the_first_redemption_and_old_receipts_revive_nothing() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_order_across");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let first = transaction_payload("9980", "9980", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(60)));
        let now = millis(SystemTime::now());
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", Some(&first), now - 1000))?;
        let subscription = redeem(conn, &buyer, &first)?;
        // An older "off" arrives only after the redemption: it loses to the newer "on".
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&first), now - 2000))?;
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        // A newer "off" stands.
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&first), now + 1000))?;
        assert!(row(conn, &subscription.id).canceled_at.is_some());
        // A receipt for an older period, unseen until now, doesn't bring it back or touch the quota.
        diesel::update(crate::schema::users::table.filter(crate::schema::users::id.eq(buyer.id)))
            .set(crate::schema::users::media_storage_limit_bytes.eq(Some(1_i64)))
            .execute(conn)
            .unwrap();
        let older = transaction_payload("9979", "9980", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("DID_RENEW", "", Some(&older)))?;
        assert!(row(conn, &subscription.id).canceled_at.is_some());
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(1));
        Ok(())
    });
}

#[test]
fn reversing_the_refund_of_a_one_time_purchase_restores_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_one_time_reversed");
        let product = a_product(conn, Some("org.rellm.test.once"), PurchasePeriod::Indefinite);
        let attempt = start(conn, &buyer, &product);
        let paid = transaction_payload("9990", "9990", "org.rellm.test.once", &attempt.app_account_token, None);
        let subscription = redeem(conn, &buyer, &paid)?;
        let mut refunded = paid.clone();
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        assert!(row(conn, &subscription.id).canceled_at.is_some());
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&paid)))?;
        let restored = row(conn, &subscription.id);
        assert!(restored.canceled_at.is_none());
        assert!(restored.renews_at.is_none());
        Ok(())
    });
}

// --- the termination job, reinstated old charges, and subdomain labels in flight --------------------------------------

#[test]
fn the_termination_job_does_not_take_back_what_a_refund_reversal_just_restored() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_term_race");
        let period_end = in_days(30);
        let (_product, attempt, subscription) = subscribe(conn, &buyer, "9800", period_end);
        let mut refunded = transaction_payload("9800", "9800", "org.rellm.test.storage", &attempt.app_account_token, Some(period_end));
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        backdate_end(conn, &subscription.id);
        // The job lists the subscription as due...
        let listed = row(conn, &subscription.id);
        assert!(listed.canceled_at.is_some() && listed.service_terminated_at.is_none());
        // ...but the refund is reversed before it gets to it.
        let original = transaction_payload("9800", "9800", "org.rellm.test.storage", &attempt.app_account_token, Some(period_end));
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&original)))?;
        let ended = apple_purchases::terminate_apple_subscription(
            &listed,
            "9800",
            PurchaseType::MediaStorage,
            SystemTime::now(),
            conn,
        )?;
        assert!(!ended, "a restored subscription is no longer due");
        let after = row(conn, &subscription.id);
        assert!(after.service_terminated_at.is_none() && after.canceled_at.is_none());
        Ok(())
    });
}

#[test]
fn reversing_the_refund_of_a_first_charge_after_its_period_ended_still_records_the_charge() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_old_reinstated");
        let product = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let ended_at = SystemTime::now() - Duration::from_secs(3 * 24 * 3600);
        let charge = transaction_payload("9810", "9810", "org.rellm.test.storage", &attempt.app_account_token, Some(ended_at));
        let mut refunded = charge.clone();
        refunded["revocationDate"] = json!(millis(SystemTime::now() - Duration::from_secs(10 * 24 * 3600)));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&charge)))?;

        let purchases: i64 = market_purchases::table
            .filter(market_purchases::buyer_id.eq(buyer.id))
            .filter(market_purchases::apple_transaction_id.eq("9810"))
            .count()
            .get_result(conn).unwrap();
        assert_eq!(purchases, 1, "the charge is in the billing history");
        let subscription = market_subscriptions::table
            .filter(market_subscriptions::buyer_id.eq(buyer.id))
            .first::<models::MarketSubscription>(conn).unwrap();
        assert!(subscription.service_terminated_at.is_some(), "its period is over: nothing is entitled");
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0, "and it holds no slot");
        // Delivered again, it changes nothing.
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&charge)))?;
        let purchases: i64 = market_purchases::table.filter(market_purchases::buyer_id.eq(buyer.id)).count().get_result(conn).unwrap();
        assert_eq!(purchases, 1);
        Ok(())
    });
}

#[test]
fn a_label_someone_is_paying_for_through_the_app_store_is_held_for_them() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "AppleLabelHold");
        let rival = create_user(conn, "applelabelhold");
        let product = diesel::insert_into(market_products::table)
            .values(&models::NewMarketProduct {
                product_type: PurchaseType::Subdomain.to_string_purchase_type(),
                period: PurchasePeriod::Monthly.to_string_purchase_period(),
                amount: 300,
                currency: 840,
                details: serde_json::to_value(SubdomainSubscriptionDetails::default()).unwrap(),
                available_count: 0,
            })
            .get_result::<models::MarketProduct>(conn).unwrap();
        diesel::update(market_products::table.filter(market_products::id.eq(product.id)))
            .set(market_products::apple_product_id.eq(Some("org.rellm.test.subdomain")))
            .execute(conn).unwrap();

        // Before anyone starts, the label is free for either of them.
        crate::logic::subdomains::check_label_for(&rival, conn)?;
        start(conn, &buyer, &product);
        // The buyer's own checks still pass (their own attempt is not a competitor), the rival's don't.
        crate::logic::subdomains::check_label_for(&buyer, conn)?;
        let refused = crate::logic::subdomains::check_label_for(&rival, conn).unwrap_err();
        assert_eq!(refused.message(), "subdomain_taken");
        Ok(())
    });
}

// --- one Apple Account, several Rellm accounts or products ---------------------------------------------------------

/// Apple keeps one original transaction ID per Apple Account and subscription group, so a second Rellm account paying from the
/// same phone after the first one's subscription ended arrives under the first one's ID, with its own token.
#[test]
fn another_account_buying_with_the_same_apple_account_gets_its_own_subscription() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let first = create_user(conn, "apple_household_1");
        let second = create_user(conn, "apple_household_2");
        let period_end = in_days(30);
        let (product, first_attempt, old) = subscribe(conn, &first, "9100", period_end);
        let expired = transaction_payload("9100", "9100", "org.rellm.test.storage", &first_attempt.app_account_token, Some(period_end));
        deliver(conn, &notification("EXPIRED", "VOLUNTARY", Some(&expired)))?;

        let attempt = start(conn, &second, &product);
        // Before the purchase is reported, a notice with the new token touches nobody else's subscription.
        let payload = transaction_payload("9101", "9100", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(60)));
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", Some(&payload)))?;
        assert!(row(conn, &old.id).canceled_at.is_some());
        // The first account can't redeem it, and trying changes nothing.
        assert_eq!(redeem(conn, &first, &payload).unwrap_err().message(), "apple_transaction_not_yours");
        assert_eq!(row(conn, &old.id).apple_original_transaction_id.as_deref(), Some("9100"));

        // Apple's notification and the app both report it, as usual.
        deliver(conn, &notification("SUBSCRIBED", "RESUBSCRIBE", Some(&payload)))?;
        let new = redeem(conn, &second, &payload)?;
        assert_ne!(new.id, old.id);
        assert_eq!(models::get_user(second.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        assert!(row(conn, &old.id).canceled_at.is_some(), "the first account's stays ended");
        assert_eq!(old.billing_history.len(), 1);
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1);

        // Renewals and cancellation follow the new one; a late notice of the old one doesn't touch it.
        let renewal = transaction_payload("9102", "9100", "org.rellm.test.storage", &attempt.app_account_token, Some(in_days(90)));
        deliver(conn, &notification("DID_RENEW", "", Some(&renewal)))?;
        assert_eq!(redeem(conn, &second, &renewal)?.billing_history.len(), 2);
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&expired)))?;
        deliver(conn, &notification("EXPIRED", "VOLUNTARY", Some(&expired)))?;
        assert!(row(conn, &new.id).canceled_at.is_none());
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&renewal)))?;
        assert!(row(conn, &new.id).canceled_at.is_some());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);

        // The replaced one is still Apple's: neither canceled nor resumed here, and its entitlement ended with the takeover.
        let shown = build_subscriptions_for_buyers(&[first.id], conn)?.remove(&first.id).unwrap_or_default();
        assert_eq!(shown[0].billed_by, PaymentProvider::Apple as i32);
        assert!(row(conn, &old.id).service_terminated_at.is_some());
        assert_ne!(models::get_user(first.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        assert_eq!(models::get_user(second.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        Ok(())
    });
}

#[test]
fn a_late_receipt_never_takes_the_subscription_from_whoever_pays_now() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let first = create_user(conn, "apple_late_1");
        let second = create_user(conn, "apple_late_2");
        let (product, _, current) = subscribe(conn, &first, "9200", in_days(30));
        let attempt = start(conn, &second, &product);
        let over = SystemTime::now() - Duration::from_secs(60);
        let late = transaction_payload("9201", "9200", "org.rellm.test.storage", &attempt.app_account_token, Some(over));
        assert_eq!(redeem(conn, &second, &late).unwrap_err().message(), "apple_transaction_expired");
        let kept = row(conn, &current.id);
        assert!(kept.canceled_at.is_none());
        assert_eq!(kept.apple_original_transaction_id.as_deref(), Some("9200"));
        Ok(())
    });
}

/// Two products in one subscription group: Apple swaps one for the other instead of selling both.
#[test]
fn moving_up_to_another_product_of_the_group_replaces_the_subscription() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_upgrade");
        let (small, _, old) = subscribe(conn, &buyer, "9300", in_days(30));
        let big = a_product(conn, Some("org.rellm.test.big"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &big);
        let upgrade = transaction_payload("9301", "9300", "org.rellm.test.big", &attempt.app_account_token, Some(in_days(31)));
        deliver(conn, &notification("DID_CHANGE_RENEWAL_PREF", "UPGRADE", Some(&upgrade)))?;

        let new = redeem(conn, &buyer, &upgrade)?;
        assert_ne!(new.id, old.id);
        assert_eq!(row(conn, &new.id).product_id, big.id);
        let replaced = row(conn, &old.id);
        assert!(replaced.canceled_at.is_some() && replaced.renews_at.unwrap() <= SystemTime::now());
        assert_eq!(models::get_market_product(small.id, conn)?.sold_count, 0);
        assert_eq!(models::get_market_product(big.id, conn)?.sold_count, 1);
        Ok(())
    });
}

/// Subscribing again after a lapse is a new attempt; once paid it no longer counts as an open one, and what Apple says about it
/// is what counts.
#[test]
fn subscribing_again_links_the_new_attempt_to_the_subscription_it_brought_back() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_again");
        let period_end = in_days(30);
        let (product, first, subscription) = subscribe(conn, &buyer, "9400", period_end);
        let old = transaction_payload("9400", "9400", "org.rellm.test.storage", &first.app_account_token, Some(period_end));
        deliver(conn, &notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&old)))?;
        deliver(conn, &notification("EXPIRED", "VOLUNTARY", Some(&old)))?;

        let again = start(conn, &buyer, &product);
        assert_ne!(again.app_account_token, first.app_account_token);
        assert_eq!(models::count_open_apple_intents(product.id, 0, conn)?, 1);
        let payload = transaction_payload("9401", "9400", "org.rellm.test.storage", &again.app_account_token, Some(in_days(60)));
        assert_eq!(redeem(conn, &buyer, &payload)?.id, subscription.id);
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        assert_eq!(models::count_open_apple_intents(product.id, 0, conn)?, 0);

        // A refund and its reversal bring it back renewing: the first attempt's "off" is history. (Everything here has the
        // spec transaction's `NOW()`, so the first attempt is moved back to when it would have been made.)
        diesel::update(apple_purchase_intents::table.filter(apple_purchase_intents::token.eq(&first.app_account_token)))
            .set(apple_purchase_intents::created_at.eq(SystemTime::now() - Duration::from_secs(30 * 24 * 60 * 60)))
            .execute(conn)
            .unwrap();
        deliver(conn, &notification("REFUND", "", Some(&payload)))?;
        assert!(row(conn, &subscription.id).canceled_at.is_some());
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&payload)))?;
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        Ok(())
    });
}

fn purchased(mut payload: Value, at: SystemTime) -> Value {
    payload["purchaseDate"] = json!(millis(at));
    payload
}

fn minutes_ago(minutes: u64) -> SystemTime {
    SystemTime::now() - Duration::from_secs(minutes * 60)
}

/// The replaced subscription's entitlement is taken back before the new one's is granted, so the termination job has nothing left
/// to undo.
#[test]
fn an_upgrade_keeps_its_entitlement_when_the_termination_job_runs() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_upgrade_kept");
        let (_, _, old) = subscribe(conn, &buyer, "9500", in_days(30));
        let big = a_product(conn, Some("org.rellm.test.big"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &big);
        let upgrade = transaction_payload("9501", "9500", "org.rellm.test.big", &attempt.app_account_token, Some(in_days(31)));
        redeem(conn, &buyer, &upgrade)?;
        assert!(row(conn, &old.id).service_terminated_at.is_some());
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));

        backdate_end(conn, &old.id);
        crate::logic::terminate_subscriptions_of_type(PurchaseType::MediaStorage, conn)?;
        assert_eq!(models::get_user(buyer.id, conn)?.media_storage_limit_bytes, Some(5_368_709_120));
        Ok(())
    });
}

/// Someone who renamed themself since keeps the label their subdomain was claimed under.
#[test]
fn moving_between_subdomain_products_keeps_the_label() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "applelabel");
        let mut products = vec![];
        for id in ["org.rellm.test.sub.small", "org.rellm.test.sub.big"] {
            let product = a_product(conn, Some(id), PurchasePeriod::Monthly);
            products.push(
                diesel::update(market_products::table.filter(market_products::id.eq(product.id)))
                    .set(market_products::product_type.eq(PurchaseType::Subdomain.to_string_purchase_type()))
                    .get_result::<models::MarketProduct>(conn)
                    .unwrap(),
            );
        }
        let first = start(conn, &buyer, &products[0]);
        redeem(conn, &buyer, &transaction_payload("9510", "9510", "org.rellm.test.sub.small", &first.app_account_token, Some(in_days(30))))?;
        let label = models::get_subdomain_summary(buyer.id, conn)?.subdomain;
        assert_eq!(label.as_deref(), Some("applelabel"));
        diesel::update(crate::schema::users::table.filter(crate::schema::users::id.eq(buyer.id)))
            .set(crate::schema::users::username.eq("applelabelrenamed"))
            .execute(conn)
            .unwrap();

        // The app won't start a second one, but an attempt from before the first was paid for can still be paid.
        let token = models::insert_apple_intent(buyer.id, products[1].id, "org.rellm.test.sub.big", None, conn)?.token;
        let renamed = models::get_user(buyer.id, conn)?;
        redeem(conn, &renamed, &transaction_payload("9511", "9510", "org.rellm.test.sub.big", &token, Some(in_days(31))))?;
        assert_eq!(models::get_subdomain_summary(buyer.id, conn)?.subdomain, label);
        Ok(())
    });
}

/// Whatever Apple still had to say about a subscription another one has replaced is recorded, and brings nothing back.
#[test]
fn late_notices_never_bring_a_replaced_subscription_back() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_replaced");
        let (small, first, old) = subscribe(conn, &buyer, "9520", in_days(30));
        let paid = transaction_payload("9520", "9520", "org.rellm.test.storage", &first.app_account_token, Some(in_days(30)));
        deliver(conn, &notification("REFUND", "", Some(&paid)))?;
        let big = a_product(conn, Some("org.rellm.test.big"), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &big);
        let upgrade = transaction_payload("9522", "9520", "org.rellm.test.big", &attempt.app_account_token, Some(in_days(61)));
        let new = redeem(conn, &buyer, &upgrade)?;

        let renewal = transaction_payload("9521", "9520", "org.rellm.test.storage", &first.app_account_token, Some(in_days(60)));
        for late in [
            notification("DID_RENEW", "", Some(&renewal)),
            notification("REFUND_REVERSED", "", Some(&paid)),
            notification("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", Some(&renewal)),
        ] {
            deliver(conn, &late)?;
            let replaced = row(conn, &old.id);
            assert!(replaced.canceled_at.is_some() && replaced.service_terminated_at.is_some());
            assert!(replaced.renews_at.unwrap() <= SystemTime::now());
            assert!(row(conn, &new.id).canceled_at.is_none());
        }
        assert!(models::get_market_purchase_by_apple_transaction_id("9521", conn)?.is_some(), "the charge is in the history");
        assert_eq!(models::get_market_product(small.id, conn)?.sold_count, 0);
        assert_eq!(models::get_market_product(big.id, conn)?.sold_count, 1);
        Ok(())
    });
}

/// Two purchases in quick succession, the first reported last: its period would nominally still run, but Apple has moved on.
#[test]
fn a_superseded_purchase_reported_late_does_not_take_the_newer_ones_place() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_superseded");
        let small = a_product(conn, Some("org.rellm.test.storage"), PurchasePeriod::Monthly);
        let big = a_product(conn, Some("org.rellm.test.big"), PurchasePeriod::Monthly);
        let for_small = start(conn, &buyer, &small);
        let for_big = start(conn, &buyer, &big);
        let first = transaction_payload("9530", "9530", "org.rellm.test.storage", &for_small.app_account_token, Some(in_days(30)));
        let first = purchased(first, minutes_ago(10));
        let second = transaction_payload("9531", "9530", "org.rellm.test.big", &for_big.app_account_token, Some(in_days(30)));
        let second = purchased(second, minutes_ago(5));

        let current = redeem(conn, &buyer, &second)?;
        assert_eq!(redeem(conn, &buyer, &first).unwrap_err().message(), "apple_transaction_expired");
        let kept = row(conn, &current.id);
        assert!(kept.canceled_at.is_none());
        assert_eq!(kept.apple_original_transaction_id.as_deref(), Some("9530"));

        // One made after it does take over.
        let again = transaction_payload("9532", "9530", "org.rellm.test.storage", &for_small.app_account_token, Some(in_days(30)));
        let back = redeem(conn, &buyer, &purchased(again, minutes_ago(1)))?;
        assert_ne!(back.id, current.id);
        assert!(row(conn, &current.id).canceled_at.is_some());
        Ok(())
    });
}

/// An open attempt is shared by a buyer's devices; paid for from two Apple Accounts it is two subscriptions, each with its own fate.
#[test]
fn one_attempt_paid_for_by_two_apple_accounts_is_two_subscriptions() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_two_accounts");
        let (product, attempt, one) = subscribe(conn, &buyer, "9540", in_days(30));
        let token = &attempt.app_account_token;
        let other = transaction_payload("9550", "9550", "org.rellm.test.storage", token, Some(in_days(30)));
        let two = redeem(conn, &buyer, &other)?;
        assert_ne!(one.id, two.id);
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 2);

        let renewal = transaction_payload("9551", "9550", "org.rellm.test.storage", token, Some(in_days(60)));
        deliver(conn, &notification("DID_RENEW", "", Some(&renewal)))?;
        assert_eq!(redeem(conn, &buyer, &renewal)?.id, two.id);

        // A setting of one, signed later, doesn't hide an earlier-signed one of the other.
        let first = transaction_payload("9540", "9540", "org.rellm.test.storage", token, Some(in_days(30)));
        let now = millis(SystemTime::now());
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_ENABLED", Some(&renewal), now))?;
        deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", Some(&first), now - 1000))?;
        assert!(row(conn, &one.id).canceled_at.is_some());
        assert!(row(conn, &two.id).canceled_at.is_none());

        // Refunding the second ends only the second, and a refund of one never recorded is remembered.
        let refunded = transaction_payload("9560", "9560", "org.rellm.test.storage", token, Some(in_days(30)));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        assert_eq!(redeem(conn, &buyer, &refunded).unwrap_err().message(), "apple_transaction_revoked");
        deliver(conn, &notification("REFUND", "", Some(&renewal)))?;
        assert!(row(conn, &two.id).canceled_at.is_some());
        assert!(row(conn, &one.id).renews_at.unwrap() > in_days(29));
        Ok(())
    });
}

const STORAGE: &str = "org.rellm.test.storage";

fn renewal_notice(conn: &mut crate::db_connection::PgPooledConnection, subtype: &str, transaction: &Value, at: SystemTime) {
    deliver(conn, &notification_signed_at("DID_CHANGE_RENEWAL_STATUS", subtype, Some(transaction), millis(at))).unwrap();
}

#[test]
fn renewal_settings_are_kept_apart_for_two_apple_accounts_on_one_attempt() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_two_settings");
        let product = a_product(conn, Some(STORAGE), PurchasePeriod::Monthly);
        let attempt = start(conn, &buyer, &product);
        let pay = |id: &str| purchased(transaction_payload(id, id, STORAGE, &attempt.app_account_token, Some(in_days(30))), minutes_ago(60));
        let first = redeem(conn, &buyer, &pay("9800"))?;
        let second = redeem(conn, &buyer, &pay("9810"))?;
        assert_ne!(first.id, second.id);

        // The second one's "off" arrives after the "on" that followed it.
        renewal_notice(conn, "AUTO_RENEW_ENABLED", &pay("9810"), minutes_ago(10));
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &pay("9810"), minutes_ago(20));
        assert!(row(conn, &second.id).canceled_at.is_none(), "the notice signed last wins");
        // The first one's setting is its own.
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &pay("9800"), minutes_ago(15));
        assert!(row(conn, &first.id).canceled_at.is_some());
        assert!(row(conn, &second.id).canceled_at.is_none());
        Ok(())
    });
}

#[test]
fn a_late_notice_from_before_a_repurchase_does_not_cancel_it() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_late_off");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "9820", in_days(30));
        let old = transaction_payload("9820", "9820", STORAGE, &attempt.app_account_token, Some(in_days(30)));
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &old, minutes_ago(50));
        assert!(row(conn, &subscription.id).canceled_at.is_some());

        let again = start(conn, &buyer, &product);
        let payment = purchased(transaction_payload("9821", "9820", STORAGE, &again.app_account_token, Some(in_days(60))), minutes_ago(30));
        assert_eq!(redeem(conn, &buyer, &payment)?.id, subscription.id);
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        // Signed before the new payment, delivered after it, with the old attempt's token.
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &old, minutes_ago(40));
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &payment, minutes_ago(5));
        assert!(row(conn, &subscription.id).canceled_at.is_some());
        Ok(())
    });
}

#[test]
fn a_late_notice_from_before_a_payment_does_not_cancel_a_subscription_still_active_when_it_was_made() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_late_off_active");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "9825", in_days(1));
        let old = transaction_payload("9825", "9825", STORAGE, &attempt.app_account_token, Some(in_days(1)));
        let payment = purchased(transaction_payload("9826", "9825", STORAGE, &attempt.app_account_token, Some(in_days(31))), minutes_ago(30));
        redeem(conn, &buyer, &payment)?;
        // The first this server hears of the earlier "off".
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &old, minutes_ago(40));
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 1, "and it keeps its slot");
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &payment, minutes_ago(5));
        assert!(row(conn, &subscription.id).canceled_at.is_some());
        Ok(())
    });
}

#[test]
fn a_payment_reported_after_auto_renew_was_turned_off_is_paid_up_but_stays_canceled() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_off_after_renewal");
        let (product, attempt, subscription) = subscribe(conn, &buyer, "9830", in_days(1));
        let renewal = purchased(transaction_payload("9831", "9830", STORAGE, &attempt.app_account_token, Some(in_days(31))), minutes_ago(30));
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &renewal, minutes_ago(10));
        redeem(conn, &buyer, &renewal)?;
        let after = row(conn, &subscription.id);
        assert!(after.canceled_at.is_some());
        assert!(after.renews_at.is_some_and(|end| end > in_days(30)));
        assert_eq!(models::get_market_product(product.id, conn)?.sold_count, 0);
        Ok(())
    });
}

#[test]
fn an_earlier_accounts_cancellation_does_not_start_the_next_accounts_subscription_canceled() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let first = create_user(conn, "apple_earlier");
        let (product, attempt, old) = subscribe(conn, &first, "9840", in_days(30));
        let payment = transaction_payload("9840", "9840", STORAGE, &attempt.app_account_token, Some(in_days(30)));
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &payment, minutes_ago(50));
        backdate_end(conn, &old.id);

        let second = create_user(conn, "apple_next");
        let next = start(conn, &second, &product);
        let payment = purchased(transaction_payload("9841", "9840", STORAGE, &next.app_account_token, Some(in_days(60))), minutes_ago(30));
        let subscription = redeem(conn, &second, &payment)?;
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        Ok(())
    });
}

#[test]
fn a_refund_of_a_deleted_accounts_purchase_leaves_the_next_accounts_subscription_alone() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let buyer = create_user(conn, "apple_after_deleted");
        let (_, _, subscription) = subscribe(conn, &buyer, "9850", in_days(30));
        // The account that paid with this Apple Account before is gone, and its attempts with it.
        let gone = uuid::Uuid::new_v4().to_string();
        let mut refunded = transaction_payload("9849", "9850", STORAGE, &gone, Some(in_days(300)));
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        deliver(conn, &notification("REFUND", "", Some(&refunded)))?;
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        deliver(conn, &notification("REFUND_REVERSED", "", Some(&refunded)))?;
        renewal_notice(conn, "AUTO_RENEW_DISABLED", &refunded, SystemTime::now());
        assert!(row(conn, &subscription.id).canceled_at.is_none());
        Ok(())
    });
}

#[test]
fn a_refund_goes_to_the_subscription_its_payment_was_recorded_on() {
    let mut conn = test_conn();
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        setup(conn);
        let first = create_user(conn, "apple_refund_owner");
        let (product, _, old) = subscribe(conn, &first, "9860", in_days(300));
        let second = create_user(conn, "apple_refund_next");
        let next = start(conn, &second, &product);
        let payment = purchased(transaction_payload("9861", "9860", STORAGE, &next.app_account_token, Some(in_days(30))), SystemTime::now());
        let current = redeem(conn, &second, &payment)?;
        assert_ne!(current.id, old.id);

        // Without a token, only the recorded payment says whose it was.
        let mut refunded = transaction_payload("9860", "9860", STORAGE, "", Some(in_days(300)));
        refunded["revocationDate"] = json!(millis(SystemTime::now()));
        for kind in ["REFUND", "REFUND_REVERSED"] {
            deliver(conn, &notification(kind, "", Some(&refunded)))?;
            assert!(row(conn, &current.id).canceled_at.is_none(), "{kind}");
            assert!(row(conn, &old.id).canceled_at.is_some(), "{kind}");
        }
        Ok(())
    });
}
