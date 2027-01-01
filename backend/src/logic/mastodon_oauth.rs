//! The server's half of signing in to a Mastodon instance from the web app (`ExchangeMastodonCode`): exchanging the
//! authorization code for an access token with the secret of the app the admin registered there. Every app Mastodon
//! registers is a "confidential" OAuth client, whose code is refused without the secret however valid the PKCE verifier --
//! and the secret is never sent to clients.

use std::time::Duration;

use serde_json::Value;
use tonic::{Code, Status};

use crate::protos::{ExchangeMastodonCodeRequest, ExchangeMastodonCodeResponse};
use crate::rpcs::MastodonApp;

/// How many exchanges may be waiting on an instance at once, server-wide: anyone may ask for one.
const MAX_CONCURRENT_EXCHANGES: usize = 8;
static EXCHANGE_SLOTS: tokio::sync::Semaphore =
    tokio::sync::Semaphore::const_new(MAX_CONCURRENT_EXCHANGES);

/// Exchanges `request`'s code at `app`'s instance, off the runtime's workers. Callers must hold no database connection.
pub async fn exchange_code(
    app: MastodonApp,
    request: ExchangeMastodonCodeRequest,
) -> Result<ExchangeMastodonCodeResponse, Status> {
    let Ok(slot) = EXCHANGE_SLOTS.try_acquire() else {
        return Err(Status::new(Code::ResourceExhausted, "too_many_mastodon_sign_ins"));
    };
    crate::failures::spawn_blocking(move || {
        let _slot = slot;
        exchange_code_at(&format!("https://{}", app.domain), &app, &request)
    })
    .await
    .unwrap_or_else(|_| Err(Status::new(Code::Internal, "mastodon_request_failed")))
}

/// `exchange_code` against an arbitrary `base_url`, for specs.
pub fn exchange_code_at(
    base_url: &str,
    app: &MastodonApp,
    request: &ExchangeMastodonCodeRequest,
) -> Result<ExchangeMastodonCodeResponse, Status> {
    crate::init_crypto();
    let failed = |e: &dyn std::fmt::Debug| {
        log::error!("Mastodon code exchange failed: {:?}", crate::logic::log_redaction::safe_error(e));
        Status::new(Code::FailedPrecondition, "mastodon_request_failed")
    };
    // No redirects: a 307 would send the secret on to wherever it points.
    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(15))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(|e| failed(&e))?;
    let response = client
        .post(format!("{base_url}/oauth/token"))
        .form(&[
            ("grant_type", "authorization_code"),
            ("client_id", &app.app_id),
            ("client_secret", &app.app_secret),
            ("code", &request.code),
            ("code_verifier", &request.code_verifier),
            ("redirect_uri", &request.redirect_uri),
        ])
        .send()
        .map_err(|e| failed(&e))?;
    let status = response.status();
    let body: Value = serde_json::from_str(&response.text().map_err(|e| failed(&e))?).unwrap_or(Value::Null);
    let field = |name: &str| body.get(name).and_then(Value::as_str).filter(|v| !v.is_empty());

    if !status.is_success() {
        log::error!(
            "Mastodon code exchange refused ({}): {:?}",
            status,
            crate::logic::log_redaction::summarize(&body)
        );
        return Err(Status::new(
            Code::FailedPrecondition,
            match field("error") {
                Some("invalid_client") => "mastodon_app_rejected",
                Some("invalid_grant") => "mastodon_code_rejected",
                _ => "mastodon_request_failed",
            },
        ));
    }
    Ok(ExchangeMastodonCodeResponse {
        access_token: field("access_token")
            .ok_or_else(|| Status::new(Code::FailedPrecondition, "mastodon_request_failed"))?
            .to_string(),
        refresh_token: field("refresh_token").map(str::to_string),
    })
}
