//! Setting a Market product's App Store price through the App Store Connect API
//! (<https://developer.apple.com/documentation/appstoreconnectapi>), so the admin doesn't enter `MarketProduct.apple_amount`
//! by hand in App Store Connect. Used by `rpcs::market::sync_apple_price`; the credentials (`AppStoreConnectConfig`: an
//! API key's issuer ID, key ID and `.p8` private key) live in `app_store_connect_credentials`, or, while none are saved
//! there, in the `APP_STORE_CONNECT_*` environment variables.
//!
//! Apple only sells fixed *price points*, so the price set is the lowest one at or above what was asked for, in the US
//! base territory (`USA`). A one-time in-app purchase then has its other territories derived by Apple from that base; a
//! subscription's price is set for the base territory only (the others keep what they have until set in App Store
//! Connect), and `preserveCurrentPrice` keeps people who already subscribe on the price they pay.
//!
//! The requests follow Apple's documentation but this module was written without access to a live App Store Connect
//! account: the flow is covered against a fake API (`tests/app_store_connect_tests.rs`), not against Apple's servers.
//! Everything that talks to Apple goes through `AppStoreConnectApi`, so a response shape that differs is fixed in one place.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine;
use base64::prelude::{BASE64_STANDARD, BASE64_URL_SAFE_NO_PAD};
use diesel::prelude::*;
use ring::rand::SystemRandom;
use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
use serde_json::{Value, json};
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::schema::app_store_connect_credentials;

pub const BASE_URL: &str = "https://api.appstoreconnect.apple.com";
/// The territory prices are set in; Apple derives in-app purchases' other territories from it.
pub const BASE_TERRITORY: &str = "USA";
/// How long a token is valid for (Apple allows at most 20 minutes).
const TOKEN_LIFETIME: Duration = Duration::from_secs(10 * 60);
/// Pages of price points read at most (200 per page; App Store price points number well under a thousand per territory).
const MAX_PAGES: usize = 20;

/// An App Store Connect API key.
#[derive(Debug, Clone, PartialEq, Eq, Queryable, Selectable)]
#[diesel(table_name = app_store_connect_credentials)]
pub struct ConnectCredentials {
    pub issuer_id: String,
    pub key_id: String,
    /// The `.p8` file's contents (PKCS#8 PEM).
    pub private_key: String,
}

impl ConnectCredentials {
    /// The key the process environment holds (`APP_STORE_CONNECT_ISSUER_ID`, `_KEY_ID` and `_PRIVATE_KEY`; in Kubernetes, the
    /// `rellm-app-store-connect` secret `rellm deploy app_store_connect_key` makes).
    fn from_env() -> Option<Self> {
        Self::from_vars(&|name| std::env::var(name).ok())
    }

    /// `from_env` over any source of variables (so specs need not touch the process environment). All three, or none.
    pub fn from_vars(get: &dyn Fn(&str) -> Option<String>) -> Option<Self> {
        let var = |suffix: &str| {
            get(&format!("APP_STORE_CONNECT_{suffix}")).map(|v| v.trim().to_string()).filter(|v| !v.is_empty())
        };
        match (var("ISSUER_ID"), var("KEY_ID"), var("PRIVATE_KEY")) {
            (Some(issuer_id), Some(key_id), Some(private_key)) => {
                // (An `.env` file holds the key on one line, with `\n` for the line breaks.)
                Some(Self { issuer_id, key_id, private_key: private_key.replace("\\n", "\n") })
            }
            (None, None, None) => None,
            _ => {
                log::warn!(
                    "App Store Connect is not configured: APP_STORE_CONNECT_ISSUER_ID, APP_STORE_CONNECT_KEY_ID and APP_STORE_CONNECT_PRIVATE_KEY must all be set"
                );
                None
            }
        }
    }
}

/// The credentials an admin saved, if any.
fn saved_connect_credentials(conn: &mut PgPooledConnection) -> Result<Option<ConnectCredentials>, diesel::result::Error> {
    app_store_connect_credentials::table
        .select(ConnectCredentials::as_select())
        .first(conn)
        .optional()
        .inspect_err(|e| log::error!("Failed to read App Store Connect credentials: {:?}", crate::logic::log_redaction::safe_error(e)))
}

/// The credentials this server uses: the saved ones, else the process environment's.
pub fn server_connect_credentials(conn: &mut PgPooledConnection) -> Option<ConnectCredentials> {
    connect_credentials_or(ConnectCredentials::from_env(), conn)
}

/// The saved credentials, else `environment`'s. (A failed read is `None`: a saved key that can't be read is never quietly
/// swapped for another one.)
pub fn connect_credentials_or(environment: Option<ConnectCredentials>, conn: &mut PgPooledConnection) -> Option<ConnectCredentials> {
    saved_connect_credentials(conn).ok()?.or(environment)
}

/// The credentials as an admin sees them: IDs shown, the private key never (only whether one is stored). `None` when
/// nothing is saved and the process environment holds no key either.
pub fn connect_config_proto(conn: &mut PgPooledConnection) -> Option<crate::protos::AppStoreConnectConfig> {
    connect_config_proto_or(ConnectCredentials::from_env(), conn)
}

/// `connect_config_proto` with the environment's credentials given. Theirs are reported as `using_environment` alone, with no
/// IDs: a client that echoes the configuration back must not ask to save IDs without their key.
pub fn connect_config_proto_or(
    environment: Option<ConnectCredentials>,
    conn: &mut PgPooledConnection,
) -> Option<crate::protos::AppStoreConnectConfig> {
    match saved_connect_credentials(conn).ok()? {
        Some(c) => Some(crate::protos::AppStoreConnectConfig {
            connect_issuer_id: c.issuer_id,
            connect_key_id: c.key_id,
            connect_private_key: String::new(),
            connect_private_key_set: !c.private_key.is_empty(),
            using_environment: false,
        }),
        None => environment.map(|_| crate::protos::AppStoreConnectConfig { using_environment: true, ..Default::default() }),
    }
}

/// Applies a `ConfigureServer`'s App Store Connect settings (`save_connect_credentials`), unless they are only the echo of
/// "the environment's key is in use": that asks for nothing, and must not clear a key another admin saved meanwhile.
pub fn save_connect_config(config: &crate::protos::AppStoreConnectConfig, conn: &mut PgPooledConnection) -> Result<(), Status> {
    let blank = [&config.connect_issuer_id, &config.connect_key_id, &config.connect_private_key].iter().all(|v| v.trim().is_empty());
    if config.using_environment && blank {
        return Ok(());
    }
    save_connect_credentials(&config.connect_issuer_id, &config.connect_key_id, &config.connect_private_key, conn)
}

/// Stores the credentials (the one row). A blank `private_key` keeps the stored one (it is write-only), and the call is
/// refused when there is none to keep; blank issuer and key IDs with a blank key clear everything.
pub fn save_connect_credentials(
    issuer_id: &str,
    key_id: &str,
    private_key: &str,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let (issuer_id, key_id, private_key) = (issuer_id.trim(), key_id.trim(), private_key.trim());
    // Only a saved key counts here: the environment's is never copied into the database.
    let stored = saved_connect_credentials(conn).map_err(|_| Status::new(Code::Internal, "failed_to_save_app_store_connect"))?;
    if issuer_id.is_empty() && key_id.is_empty() && private_key.is_empty() {
        diesel::delete(app_store_connect_credentials::table).execute(conn).map_err(|e| {
            log::error!("Failed to clear App Store Connect credentials: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_save_app_store_connect")
        })?;
        return Ok(());
    }
    let private_key = if private_key.is_empty() {
        stored.map(|c| c.private_key).ok_or_else(|| Status::new(Code::InvalidArgument, "app_store_connect_key_required"))?
    } else {
        private_key.to_string()
    };
    if issuer_id.is_empty() || key_id.is_empty() {
        return Err(Status::new(Code::InvalidArgument, "app_store_connect_ids_required"));
    }
    // Refused now rather than at the first price change: a key that can't sign is no key.
    signing_key(&private_key)?;
    diesel::insert_into(app_store_connect_credentials::table)
        .values((
            app_store_connect_credentials::issuer_id.eq(issuer_id),
            app_store_connect_credentials::key_id.eq(key_id),
            app_store_connect_credentials::private_key.eq(&private_key),
        ))
        .on_conflict(app_store_connect_credentials::singleton)
        .do_update()
        .set((
            app_store_connect_credentials::issuer_id.eq(issuer_id),
            app_store_connect_credentials::key_id.eq(key_id),
            app_store_connect_credentials::private_key.eq(&private_key),
            app_store_connect_credentials::updated_at.eq(SystemTime::now()),
        ))
        .execute(conn)
        .map_err(|e| {
            log::error!("Failed to save App Store Connect credentials: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_save_app_store_connect")
        })?;
    Ok(())
}

/// The PKCS#8 DER inside a `.p8` PEM.
fn pem_to_der(pem: &str) -> Option<Vec<u8>> {
    let body: String = pem
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty() && !line.starts_with("-----"))
        .collect();
    BASE64_STANDARD.decode(body.as_bytes()).ok()
}

fn signing_key(private_key_pem: &str) -> Result<EcdsaKeyPair, Status> {
    let der = pem_to_der(private_key_pem).ok_or_else(|| Status::new(Code::InvalidArgument, "app_store_connect_key_invalid"))?;
    EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &der, &SystemRandom::new())
        .map_err(|_| Status::new(Code::InvalidArgument, "app_store_connect_key_invalid"))
}

/// The bearer token Apple asks for: an ES256 JWT with the key's ID in the header and the issuer, an expiry and the fixed
/// audience in the payload.
pub fn bearer_token(credentials: &ConnectCredentials, now: SystemTime) -> Result<String, Status> {
    let key = signing_key(&credentials.private_key)?;
    let issued = now.duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let header = json!({"alg": "ES256", "kid": credentials.key_id, "typ": "JWT"});
    let payload = json!({
        "iss": credentials.issuer_id,
        "iat": issued,
        "exp": issued + TOKEN_LIFETIME.as_secs(),
        "aud": "appstoreconnect-v1",
    });
    let signing_input = format!(
        "{}.{}",
        BASE64_URL_SAFE_NO_PAD.encode(header.to_string()),
        BASE64_URL_SAFE_NO_PAD.encode(payload.to_string())
    );
    let signature = key
        .sign(&SystemRandom::new(), signing_input.as_bytes())
        .map_err(|_| Status::new(Code::Internal, "app_store_connect_signing_failed"))?;
    Ok(format!("{signing_input}.{}", BASE64_URL_SAFE_NO_PAD.encode(signature.as_ref())))
}

/// What a call to Apple can fail with.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConnectError {
    /// Apple answered with this HTTP status (a refused key, an unknown resource, a change it wouldn't take), and why
    /// (`refusal_reason`; "" if it didn't say).
    Status(u16, String),
    /// Apple couldn't be reached, or its answer wasn't JSON.
    Unreachable,
}

impl From<ConnectError> for Status {
    fn from(error: ConnectError) -> Self {
        match error {
            // Too many requests this hour: nothing is wrong with this one.
            ConnectError::Status(429, _) => Status::new(Code::Unavailable, "app_store_connect_busy"),
            ConnectError::Status(_, reason) => Status::new(Code::FailedPrecondition, format!("app_store_connect_rejected {reason}").trim_end()),
            ConnectError::Unreachable => Status::new(Code::Unavailable, "app_store_connect_unreachable"),
        }
    }
}

/// The App Store Connect API as this module and `app_store_setup` use it; specs fake it.
pub trait AppStoreConnectApi: Sync {
    /// `GET`s `url` (a full URL: `BASE_URL` plus a path and query, or a `links.next` Apple gave back).
    fn get(&self, url: &str) -> Result<Value, ConnectError>;
    /// `POST`s `body` as JSON to `path` (relative to `BASE_URL`).
    fn post(&self, path: &str, body: &Value) -> Result<Value, ConnectError>;
    /// `PATCH`es `path` (relative to `BASE_URL`) with `body` as JSON.
    fn patch(&self, path: &str, body: &Value) -> Result<Value, ConnectError>;
}

/// Whether `url` really is on App Store Connect's API origin: HTTPS, exactly its host and the default port. Compared as a
/// parsed URL, not a string prefix (`https://api.appstoreconnect.apple.com.evil.example/` and `...apple.com@evil.example/`
/// both *start with* the base URL), since a `links.next` from a response is followed with the bearer token attached.
pub fn is_apple_url(url: &str) -> bool {
    let (Ok(url), Ok(base)) = (reqwest::Url::parse(url), reqwest::Url::parse(BASE_URL)) else { return false };
    url.scheme() == "https"
        && url.host_str() == base.host_str()
        && url.port_or_known_default() == base.port_or_known_default()
        && url.username().is_empty()
        && url.password().is_none()
}

/// The real API: blocking `reqwest` with the bearer token. Only ever sends the token to `BASE_URL`'s origin (`is_apple_url`).
pub struct HttpApi {
    pub token: String,
}

impl AppStoreConnectApi for HttpApi {
    fn get(&self, url: &str) -> Result<Value, ConnectError> {
        if !is_apple_url(url) {
            return Err(ConnectError::Unreachable);
        }
        let token = self.token.clone();
        let url = url.to_string();
        send(&Value::Null, move |client| client.get(&url).bearer_auth(&token))
    }

    fn post(&self, path: &str, body: &Value) -> Result<Value, ConnectError> {
        let token = self.token.clone();
        let url = format!("{BASE_URL}{path}");
        send(body, move |client| client.post(&url).bearer_auth(&token).json(body))
    }

    fn patch(&self, path: &str, body: &Value) -> Result<Value, ConnectError> {
        let token = self.token.clone();
        let url = format!("{BASE_URL}{path}");
        send(body, move |client| client.patch(&url).bearer_auth(&token).json(body))
    }
}

/// Why Apple refused a request, from its answer's `errors`: each one's code, the field it is about and Apple's own words, as
/// `ENTITY_ERROR.ATTRIBUTE.INVALID (/data/attributes/name): The name is already in use.` At most the first three errors and 600
/// characters, on one line. For the admin who made the request: the words can quote what was sent (`loggable_reason` is for logs).
pub fn refusal_reason(answer: &Value) -> String {
    cut(&whole_reason(answer))
}

fn cut(reason: &str) -> String {
    reason.chars().take(600).collect()
}

/// `text` on one line, every run of whitespace a single space.
fn one_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// `refusal_reason` before it is cut to length.
fn whole_reason(answer: &Value) -> String {
    let field = |error: &Value, pointer: &str| error.pointer(pointer).and_then(Value::as_str).unwrap_or_default().to_string();
    let errors = answer.get("errors").and_then(Value::as_array).map(Vec::as_slice).unwrap_or_default();
    let reasons: Vec<String> = errors
        .iter()
        .take(3)
        .map(|error| {
            let place = [field(error, "/source/pointer"), field(error, "/source/parameter")].concat();
            let words = [field(error, "/detail"), field(error, "/title")].into_iter().find(|w| !w.is_empty()).unwrap_or_default();
            let place = if place.is_empty() { place } else { format!(" ({place})") };
            format!("{}{place}: {words}", field(error, "/code"))
        })
        .collect();
    one_line(&reasons.join("; ")).trim_matches([':', ' ']).to_string()
}

/// `refusal_reason` as it may be logged: without the texts that were `sent` (a product's name, its description...), addresses or
/// long numbers. The texts are put on one line as the reason is, and taken out before it is cut, so each is found whole.
pub fn loggable_reason(answer: &Value, sent: &Value) -> crate::logic::log_redaction::Safe {
    let mut texts: Vec<String> = sent
        .pointer("/data/attributes")
        .and_then(Value::as_object)
        .map(|attributes| attributes.values().filter_map(Value::as_str).map(one_line).filter(|text| !text.is_empty()).collect())
        .unwrap_or_default();
    // The longest first: one text can be part of another.
    texts.sort_by_key(|text| std::cmp::Reverse(text.len()));
    let masked = texts.iter().fold(whole_reason(answer), |reason, text| reason.replace(text.as_str(), "<sent>"));
    crate::logic::log_redaction::scrub_text(&cut(&masked))
}

/// Makes a request with `sent` as its body (null: none).
fn send(
    sent: &Value,
    build: impl FnOnce(&reqwest::blocking::Client) -> reqwest::blocking::RequestBuilder + Send,
) -> Result<Value, ConnectError> {
    match crate::logic::http_client::blocking_json_request(build, "app_store_connect_unreachable") {
        Ok((status, body)) if status.is_success() => Ok(body),
        Ok((status, body)) => {
            log::warn!("App Store Connect answered {} {}", status.as_u16(), loggable_reason(&body, sent));
            Err(ConnectError::Status(status.as_u16(), refusal_reason(&body)))
        }
        Err(_) => Err(ConnectError::Unreachable),
    }
}

pub(super) fn endpoint(path: &str, params: &[(&str, &str)]) -> String {
    reqwest::Url::parse_with_params(&format!("{BASE_URL}{path}"), params).map(|u| u.to_string()).unwrap_or_default()
}

/// What was set.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PriceSet {
    /// US cents, the price point chosen.
    pub price: i64,
    pub is_subscription: bool,
}

/// `"9.99"` -> 999 (Apple writes a price point's `customerPrice` as a decimal string), without going through a float.
pub fn cents_of(price: &str) -> Option<i64> {
    let price = price.trim();
    let (whole, fraction) = price.split_once('.').unwrap_or((price, ""));
    if whole.is_empty() && fraction.is_empty() || fraction.len() > 2 || !whole.chars().chain(fraction.chars()).all(|c| c.is_ascii_digit()) {
        return None;
    }
    let whole: i64 = if whole.is_empty() { 0 } else { whole.parse().ok()? };
    let fraction: i64 = format!("{fraction:0<2}").parse().ok()?;
    whole.checked_mul(100)?.checked_add(fraction)
}

/// Walks the list at `first_url` (following `links.next`, at most `MAX_PAGES` pages), handing each `data` item to `visit` until
/// it answers `Some`: later pages are only fetched while nothing has matched, so a failure on one can't hide an earlier hit.
fn find_paged<T>(
    api: &dyn AppStoreConnectApi,
    first_url: String,
    mut visit: impl FnMut(&Value) -> Result<Option<T>, Status>,
) -> Result<Option<T>, Status> {
    let mut next = Some(first_url);
    for _ in 0..MAX_PAGES {
        let Some(url) = next.take() else { break };
        let page = api.get(&url)?;
        for item in page.get("data").and_then(Value::as_array).into_iter().flatten() {
            if let Some(found) = visit(item)? {
                return Ok(Some(found));
            }
        }
        next = page.pointer("/links/next").and_then(Value::as_str).map(str::to_string);
    }
    Ok(None)
}

/// Every `data` item of the list at `first_url`, following `links.next` (at most `MAX_PAGES` pages).
pub(super) fn paged(api: &dyn AppStoreConnectApi, first_url: String) -> Result<Vec<Value>, Status> {
    let mut found = vec![];
    find_paged::<()>(api, first_url, |item| {
        found.push(item.clone());
        Ok(None)
    })?;
    Ok(found)
}

/// Every page of the list at `first_url` as Apple answered it, for what a page carries beside its `data` (`included`).
pub(super) fn whole_pages(api: &dyn AppStoreConnectApi, first_url: String) -> Result<Vec<Value>, Status> {
    let mut pages = vec![];
    let mut next = Some(first_url);
    while let Some(url) = next.take().filter(|_| pages.len() < MAX_PAGES) {
        let page = api.get(&url)?;
        next = page.pointer("/links/next").and_then(Value::as_str).map(str::to_string);
        pages.push(page);
    }
    Ok(pages)
}

/// Every price point of `first_url` (following `links.next`), as `(id, cents)`.
pub(super) fn price_points(api: &dyn AppStoreConnectApi, first_url: String) -> Result<Vec<(String, i64)>, Status> {
    Ok(paged(api, first_url)?
        .iter()
        .filter_map(|point| {
            let id = point.get("id").and_then(Value::as_str)?;
            let cents = point.pointer("/attributes/customerPrice").and_then(Value::as_str).and_then(cents_of)?;
            Some((id.to_string(), cents))
        })
        .collect())
}

/// The cheapest of `points` that costs at least `requested`.
pub(super) fn cheapest_at_least(points: &[(String, i64)], requested: i64) -> Result<(String, i64), Status> {
    points
        .iter()
        .filter(|(_, cents)| *cents >= requested)
        .min_by_key(|(_, cents)| *cents)
        .cloned()
        .ok_or_else(|| Status::new(Code::FailedPrecondition, "app_store_price_unavailable"))
}

pub(super) fn first_id(response: &Value) -> Option<String> {
    response.pointer("/data/0/id").and_then(Value::as_str).map(str::to_string)
}

fn not_found() -> Status {
    Status::new(Code::FailedPrecondition, "app_store_product_not_found")
}

/// Sets the price of the App Store product `apple_product_id` of the app `bundle_id` to the lowest US price point at or above
/// `requested_cents`. `is_subscription` picks Apple's subscription endpoints over its in-app-purchase ones.
pub fn set_price(
    api: &dyn AppStoreConnectApi,
    bundle_id: &str,
    apple_product_id: &str,
    is_subscription: bool,
    requested_cents: i64,
) -> Result<PriceSet, Status> {
    let app = find_app(api, bundle_id)?.as_ref().and_then(id_of).ok_or_else(not_found)?;
    if is_subscription {
        set_subscription_price(api, &app, apple_product_id, requested_cents)
    } else {
        let purchase = find_in_app_purchase(api, &app, apple_product_id)?.as_ref().and_then(id_of).ok_or_else(not_found)?;
        set_in_app_purchase_price(api, &purchase, requested_cents)
    }
}

fn id_of(resource: &Value) -> Option<String> {
    resource.get("id").and_then(Value::as_str).map(str::to_string)
}

/// The app `bundle_id`. (Apple's filter may match more than the exact ID, `org.rellm.app` and `org.rellm.app.beta` say, so an
/// answer that names another app is passed over.)
pub(super) fn find_app(api: &dyn AppStoreConnectApi, bundle_id: &str) -> Result<Option<Value>, Status> {
    find_paged(api, endpoint("/v1/apps", &[("filter[bundleId]", bundle_id), ("limit", "200")]), |app| {
        let named = app.pointer("/attributes/bundleId").and_then(Value::as_str);
        Ok(named.is_none_or(|b| b == bundle_id).then(|| app.clone()))
    })
}

/// The one-time in-app purchase `apple_product_id` of `app`.
pub(super) fn find_in_app_purchase(api: &dyn AppStoreConnectApi, app: &str, apple_product_id: &str) -> Result<Option<Value>, Status> {
    find_paged(api, endpoint(&format!("/v1/apps/{app}/inAppPurchasesV2"), &[("filter[productId]", apple_product_id), ("limit", "200")]), |item| {
        let named = item.pointer("/attributes/productId").and_then(Value::as_str);
        Ok(named.is_none_or(|p| p == apple_product_id).then(|| item.clone()))
    })
}

/// The subscription `apple_product_id` of `app`, with its group's ID. A subscription lives in a group; its product ID is an
/// attribute of the subscription. Groups, then each group's subscriptions, are listed page by page (Apple caps the page sizes,
/// so nothing is asked for in one go).
pub(super) fn find_subscription(api: &dyn AppStoreConnectApi, app: &str, apple_product_id: &str) -> Result<Option<(String, Value)>, Status> {
    find_paged(api, endpoint(&format!("/v1/apps/{app}/subscriptionGroups"), &[("limit", "200")]), |group| {
        let Some(group) = id_of(group) else { return Ok(None) };
        find_paged(api, endpoint(&format!("/v1/subscriptionGroups/{group}/subscriptions"), &[("limit", "200")]), |item| {
            Ok((item.pointer("/attributes/productId").and_then(Value::as_str) == Some(apple_product_id)).then(|| (group.clone(), item.clone())))
        })
    })
}

fn set_subscription_price(api: &dyn AppStoreConnectApi, app: &str, apple_product_id: &str, requested_cents: i64) -> Result<PriceSet, Status> {
    let subscription = find_subscription(api, app, apple_product_id)?.and_then(|(_, s)| id_of(&s)).ok_or_else(not_found)?;

    let points = price_points(
        api,
        endpoint(&format!("/v1/subscriptions/{subscription}/pricePoints"), &[("filter[territory]", BASE_TERRITORY), ("limit", "200")]),
    )?;
    let (point, cents) = cheapest_at_least(&points, requested_cents)?;
    api.post(
        "/v1/subscriptionPrices",
        &json!({"data": {
            "type": "subscriptionPrices",
            // People already subscribed keep the price they pay; only new subscribers get the new one.
            "attributes": {"preserveCurrentPrice": true},
            "relationships": {
                "subscription": {"data": {"type": "subscriptions", "id": subscription}},
                "subscriptionPricePoint": {"data": {"type": "subscriptionPricePoints", "id": point}},
                "territory": {"data": {"type": "territories", "id": BASE_TERRITORY}},
            },
        }}),
    )?;
    Ok(PriceSet { price: cents, is_subscription: true })
}

/// Note: the schedule written here is the product's *whole* manual schedule (one immediate US price), so regional overrides
/// and scheduled changes made in App Store Connect are replaced. The Elm button and Market tab say so.
pub(super) fn set_in_app_purchase_price(api: &dyn AppStoreConnectApi, purchase: &str, requested_cents: i64) -> Result<PriceSet, Status> {
    let points = price_points(
        api,
        endpoint(&format!("/v2/inAppPurchases/{purchase}/pricePoints"), &[("filter[territory]", BASE_TERRITORY), ("limit", "200")]),
    )?;
    let (point, cents) = cheapest_at_least(&points, requested_cents)?;
    // A price schedule replaces the whole schedule: one manual price in the base territory, from now on (no start date).
    api.post(
        "/v1/inAppPurchasePriceSchedules",
        &json!({
            "data": {
                "type": "inAppPurchasePriceSchedules",
                "relationships": {
                    "inAppPurchase": {"data": {"type": "inAppPurchases", "id": purchase}},
                    "baseTerritory": {"data": {"type": "territories", "id": BASE_TERRITORY}},
                    "manualPrices": {"data": [{"type": "inAppPurchasePrices", "id": "${price}"}]},
                },
            },
            "included": [{
                "type": "inAppPurchasePrices",
                "id": "${price}",
                "attributes": {"startDate": null},
                "relationships": {
                    "inAppPurchaseV2": {"data": {"type": "inAppPurchases", "id": purchase}},
                    "inAppPurchasePricePoint": {"data": {"type": "inAppPurchasePricePoints", "id": point}},
                },
            }],
        }),
    )?;
    Ok(PriceSet { price: cents, is_subscription: false })
}
