//! Apple Push Notification service (APNs) delivery for the native iOS/macOS app -- the counterpart of
//! this module's parent's Web Push for browsers. Both announce the same things (a new Message, a new
//! fulfillment note) to the same people; `send_message_notifications` and
//! `send_fulfillment_note_notifications` fan out to a user's browsers *and* their registered devices.
//!
//! **Credentials** are server-wide -- an Apple Developer *Push Notification key* (Certificates,
//! Identifiers & Profiles -> Keys, "Apple Push Notifications service (APNs)"). A key made as "Sandbox &
//! Production" serves both Apple environments; a key Apple scoped to *one* environment serves only that
//! one, so each environment can have its own. An admin sets them on the server's Sign In & Contact tab
//! (below Web Push), where they are stored in `apns_credentials` (see `apns_config`; the private key is
//! write-only, never sent back to any client). A server with nothing saved there falls back to its
//! process environment, so a deployment that keeps them in a secret store still works:
//!
//! - `APNS_KEY_ID`: the key's 10-character ID,
//! - `APNS_TEAM_ID`: the developer team's 10-character ID,
//! - `APNS_PRIVATE_KEY`: the `.p8` file's contents (PEM; `\n` escapes in place of newlines are fine, as
//!   most secret stores want a single line);
//! - optionally `APNS_SANDBOX_KEY_ID` + `APNS_SANDBOX_PRIVATE_KEY` (and `APNS_SANDBOX_TEAM_ID` if the
//!   team differs) for the sandbox endpoint, and `APNS_PRODUCTION_KEY_ID` + `APNS_PRODUCTION_PRIVATE_KEY`
//!   (`APNS_PRODUCTION_TEAM_ID`) for production. An environment with its own key ID or private key uses
//!   *only* its own variables (both are then required; the team falls back to `APNS_TEAM_ID`); one
//!   without uses the plain `APNS_*` ones. An environment with neither is simply never sent to.
//!
//! The saved keys (the three slots `shared`/`production`/`sandbox` mean exactly the plain, `APNS_PRODUCTION_*`
//! and `APNS_SANDBOX_*` variables) replace the variables *entirely* once any is saved -- they are never mixed.
//! `ApnsSender::current` re-reads them at most every 30 seconds (and at once after a save on this process), so a
//! change reaches every replica without a restart, and rebuilds the sender -- dropping its cached provider
//! tokens, which Apple wants reused -- only when a key actually changed.
//!
//! Without a key for an environment nothing is sent there (and registering a device is still
//! accepted). Each environment has its own signer and its own cached provider token. Which app a
//! push is for -- the `apns-topic`, the app's bundle identifier, which differs per brand -- and which
//! Apple environment (sandbox or production) are stored with each device token.
//!
//! Requests are authenticated with a short-lived ES256 *provider token* (a JWT signed with the key),
//! which Apple wants reused for 20-60 minutes rather than minted per push: it is cached for 40 minutes
//! and dropped early if Apple calls it expired. Delivery is HTTP/2 to `api.push.apple.com` (or
//! `api.sandbox.push.apple.com`). A token Apple says is dead (`Unregistered`, `BadDeviceToken`,
//! `DeviceTokenNotForTopic`) is pruned like a dead Web Push endpoint; anything else (including
//! `TopicDisallowed`, a refusal of *our* key's reach that leaves every registration intact)
//! is logged (status and Apple's reason code only -- never the device token, which identifies a person's
//! device, nor the payload) and retried by nobody: a missed notification is not worth a retry queue.
//!
//! Everything that touches the network goes through `ApnsTransport`, so the rest is tested against a fake.

use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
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

/// One of Apple's two push endpoints, each with its own device tokens and possibly its own signing key.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ApnsEnvironment {
    Production,
    Sandbox,
}

impl ApnsEnvironment {
    pub fn of(sandbox: bool) -> Self {
        if sandbox { ApnsEnvironment::Sandbox } else { ApnsEnvironment::Production }
    }

    pub(super) fn variable_prefix(self) -> &'static str {
        match self {
            ApnsEnvironment::Production => "APNS_PRODUCTION",
            ApnsEnvironment::Sandbox => "APNS_SANDBOX",
        }
    }

    fn label(self) -> &'static str {
        match self {
            ApnsEnvironment::Production => "production",
            ApnsEnvironment::Sandbox => "sandbox",
        }
    }

    fn host(self) -> &'static str {
        match self {
            ApnsEnvironment::Production => PRODUCTION_HOST,
            ApnsEnvironment::Sandbox => SANDBOX_HOST,
        }
    }
}

/// The base64 between a PEM's `-----BEGIN ...-----`/`-----END ...-----` markers, whitespace gone. Tolerant of what a paste does to
/// a PEM: `\n` escapes for newlines (secret stores), or the newlines gone altogether (a one-line `<input>`), where the markers
/// run into the base64.
fn pem_body(pem: &str) -> String {
    let normalized = pem.replace("\\n", "\n");
    let mut body = String::new();
    let mut rest = normalized.as_str();
    while let Some(start) = rest.find("-----") {
        body.push_str(&rest[..start]);
        let after = &rest[start + 5..];
        match after.find("-----") {
            Some(end) => rest = &after[end + 5..],
            None => {
                rest = "";
                break;
            }
        }
    }
    body.push_str(rest);
    body.chars().filter(|c| !c.is_whitespace()).collect()
}

#[derive(Clone)]
pub struct ApnsCredentials {
    key_id: String,
    team_id: String,
    /// The PKCS#8 DER of the `.p8` key.
    key_der: Vec<u8>,
}

impl ApnsCredentials {
    /// The credentials for one Apple environment from the process environment (see the module docs); `None` when that
    /// environment has none or they are unusable (a half-configured one logs and sends nothing rather than failing every
    /// Message).
    pub fn from_env(environment: ApnsEnvironment) -> Option<Self> {
        Self::from_vars(environment, &|name| std::env::var(name).ok().map(|v| v.trim().to_string()).filter(|v| !v.is_empty()))
    }

    /// `from_env` over any source of variables (so specs need not touch the process environment).
    pub fn from_vars(environment: ApnsEnvironment, get: &dyn Fn(&str) -> Option<String>) -> Option<Self> {
        let prefix = environment.variable_prefix();
        let own = |suffix: &str| get(&format!("{}_{}", prefix, suffix));
        let general = |suffix: &str| get(&format!("APNS_{}", suffix));
        let (key_id, key, team_id) = if own("KEY_ID").is_some() || own("PRIVATE_KEY").is_some() {
            // An environment's own key is used whole: never its key ID with the general private key. Its team ID may be its own, else the shared one.
            (own("KEY_ID"), own("PRIVATE_KEY"), own("TEAM_ID").or_else(|| general("TEAM_ID")))
        } else {
            // The shared key goes with the shared team ID only: a leftover APNS_<ENV>_TEAM_ID would make it claim the wrong issuer.
            (general("KEY_ID"), general("PRIVATE_KEY"), general("TEAM_ID"))
        };
        if key_id.is_none() && team_id.is_none() && key.is_none() {
            return None;
        }
        match (key_id, team_id, key) {
            (Some(key_id), Some(team_id), Some(key)) => match Self::parse(&key_id, &team_id, &key) {
                Ok(credentials) => Some(credentials),
                Err(error) => {
                    log::warn!("APNs {} is not configured: {}", environment.label(), error);
                    None
                }
            },
            _ => {
                // (Only the team ID set -- by a general APNS_TEAM_ID alone -- is not a configuration for any environment.)
                log::warn!(
                    "APNs {} is not configured: a key ID, a team ID and a private key must all be set (APNS_KEY_ID, APNS_TEAM_ID, APNS_PRIVATE_KEY, or {}_KEY_ID/{}_PRIVATE_KEY)",
                    environment.label(),
                    prefix,
                    prefix
                );
                None
            }
        }
    }

    pub fn parse(key_id: &str, team_id: &str, private_key: &str) -> Result<Self, String> {
        // Secret stores often keep a PEM on one line, with `\n` in place of its newlines.
        let base64 = pem_body(private_key);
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
    /// The JSON body of the push: Apple's own `aps` dictionary plus `url` and `host` for the app. Always within
    /// `MAX_PAYLOAD_BYTES` (checked on the serialized bytes): a long body is cut to 200 characters, then the title is
    /// halved (the body dropped); if the routing metadata alone (`url`, `host`, `thread-id` -- an oversized frontend
    /// address is repeated in all three) won't fit, it goes too, and as a last resort the alert is a generic one.
    pub fn payload(&self) -> Vec<u8> {
        let build = |title: &str, body: &str, with_routing: bool| {
            let mut aps = json!({ "alert": { "title": title, "body": body }, "sound": "default" });
            if with_routing && let Some(host) = &self.host {
                aps["thread-id"] = json!(host);
            }
            let mut payload = json!({ "aps": aps });
            if with_routing {
                if let Some(url) = &self.url {
                    payload["url"] = json!(url);
                }
                if let Some(host) = &self.host {
                    payload["host"] = json!(host);
                }
            }
            serde_json::to_vec(&payload).unwrap_or_default()
        };
        let fits = |bytes: &Vec<u8>| !bytes.is_empty() && bytes.len() <= MAX_PAYLOAD_BYTES;
        // (A candidate with neither title nor body says nothing: it is only worth sending when the original had nothing to say.)
        let has_text = !self.title.is_empty() || !self.body.is_empty();
        let shortened: String = self.body.chars().take(200).collect();
        // The deep link is worth more than the title: keep it while any title fits, then give it up and try again.
        for with_routing in [true, false] {
            let bytes = build(&self.title, &self.body, with_routing);
            if fits(&bytes) {
                return bytes;
            }
            let bytes = build(&self.title, &shortened, with_routing);
            if fits(&bytes) {
                return bytes;
            }
            // A title can be long on its own (a message between many addresses): halve it, and drop the body, until the whole fits.
            let mut keep = self.title.chars().count();
            while keep > 0 {
                keep /= 2;
                let title: String = self.title.chars().take(keep).collect();
                if has_text && title.is_empty() {
                    break;  // (no text left: drop the routing before the words)
                }
                let bytes = build(&title, "", with_routing);
                if fits(&bytes) {
                    return bytes;
                }
            }
        }
        build(if has_text { "New notification" } else { "" }, "", false)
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

/// One environment's signing key and the provider token minted from it.
struct Signer {
    credentials: ApnsCredentials,
    /// The provider token in use and when it was issued.
    token: Mutex<Option<(String, u64)>>,
}

impl Signer {
    fn new(credentials: ApnsCredentials) -> Self {
        Self { credentials, token: Mutex::new(None) }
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
}

pub struct ApnsSender {
    /// A signer per Apple environment (a key Apple scoped to one environment can't sign for the other); `None` = never sent to.
    production: Option<Signer>,
    sandbox: Option<Signer>,
    transport: Arc<dyn ApnsTransport>,
}

/// What `ApnsSender::current` last built, and from which saved keys.
struct CachedSender {
    checked: std::time::Instant,
    /// The saved keys the sender was built from (empty = the process environment).
    keys: Vec<super::apns_config::StoredKey>,
    sender: Option<Arc<ApnsSender>>,
}

static CURRENT: Mutex<Option<CachedSender>> = Mutex::new(None);
/// Bumped by every `invalidate`, so a refresh that read the keys before one doesn't publish them afterwards.
static INVALIDATIONS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
/// How long a built sender is trusted before the saved keys are read again (another replica may have changed them).
const RECHECK_INTERVAL: Duration = Duration::from_secs(30);

impl ApnsSender {
    /// One key for both environments (a "Sandbox & Production" key).
    pub fn new(credentials: ApnsCredentials, transport: Arc<dyn ApnsTransport>) -> Self {
        Self::with_environments(Some(credentials.clone()), Some(credentials), transport)
    }

    pub fn with_environments(production: Option<ApnsCredentials>, sandbox: Option<ApnsCredentials>, transport: Arc<dyn ApnsTransport>) -> Self {
        Self { production: production.map(Signer::new), sandbox: sandbox.map(Signer::new), transport }
    }

    /// This server's sender: built from the keys an admin saved, else from the process environment; `None` when APNs isn't
    /// configured for either Apple environment. Cheap -- the saved keys are read at most every `RECHECK_INTERVAL`, and the
    /// sender (with its provider tokens) is kept until they change.
    pub fn current(conn: &mut PgPooledConnection) -> Option<Arc<ApnsSender>> {
        let fresh = |cache: &Option<CachedSender>| cache.as_ref().filter(|c| c.checked.elapsed() < RECHECK_INTERVAL).map(|c| c.sender.clone());
        if let Some(sender) = fresh(&CURRENT.lock().unwrap_or_else(|e| e.into_inner())) {
            return sender;
        }
        let generation = INVALIDATIONS.load(std::sync::atomic::Ordering::SeqCst);
        let keys = match super::apns_config::stored_keys(conn) {
            Ok(keys) => keys,
            Err(error) => {
                // A database hiccup keeps what is already built (and tries again at the next send).
                log::warn!("APNs keys could not be read: {:?}", crate::logic::log_redaction::safe_error(&error));
                return CURRENT.lock().unwrap_or_else(|e| e.into_inner()).as_ref().and_then(|c| c.sender.clone());
            }
        };
        let mut cache = CURRENT.lock().unwrap_or_else(|e| e.into_inner());
        if INVALIDATIONS.load(std::sync::atomic::Ordering::SeqCst) != generation {
            // A save was committed while these keys were being read: they may be the old ones, so use them for this send only.
            return Self::build(&keys);
        }
        if let Some(existing) = cache.as_mut().filter(|c| c.keys == keys) {
            existing.checked = std::time::Instant::now();
            return existing.sender.clone();
        }
        let sender = Self::build(&keys);
        *cache = Some(CachedSender { checked: std::time::Instant::now(), keys, sender: sender.clone() });
        sender
    }

    /// Forgets the built sender (after a save has *committed* on this process), so the next send reads the saved keys.
    pub fn invalidate() {
        INVALIDATIONS.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        *CURRENT.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }

    fn build(keys: &[super::apns_config::StoredKey]) -> Option<Arc<ApnsSender>> {
        let production = super::apns_config::credentials_for(keys, ApnsEnvironment::Production);
        let sandbox = super::apns_config::credentials_for(keys, ApnsEnvironment::Sandbox);
        if production.is_none() && sandbox.is_none() {
            return None;
        }
        crate::init_crypto();
        // (Bounded: a stalled HTTP/2 request to Apple must not hold a fan-out -- and the pooled database connection it
        // runs on -- for ever.)
        let client = match reqwest::Client::builder().connect_timeout(Duration::from_secs(5)).timeout(Duration::from_secs(10)).build() {
            Ok(client) => client,
            Err(error) => {
                log::warn!("APNs client could not be built: {:?}", crate::logic::log_redaction::safe_error(&error));
                return None;
            }
        };
        Some(Arc::new(ApnsSender::with_environments(production, sandbox, Arc::new(ReqwestTransport { client }))))
    }

    fn now() -> u64 {
        SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
    }

    /// Sends `payload` to one device and says what came of it. A provider token Apple calls expired is
    /// replaced and the push tried once more. A device of an environment this server has no key for is `Failed`
    /// (not dead: the device is fine, the server just isn't set up for it).
    pub async fn deliver(&self, device_token: &str, bundle_id: &str, sandbox: bool, payload: &[u8]) -> Delivery {
        let environment = ApnsEnvironment::of(sandbox);
        let Some(signer) = (if sandbox { self.sandbox.as_ref() } else { self.production.as_ref() }) else {
            log::debug!("APNs: no key for the {} environment; push skipped", environment.label());
            return Delivery::Failed;
        };
        let now = Self::now();
        let mut rejected: Option<String> = None;
        for attempt in 0..2 {
            let provider_token = match signer.provider_token(now, rejected.as_deref()) {
                Ok(token) => token,
                Err(error) => {
                    log::warn!("APNs: {}", error);
                    return Delivery::Failed;
                }
            };
            let request_token = provider_token.clone();
            let request = ApnsRequest {
                host: environment.host(),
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
    fn a_pem_pasted_into_a_one_line_field_still_parses() {
        // A single-line `<input>` drops the newlines, so the markers run into the base64 on both sides.
        let (pem, _) = test_key();
        let squashed: String = pem.chars().filter(|c| *c != '\n').collect();
        assert!(squashed.starts_with("-----BEGIN PRIVATE KEY-----") && !squashed.contains('\n'));
        assert!(ApnsCredentials::parse("K", "T", &squashed).is_ok());
        assert!(ApnsCredentials::parse("K", "T", &format!("  {}\r\n", pem.replace('\n', "\r\n"))).is_ok());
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
    fn an_oversized_site_address_never_pushes_the_payload_over_the_limit() {
        let address = format!("https://{}.example.com/messages", "a".repeat(2000));
        // Even an empty title leaves url + host + thread-id (the address three times) over the limit: the routing goes, the alert stays.
        for title in ["", "Ann on rellm.org"] {
            let notification = ApnsNotification {
                title: title.into(),
                body: "Hello".into(),
                url: Some(address.clone()),
                host: Some(format!("{}.example.com", "a".repeat(2000))),
            };
            let bytes = notification.payload();
            assert!(bytes.len() <= MAX_PAYLOAD_BYTES, "{} bytes", bytes.len());
            let payload: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
            assert!(payload.get("url").is_none() && payload.get("host").is_none() && payload["aps"].get("thread-id").is_none());
            assert!(payload["aps"]["alert"].is_object());
        }
        // A title that fits keeps what it can of itself when only the metadata is the problem.
        let notification = ApnsNotification { title: "Ann".into(), body: "Hello".into(), url: Some(address), host: Some("a".repeat(5000)) };
        let payload: serde_json::Value = serde_json::from_slice(&notification.payload()).unwrap();
        assert_eq!(payload["aps"]["alert"]["title"], "Ann");
        assert_eq!(payload["aps"]["alert"]["body"], "Hello");
    }

    #[test]
    fn routing_that_leaves_no_room_for_a_single_title_character_is_dropped_not_the_words() {
        // Routing plus an *empty* alert fits exactly to the limit, so even one title character would not.
        let build_with = |address: usize, extra: usize| ApnsNotification {
            title: "A".into(),
            body: "".into(),
            url: Some(format!("https://{}", "a".repeat(address + extra))),
            host: Some("a".repeat(address)),
        };
        let empty_alert_size = |n: &ApnsNotification| {
            let aps = json!({ "alert": { "title": "", "body": "" }, "sound": "default", "thread-id": n.host });
            serde_json::to_vec(&json!({ "aps": aps, "url": n.url, "host": n.host })).unwrap().len()
        };
        let address = (1..MAX_PAYLOAD_BYTES).rev().find(|len| empty_alert_size(&build_with(*len, 0)) <= MAX_PAYLOAD_BYTES).unwrap();
        let extra = MAX_PAYLOAD_BYTES - empty_alert_size(&build_with(address, 0));
        let notification = build_with(address, extra);
        assert_eq!(empty_alert_size(&notification), MAX_PAYLOAD_BYTES, "the routing alone fills the payload");
        let payload: serde_json::Value = serde_json::from_slice(&notification.payload()).unwrap();
        assert_eq!(payload["aps"]["alert"]["title"], "A", "the words survive");
        assert!(payload.get("url").is_none() && payload.get("host").is_none(), "and the routing went instead");
    }

    #[test]
    fn a_team_id_scoped_to_an_environment_never_goes_with_the_shared_key() {
        let (pem, public) = test_key();
        let get = vars(&[("APNS_KEY_ID", "SHAREDKEY"), ("APNS_TEAM_ID", "SHAREDTEAM"), ("APNS_PRIVATE_KEY", &pem), ("APNS_SANDBOX_TEAM_ID", "STALETEAM")]);
        let credentials = ApnsCredentials::from_vars(ApnsEnvironment::Sandbox, &get).unwrap();
        let token = credentials.provider_token(1).unwrap();
        let claims: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(token.split('.').nth(1).unwrap()).unwrap()).unwrap();
        assert_eq!(claims["iss"], "SHAREDTEAM");
        let _ = public;
        // With a key of its own, the environment's team ID counts.
        let (own_pem, _) = test_key();
        let get = vars(&[("APNS_TEAM_ID", "SHAREDTEAM"), ("APNS_SANDBOX_KEY_ID", "OWNKEY"), ("APNS_SANDBOX_PRIVATE_KEY", &own_pem), ("APNS_SANDBOX_TEAM_ID", "OWNTEAM")]);
        let token = ApnsCredentials::from_vars(ApnsEnvironment::Sandbox, &get).unwrap().provider_token(1).unwrap();
        let claims: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(token.split('.').nth(1).unwrap()).unwrap()).unwrap();
        assert_eq!(claims["iss"], "OWNTEAM");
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

    fn vars(pairs: &[(&str, &str)]) -> impl Fn(&str) -> Option<String> + use<> {
        let map: std::collections::HashMap<String, String> = pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
        move |name| map.get(name).cloned()
    }

    #[test]
    fn each_environment_takes_its_own_key_or_the_general_one() {
        let (general, _) = test_key();
        let (sandbox_key, _) = test_key();
        let get = vars(&[
            ("APNS_KEY_ID", "GENERALKEY"),
            ("APNS_TEAM_ID", "TEAM123456"),
            ("APNS_PRIVATE_KEY", &general),
            ("APNS_SANDBOX_KEY_ID", "SANDBOXKEY"),
            ("APNS_SANDBOX_PRIVATE_KEY", &sandbox_key),
        ]);
        let kid = |credentials: ApnsCredentials| {
            let token = credentials.provider_token(1).unwrap();
            let header: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(token.split('.').next().unwrap()).unwrap()).unwrap();
            header["kid"].as_str().unwrap().to_string()
        };
        assert_eq!(kid(ApnsCredentials::from_vars(ApnsEnvironment::Production, &get).unwrap()), "GENERALKEY");
        assert_eq!(kid(ApnsCredentials::from_vars(ApnsEnvironment::Sandbox, &get).unwrap()), "SANDBOXKEY", "the team ID falls back to the general one");
        // An environment's own key ID is never paired with the general private key.
        let half = vars(&[("APNS_TEAM_ID", "T"), ("APNS_PRIVATE_KEY", &general), ("APNS_SANDBOX_KEY_ID", "SANDBOXKEY")]);
        assert!(ApnsCredentials::from_vars(ApnsEnvironment::Sandbox, &half).is_none());
        assert!(ApnsCredentials::from_vars(ApnsEnvironment::Production, &half).is_none(), "no general key ID either");
        // Environment-only keys: each environment has just its own.
        let split = vars(&[
            ("APNS_TEAM_ID", "TEAM123456"),
            ("APNS_PRODUCTION_KEY_ID", "PRODKEY"),
            ("APNS_PRODUCTION_PRIVATE_KEY", &general),
            ("APNS_SANDBOX_KEY_ID", "SANDBOXKEY"),
            ("APNS_SANDBOX_PRIVATE_KEY", &sandbox_key),
        ]);
        assert_eq!(kid(ApnsCredentials::from_vars(ApnsEnvironment::Production, &split).unwrap()), "PRODKEY");
        assert_eq!(kid(ApnsCredentials::from_vars(ApnsEnvironment::Sandbox, &split).unwrap()), "SANDBOXKEY");
        assert!(ApnsCredentials::from_vars(ApnsEnvironment::Production, &vars(&[])).is_none());
    }

    #[tokio::test]
    async fn a_push_is_signed_with_its_own_environments_key_and_an_unkeyed_environment_is_skipped() {
        let (production_pem, production_public) = test_key();
        let (sandbox_pem, sandbox_public) = test_key();
        let fake = Arc::new(Fake { responses: Mutex::new(vec![ok(), ok()]), seen: Mutex::new(vec![]) });
        let sender = ApnsSender::with_environments(
            Some(ApnsCredentials::parse("PRODKEY", "T", &production_pem).unwrap()),
            Some(ApnsCredentials::parse("SANDBOXKEY", "T", &sandbox_pem).unwrap()),
            fake.clone(),
        );
        assert_eq!(sender.deliver(&"ab".repeat(32), "org.rellm.app", false, b"{}").await, Delivery::Delivered);
        assert_eq!(sender.deliver(&"cd".repeat(32), "org.rellm.app", true, b"{}").await, Delivery::Delivered);
        let seen = fake.seen.lock().unwrap();
        for (request, public) in [(&seen[0], &production_public), (&seen[1], &sandbox_public)] {
            let parts: Vec<&str> = request.3.split('.').collect();
            UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public)
                .verify(format!("{}.{}", parts[0], parts[1]).as_bytes(), &BASE64_URL_SAFE_NO_PAD.decode(parts[2]).unwrap())
                .expect("signed by the key of the environment it was sent to");
        }
        drop(seen);
        let production_only = ApnsSender::with_environments(Some(ApnsCredentials::parse("PRODKEY", "T", &production_pem).unwrap()), None, fake.clone());
        assert_eq!(production_only.deliver(&"cd".repeat(32), "org.rellm.app", true, b"{}").await, Delivery::Failed, "kept, not pruned");
        assert_eq!(fake.seen.lock().unwrap().len(), 2, "nothing was sent to the unkeyed environment");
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
        assert_ne!(seen[0].3, seen[1].3, "each environment has its own provider token (and may have its own key)");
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
