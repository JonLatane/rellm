//! Firebase Cloud Messaging (FCM) delivery for the native Android app -- the Android counterpart of `apns` (iPhones) and this
//! module's parent's Web Push (browsers). All three announce the same things (a new Message, a new fulfillment note) to the same
//! people; `send_message_notifications` and `send_fulfillment_note_notifications` fan out to a user's browsers, iPhones *and*
//! Android devices.
//!
//! **Credentials** are server-wide: one Google *service account* key (Firebase console -> Project settings -> Service accounts ->
//! Generate new private key, a JSON file) serves every brand's app, provided the apps all belong to the one Firebase project. An
//! admin saves it in the server's configuration (`FcmConfig`, kept in `fcm_credentials` by `fcm_config`); until one is saved, the
//! environment variable decides:
//!
//! - `FCM_SERVICE_ACCOUNT_JSON`: that JSON file's contents (a single line is fine).
//!
//! `FcmSender::current` re-reads the saved key at most every 30 seconds (and at once after a save on this process), so another
//! replica's save is picked up without a restart. Without either nothing is ever sent (and registering a device is still accepted). Messages go through the FCM HTTP v1 API
//! (`projects/<project_id>/messages:send`), authenticated by a short-lived OAuth2 access token the server obtains by signing a JWT
//! with the service account's RSA key (RS256) and exchanging it at Google's token endpoint; the token is cached until shortly
//! before it expires and replaced early if FCM calls it expired. A registration token FCM says is dead (`UNREGISTERED`, or a
//! malformed one) is pruned like a dead Web Push endpoint; anything else is logged (status and FCM's error code only -- never the
//! registration token, which identifies a person's device, nor the payload) and retried by nobody: a missed notification is not
//! worth a retry queue.
//!
//! The push is a *data* message (`title`, `body`, `url`, `host`), not a notification message: the app builds the notification
//! itself, so it can stay silent when it is open (the inbox stream already showed the message) and open the right page when tapped.
//!
//! Everything that touches the network goes through `FcmTransport`, so the rest is tested against a fake.

use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD};
use ring::rand::SystemRandom;
use ring::signature::{RSA_PKCS1_SHA256, RsaKeyPair};
use serde_json::json;

use crate::db_connection::PgPool;
use crate::models;

/// Where the signed JWT is exchanged for an access token. Fixed rather than read from the key file: the file is only trusted for
/// the account's identity and key.
const TOKEN_URL: &str = "https://oauth2.googleapis.com/token";
const SCOPE: &str = "https://www.googleapis.com/auth/firebase.messaging";
/// How long the JWT asserting the service account is good for (Google's maximum is an hour).
const ASSERTION_LIFETIME_SECS: u64 = 3600;
/// An access token is replaced this long before it expires.
const EXPIRY_MARGIN_SECS: u64 = 300;
/// How long FCM keeps trying to reach an offline device before dropping the notification.
const NOTIFICATION_TTL_SECS: u64 = 24 * 60 * 60;
/// FCM's data payload limit is 4 KB; a notification's body is already two lines (`build_body`), so this only guards a very long
/// title/URL.
const MAX_DATA_BYTES: usize = 3800;

#[derive(Clone)]
pub struct FcmCredentials {
    project_id: String,
    client_email: String,
    /// The PKCS#8 DER of the service account's RSA key.
    key_der: Vec<u8>,
}

/// Why a service account file can't be used. Only the *shape* of the problem: nothing from the file's content (no key material) is
/// ever put in one, so it is safe to log and to show an admin.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeyProblem {
    NotJson,
    /// The file has no `project_id`, `client_email` or `private_key` (e.g. the app's `google-services.json` was pasted instead).
    MissingField(&'static str),
    /// A `type` other than `service_account` (an OAuth client or user credential).
    NotAServiceAccount,
    UnusableProjectId,
    KeyNotPem,
    KeyNotRsa,
}

impl KeyProblem {
    pub fn describe(self) -> &'static str {
        match self {
            KeyProblem::NotJson => "the service account file is not JSON",
            KeyProblem::MissingField("project_id") => "the service account file has no project_id",
            KeyProblem::MissingField("client_email") => "the service account file has no client_email",
            KeyProblem::MissingField(_) => "the service account file has no private_key",
            KeyProblem::NotAServiceAccount => "the file is not a service account key",
            KeyProblem::UnusableProjectId => "the service account file has an unusable project_id",
            KeyProblem::KeyNotPem => "the service account's private_key is not a PEM private key",
            KeyProblem::KeyNotRsa => "the service account's private_key is not an RSA PKCS#8 key",
        }
    }
}

impl FcmCredentials {
    /// From `FCM_SERVICE_ACCOUNT_JSON`; `None` unless it is set and usable (a half-configured server logs once and sends nothing
    /// rather than failing every Message).
    pub fn from_env() -> Option<Self> {
        let json = std::env::var("FCM_SERVICE_ACCOUNT_JSON").ok().map(|v| v.trim().to_string()).filter(|v| !v.is_empty())?;
        match Self::parse_checked(&json) {
            Ok(credentials) => Some(credentials),
            Err(problem) => {
                log::warn!("FCM is not configured (FCM_SERVICE_ACCOUNT_JSON): {}", problem.describe());
                None
            }
        }
    }

    pub fn parse(service_account_json: &str) -> Result<Self, String> {
        Self::parse_checked(service_account_json).map_err(|problem| problem.describe().to_string())
    }

    pub fn parse_checked(service_account_json: &str) -> Result<Self, KeyProblem> {
        let value: serde_json::Value = serde_json::from_str(service_account_json).map_err(|_| KeyProblem::NotJson)?;
        let field = |name: &'static str| value[name].as_str().map(str::trim).filter(|v| !v.is_empty()).map(str::to_string).ok_or(KeyProblem::MissingField(name));
        let project_id = field("project_id")?;
        let client_email = field("client_email")?;
        let private_key = field("private_key")?;
        if value["type"].as_str().is_some_and(|t| t != "service_account") {
            return Err(KeyProblem::NotAServiceAccount);
        }
        // A project ID is lowercase letters, digits and hyphens (it becomes part of a URL path).
        if !project_id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == ':' || c == '.') {
            return Err(KeyProblem::UnusableProjectId);
        }
        let base64: String = private_key.lines().map(str::trim).filter(|line| !line.is_empty() && !line.starts_with("-----")).collect();
        let key_der = base64::prelude::BASE64_STANDARD.decode(base64.as_bytes()).map_err(|_| KeyProblem::KeyNotPem)?;
        // Prove the key is one `sign` can use, so a bad one is noticed now rather than at the first send.
        RsaKeyPair::from_pkcs8(&key_der).map_err(|_| KeyProblem::KeyNotRsa)?;
        Ok(Self { project_id, client_email, key_der })
    }

    /// The Firebase project the key belongs to (not a secret).
    pub fn project_id(&self) -> &str {
        &self.project_id
    }

    /// The service account's email address (not a secret).
    pub fn client_email(&self) -> &str {
        &self.client_email
    }

    /// The RS256 JWT Google exchanges for an access token (`iss` = the service account, `aud` = the token endpoint).
    pub fn assertion(&self, issued_at: u64) -> Result<String, String> {
        let header = BASE64_URL_SAFE_NO_PAD.encode(json!({ "alg": "RS256", "typ": "JWT" }).to_string());
        let claims = BASE64_URL_SAFE_NO_PAD.encode(
            json!({ "iss": self.client_email, "scope": SCOPE, "aud": TOKEN_URL, "iat": issued_at, "exp": issued_at + ASSERTION_LIFETIME_SECS })
                .to_string(),
        );
        let signing_input = format!("{}.{}", header, claims);
        let key = RsaKeyPair::from_pkcs8(&self.key_der).map_err(|_| "unusable FCM key".to_string())?;
        let mut signature = vec![0u8; key.public().modulus_len()];
        key.sign(&RSA_PKCS1_SHA256, &SystemRandom::new(), signing_input.as_bytes(), &mut signature)
            .map_err(|_| "could not sign the FCM assertion".to_string())?;
        Ok(format!("{}.{}", signing_input, BASE64_URL_SAFE_NO_PAD.encode(signature)))
    }

    fn send_url(&self) -> String {
        format!("https://fcm.googleapis.com/v1/projects/{}/messages:send", self.project_id)
    }
}

/// What a notification says -- the same fields as the Web Push payload.
#[derive(Clone)]
pub struct FcmNotification {
    pub title: String,
    pub body: String,
    /// The full deep link (`https://<frontend host>/...`) the app opens when the notification is tapped.
    pub url: Option<String>,
    /// The server's frontend host, which the app uses to group notifications.
    pub host: Option<String>,
}

impl FcmNotification {
    /// The `data` map of the FCM message (every value a string, as FCM requires).
    pub fn data(&self) -> serde_json::Map<String, serde_json::Value> {
        let build = |title: &str, body: &str| {
            let mut data = serde_json::Map::new();
            data.insert("title".into(), json!(title));
            data.insert("body".into(), json!(body));
            if let Some(url) = &self.url {
                data.insert("url".into(), json!(url));
            }
            if let Some(host) = &self.host {
                data.insert("host".into(), json!(host));
            }
            data
        };
        let size = |data: &serde_json::Map<String, serde_json::Value>| serde_json::to_vec(data).map(|b| b.len()).unwrap_or(0);
        let mut data = build(&self.title, &self.body);
        if size(&data) > MAX_DATA_BYTES {
            let shortened: String = self.body.chars().take(200).collect();
            data = build(&self.title, &shortened);
        }
        // A title can be long on its own (a message between many addresses): halve it, and drop the body, until the whole fits.
        let mut keep = self.title.chars().count();
        while size(&data) > MAX_DATA_BYTES && keep > 0 {
            keep /= 2;
            let title: String = self.title.chars().take(keep).collect();
            data = build(&title, "");
        }
        data
    }

    /// The JSON body of the `messages:send` request for one device.
    /// `package_name` is the app the device registered as: FCM then delivers only if the token really belongs to that package
    /// (`restricted_package_name`), so a registration can't claim an allowed package for an app that isn't.
    pub fn message(&self, registration_token: &str, package_name: &str) -> Vec<u8> {
        serde_json::to_vec(&json!({
            "message": {
                "token": registration_token,
                "data": self.data(),
                "android": { "priority": "HIGH", "ttl": format!("{}s", NOTIFICATION_TTL_SECS), "restricted_package_name": package_name },
            }
        }))
        .unwrap_or_default()
    }
}

/// One HTTPS request to Google.
pub struct FcmRequest {
    pub url: String,
    /// The `Authorization` header's value, when the request needs one.
    pub authorization: Option<String>,
    pub content_type: &'static str,
    pub body: Vec<u8>,
}

pub struct FcmResponse {
    pub status: u16,
    pub body: Vec<u8>,
}

pub type TransportFuture<'a> = Pin<Box<dyn Future<Output = Result<FcmResponse, String>> + Send + 'a>>;

/// The one network call, so tests can stand in for Google.
pub trait FcmTransport: Send + Sync {
    fn post<'a>(&'a self, request: FcmRequest) -> TransportFuture<'a>;
}

struct ReqwestTransport {
    client: reqwest::Client,
}

impl FcmTransport for ReqwestTransport {
    fn post<'a>(&'a self, request: FcmRequest) -> TransportFuture<'a> {
        Box::pin(async move {
            let mut builder = self.client.post(request.url).header("content-type", request.content_type);
            if let Some(authorization) = request.authorization {
                builder = builder.header("authorization", authorization);
            }
            let response = builder
                .body(request.body)
                .send()
                .await
                .map_err(|e| crate::logic::log_redaction::safe_error(&e).to_string())?;
            let status = response.status().as_u16();
            let body = response.bytes().await.map(|b| b.to_vec()).unwrap_or_default();
            Ok(FcmResponse { status, body })
        })
    }
}

/// What a send came to.
#[derive(Debug, PartialEq, Eq)]
pub enum Delivery {
    Delivered,
    /// FCM says this registration token will never work: delete it.
    Dead,
    /// The access token was refused: replace it and try again (not the device's fault).
    Unauthorized,
    /// Anything else (a network error, Google having a bad moment, a key problem): logged, nothing deleted.
    Failed,
}

/// FCM's error answer, reduced to the codes that matter.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct FcmError {
    pub status: Option<String>,
    pub error_code: Option<String>,
    pub message: Option<String>,
}

impl FcmError {
    pub fn parse(body: &[u8]) -> Self {
        let value: serde_json::Value = serde_json::from_slice(body).unwrap_or_default();
        let error = &value["error"];
        let detail_code = error["details"]
            .as_array()
            .and_then(|details| details.iter().find_map(|d| d["errorCode"].as_str()))
            .map(str::to_string);
        FcmError { status: error["status"].as_str().map(str::to_string), error_code: detail_code, message: error["message"].as_str().map(str::to_string) }
    }

    /// What to log: codes only, never the free-text message (it can quote the request).
    fn describe(&self) -> String {
        format!("{} {}", self.status.as_deref().unwrap_or("-"), self.error_code.as_deref().unwrap_or("-"))
    }
}

impl Delivery {
    /// A registration token is dead when its app was uninstalled or it never was a token (`UNREGISTERED`, which comes with a 404; a 400 that calls
    /// the token invalid). `INVALID_ARGUMENT` about anything *else* is our payload, and `SENDER_ID_MISMATCH` / permission errors are
    /// the server's credentials not matching the app's Firebase project -- ours to fix, not the device's fault.
    pub fn classify(status: u16, error: &FcmError) -> Self {
        let code = error.error_code.as_deref().unwrap_or("");
        let invalid_token = status == 400
            && error.status.as_deref() == Some("INVALID_ARGUMENT")
            && error.message.as_deref().map(|m| m.to_ascii_lowercase().contains("registration token")).unwrap_or(false);
        match status {
            200 => Delivery::Delivered,
            401 => Delivery::Unauthorized,
            // (A 404 on its own is not enough: a wrong project ID in the send URL answers 404 too, and must not erase every device.)
            _ if code == "UNREGISTERED" || invalid_token => Delivery::Dead,
            _ => Delivery::Failed,
        }
    }
}

pub struct FcmSender {
    credentials: FcmCredentials,
    transport: Arc<dyn FcmTransport>,
    /// The access token in use and when it stops being usable (Unix seconds).
    token: Mutex<Option<(String, u64)>>,
}

/// What `FcmSender::current` last built, and from which saved key.
struct CachedSender {
    checked: std::time::Instant,
    /// The saved service account file the sender was built from (`None` = the process environment).
    saved: Option<String>,
    sender: Option<Arc<FcmSender>>,
}

static CURRENT: Mutex<Option<CachedSender>> = Mutex::new(None);
/// Bumped by every `invalidate`, so a refresh that read the key before one doesn't publish it afterwards.
static INVALIDATIONS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
/// How long a built sender is trusted before the saved key is read again (another replica may have changed it).
const RECHECK_INTERVAL: Duration = Duration::from_secs(30);

impl FcmSender {
    pub fn new(credentials: FcmCredentials, transport: Arc<dyn FcmTransport>) -> Self {
        Self { credentials, transport, token: Mutex::new(None) }
    }

    /// This server's sender: built from the service account an admin saved, else from the process environment; `None` when FCM isn't
    /// configured. Cheap -- the saved key is read at most every `RECHECK_INTERVAL`, and the sender (with its access token) is kept
    /// until the key changes.
    pub fn current(conn: &mut crate::db_connection::PgPooledConnection) -> Option<Arc<FcmSender>> {
        let fresh = |cache: &Option<CachedSender>| cache.as_ref().filter(|c| c.checked.elapsed() < RECHECK_INTERVAL).map(|c| c.sender.clone());
        if let Some(sender) = fresh(&CURRENT.lock().unwrap_or_else(|e| e.into_inner())) {
            return sender;
        }
        let generation = INVALIDATIONS.load(std::sync::atomic::Ordering::SeqCst);
        let saved = match super::fcm_config::stored_json(conn) {
            Ok(saved) => saved,
            Err(error) => {
                // A database hiccup keeps what is already built (and tries again at the next send).
                log::warn!("The FCM service account could not be read: {:?}", crate::logic::log_redaction::safe_error(&error));
                return CURRENT.lock().unwrap_or_else(|e| e.into_inner()).as_ref().and_then(|c| c.sender.clone());
            }
        };
        let mut cache = CURRENT.lock().unwrap_or_else(|e| e.into_inner());
        if INVALIDATIONS.load(std::sync::atomic::Ordering::SeqCst) != generation {
            // A save was committed while this key was being read: it may be the old one, so use it for this send only.
            return Self::build(saved.as_deref());
        }
        if let Some(existing) = cache.as_mut().filter(|c| c.saved == saved) {
            existing.checked = std::time::Instant::now();
            return existing.sender.clone();
        }
        let sender = Self::build(saved.as_deref());
        *cache = Some(CachedSender { checked: std::time::Instant::now(), saved, sender: sender.clone() });
        sender
    }

    /// Forgets the built sender (after a save has *committed* on this process), so the next send reads the saved key.
    pub fn invalidate() {
        INVALIDATIONS.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        *CURRENT.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }

    fn build(saved: Option<&str>) -> Option<Arc<FcmSender>> {
        let credentials = super::fcm_config::credentials_for(saved)?;
        crate::init_crypto();
        // (Bounded: a stalled request to Google must not hold a fan-out -- and the pooled database connection it runs on -- for ever.)
        let client = match reqwest::Client::builder().connect_timeout(Duration::from_secs(5)).timeout(Duration::from_secs(10)).build() {
            Ok(client) => client,
            Err(error) => {
                log::warn!("FCM client could not be built: {:?}", crate::logic::log_redaction::safe_error(&error));
                return None;
            }
        };
        Some(Arc::new(FcmSender::new(credentials, Arc::new(ReqwestTransport { client }))))
    }

    fn now() -> u64 {
        SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
    }

    /// The access token to send with. `rejected` is one FCM just refused: it is replaced -- but only if it is still the token in use,
    /// so requests that were all refused with the same one share a single replacement.
    async fn access_token(&self, now: u64, rejected: Option<&str>) -> Result<String, String> {
        {
            let cached = self.token.lock().map_err(|_| "poisoned".to_string())?;
            if let Some((token, expires)) = cached.as_ref() {
                if now + EXPIRY_MARGIN_SECS < *expires && rejected != Some(token.as_str()) {
                    return Ok(token.clone());
                }
            }
        }
        let assertion = self.credentials.assertion(now)?;
        let body = form_urlencoded::Serializer::new(String::new())
            .append_pair("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer")
            .append_pair("assertion", &assertion)
            .finish()
            .into_bytes();
        let response = self
            .transport
            .post(FcmRequest { url: TOKEN_URL.to_string(), authorization: None, content_type: "application/x-www-form-urlencoded", body })
            .await?;
        if response.status != 200 {
            return Err(format!("Google's token endpoint answered {}", response.status));
        }
        let value: serde_json::Value = serde_json::from_slice(&response.body).map_err(|_| "Google's token answer was not JSON".to_string())?;
        let token = value["access_token"].as_str().ok_or("Google's token answer had no access_token")?.to_string();
        let lifetime = value["expires_in"].as_u64().unwrap_or(3000);
        *self.token.lock().map_err(|_| "poisoned".to_string())? = Some((token.clone(), now + lifetime));
        Ok(token)
    }

    /// Sends `notification` to one device and says what came of it. An access token FCM calls expired is replaced and the push
    /// tried once more.
    pub async fn deliver(&self, registration_token: &str, package_name: &str, notification: &FcmNotification) -> Delivery {
        let now = Self::now();
        let mut rejected: Option<String> = None;
        for attempt in 0..2 {
            let access_token = match self.access_token(now, rejected.as_deref()).await {
                Ok(token) => token,
                Err(error) => {
                    log::warn!("FCM: {}", error);
                    return Delivery::Failed;
                }
            };
            let request = FcmRequest {
                url: self.credentials.send_url(),
                authorization: Some(format!("Bearer {}", access_token)),
                content_type: "application/json; UTF-8",
                body: notification.message(registration_token, package_name),
            };
            match self.transport.post(request).await {
                Ok(response) => {
                    let error = if response.status == 200 { FcmError::default() } else { FcmError::parse(&response.body) };
                    let outcome = Delivery::classify(response.status, &error);
                    if outcome == Delivery::Unauthorized && attempt == 0 {
                        rejected = Some(access_token);
                        continue;
                    }
                    if matches!(outcome, Delivery::Failed | Delivery::Unauthorized) {
                        log::warn!("FCM refused a push: status {} error {}", response.status, error.describe());
                        return Delivery::Failed;
                    }
                    return outcome;
                }
                Err(error) => {
                    log::warn!("FCM request failed: {}", error);
                    return Delivery::Failed;
                }
            }
        }
        Delivery::Failed
    }

    /// Sends each notification to its registered device, then prunes the rows FCM called dead. One bad device never stops the rest of a
    /// fan-out. No database connection is held while talking to Google (the pool is small): one is taken, briefly, only to prune.
    pub async fn send_all(&self, deliveries: Vec<(models::FcmDevice, FcmNotification)>, pool: &PgPool) {
        let mut dead: Vec<models::FcmDevice> = vec![];
        for (device, notification) in deliveries {
            if self.deliver(&device.registration_token, &device.package_name, &notification).await == Delivery::Dead {
                dead.push(device);
            }
        }
        if dead.is_empty() {
            return;
        }
        let mut conn = match pool.get() {
            Ok(conn) => conn,
            Err(error) => {
                log::warn!("Could not prune dead FCM devices: {}", error);
                return;
            }
        };
        for device in dead {
            // (Only the row as it was sent: one the app has corrected meanwhile -- same token, new package -- stays.)
            if let Err(error) = models::delete_fcm_device_if_unchanged(&device, &mut conn) {
                log::warn!("Failed to prune dead FCM device {}: {:?}", device.id, crate::logic::log_redaction::safe_error(&error));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ring::rand::SecureRandom;

    /// A throwaway service account in the shape of Google's key file, with a freshly made RSA key (a fixed test one, generated once).
    fn service_account() -> String {
        // (A throwaway 2048-bit key made for these specs; kept as bare base64 so it is never mistaken for a real credential.)
        let pem = format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", include_str!("test_rsa_key.b64").trim());
        json!({ "type": "service_account", "project_id": "rellm-test", "client_email": "push@rellm-test.iam.gserviceaccount.com", "private_key": pem }).to_string()
    }

    #[test]
    fn the_assertion_is_an_rs256_jwt_for_the_service_account() {
        let credentials = FcmCredentials::parse(&service_account()).unwrap();
        let jwt = credentials.assertion(1_700_000_000).unwrap();
        let parts: Vec<&str> = jwt.split('.').collect();
        assert_eq!(parts.len(), 3);
        let header: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(parts[0]).unwrap()).unwrap();
        let claims: serde_json::Value = serde_json::from_slice(&BASE64_URL_SAFE_NO_PAD.decode(parts[1]).unwrap()).unwrap();
        assert_eq!(header, json!({ "alg": "RS256", "typ": "JWT" }));
        assert_eq!(claims["iss"], "push@rellm-test.iam.gserviceaccount.com");
        assert_eq!(claims["scope"], SCOPE);
        assert_eq!(claims["aud"], TOKEN_URL);
        assert_eq!(claims["exp"], 1_700_000_000u64 + 3600);
        assert_eq!(BASE64_URL_SAFE_NO_PAD.decode(parts[2]).unwrap().len(), 256, "a 2048-bit RSA signature");
        let _ = SystemRandom::new().fill(&mut [0u8; 1]);
    }

    #[test]
    fn a_bad_key_file_is_refused() {
        assert!(FcmCredentials::parse("not json").is_err());
        assert!(FcmCredentials::parse(r#"{"project_id":"p","client_email":"e"}"#).is_err());
        assert!(FcmCredentials::parse(r#"{"project_id":"p","client_email":"e","private_key":"-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----"}"#).is_err());
        assert!(FcmCredentials::parse(&service_account().replace("rellm-test\"", "rellm/test\"")).is_err(), "a project id is part of a URL path");
    }

    #[test]
    fn the_data_message_carries_the_text_and_the_deep_link() {
        let notification = FcmNotification {
            title: "Ann on rellm.org".into(),
            body: "Hello".into(),
            url: Some("https://rellm.org/messages?messaging_group=1#message-2".into()),
            host: Some("rellm.org".into()),
        };
        let message: serde_json::Value = serde_json::from_slice(&notification.message("tok", "org.rellm.app")).unwrap();
        assert_eq!(
            message,
            json!({ "message": {
                "token": "tok",
                "data": { "title": "Ann on rellm.org", "body": "Hello", "url": "https://rellm.org/messages?messaging_group=1#message-2", "host": "rellm.org" },
                "android": { "priority": "HIGH", "ttl": "86400s", "restricted_package_name": "org.rellm.app" },
            } })
        );
        let bare = FcmNotification { title: "t".into(), body: "b".into(), url: None, host: None };
        assert_eq!(serde_json::Value::Object(bare.data()), json!({ "title": "t", "body": "b" }));
    }

    #[test]
    fn an_oversized_payload_loses_its_body_then_its_title_not_its_link() {
        let long_body = FcmNotification { title: "t".into(), body: "x".repeat(10_000), url: None, host: None };
        assert_eq!(long_body.data()["body"].as_str().unwrap().len(), 200);
        let huge_title = FcmNotification {
            title: "To: someone@example.com, ".repeat(400),
            body: "hello".into(),
            url: Some("https://rellm.org/messages".into()),
            host: Some("rellm.org".into()),
        };
        let data = huge_title.data();
        assert!(serde_json::to_vec(&data).unwrap().len() <= MAX_DATA_BYTES);
        assert_eq!(data["url"], "https://rellm.org/messages", "the deep link survives");
        assert!(data["title"].as_str().unwrap().starts_with("To: someone@example.com"));
    }

    fn error(status: &str, code: Option<&str>, message: &str) -> FcmError {
        FcmError { status: Some(status.into()), error_code: code.map(str::to_string), message: Some(message.into()) }
    }

    #[test]
    fn only_a_token_fcm_calls_dead_is_pruned() {
        assert_eq!(Delivery::classify(200, &FcmError::default()), Delivery::Delivered);
        assert_eq!(Delivery::classify(404, &error("NOT_FOUND", Some("UNREGISTERED"), "Requested entity was not found.")), Delivery::Dead);
        assert_eq!(
            Delivery::classify(400, &error("INVALID_ARGUMENT", None, "The registration token is not a valid FCM registration token")),
            Delivery::Dead
        );
        assert_eq!(
            Delivery::classify(404, &error("NOT_FOUND", None, "Requested entity was not found.")),
            Delivery::Failed,
            "a 404 that doesn't name the token (a wrong project in the URL) must not erase devices"
        );
        assert_eq!(Delivery::classify(400, &error("INVALID_ARGUMENT", None, "Invalid JSON payload received.")), Delivery::Failed, "our payload");
        assert_eq!(Delivery::classify(403, &error("PERMISSION_DENIED", Some("SENDER_ID_MISMATCH"), "")), Delivery::Failed, "our credentials, not the device");
        assert_eq!(Delivery::classify(401, &error("UNAUTHENTICATED", None, "")), Delivery::Unauthorized);
        assert_eq!(Delivery::classify(429, &error("QUOTA_EXCEEDED", None, "")), Delivery::Failed);
        assert_eq!(Delivery::classify(503, &error("UNAVAILABLE", None, "")), Delivery::Failed);
    }

    #[test]
    fn fcms_error_answer_is_read_down_to_its_codes() {
        let parsed = FcmError::parse(
            br#"{"error":{"code":404,"message":"Requested entity was not found.","status":"NOT_FOUND","details":[{"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"UNREGISTERED"}]}}"#,
        );
        assert_eq!(parsed.status.as_deref(), Some("NOT_FOUND"));
        assert_eq!(parsed.error_code.as_deref(), Some("UNREGISTERED"));
        assert_eq!(FcmError::parse(b"not json"), FcmError::default());
    }

    struct Fake {
        /// Answers in order for every request (token exchanges and sends alike).
        responses: Mutex<Vec<Result<FcmResponse, String>>>,
        seen: Mutex<Vec<(String, Option<String>)>>,
    }

    impl FcmTransport for Fake {
        fn post<'a>(&'a self, request: FcmRequest) -> TransportFuture<'a> {
            self.seen.lock().unwrap().push((request.url, request.authorization));
            let next = self.responses.lock().unwrap().remove(0);
            Box::pin(async move { next })
        }
    }

    fn sender(responses: Vec<Result<FcmResponse, String>>) -> (FcmSender, Arc<Fake>) {
        let fake = Arc::new(Fake { responses: Mutex::new(responses), seen: Mutex::new(vec![]) });
        (FcmSender::new(FcmCredentials::parse(&service_account()).unwrap(), fake.clone()), fake)
    }

    fn token(n: u32) -> Result<FcmResponse, String> {
        Ok(FcmResponse { status: 200, body: format!(r#"{{"access_token":"access-{n}","expires_in":3599,"token_type":"Bearer"}}"#).into_bytes() })
    }

    fn sent() -> Result<FcmResponse, String> {
        Ok(FcmResponse { status: 200, body: br#"{"name":"projects/rellm-test/messages/1"}"#.to_vec() })
    }

    fn refused(status: u16, body: &str) -> Result<FcmResponse, String> {
        Ok(FcmResponse { status, body: body.as_bytes().to_vec() })
    }

    fn notification() -> FcmNotification {
        FcmNotification { title: "t".into(), body: "b".into(), url: None, host: None }
    }

    #[tokio::test]
    async fn the_access_token_is_obtained_once_and_reused() {
        let (sender, fake) = sender(vec![token(1), sent(), sent()]);
        assert_eq!(sender.deliver("device-a", "org.rellm.app", &notification()).await, Delivery::Delivered);
        assert_eq!(sender.deliver("device-b", "org.rellm.app", &notification()).await, Delivery::Delivered);
        let seen = fake.seen.lock().unwrap();
        assert_eq!(seen.len(), 3, "one token exchange, two sends");
        assert_eq!(seen[0].0, TOKEN_URL);
        assert_eq!(seen[1].0, "https://fcm.googleapis.com/v1/projects/rellm-test/messages:send");
        assert_eq!(seen[1].1.as_deref(), Some("Bearer access-1"));
        assert_eq!(seen[2].1.as_deref(), Some("Bearer access-1"));
    }

    #[tokio::test]
    async fn a_refused_access_token_is_replaced_and_the_push_tried_again() {
        let (sender, fake) = sender(vec![token(1), refused(401, r#"{"error":{"status":"UNAUTHENTICATED"}}"#), token(2), sent()]);
        assert_eq!(sender.deliver("device-a", "org.rellm.app", &notification()).await, Delivery::Delivered);
        let seen = fake.seen.lock().unwrap();
        assert_eq!(seen.last().unwrap().1.as_deref(), Some("Bearer access-2"));
    }

    #[tokio::test]
    async fn a_dead_token_is_reported_dead_and_a_network_failure_is_not() {
        let (sender, _) = sender(vec![
            token(1),
            refused(404, r#"{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}"#),
            Err("timeout".into()),
        ]);
        assert_eq!(sender.deliver("device-a", "org.rellm.app", &notification()).await, Delivery::Dead);
        assert_eq!(sender.deliver("device-a", "org.rellm.app", &notification()).await, Delivery::Failed);
    }

    #[tokio::test]
    async fn a_token_endpoint_failure_sends_nothing() {
        let (sender, fake) = sender(vec![refused(400, r#"{"error":"invalid_grant"}"#)]);
        assert_eq!(sender.deliver("device-a", "org.rellm.app", &notification()).await, Delivery::Failed);
        assert_eq!(fake.seen.lock().unwrap().len(), 1);
    }
}
