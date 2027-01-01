//! What Stripe is asked for and what its answers do: checkouts, renewals, and the single calls behind them, against a Stripe on loopback.

use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};

use diesel::*;
use serde_json::json;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::stripe_payments::*;
use crate::logic::{fulfill_purchase, renew_subscriptions_of_type_at, terminate_entitlement};
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::{create_market_product, get_market_products, make_market_purchase_at};
use crate::schema::{market_products, market_subscriptions, users};
use crate::tests::factories::*;
use crate::tests::server::configure;

const OK: &str = "HTTP/1.1 200 OK";

/// A Stripe that takes every charge.
fn stripe() -> (String, Arc<Mutex<Vec<String>>>) {
    serve_capturing(|request, _| {
        let path = request.split_whitespace().nth(1).unwrap_or_default();
        (OK, match path {
            "/v1/checkout/sessions" => json!({ "url": "https://checkout.example/session" }),
            "/v1/payment_intents" => json!({ "id": "pi_renewal", "status": "succeeded" }),
            _ => json!({ "id": "pm_1", "card": { "brand": "visa", "last4": "4242", "exp_month": 4, "exp_year": 2042 } }),
        })
    })
}

/// A form's fields, as sent in a captured request.
fn form(request: &str) -> Vec<(String, String)> {
    let body = request.split("\r\n\r\n").nth(1).unwrap_or_default();
    form_urlencoded::parse(body.as_bytes()).into_owned().collect()
}

fn field(request: &str, name: &str) -> Option<String> {
    form(request).into_iter().find(|(key, _)| key == name).map(|(_, value)| value)
}

fn open_market(conn: &mut PgPooledConnection, with_stripe: bool) {
    configure(conn, |c| {
        c.market_settings = Some(serde_json::to_value(MarketSettings { enabled: true, ..Default::default() }).unwrap());
        c.external_cdn_config = Some(
            serde_json::to_value(ExternalCdnConfig { frontend_host: "market.example".to_string(), ..Default::default() }).unwrap(),
        );
        c.stripe_config = with_stripe.then(|| {
            serde_json::to_value(StripeConfig {
                stripe_enabled: true,
                stripe_secret_key: "sk_test".to_string(),
                stripe_publishable_key: "pk_test".to_string(),
                stripe_webhook_signing_secret: "whsec_test".to_string(),
            })
            .unwrap()
        });
    });
}

fn product(conn: &mut PgPooledConnection, details: market_product::Details) -> MarketProduct {
    use market_product::Details::*;
    let admin = create_user(conn, "mkt_pay_admin");
    let admin = grant_permissions(conn, &admin, vec![Permission::Admin]);
    let r#type = match details {
        MediaStorageSubscriptionDetails(_) => PurchaseType::MediaStorage,
        RellmHostingSubscriptionDetails(_) => PurchaseType::RellmHosting,
        PermissionsAccessSubscriptionDetails(_) => PurchaseType::PermissionsAccess,
        AiGrantSubscriptionDetails(_) => PurchaseType::AiGrants,
        SubdomainSubscriptionDetails(_) => PurchaseType::Subdomain,
    };
    create_market_product(
        MarketProduct {
            r#type: r#type as i32,
            period: PurchasePeriod::Monthly as i32,
            amount: 500,
            currency: 840,
            details: Some(details),
            ..Default::default()
        },
        &admin,
        conn,
    )
    .unwrap()
}

fn storage(conn: &mut PgPooledConnection) -> MarketProduct {
    product(
        conn,
        market_product::Details::MediaStorageSubscriptionDetails(MediaStorageSubscriptionDetails {
            allocation_bytes: 1 << 30,
            ..Default::default()
        }),
    )
}

/// A subscription that came due an hour ago.
fn due(
    conn: &mut PgPooledConnection,
    buyer: &models::User,
    product: &MarketProduct,
    customer: Option<&str>,
    payment_method: Option<&str>,
) -> models::MarketSubscription {
    models::insert_market_subscription(
        &models::NewMarketSubscription {
            buyer_id: buyer.id,
            product_id: product.id.to_db_id().unwrap(),
            product_type: product.r#type().to_string_purchase_type(),
            period: PurchasePeriod::Monthly.to_string_purchase_period(),
            amount: 500,
            currency: 840,
            details: json!({ "allocation_bytes": 1 << 30 }),
            renews_at: Some(SystemTime::now() - Duration::from_secs(3600)),
            stripe_customer_id: customer.map(str::to_string),
            stripe_payment_method_id: payment_method.map(str::to_string),
        },
        conn,
    )
    .unwrap()
}

fn storage_limit(conn: &mut PgPooledConnection, user: &models::User) -> Option<i64> {
    users::table.find(user.id).select(users::media_storage_limit_bytes).first(conn).unwrap()
}

#[test]
fn a_checkout_names_the_buyer_the_product_and_where_to_come_back_to() {
    let (url, asked) = stripe();
    test_conn().test_transaction::<_, Status, _>(|conn| {
        open_market(conn, true);
        let product = storage(conn);
        let buyer = create_user(conn, "mkt_pay_buyer");
        update(users::table.find(buyer.id))
            .set(users::email.eq(json!({ "value": "mailto:buyer@mail.example", "visibility": 1, "moderation": 1 })))
            .execute(conn)
            .unwrap();
        let buyer = models::get_user(buyer.id, conn)?;
        let request = MakeMarketPurchaseRequest { market_product_id: product.id.clone(), ..Default::default() };
        let answer = make_market_purchase_at(&url, request, &buyer, conn)?;
        assert_eq!(answer.checkout_url, "https://checkout.example/session");
        assert!(answer.resumed_subscription.is_none());

        let asked = asked.lock().unwrap();
        let request = &asked[0];
        assert!(request.to_lowercase().contains("authorization: bearer sk_test"));
        assert_eq!(field(request, "line_items[0][price_data][unit_amount]").as_deref(), Some("500"));
        assert_eq!(field(request, "line_items[0][price_data][currency]").as_deref(), Some("usd"));
        assert_eq!(field(request, "customer_email").as_deref(), Some("buyer@mail.example"));
        assert_eq!(field(request, "payment_intent_data[statement_descriptor]").as_deref(), Some("Town"));
        assert_eq!(field(request, "metadata[rellm_user_id]"), Some(buyer.id.to_proto_id()));
        assert_eq!(field(request, "metadata[rellm_market_product_id]"), Some(product.id.clone()));
        let back = format!("https://market.example/market/product/{}", product.id);
        assert_eq!(field(request, "success_url"), Some(back.clone()));
        assert_eq!(field(request, "cancel_url"), Some(back));
        // Nothing is bought until Stripe says it was paid.
        let bought: i64 = market_subscriptions::table.filter(market_subscriptions::buyer_id.eq(buyer.id)).count().get_result(conn).unwrap();
        assert_eq!(bought, 0);
        Ok(())
    });
}

#[test]
fn someone_who_paid_before_checks_out_as_the_same_customer() {
    let (url, asked) = stripe();
    test_conn().test_transaction::<_, Status, _>(|conn| {
        open_market(conn, true);
        let product = product(
            conn,
            market_product::Details::RellmHostingSubscriptionDetails(RellmHostingSubscriptionDetails::default()),
        );
        let buyer = create_user(conn, "mkt_pay_again");
        due(conn, &buyer, &product, Some("cus_known"), None);
        make_market_purchase_at(
            &url,
            MakeMarketPurchaseRequest {
                market_product_id: product.id.clone(),
                rellm_hosting_details: Some(RellmHostingPurchaseDetails {
                    domain: "new.example".to_string(),
                    contact_email: "me@mail.example".to_string(),
                    additional_information: "No hurry".to_string(),
                    ..Default::default()
                }),
                ..Default::default()
            },
            &buyer,
            conn,
        )?;
        let asked = asked.lock().unwrap();
        assert_eq!(field(&asked[0], "customer").as_deref(), Some("cus_known"));
        assert_eq!(field(&asked[0], "customer_email"), None);
        assert_eq!(field(&asked[0], "metadata[rellm_hosting_domain]").as_deref(), Some("new.example"));
        assert_eq!(field(&asked[0], "metadata[rellm_hosting_contact_email]").as_deref(), Some("me@mail.example"));
        assert_eq!(field(&asked[0], "metadata[rellm_hosting_additional_information]").as_deref(), Some("No hurry"));
        Ok(())
    });
}

#[test]
fn stripes_own_reason_for_refusing_a_checkout_reaches_the_buyer() {
    let checkout = |status: &'static str, answer: serde_json::Value| {
        let (url, _) = serve_capturing(move |_, _| (status, answer.clone()));
        create_checkout_session_at(
            &url,
            "sk_test",
            CreateCheckoutSessionParams {
                line_item: CheckoutLineItem { currency: "usd", unit_amount: 1, product_name: "Storage".to_string() },
                customer: None,
                customer_email: Some("me@mail.example".to_string()),
                success_url: "https://a.example".to_string(),
                cancel_url: "https://a.example".to_string(),
                metadata: vec![],
                statement_descriptor: "Town".to_string(),
            },
        )
        .unwrap_err()
    };
    let refused = checkout("HTTP/1.1 400 Bad Request", json!({ "error": { "message": "Too cheap" } }));
    assert_eq!((refused.code(), refused.message()), (Code::FailedPrecondition, "stripe_checkout_session_failed: Too cheap"));
    assert_eq!(
        checkout("HTTP/1.1 500 Oops", json!({})).message(),
        "stripe_checkout_session_failed: Stripe rejected the checkout request."
    );
    assert_eq!(checkout(OK, json!({ "id": "cs_1" })).message(), "stripe_checkout_session_missing_url");
}

#[test]
fn the_way_a_checkout_was_paid_is_read_from_its_payment() {
    let (url, asked) = serve_capturing(|_, _| {
        (OK, json!({ "payment_method": { "id": "pm_9", "card": { "brand": "amex", "last4": "0005", "exp_month": 1, "exp_year": 2040 } } }))
    });
    let paid = get_payment_intent_payment_method_at(&url, "sk_test", "pi_9").unwrap();
    assert_eq!(paid.payment_method_id.as_deref(), Some("pm_9"));
    let card = paid.card.unwrap();
    assert_eq!((card.brand.as_str(), card.last4.as_str(), card.exp_month, card.exp_year), ("amex", "0005", 1, 2040));
    assert!(asked.lock().unwrap()[0].starts_with("GET /v1/payment_intents/pi_9?expand[]=payment_method"));

    // Not expanded, and not a card.
    let (url, _) = serve_capturing(|_, _| (OK, json!({ "payment_method": "pm_bare" })));
    let paid = get_payment_intent_payment_method_at(&url, "sk_test", "pi_9").unwrap();
    assert_eq!(paid.payment_method_id.as_deref(), Some("pm_bare"));
    assert!(paid.card.is_none());

    let (url, _) = serve_capturing(|_, _| ("HTTP/1.1 404 Not Found", json!({})));
    let refused = get_payment_intent_payment_method_at(&url, "sk_test", "pi_9").err().unwrap();
    assert_eq!(refused.message(), "stripe_get_payment_intent_failed");
    let refused = get_payment_method_card_at(&url, "sk_test", "pm_9").unwrap_err();
    assert_eq!(refused.message(), "stripe_get_payment_method_failed");
}

#[test]
fn a_charge_counts_only_once_it_has_succeeded() {
    let charge = |status: &'static str, answer: serde_json::Value| {
        let (url, _) = serve_capturing(move |_, _| (status, answer.clone()));
        let params = OffSessionPaymentIntentParams {
            customer_id: "cus_1".to_string(),
            payment_method_id: "pm_1".to_string(),
            currency: "usd",
            amount: 500,
            metadata: vec![],
        };
        create_off_session_payment_intent_at(&url, "sk_test", params).map(|charged| charged.id).map_err(|e| e.message().to_string())
    };
    assert_eq!(charge(OK, json!({ "id": "pi_1", "status": "succeeded" })), Ok("pi_1".to_string()));
    let failed = Err("stripe_payment_intent_failed".to_string());
    assert_eq!(charge(OK, json!({ "id": "pi_1", "status": "requires_action" })), failed);
    assert_eq!(charge("HTTP/1.1 402 Payment Required", json!({ "error": { "code": "card_declined" } })), failed);
    assert_eq!(charge(OK, json!({ "status": "succeeded" })), Err("stripe_payment_intent_missing_id".to_string()));
}

#[test]
fn a_due_subscription_is_charged_and_runs_another_month() {
    let (url, asked) = stripe();
    test_conn().test_transaction::<_, Status, _>(|conn| {
        open_market(conn, true);
        let product = storage(conn);
        let buyer = create_user(conn, "mkt_pay_renewing");
        let subscription = due(conn, &buyer, &product, Some("cus_1"), Some("pm_1"));
        renew_subscriptions_of_type_at(&url, PurchaseType::MediaStorage, conn)?;

        {
            let asked = asked.lock().unwrap();
            assert_eq!(field(&asked[0], "customer").as_deref(), Some("cus_1"));
            assert_eq!(field(&asked[0], "payment_method").as_deref(), Some("pm_1"));
            assert_eq!(field(&asked[0], "amount").as_deref(), Some("500"));
            assert_eq!(field(&asked[0], "off_session").as_deref(), Some("true"));
            assert_eq!(field(&asked[0], "metadata[rellm_subscription_id]"), Some(subscription.id.to_proto_id()));
        }
        let renewed = models::get_market_subscription(subscription.id, conn)?;
        assert!(renewed.canceled_at.is_none());
        let added = renewed.renews_at.unwrap().duration_since(subscription.renews_at.unwrap()).unwrap();
        assert!((28..=31).contains(&(added.as_secs() / 86400)));
        assert_eq!(storage_limit(conn, &buyer), Some(1 << 30));

        let purchases = models::get_market_purchases_for_subscription(subscription.id, conn)?;
        assert_eq!(purchases.len(), 1);
        assert_eq!(purchases[0].stripe_payment_intent_id.as_deref(), Some("pi_renewal"));
        let payments = models::get_market_payments_for_purchases(&[purchases[0].id], conn)?;
        assert_eq!((payments[0].amount, payments[0].currency), (500, 840));
        assert_eq!(payments[0].method.as_ref().unwrap()["card_last4"], "4242");

        // Paid: another run charges nothing.
        let before = asked.lock().unwrap().len();
        renew_subscriptions_of_type_at(&url, PurchaseType::MediaStorage, conn)?;
        assert_eq!(asked.lock().unwrap().len(), before);
        Ok(())
    });
}

#[test]
fn a_subscription_that_cannot_be_charged_ends_and_leaves_the_others_be() {
    // Declines everyone but one customer.
    let (url, _) = serve_capturing(|request, _| {
        if request.contains("cus_bad") {
            ("HTTP/1.1 402 Payment Required", json!({ "error": { "code": "card_declined" } }))
        } else {
            (OK, json!({ "id": "pi_good", "status": "succeeded" }))
        }
    });
    test_conn().test_transaction::<_, Status, _>(|conn| {
        open_market(conn, true);
        let product = storage(conn);
        let product_id = product.id.to_db_id().unwrap();
        update(market_products::table.find(product_id)).set(market_products::sold_count.eq(4)).execute(conn).unwrap();
        let mut subscription = |name: &str, customer, method| {
            let buyer = create_user(conn, name);
            due(conn, &buyer, &product, customer, method).id
        };
        let declined = subscription("mkt_pay_declined", Some("cus_bad"), Some("pm_1"));
        let no_customer = subscription("mkt_pay_nocustomer", None, Some("pm_1"));
        let no_method = subscription("mkt_pay_nomethod", Some("cus_1"), None);
        let good = subscription("mkt_pay_good", Some("cus_1"), Some("pm_1"));
        renew_subscriptions_of_type_at(&url, PurchaseType::MediaStorage, conn)?;

        for ended in [declined, no_customer, no_method] {
            let ended = models::get_market_subscription(ended, conn)?;
            assert!(ended.canceled_at.is_some());
            // What was paid for is taken back by another step of the job.
            assert!(ended.service_terminated_at.is_none());
            assert!(models::get_market_purchases_for_subscription(ended.id, conn)?.is_empty());
        }
        let good = models::get_market_subscription(good, conn)?;
        assert!(good.canceled_at.is_none() && good.renews_at.unwrap() > SystemTime::now());
        // Each that ended made room for another buyer.
        assert_eq!(models::get_market_product(product_id, conn)?.sold_count, 1);
        Ok(())
    });
}

#[test]
fn without_stripe_everything_due_ends() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        open_market(conn, false);
        let product = storage(conn);
        let buyer = create_user(conn, "mkt_pay_nostripe");
        let subscription = due(conn, &buyer, &product, Some("cus_1"), Some("pm_1"));
        renew_subscriptions_of_type_at("http://127.0.0.1:1", PurchaseType::MediaStorage, conn)?;
        assert!(models::get_market_subscription(subscription.id, conn)?.canceled_at.is_some());
        Ok(())
    });
}

#[test]
fn details_that_cannot_be_read_grant_and_take_back_nothing() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        let buyer = create_user(conn, "mkt_pay_garbled");
        let before = (buyer.permissions.clone(), storage_limit(conn, &buyer));
        for kind in [PurchaseType::MediaStorage, PurchaseType::AiGrants, PurchaseType::PermissionsAccess] {
            let refused = fulfill_purchase(kind, buyer.id, &json!("garbled"), conn).unwrap_err();
            assert_eq!((refused.code(), refused.message()), (Code::Internal, "invalid_purchase_details"));
        }
        let refused = terminate_entitlement(PurchaseType::PermissionsAccess, buyer.id, &json!("garbled"), conn).unwrap_err();
        assert_eq!(refused.message(), "invalid_subscription_details");
        assert_eq!((models::get_user(buyer.id, conn)?.permissions, storage_limit(conn, &buyer)), before);
        Ok(())
    });
}

#[test]
fn a_products_page_lists_what_is_sold_now() {
    test_conn().test_transaction::<_, Status, _>(|conn| {
        open_market(conn, false);
        let product = storage(conn);
        let listed = get_market_products(GetMarketProductsRequest::default(), &None, conn)?;
        assert!(listed.market_products.iter().any(|p| p.id == product.id));
        assert_eq!(models::get_market_product(0, conn).unwrap_err().code(), Code::NotFound);
        assert_eq!(models::get_market_subscription(0, conn).unwrap_err().code(), Code::NotFound);
        Ok(())
    });
}
