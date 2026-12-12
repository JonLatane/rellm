//! Apple Push Notification service (APNs) delivery for the native iOS/macOS app -- the counterpart of
//! this module's parent's Web Push for browsers. Both announce the same things (a new Message, a new
//! fulfillment note) to the same people; `send_message_notifications` and
//! `send_fulfillment_note_notifications` fan out to a user's browsers *and* their registered devices.
//!
//! **Credentials** are server-wide and come from the environment, not the database -- an Apple
//! Developer *Push Notification key* (Certificates, Identifiers & Profiles -> Keys, "Apple Push
//! Notifications service (APNs)") is one `.p8` file valid for every app and environment of the team:
//!
//! - `APNS_KEY_ID`: the key's 10-character ID,
//! - `APNS_TEAM_ID`: the developer team's 10-character ID,
//! - `APNS_PRIVATE_KEY`: the `.p8` file's contents (PEM; `\n` escapes in place of newlines are fine, as
//!   most secret stores want a single line).
//!
//! Without all three nothing is ever sent (and registering a device is still accepted). Which app a
//! push is for -- the `apns-topic`, the app's bundle identifier, which differs per brand -- and which
//! Apple environment (sandbox or production) are stored with each device token.
//!
//! Requests are authenticated with a short-lived ES256 *provider token* (a JWT signed with the key),
//! which Apple wants reused for 20-60 minutes rather than minted per push: it is cached for 40 minutes
//! and dropped early if Apple calls it expired. Delivery is HTTP/2 to `api.push.apple.com` (or
//! `api.sandbox.push.apple.com`). A token Apple says is dead (`Unregistered`, `BadDeviceToken`,
//! `DeviceTokenNotForTopic`, `TopicDisallowed`) is pruned like a dead Web Push endpoint; anything else
//! is logged (status and Apple's reason code only -- never the device token, which identifies a person's
//! device, nor the payload) and retried by nobody: a missed notification is not worth a retry queue.
//!
//! Everything that touches the network goes through `ApnsTransport`, so the rest is tested against a fake.

use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::{Engine, prelude::{BASE64_STANDARD, BASE64_URL_SAFE_NO_PAD}};
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
use serde_json::json;

use crate::db_connection::PgPooledConnection;
use crate::models;

const PRODUCTION_HOST: &str = "api.push.apple.com";
const SANDBOX_HOST: &str = "api.sandbox.push.apple.com";
/// How long a provider token is reused: Apple rejects one older than an hour and one minted more often
/// than every 20 minutes (`TooManyProviderTokenUpdates`).
const PROVIDER_TOKEN_LIFETIME_SECS: u64 = 40 * 60;
/// How long Apple keeps trying to reach an offline device before dropping the notification.
const NOTIFICATION_TTL_SECS: u64 = 24 * 60 * 60;
/// Apple's payload limit is 4 KB; a notification's body is already two lines (`build_body`), so this only
/// guards a very long title/URL.
const MAX_PAYLOAD_BYTES: usize = 3800;

#[derive(Clone)]
pub struct ApnsCredentials {
    key_id: String,
    team_id: String,
    /// The PKCS#8 DER of the `.p8` key.
    key_der: Vec<u8>,
}

impl ApnsCredentials {
    /// From `APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_PRIVATE_KEY`; `None` unless all three are set and the key
    /// is usable (a half-configured server logs once and sends nothing rather than failing every Message).
    pub fn from_env() -> Option<Self> {
        let get = |name: &str| std::env::var(name).ok().map(|v| v.trim().to_string()).filter(|v| !v.is_empty());
        let (key_id, team_id, key) = (get("APNS_KEY_ID"), get("APNS_TEAM_ID"), get("APNS_PRIVATE_KEY"));
        if key_id.is_none() && team_id.is_none() && key.is_none() {
            return None;
        }
        match (key_id, team_id, key) {
            (Some(key_id), Some(team_id), Some(key)) => match Self::parse(&key_id, &team_id, &key) {
                Ok(credentials) => Some(credentials),
                Err(error) => {
                    log::warn!("APNs is not configured: {}", error);
                    None
                }
            },
            _ => {
                log::warn!("APNs is not configured: APNS_KEY_ID, APNS_TEAM_ID and APNS_PRIVATE_KEY must all be set");
                None
            }
        }
    }

    pub fn parse(key_id: &str, team_id: &str, private_key: &str) -> Result<Self, String> {
        // Secret stores often keep a PEM on one line, with `\n` in place of its newlines.
        let normalized = private_key.replace("\\n", "\n");
        let base64: String = normalized.lines().map(str::trim).filter(|line| !line.is_empty() && !line.starts_with("-----")).collect();
        let key_der = BASE64_STANDARD.decode(base64.as_bytes()).map_err(|_| "APNS_PRIVATE_KEY is not a PEM private key".to_string())?;
        // Prove the key is one `sign` can use now, so a bad one is noticed at startup of the first send.
        EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &key_der, &SystemRandom::new())
            .map_err(|_| "APNS_PRIVATE_KEY is not a P-256 PKCS#8 key (the .p8 file from Apple)".to_string())?;
        if key_id.is_empty() || team_id.is_empty() {
            return Err("APNS_KEY_ID and APNS_TEAM_ID must not be empty".to_string());
        }
        Ok(Self { key_id: key_id.to_string(), team_id: team_id.to_string(), key_der })
    }

    /// The ES256 JWT Apple authenticates a provider with (`kid` = key ID, `iss` = team ID, `iat` = now).
    pub fn provider_token(&self, issued_at: u64) -> Result<String, String> {
        let header = BASE64_URL_SAFE_NO_PAD.encode(json!({ "alg": "ES256", "kid": self.key_id }).to_string());
        let claims = BASE64_URL_SAFE_NO_PAD.encode(json!({ "iss": self.team_id, "iat": issued_at }).to_string());
        let signing_input = format!("{}.{}", header, claims);
        let rng = SystemRandom::new();
        let key = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &self.key_der, &rng).map_err(|_| "unusable APNs key".to_string())?;
        let signature = key.sign(&rng, signing_input.as_bytes()).map_err(|_| "could not sign the APNs token".to_string())?;
        Ok(format!("{}.{}", signing_input, BASE64_URL_SAFE_NO_PAD.encode(signature.as_ref())))
    }
}

/// What a notification says -- the same fields as the Web Push payload.
pub struct ApnsNotification {
    pub title: String,
    pub body: String,
    /// The full deep link (`https://<frontend host>/...`) the app opens when the notification is tapped.
    pub url: Option<String>,
    /// The server's frontend host, which the app uses to refresh that server's inbox and to group notifications.
    pub host: Option<String>,
}

impl ApnsNotification {
    /// The JSON body of the push: Apple's own `aps` dictionary plus `url` and `host` for the app.
    pub fn payload(&self) -> Vec<u8> {
        let build = |title: &str, body: &str| {
            let mut aps = json!({ "alert": { "title": title, "body": body }, "sound": "default" });
            if let Some(host) = &self.host {
                aps["thread-id"] = json!(host);
            }
            let mut payload = json!({ "aps": aps });
            if let Some(url) = &self.url {
                payload["url"] = json!(url);
            }
            if let Some(host) = &self.host {
                payload["host"] = json!(host);
            }
            serde_json::to_vec(&payload).unwrap_or_default()
        };
        let mut bytes = build(&self.title, &self.body);
        if bytes.len() > MAX_PAYLOAD_BYTES {
            let shortened: String = self.body.chars().take(200).collect();
            bytes = build(&self.title, &shortened);
        }
        // A title can be long on its own (a message between many addresses): halve it, and drop the body, until the whole fits.
        let mut keep = self.title.chars().count();
        while bytes.len() > MAX_PAYLOAD_BYTES && keep > 0 {
            keep /= 2;
            let title: String = self.title.chars().take(keep).collect();
            bytes = build(&title, "");
        }
        bytes
    }
}

/// One request to Apple, everything but the provider token's signing.
pub struct ApnsRequest {
    pub host: &'static str,
    pub device_token: String,
    pub topic: String,
    pub provider_token: String,
    pub expiration: u64,
    pub payload: Vec<u8>,
}

pub struct ApnsResponse {
    pub status: u16,
    /// Apple's `reason` code on a refusal (`BadDeviceToken`, ...), if its JSON body had one.
    pub reason: Option<String>,
}

pub type TransportFuture<'a> = Pin<Box<dyn Future<Output = Result<ApnsResponse, String>> + Send + 'a>>;

/// The one network call, so tests can stand in for Apple.
pub trait ApnsTransport: Send + Sync {
    fn send<'a>(&'a self, request: ApnsRequest) -> TransportFuture<'a>;
}

struct ReqwestTransport {
    client: reqwest::Client,
}

impl ApnsTransport for ReqwestTransport {
    fn send<'a>(&'a self, request: ApnsRequest) -> TransportFuture<'a> {
        Box::pin(async move {
            let url = format!("https://{}/3/device/{}", request.host, request.device_token);
            let response = self
                .client
                .post(url)
                .header("authorization", format!("bearer {}", request.provider_token))
                .header("apns-topic", request.topic)
                .header("apns-push-type", "alert")
                .header("apns-priority", "10")
                .header("apns-expiration", request.expiration.to_string())
                .body(request.payload)
                .send()
                .await
                .map_err(|e| crate::logic::log_redaction::safe_error(&e).to_string())?;
            let status = response.status().as_u16();
            let reason = if status == 200 {
                None
            } else {
                response.json::<serde_json::Value>().await.ok().and_then(|v| v["reason"].as_str().map(str::to_string))
            };
            Ok(ApnsResponse { status, reason })
        })
    }
}

/// What a send came to.
#[derive(Debug, PartialEq, Eq)]
pub enum Delivery {
    Delivered,
    /// Apple says this token will never work: delete it.
    Dead,
    /// Anything else (a network error, Apple having a bad moment, a key problem): logged, nothing deleted.
    Failed,
}

impl Delivery {
    /// A token is dead when it was never valid, belongs to an uninstalled app (410), or is for another
    /// app/environment than the device row says; everything else may be about this server or this moment
    /// (`TopicDisallowed` -- our key may not send to that app -- is ours to fix, not the device's fault).
    pub fn classify(status: u16, reason: Option<&str>) -> Self {
        match (status, reason.unwrap_or("")) {
            (200, _) => Delivery::Delivered,
            (410, _) | (_, "Unregistered") | (_, "BadDeviceToken") | (_, "DeviceTokenNotForTopic") => Delivery::Dead,
            _ => Delivery::Failed,
        }
    }
}

pub struct ApnsSender {
    credentials: ApnsCredentials,
    transport: Arc<dyn ApnsTransport>,
    /// The provider token in use and when it was issued.
    token: Mutex<Option<(String, u64)>>,
}

static SHARED: OnceLock<Option<Arc<ApnsSender>>> = OnceLock::new();

impl ApnsSender {
    pub fn new(credentials: ApnsCredentials, transport: Arc<dyn ApnsTransport>) -> Self {
        Self { credentials, transport, token: Mutex::new(None) }
    }

    /// The process's sender, built from the environment on first use; `None` when APNs isn't configured.
    pub fn shared() -> Option<Arc<ApnsSender>> {
        SHARED
            .get_or_init(|| {
                let credentials = ApnsCredentials::from_env()?;
                crate::init_crypto();
                // (Bounded: a stalled HTTP/2 request to Apple must not hold a fan-out -- and the pooled database connection it
                // runs on -- for ever.)
                let client = match reqwest::Client::builder()
                    .connect_timeout(Duration::from_secs(5))
                    .timeout(Duration::from_secs(10))
                    .build()
                {
                    Ok(client) => client,
                    Err(error) => {
                        log::warn!("APNs client could not be built: {:?}", crate::logic::log_redaction::safe_error(&error));
                        return None;
                    }
                };
                Some(Arc::new(ApnsSender::new(credentials, Arc::new(ReqwestTransport { client }))))
            })
            .clone()
    }

    fn now() -> u64 {
        SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
    }

    /// The provider token to send with. `rejected` is one Apple just called expired: it is replaced -- but only if it is still the
    /// token in use, so requests that were all refused with the same one share a single replacement (Apple limits how often a
    /// provider token may change).
    fn provider_token(&self, now: u64, rejected: Option<&str>) -> Result<String, String> {
        let mut cached = self.token.lock().map_err(|_| "poisoned".to_string())?;
        if let Some((token, issued)) = cached.as_ref() {
            let usable = now.saturating_sub(*issued) < PROVIDER_TOKEN_LIFETIME_SECS && rejected != Some(token.as_str());
            if usable {
                return Ok(token.clone());
            }
        }
        let token = self.credentials.provider_token(now)?;
        *cached = Some((token.clone(), now));
        Ok(token)
    }

    /// Sends `payload` to one device and says what came of it. A provider token Apple calls expired is
    /// replaced and the push tried once more.
    pub async fn deliver(&self, device_token: &str, bundle_id: &str, sandbox: bool, payload: &[u8]) -> Delivery {
        let now = Self::now();
        let mut rejected: Option<String> = None;
        for attempt in 0..2 {
            let provider_token = match self.provider_token(now, rejected.as_deref()) {
                Ok(token) => token,
                Err(error) => {
                    log::warn!("APNs: {}", error);
                    return Delivery::Failed;
                }
            };
            let request_token = provider_token.clone();
            let request = ApnsRequest {
                host: if sandbox { SANDBOX_HOST } else { PRODUCTION_HOST },
                device_token: device_token.to_string(),
                topic: bundle_id.to_string(),
                provider_token,
                expiration: now + NOTIFICATION_TTL_SECS,
                payload: payload.to_vec(),
            };
            match self.transport.send(request).await {
                Ok(response) => {
                    if response.reason.as_deref() == Some("ExpiredProviderToken") && attempt == 0 {
                        rejected = Some(request_token);
                        continue;
                    }
                    let outcome = Delivery::classify(response.status, response.reason.as_deref());
                    if outcome == Delivery::Failed {
                        log::warn!("APNs refused a push: status {} reason {}", response.status, response.reason.as_deref().unwrap_or("-"));
                    }
                    return outcome;
                }
                Err(error) => {
                    log::warn!("APNs request failed: {}", error);
                    return Delivery::Failed;
                }
            }
        }
        Delivery::Failed
    }

    /// Sends `payload` to a registered device, pruning its row if Apple says the token is dead. Never errs:
    /// one bad device must not stop the rest of a fan-out.
    pub async fn send(&self, device: &models::ApnsDevice, payload: &[u8], conn: &mut PgPooledConnection) {
        if self.deliver(&device.device_token, &device.bundle_id, device.sandbox, payload).await == Delivery::Dead {
            // (Only the row as it was sent: one the app has corrected meanwhile -- same token, new bundle or environment -- stays.)
            if let Err(error) = models::delete_apns_device_if_unchanged(device, conn) {
                log::warn!("Failed to prune dead APNs device {}: {:?}", device.id, crate::logic::log_redaction::safe_error(&error));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ring::signature::{ECDSA_P256_SHA256_FIXED, KeyPair, UnparsedPublicKey};

    /// A throwaway key in the shape of Apple's `.p8` download, made for the test.
    fn test_key() -> (String, Vec<u8>) {
        let rng = SystemRandom::new();
        let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).unwrap();
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8.as_ref(), &rng).unwrap();
        let pem = format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", BASE64_STANDARD.encode(pkcs8.as_ref()));
        (pem, pair.public_key().as_ref().to_vec())
    }

    #[test]
    fn the_provider_token_is_an_es256_jwt_with_the_key_and_team() {
        let (pem, public) = test_key();
        let credentials = ApnsCredentials::parse("ABC123DEFG", "TEAM123456", &pem).unwrap();
        let token = credentials.provider_token(1_700_000_000).unwrap();
        let parts: Vec<&str> = token.split('.').collect();
        assert_eq!(parts.len(), 3);
        let header: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(parts[0]).unwrap()).unwrap();
        let claims: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(parts[1]).unwrap()).unwrap();
        assert_eq!(header, json!({ "alg": "ES256", "kid": "ABC123DEFG" }));
        assert_eq!(claims, json!({ "iss": "TEAM123456", "iat": 1_700_000_000u64 }));
        let signature = BASE64_URL_SAFE_NO_PAD.decode(parts[2]).unwrap();
        assert_eq!(signature.len(), 64, "ES256 signatures are the raw r||s pair");
        UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public)
            .verify(format!("{}.{}", parts[0], parts[1]).as_bytes(), &signature)
            .expect("the signature verifies with the key's public half");
    }

    #[test]
    fn a_pem_on_one_line_with_escaped_newlines_parses_and_a_bad_key_does_not() {
        let (pem, _) = test_key();
        assert!(ApnsCredentials::parse("K", "T", &pem.replace('\n', "\\n")).is_ok());
        assert!(ApnsCredentials::parse("K", "T", "not a key").is_err());
        assert!(ApnsCredentials::parse("K", "T", "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----").is_err());
        assert!(ApnsCredentials::parse("", "T", &pem).is_err());
    }

    #[test]
    fn the_payload_carries_the_alert_and_the_deep_link() {
        let notification = ApnsNotification {
            title: "Ann on rellm.org".into(),
            body: "Hello".into(),
            url: Some("https://rellm.org/messages?messaging_group=1#message-2".into()),
            host: Some("rellm.org".into()),
        };
        let payload: serde_json::Value = serde_json::from_slice(&notification.payload()).unwrap();
        assert_eq!(
            payload,
            json!({
                "aps": { "alert": { "title": "Ann on rellm.org", "body": "Hello" }, "sound": "default", "thread-id": "rellm.org" },
                "url": "https://rellm.org/messages?messaging_group=1#message-2",
                "host": "rellm.org",
            })
        );
        let bare = ApnsNotification { title: "t".into(), body: "b".into(), url: None, host: None };
        let payload: serde_json::Value = serde_json::from_slice(&bare.payload()).unwrap();
        assert_eq!(payload, json!({ "aps": { "alert": { "title": "t", "body": "b" }, "sound": "default" } }));
    }

    #[test]
    fn an_oversized_payload_loses_its_body_not_its_alert() {
        let notification = ApnsNotification { title: "t".into(), body: "x".repeat(10_000), url: None, host: None };
        let bytes = notification.payload();
        assert!(bytes.len() <= MAX_PAYLOAD_BYTES);
        let payload: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(payload["aps"]["alert"]["body"].as_str().unwrap().len(), 200);
    }

    #[test]
    fn a_huge_title_is_cut_too_so_apple_never_refuses_the_whole_alert() {
        let notification = ApnsNotification {
            title: "To: someone@example.com, ".repeat(400),
            body: "hello".into(),
            url: Some("https://rellm.org/messages".into()),
            host: Some("rellm.org".into()),
        };
        let bytes = notification.payload();
        assert!(bytes.len() <= MAX_PAYLOAD_BYTES, "{} bytes", bytes.len());
        let payload: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(payload["url"], "https://rellm.org/messages", "the deep link survives");
        assert!(payload["aps"]["alert"]["title"].as_str().unwrap().starts_with("To: someone@example.com"));
    }

    #[test]
    fn only_a_token_apple_calls_dead_is_pruned() {
        assert_eq!(Delivery::classify(200, None), Delivery::Delivered);
        assert_eq!(Delivery::classify(410, Some("Unregistered")), Delivery::Dead);
        assert_eq!(Delivery::classify(400, Some("BadDeviceToken")), Delivery::Dead);
        assert_eq!(Delivery::classify(400, Some("DeviceTokenNotForTopic")), Delivery::Dead);
        assert_eq!(Delivery::classify(403, Some("TopicDisallowed")), Delivery::Failed, "our key's reach, not the device");
        assert_eq!(Delivery::classify(403, Some("InvalidProviderToken")), Delivery::Failed, "our key, not the device");
        assert_eq!(Delivery::classify(429, Some("TooManyRequests")), Delivery::Failed);
        assert_eq!(Delivery::classify(503, Some("ServiceUnavailable")), Delivery::Failed);
    }

    struct Fake {
        responses: Mutex<Vec<Result<ApnsResponse, String>>>,
        seen: Mutex<Vec<(&'static str, String, String, String, u64)>>,
    }

    impl ApnsTransport for Fake {
        fn send<'a>(&'a self, request: ApnsRequest) -> TransportFuture<'a> {
            self.seen.lock().unwrap().push((request.host, request.device_token, request.topic, request.provider_token, request.expiration));
            let next = self.responses.lock().unwrap().remove(0);
            Box::pin(async move { next })
        }
    }

    fn sender(responses: Vec<Result<ApnsResponse, String>>) -> (ApnsSender, Arc<Fake>) {
        let (pem, _) = test_key();
        let fake = Arc::new(Fake { responses: Mutex::new(responses), seen: Mutex::new(vec![]) });
        (ApnsSender::new(ApnsCredentials::parse("K", "T", &pem).unwrap(), fake.clone()), fake)
    }

    fn ok() -> Result<ApnsResponse, String> {
        Ok(ApnsResponse { status: 200, reason: None })
    }

    #[tokio::test]
    async fn a_push_goes_to_the_environment_and_topic_stored_with_the_device() {
        let (sender, fake) = sender(vec![ok(), ok()]);
        assert_eq!(sender.deliver(&"ab".repeat(32), "org.rellm.app", false, b"{}").await, Delivery::Delivered);
        assert_eq!(sender.deliver(&"cd".repeat(32), "org.rellm.jonline", true, b"{}").await, Delivery::Delivered);
        let seen = fake.seen.lock().unwrap();
        assert_eq!((seen[0].0, seen[0].2.as_str()), ("api.push.apple.com", "org.rellm.app"));
        assert_eq!((seen[1].0, seen[1].2.as_str()), ("api.sandbox.push.apple.com", "org.rellm.jonline"));
        assert_eq!(seen[0].3, seen[1].3, "the provider token is reused, not minted per push");
    }

    #[tokio::test]
    async fn an_expired_provider_token_is_replaced_and_the_push_tried_again() {
        let (sender, fake) = sender(vec![Ok(ApnsResponse { status: 403, reason: Some("ExpiredProviderToken".into()) }), ok()]);
        assert_eq!(sender.deliver(&"ab".repeat(32), "org.rellm.app", false, b"{}").await, Delivery::Delivered);
        assert_eq!(fake.seen.lock().unwrap().len(), 2);
    }

    #[tokio::test]
    async fn a_dead_token_is_reported_dead_and_a_network_failure_is_not() {
        let (sender, _) = sender(vec![Ok(ApnsResponse { status: 410, reason: Some("Unregistered".into() ) }), Err("timeout".into())]);
        assert_eq!(sender.deliver(&"ab".repeat(32), "t", false, b"{}").await, Delivery::Dead);
        assert_eq!(sender.deliver(&"ab".repeat(32), "t", false, b"{}").await, Delivery::Failed);
    }
}
