//! App Store Server Notifications V2 endpoint (`POST /webhooks/apple`) -- tells the server about renewals, cancellations (turning
//! auto-renew off), expiries and refunds of purchases made through the App Store, which happen while the native app isn't running.
//! Configure it in App Store Connect (App Information > App Store Server Notifications, version 2) with this server's backend
//! host. The body is `{"signedPayload": "<JWS>"}`; there is no shared secret -- the JWS is signed by Apple and checked against
//! Apple's root certificate (`logic::market::apple_jws`), so nothing is acted on that Apple didn't sign.
//!
//! `200` once handled (or once there is nothing for this server to do), `400` for a payload that isn't Apple's, `500` only for the
//! server's own failures -- Apple redelivers on any non-2xx, which would be pointless for the first two.

use std::time::SystemTime;

use rocket::data::ToByteUnit;
use rocket::http::Status;
use rocket::{routes, Data, Route, State};
use serde_json::Value;
use tonic::Code;

use crate::logic::apple_jws::AppleVerifier;
use crate::logic::apple_purchases;
use crate::web::RocketState;

lazy_static! {
    pub static ref APPLE_WEBHOOK_ENDPOINTS: Vec<Route> = routes![apple_webhook];
}

const MAX_BODY_SIZE_MIB: u64 = 1;

#[rocket::post("/webhooks/apple", data = "<body>")]
async fn apple_webhook(body: Data<'_>, state: &State<RocketState>) -> Status {
    let raw_body = match body.open(MAX_BODY_SIZE_MIB.mebibytes()).into_bytes().await {
        Ok(b) if b.is_complete() => b.into_inner(),
        _ => return Status::PayloadTooLarge,
    };
    let Some(signed_payload) = serde_json::from_slice::<Value>(&raw_body)
        .ok()
        .and_then(|v| v.get("signedPayload").and_then(Value::as_str).map(str::to_string))
    else {
        return Status::BadRequest;
    };
    let mut conn = match state.pool.get() {
        Ok(conn) => conn,
        Err(_) => return Status::InternalServerError,
    };
    let Some(config) = apple_purchases::usable_server_apple_config(&mut conn) else {
        log::warn!("Received an App Store notification, but the App Store isn't configured/enabled -- ignoring");
        return Status::ServiceUnavailable;
    };
    match apple_purchases::handle_notification(
        &AppleVerifier::production(),
        &signed_payload,
        &config,
        SystemTime::now(),
        &mut conn,
    ) {
        Ok(()) => Status::Ok,
        Err(e) if e.code() == Code::Internal => {
            log::error!("Failed to handle App Store notification: {}", e.message());
            Status::InternalServerError
        }
        Err(e) if e.message().starts_with("apple_payload_") => {
            log::warn!("Refused an App Store notification: {}", e.message());
            Status::BadRequest
        }
        Err(e) => {
            log::info!("Ignored an App Store notification: {}", e.message());
            Status::Ok
        }
    }
}
