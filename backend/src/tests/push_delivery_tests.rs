//! A new message, or a note on an order, on its way to everything its readers registered: browsers (a push service on loopback) and the
//! native apps' devices (stand-ins for Apple and Google).

use std::sync::{Arc, Mutex};

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
use diesel::*;
use serde_json::{Value, json};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::ToProtoId;
use crate::models;
use crate::protos::*;
use crate::schema::{apns_devices, fcm_devices, push_subscriptions};
use crate::tests::factories::*;
use crate::tests::server::{configure, rolled_back_pool};
use crate::web_push::apns::{ApnsCredentials, ApnsRequest, ApnsResponse, ApnsSender, ApnsTransport};
use crate::web_push::fcm::{FcmCredentials, FcmRequest, FcmResponse, FcmSender, FcmTransport};
use crate::web_push::*;

/// Takes every push but those to a device whose token says it's dead, and keeps what it was sent: (device, payload).
#[derive(Default)]
struct Native(Mutex<Vec<(String, Value)>>);

impl ApnsTransport for Native {
    fn send<'a>(&'a self, request: ApnsRequest) -> apns::TransportFuture<'a> {
        let dead = request.device_token.contains("dead");
        self.0.lock().unwrap().push((request.device_token, serde_json::from_slice(&request.payload).unwrap()));
        Box::pin(async move {
            Ok(if dead {
                ApnsResponse { status: 410, reason: Some("Unregistered".to_string()) }
            } else {
                ApnsResponse { status: 200, reason: None }
            })
        })
    }
}

impl FcmTransport for Native {
    fn post<'a>(&'a self, request: FcmRequest) -> fcm::TransportFuture<'a> {
        let (status, body) = if !request.url.contains("messages:send") {
            (200, json!({ "access_token": "t", "expires_in": 3600 }))
        } else {
            let sent: Value = serde_json::from_slice(&request.body).unwrap();
            let token = sent["message"]["token"].as_str().unwrap().to_string();
            let dead = token.contains("dead");
            self.0.lock().unwrap().push((token, sent["message"]["data"].clone()));
            if dead { (404, json!({ "error": { "status": "NOT_FOUND", "details": [{ "errorCode": "UNREGISTERED" }] } })) } else { (200, json!({})) }
        };
        Box::pin(async move { Ok(FcmResponse { status, body: body.to_string().into_bytes() }) })
    }
}

struct Sent {
    apple: Arc<Native>,
    google: Arc<Native>,
}

fn native() -> (NativeSenders, Sent) {
    let (apple, google) = (Arc::new(Native::default()), Arc::new(Native::default()));
    let p8 = base64::prelude::BASE64_STANDARD.encode(test_key::p256_pkcs8());
    let account = json!({
        "project_id": "town", "client_email": "push@town.example", "private_key": test_key::pkcs8_pem(),
    });
    let senders = NativeSenders {
        apns: Some(Arc::new(ApnsSender::new(ApnsCredentials::parse("KEYKEYKEY1", "TEAMTEAM01", &p8).unwrap(), apple.clone()))),
        fcm: Some(Arc::new(FcmSender::new(FcmCredentials::parse(&account.to_string()).unwrap(), google.clone()))),
    };
    (senders, Sent { apple, google })
}

fn no_native() -> NativeSenders {
    NativeSenders { apns: None, fcm: None }
}

fn devices(native: &Native) -> Vec<String> {
    let mut devices: Vec<String> = native.0.lock().unwrap().iter().map(|(device, _)| device.clone()).collect();
    devices.sort();
    devices
}

fn server(conn: &mut PgPooledConnection, vapid_key: Option<&str>) {
    configure(conn, |c| {
        c.external_cdn_config = Some(
            serde_json::to_value(ExternalCdnConfig { frontend_host: "town.example".to_string(), ..Default::default() }).unwrap(),
        );
        c.web_push_config = vapid_key.map(|key| {
            serde_json::to_value(WebPushConfig { public_vapid_key: "public".to_string(), private_vapid_key: key.to_string() }).unwrap()
        });
    });
}

/// From the `web-push` crate's own specs.
const VAPID_KEY: &str = "IQ9Ur0ykXoHS9gzfYX0aBjy9lvdrjx_PFUXmie9YRcY";

fn register_browser(conn: &mut PgPooledConnection, user: &models::User, endpoint: &str) {
    let rng = ring::rand::SystemRandom::new();
    let key = ring::agreement::EphemeralPrivateKey::generate(&ring::agreement::ECDH_P256, &rng).unwrap();
    insert_into(push_subscriptions::table)
        .values(&models::NewPushSubscription {
            user_id: user.id,
            endpoint: endpoint.to_string(),
            p256dh_key: BASE64_URL_SAFE_NO_PAD.encode(key.compute_public_key().unwrap()),
            auth_key: BASE64_URL_SAFE_NO_PAD.encode([7u8; 16]),
            refresh_token_id: None,
        })
        .execute(conn)
        .unwrap();
}

fn register_phones(conn: &mut PgPooledConnection, user: &models::User, names: &[&str]) {
    for name in names {
        insert_into(apns_devices::table)
            .values(&models::NewApnsDevice {
                user_id: user.id,
                device_token: format!("apple-{name}"),
                bundle_id: "org.rellm.app".to_string(),
                sandbox: false,
                refresh_token_id: None,
            })
            .execute(conn)
            .unwrap();
        insert_into(fcm_devices::table)
            .values(&models::NewFcmDevice {
                user_id: user.id,
                registration_token: format!("google-{name}"),
                package_name: "org.rellm.app".to_string(),
                refresh_token_id: None,
            })
            .execute(conn)
            .unwrap();
    }
}

fn message() -> MessageNotificationContent {
    MessageNotificationContent {
        participants: NotificationParticipants::InApp { from_username: "ann".to_string(), to_usernames: "bob".to_string() },
        subject: None,
        body_text: "Dinner?\nAt eight".to_string(),
        sender_avatar_media_id: None,
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_message_reaches_every_device_and_the_dead_ones_are_forgotten() {
    let pool = rolled_back_pool();
    let (url, asked) = serve_capturing(|request, _| {
        if request.contains("/dead") { ("HTTP/1.1 410 Gone", json!({})) } else { ("HTTP/1.1 201 Created", json!({})) }
    });
    let (reader, bystander) = {
        let conn = &mut pool.get().unwrap();
        server(conn, Some(VAPID_KEY));
        let reader = create_user(conn, "push_reader");
        let bystander = create_user(conn, "push_bystander");
        register_browser(conn, &reader, &format!("{url}/alive"));
        register_browser(conn, &reader, &format!("{url}/dead"));
        register_phones(conn, &reader, &["phone", "dead"]);
        register_browser(conn, &bystander, &format!("{url}/bystander"));
        register_phones(conn, &bystander, &["bystander"]);
        (reader, bystander)
    };
    let (senders, native) = native();
    send_message_notifications(senders, pool.clone(), vec![reader.id], message(), 5, 6).await.unwrap();

    {
        let asked = asked.lock().unwrap();
        assert_eq!(asked.len(), 2);
        for request in asked.iter() {
            let request = request.to_lowercase();
            assert!(request.contains("authorization: vapid t="));
            assert!(request.contains("content-encoding: aes128gcm"));
            // (Encrypted for the browser: the push service can't read it.)
            assert!(!request.contains("dinner"));
        }
    }
    assert_eq!(devices(&native.apple), ["apple-dead", "apple-phone"]);
    assert_eq!(devices(&native.google), ["google-dead", "google-phone"]);

    let link = format!(
        "https://town.example/messages?messaging_group={}&to={}#message-{}",
        5i64.to_proto_id(),
        reader.id.to_proto_id(),
        6i64.to_proto_id()
    );
    let apple = native.apple.0.lock().unwrap()[0].1.clone();
    assert_eq!(apple["url"], link);
    assert_eq!(apple["host"], "town.example");
    assert_eq!(apple["aps"]["alert"]["body"], "Dinner?\nAt eight");
    let google = native.google.0.lock().unwrap()[0].1.clone();
    assert_eq!((google["url"].clone(), google["body"].clone()), (json!(link), json!("Dinner?\nAt eight")));
    assert_eq!(google["title"], apple["aps"]["alert"]["title"]);

    let conn = &mut pool.get().unwrap();
    let mine = [reader.id, bystander.id];
    let left: Vec<String> =
        push_subscriptions::table.filter(push_subscriptions::user_id.eq_any(mine)).select(push_subscriptions::endpoint).order(push_subscriptions::id).load(conn).unwrap();
    assert_eq!(left, [format!("{url}/alive"), format!("{url}/bystander")]);
    let left: Vec<String> =
        apns_devices::table.filter(apns_devices::user_id.eq_any(mine)).select(apns_devices::device_token).order(apns_devices::id).load(conn).unwrap();
    assert_eq!(left, ["apple-phone", "apple-bystander"]);
    let left: Vec<String> =
        fcm_devices::table.filter(fcm_devices::user_id.eq_any(mine)).select(fcm_devices::registration_token).order(fcm_devices::id).load(conn).unwrap();
    assert_eq!(left, ["google-phone", "google-bystander"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_broken_browser_key_leaves_the_phones_to_be_told() {
    let pool = rolled_back_pool();
    let (url, asked) = serve_capturing(|_, _| ("HTTP/1.1 201 Created", json!({})));
    let reader = {
        let conn = &mut pool.get().unwrap();
        server(conn, Some("half a key"));
        let reader = create_user(conn, "push_broken_key");
        register_browser(conn, &reader, &format!("{url}/browser"));
        register_phones(conn, &reader, &["phone"]);
        reader
    };
    let (senders, native) = native();
    send_message_notifications(senders, pool.clone(), vec![reader.id], message(), 5, 6).await.unwrap();
    assert!(asked.lock().unwrap().is_empty());
    assert_eq!(devices(&native.apple), ["apple-phone"]);
    assert_eq!(devices(&native.google), ["google-phone"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_push_service_having_a_bad_moment_loses_nobody_their_registration() {
    let pool = rolled_back_pool();
    let (url, asked) = serve_capturing(|_, _| ("HTTP/1.1 503 Busy", json!({})));
    let reader = {
        let conn = &mut pool.get().unwrap();
        server(conn, Some(VAPID_KEY));
        let reader = create_user(conn, "push_busy");
        register_browser(conn, &reader, &format!("{url}/browser"));
        reader
    };
    send_message_notifications(no_native(), pool.clone(), vec![reader.id], message(), 5, 6).await.unwrap();
    assert_eq!(asked.lock().unwrap().len(), 1);
    assert!(models::push_subscription_exists(reader.id, &format!("{url}/browser"), &mut pool.get().unwrap()).unwrap());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_note_on_an_order_goes_to_its_buyer_and_the_admins_each_to_their_own_page() {
    let pool = rolled_back_pool();
    let (url, asked) = serve_capturing(|_, _| ("HTTP/1.1 201 Created", json!({})));
    let (author, buyer, admin) = {
        let conn = &mut pool.get().unwrap();
        server(conn, Some(VAPID_KEY));
        let [author, buyer, admin] = ["push_note_author", "push_note_buyer", "push_note_admin"].map(|name| create_user(conn, name));
        for user in [&author, &admin] {
            grant_permissions(conn, user, vec![Permission::Admin]);
        }
        register_phones(conn, &author, &["author"]);
        register_phones(conn, &buyer, &["buyer"]);
        register_phones(conn, &admin, &["admin"]);
        register_browser(conn, &buyer, &format!("{url}/buyer"));
        (author, buyer, admin)
    };
    let note = |text: &str| FulfillmentNoteNotificationContent {
        author_user_id: author.id,
        buyer_id: buyer.id,
        buyer_username: buyer.username.clone(),
        subscription_id: "order".to_string(),
        note_text: text.to_string(),
        new_status_label: Some("Fulfilled".to_string()),
    };
    let (senders, native) = native();
    send_fulfillment_note_notifications(senders, pool.clone(), note("")).await.unwrap();

    assert_eq!(devices(&native.apple), ["apple-admin", "apple-buyer"]);
    assert_eq!(devices(&native.google), ["google-admin", "google-buyer"]);
    assert_eq!(asked.lock().unwrap().len(), 1);
    for (device, payload) in native.apple.0.lock().unwrap().iter() {
        assert_eq!(payload["aps"]["alert"]["body"], "Status: Fulfilled");
        let (page, reader) = if device == "apple-buyer" {
            (format!("/{}?subscription=order", buyer.username), &buyer)
        } else {
            ("/messages?fulfillment_order=order".to_string(), &admin)
        };
        let url = payload["url"].as_str().unwrap();
        assert!(url.starts_with(&format!("https://town.example{page}&to={}", reader.id.to_proto_id())), "{url}");
    }

    // With nothing to send by, nobody is told, and that is no failure.
    server(&mut pool.get().unwrap(), None);
    send_fulfillment_note_notifications(no_native(), pool.clone(), note("Done")).await.unwrap();
    assert_eq!(asked.lock().unwrap().len(), 1);
}
