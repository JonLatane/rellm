//! What other services tell the server over HTTP: payments (Stripe, the App Store), texted replies (Twilio, Telnyx, Bird) and mail
//! (Stalwart). Each is believed only as far as its signature, its settings or the network it comes from allow.

use base64::{Engine, prelude::BASE64_STANDARD};
use diesel::*;
use ring::signature::KeyPair;
use rocket::http::{Header, Status};
use serde_json::{Value, json};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::{market_payments, market_products, market_purchases, market_subscriptions, message_recipients, messages, users};
use crate::tests::factories::*;
use crate::tests::server::{TestSite, configure, refusal};
use crate::web::stripe_webhook::handle_checkout_session_completed;

fn post(site: &TestSite, path: &str, headers: &[(&'static str, String)], body: &str) -> Status {
    let mut request = site.client.post(path.to_string()).body(body);
    request.add_header(Header::new("Host", "site.test"));
    for (name, value) in headers {
        request.add_header(Header::new(*name, value.clone()));
    }
    request.dispatch().status()
}

fn now() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs()
}

fn hmac(algorithm: ring::hmac::Algorithm, key: &[u8], text: &str) -> Vec<u8> {
    ring::hmac::sign(&ring::hmac::Key::new(algorithm, key), text.as_bytes()).as_ref().to_vec()
}

// --- Stripe ---

fn stripe_signature(at: u64, body: &str) -> String {
    let signature = hmac(ring::hmac::HMAC_SHA256, b"whsec_test", &format!("{at}.{body}"));
    format!("t={at},v1={}", signature.iter().map(|b| format!("{b:02x}")).collect::<String>())
}

fn stripe(site: &TestSite, signature: Option<String>, body: &str) -> Status {
    let headers: Vec<_> = signature.map(|s| ("Stripe-Signature", s)).into_iter().collect();
    post(site, "/webhooks/stripe", &headers, body)
}

fn product(conn: &mut PgPooledConnection, product_type: PurchaseType, period: PurchasePeriod, details: Value) -> models::MarketProduct {
    let id: i64 = insert_into(market_products::table)
        .values(&models::NewMarketProduct {
            product_type: product_type.to_string_purchase_type(),
            period: period.to_string_purchase_period(),
            amount: 500,
            currency: 840,
            details,
            available_count: 10,
        })
        .returning(market_products::id)
        .get_result(conn)
        .unwrap();
    models::get_market_product(id, conn).unwrap()
}

fn checkout(session: &str, buyer: &models::User, product: &models::MarketProduct) -> Value {
    json!({
        "id": session,
        "metadata": {"rellm_user_id": buyer.id.to_proto_id(), "rellm_market_product_id": product.id.to_proto_id()},
    })
}

fn stripe_config() -> StripeConfig {
    StripeConfig { stripe_enabled: true, stripe_secret_key: "sk_test".to_string(), ..Default::default() }
}

fn subscriptions(conn: &mut PgPooledConnection, buyer: &models::User) -> i64 {
    market_subscriptions::table.filter(market_subscriptions::buyer_id.eq(buyer.id)).count().get_result(conn).unwrap()
}

#[test]
fn a_stripe_event_counts_only_with_stripes_signature() {
    let site = TestSite::new();
    let event = json!({"type": "customer.created"}).to_string();
    assert_eq!(stripe(&site, Some(stripe_signature(now(), &event)), &event), Status::ServiceUnavailable, "Stripe isn't set up");
    configure(&mut site.conn(), |c| {
        c.stripe_config = Some(serde_json::to_value(StripeConfig { stripe_webhook_signing_secret: "whsec_test".to_string(), ..stripe_config() }).unwrap())
    });
    assert_eq!(stripe(&site, Some(stripe_signature(now(), &event)), &event), Status::Ok);
    for (why, signature) in [
        ("none", None),
        ("of another body", Some(stripe_signature(now(), "{}"))),
        ("too old", Some(stripe_signature(now() - 301, &event))),
        ("no time", Some("v1=00".to_string())),
        ("not hex", Some(format!("t={},v1=zz", now()))),
        ("half a byte", Some(format!("t={},v1=abc", now()))),
    ] {
        assert_eq!(stripe(&site, signature, &event), Status::Unauthorized, "{why}");
    }
    for body in ["not json", r#"{"type": "checkout.session.completed"}"#] {
        assert_eq!(stripe(&site, Some(stripe_signature(now(), body)), body), Status::BadRequest, "{body}");
    }
    let huge = "x".repeat(1024 * 1024 + 1);
    assert_eq!(stripe(&site, None, &huge), Status::PayloadTooLarge);
}

#[test]
fn a_paid_checkout_gives_the_buyer_what_they_bought_once() {
    let site = TestSite::new();
    configure(&mut site.conn(), |c| {
        c.stripe_config = Some(serde_json::to_value(StripeConfig { stripe_webhook_signing_secret: "whsec_test".to_string(), ..stripe_config() }).unwrap())
    });
    let (buyer, bought) = {
        let conn = &mut site.conn();
        (create_user(conn, "hook_buyer"), product(conn, PurchaseType::MediaStorage, PurchasePeriod::Monthly, json!({"allocation_bytes": 12345})))
    };
    let event = json!({"type": "checkout.session.completed", "data": {"object": checkout("cs_once", &buyer, &bought)}}).to_string();
    for _ in 0..2 {
        assert_eq!(stripe(&site, Some(stripe_signature(now(), &event)), &event), Status::Ok);
    }
    let mut connection = site.conn();
    let conn = &mut connection;
    assert_eq!(subscriptions(conn, &buyer), 1, "a redelivery changes nothing");
    let limit: Option<i64> = users::table.find(buyer.id).select(users::media_storage_limit_bytes).first(conn).unwrap();
    assert_eq!(limit, Some(12345));
    assert_eq!(models::get_market_product(bought.id, conn).unwrap().sold_count, 1);
    let renews: Option<std::time::SystemTime> = market_subscriptions::table
        .filter(market_subscriptions::buyer_id.eq(buyer.id))
        .select(market_subscriptions::renews_at)
        .first(conn)
        .unwrap();
    assert!(renews.unwrap() > std::time::SystemTime::now());
    drop(connection);
    // One naming nobody fails, so that Stripe tells us again.
    let mut lost = checkout("cs_lost", &buyer, &bought);
    lost["metadata"] = json!({});
    let event = json!({"type": "checkout.session.completed", "data": {"object": lost}}).to_string();
    assert_eq!(stripe(&site, Some(stripe_signature(now(), &event)), &event), Status::InternalServerError);
}

#[test]
fn the_card_a_checkout_was_paid_with_is_remembered() {
    let mut conn = test_conn();
    let (url, _) = serve_capturing(|_, _| {
        ("HTTP/1.1 200 OK", json!({"payment_method": {"id": "pm_1", "card": {"brand": "visa", "last4": "4242", "exp_month": 1, "exp_year": 2030}}}))
    });
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let buyer = create_user(conn, "hook_card");
        let hosting = RellmHostingSubscriptionDetails { additional_description: "Ask for more".to_string(), ..Default::default() };
        let hosting = serde_json::to_value(hosting).unwrap();
        let bought = product(conn, PurchaseType::RellmHosting, PurchasePeriod::Indefinite, hosting);
        let mut session = checkout("cs_card", &buyer, &bought);
        session["payment_intent"] = json!("pi_1");
        session["customer"] = json!("cus_1");
        session["metadata"]["rellm_hosting_domain"] = json!("buyer.test");
        handle_checkout_session_completed(&session, &stripe_config(), &url, conn)?;
        let (customer, method, renews): (Option<String>, Option<String>, Option<std::time::SystemTime>) = market_subscriptions::table
            .filter(market_subscriptions::buyer_id.eq(buyer.id))
            .select((market_subscriptions::stripe_customer_id, market_subscriptions::stripe_payment_method_id, market_subscriptions::renews_at))
            .first(conn)
            .unwrap();
        assert_eq!((customer.as_deref(), method.as_deref(), renews), (Some("cus_1"), Some("pm_1"), None), "a one-time purchase never renews");
        let (purchase, details): (i64, Value) = market_purchases::table
            .filter(market_purchases::buyer_id.eq(buyer.id))
            .select((market_purchases::id, market_purchases::details))
            .first(conn)
            .unwrap();
        assert_eq!((&details["domain"], &details["additional_description"]), (&json!("buyer.test"), &json!("Ask for more")));
        let card: Option<Value> = market_payments::table.filter(market_payments::purchase_id.eq(purchase)).select(market_payments::method).first(conn).unwrap();
        assert!(card.unwrap().to_string().contains("4242"));
        Ok(())
    });
}

#[test]
fn a_subdomain_someone_else_got_first_is_refunded() {
    let mut conn = test_conn();
    let (url, requests) = serve_capturing(|_, _| ("HTTP/1.1 200 OK", json!({"id": "re_1"})));
    let (broken, _) = serve_capturing(|_, _| ("HTTP/1.1 500 Internal Server Error", json!({"error": {}})));
    conn.test_transaction::<_, tonic::Status, _>(|conn| {
        let buyer = create_user(conn, "hooklabel");
        let holder = create_user(conn, "hookholder");
        use crate::schema::user_subdomains as sd;
        insert_into(sd::table).values((sd::user_id.eq(holder.id), sd::subdomain.eq("hooklabel"), sd::granted_by_admin.eq(true))).execute(conn).unwrap();
        let bought = product(conn, PurchaseType::Subdomain, PurchasePeriod::Monthly, json!({}));
        let mut session = checkout("cs_conflict", &buyer, &bought);
        // Nothing to refund with yet: an error, so that Stripe asks again.
        let refused = refusal(handle_checkout_session_completed(&session, &stripe_config(), &url, conn));
        assert_eq!(refused.1, "subdomain_conflict_without_payment_intent");
        session["payment_intent"] = json!("pi_2");
        session["amount_total"] = json!(700);
        session["currency"] = json!("eur");
        assert_eq!(refusal(handle_checkout_session_completed(&session, &stripe_config(), &broken, conn)).1, "stripe_refund_failed");
        for _ in 0..2 {
            handle_checkout_session_completed(&session, &stripe_config(), &url, conn)?;
        }
        assert_eq!(requests.lock().unwrap().len(), 1, "refunded once");
        assert_eq!(subscriptions(conn, &buyer), 0);
        let purchase: i64 = market_purchases::table.filter(market_purchases::buyer_id.eq(buyer.id)).select(market_purchases::id).first(conn).unwrap();
        let mut payments: Vec<(i32, i32, Option<String>)> = market_payments::table
            .filter(market_payments::purchase_id.eq(purchase))
            .select((market_payments::amount, market_payments::currency, market_payments::stripe_refund_id))
            .load(conn)
            .unwrap();
        payments.sort();
        assert_eq!(payments, [(-700, 978, Some("re_1".to_string())), (700, 978, None)]);
        // One that can be had is theirs.
        let other = create_user(conn, "hookfree");
        handle_checkout_session_completed(&checkout("cs_free", &other, &bought), &stripe_config(), &url, conn)?;
        let label: Option<String> = sd::table.filter(sd::user_id.eq(other.id)).select(sd::subdomain).first(conn).unwrap();
        assert_eq!(label.as_deref(), Some("hookfree"));
        Ok(())
    });
}

// --- App Store ---

#[test]
fn an_app_store_notification_must_be_signed_by_apple() {
    let site = TestSite::new();
    let send = |body: &str| post(&site, "/webhooks/apple", &[], body);
    let forged = json!({"signedPayload": "a.b.c"}).to_string();
    assert_eq!(send(&forged), Status::ServiceUnavailable, "the App Store isn't set up");
    configure_apple(&mut site.conn(), "org.rellm.test", true);
    assert_eq!(send(&forged), Status::BadRequest);
    assert_eq!(send("not json"), Status::BadRequest);
    assert_eq!(send("{}"), Status::BadRequest);
    assert_eq!(send(&"x".repeat(1024 * 1024 + 1)), Status::PayloadTooLarge);
}

// --- Texted replies ---

/// Someone who agreed to be texted at `number`.
fn texted(conn: &mut PgPooledConnection, name: &str, number: &str) -> models::User {
    let user = create_user(conn, name);
    let phone = ContactMethod {
        value: Some(format!("tel:{number}")),
        visibility: Visibility::Private as i32,
        consent_state: ContactConsentState::ContactConsentGranted as i32,
        ..Default::default()
    };
    update(users::table.find(user.id)).set(users::phone.eq(serde_json::to_value(phone).unwrap())).execute(conn).unwrap();
    user
}

fn still_agrees(site: &TestSite, user: &models::User) -> bool {
    let phone: Option<Value> = users::table.find(user.id).select(users::phone).first(&mut site.conn()).unwrap();
    let phone: ContactMethod = serde_json::from_value(phone.unwrap()).unwrap();
    phone.consent_state() == ContactConsentState::ContactConsentGranted
}

#[test]
fn replying_stop_ends_the_texts_whoever_carried_them() {
    let site = TestSite::new();
    let telnyx = |from: &str, text: &str| {
        json!({"data": {"event_type": "message.received", "payload": {"from": {"phone_number": from}, "text": text}}}).to_string()
    };
    let bird = |from: &str, text: &str| json!({"type": "sms.received", "data": {"from": from, "body": text}}).to_string();
    let twilio = |from: &str, text: &str| form_urlencoded::Serializer::new(String::new()).append_pair("From", from).append_pair("Body", text).finish();
    type Body<'a> = &'a dyn Fn(&str, &str) -> String;
    let carriers: [(&str, &str, Body); 3] = [("twilio", "+15550100001", &twilio), ("telnyx", "+15550100002", &telnyx), ("bird", "+15550100003", &bird)];
    for (carrier, number, body) in carriers {
        let user = texted(&mut site.conn(), &format!("hook_{carrier}"), number);
        let path = format!("/contact_integrations/{carrier}/receive");
        assert_eq!(post(&site, &path, &[], &body(number, "See you there")), Status::Ok);
        assert!(still_agrees(&site, &user), "{carrier}");
        assert_eq!(post(&site, &path, &[], &body(number, " stop ")), Status::Ok);
        assert!(!still_agrees(&site, &user), "{carrier}");
        assert_eq!(post(&site, &path, &[], &"x".repeat(1024 * 1024 + 1)), Status::PayloadTooLarge);
    }
    for (carrier, other) in [("telnyx", json!({"data": {"event_type": "message.sent"}})), ("bird", json!({"type": "sms.sent"}))] {
        let path = format!("/contact_integrations/{carrier}/receive");
        assert_eq!(post(&site, &path, &[], &other.to_string()), Status::Ok);
        assert_eq!(post(&site, &path, &[], "not json"), Status::BadRequest);
    }
    // Nothing said, or by nobody.
    assert_eq!(post(&site, "/contact_integrations/twilio/receive", &[], "To=1"), Status::Ok);
    assert_eq!(post(&site, "/contact_integrations/bird/receive", &[], r#"{"type": "sms.received"}"#), Status::Ok);
    assert_eq!(post(&site, "/contact_integrations/telnyx/receive", &[], r#"{"data": {"event_type": "message.received"}}"#), Status::Ok);
}

#[test]
fn once_a_signing_key_is_in_use_an_unsigned_stop_does_nothing() {
    let site = TestSite::new();
    let telnyx_key = ring::signature::Ed25519KeyPair::from_seed_unchecked(&[7; 32]).unwrap();
    configure(&mut site.conn(), |c| {
        c.twilio_config = Some(serde_json::to_value(TwilioConfig { twilio_webhook_signing_key: "twilio-key".to_string(), use_twilio_webhook_signing_key: true, ..Default::default() }).unwrap());
        c.telnyx_config = Some(
            serde_json::to_value(TelnyxConfig {
                telnyx_webhook_signing_key: BASE64_STANDARD.encode(telnyx_key.public_key()),
                use_telnyx_webhook_signing_key: true,
                ..Default::default()
            })
            .unwrap(),
        );
        c.bird_config = Some(serde_json::to_value(BirdConfig { bird_webhook_signing_key: format!("whsec_{}", BASE64_STANDARD.encode("bird-key")), use_bird_webhook_signing_key: true, ..Default::default() }).unwrap());
    });
    let number = "+15550100009";
    let at = now().to_string();

    let twilio_body = format!("From={}&Body=STOP", number.replace('+', "%2B"));
    let signed = format!("https://site.test/contact_integrations/twilio/receiveBodySTOPFrom{number}");
    let twilio = BASE64_STANDARD.encode(hmac(ring::hmac::HMAC_SHA1_FOR_LEGACY_USE_ONLY, b"twilio-key", &signed));
    let telnyx_body = json!({"data": {"event_type": "message.received", "payload": {"from": {"phone_number": number}, "text": "STOP"}}}).to_string();
    let telnyx = BASE64_STANDARD.encode(telnyx_key.sign(format!("{at}|{telnyx_body}").as_bytes()));
    let bird_body = json!({"type": "sms.received", "data": {"from": number, "text": "STOP"}}).to_string();
    let bird = format!("v1,{}", BASE64_STANDARD.encode(hmac(ring::hmac::HMAC_SHA256, b"bird-key", &format!("id1.{at}.{bird_body}"))));

    for (carrier, body, headers) in [
        ("twilio", twilio_body, vec![("X-Twilio-Signature", twilio)]),
        ("telnyx", telnyx_body, vec![("telnyx-timestamp", at.clone()), ("telnyx-signature-ed25519", telnyx)]),
        ("bird", bird_body, vec![("webhook-id", "id1".to_string()), ("webhook-timestamp", at.clone()), ("webhook-signature", bird)]),
    ] {
        let user = texted(&mut site.conn(), &format!("hook_signed_{carrier}"), number);
        let path = format!("/contact_integrations/{carrier}/receive");
        assert_eq!(post(&site, &path, &[], &body), Status::Unauthorized, "{carrier}: unsigned");
        assert_eq!(post(&site, &path, &headers, &format!("{body}&x=1")), Status::Unauthorized, "{carrier}: another body");
        assert!(still_agrees(&site, &user), "{carrier}");
        assert_eq!(post(&site, &path, &headers, &body), Status::Ok, "{carrier}");
        assert!(!still_agrees(&site, &user), "{carrier}");
    }
}

// --- Mail ---

fn email(to: &[&str], headers: Value, text: &str) -> String {
    let recipients: Vec<_> = to.iter().map(|address| json!({"address": address})).collect();
    json!({"envelope": {"to": recipients}, "message": {"headers": headers, "contents": text}}).to_string()
}

fn deliver(site: &TestSite, body: &str) -> (Status, Value) {
    let response = site.client.post("/email").body(body).dispatch();
    (response.status(), response.into_string().and_then(|body| serde_json::from_str(&body).ok()).unwrap_or_default())
}

#[test]
fn mail_is_refused_for_good_until_receiving_it_is_turned_on() {
    let site = TestSite::internal();
    let (status, answer) = deliver(&site, "anything");
    assert_eq!((status, &answer["action"]), (Status::Ok, &json!("reject")));
}

#[test]
fn mail_reaches_its_recipients_once() {
    let site = TestSite::internal();
    configure(&mut site.conn(), |c| {
        c.stalwart_config = Some(serde_json::to_value(StalwartConfig { stalwart_receiving_enabled: true, ..Default::default() }).unwrap())
    });
    let (to, hidden) = {
        let conn = &mut site.conn();
        (create_user(conn, "hook_mail_to"), create_user(conn, "hook_mail_bcc"))
    };
    let headers = json!([["From", "Ann <ann@elsewhere.test>\r\n"], ["To", "hook_mail_to@site.test"], ["Subject", "Hello"], ["Message-Id", "<hook-1@elsewhere.test>"]]);
    let mail = email(&["hook_mail_to@site.test", "hook_mail_bcc@site.test", "nobody_here@site.test", " ", "@site.test"], headers.clone(), "Hi there");
    for _ in 0..2 {
        let (status, answer) = deliver(&site, &mail);
        assert_eq!((status, &answer["action"]), (Status::Ok, &json!("accept")));
    }
    let mut connection = site.conn();
    let conn = &mut connection;
    let stored: Vec<models::Message> =
        messages::table.select(models::MESSAGE_COLUMNS).filter(messages::email_message_id.eq("hook-1@elsewhere.test")).load(conn).unwrap();
    assert_eq!(stored.len(), 1, "the mail server says everything twice");
    assert_eq!((stored[0].subject.as_deref(), stored[0].body_text.as_deref()), (Some("Hello"), Some("Hi there")));
    assert_eq!(stored[0].email_headers().from.as_deref(), Some("Ann <ann@elsewhere.test>"));
    assert!(test_bucket().object_exists(stored[0].email_object_storage_path.as_ref().unwrap()));
    let bcc: Vec<i64> = message_recipients::table.filter(message_recipients::message_id.eq(stored[0].id)).select(message_recipients::user_id).load(conn).unwrap();
    assert_eq!(bcc, [hidden.id]);
    let members: Vec<Option<i64>> = crate::schema::messaging_groups::table
        .find(stored[0].messaging_group_id)
        .select(crate::schema::messaging_groups::sorted_user_ids)
        .first(conn)
        .unwrap();
    assert_eq!(members, [Some(to.id)], "nobody else learns of a Bcc");
    drop(connection);

    assert_eq!(deliver(&site, &email(&["nobody_here@site.test"], headers, "Hi")).0, Status::NotFound);
    assert_eq!(deliver(&site, "not json").0, Status::BadRequest);
}
