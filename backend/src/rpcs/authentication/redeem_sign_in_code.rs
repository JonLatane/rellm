use diesel::*;
use tonic::{Code, Status};

use super::login::login_response;
use crate::db_connection::PgPooledConnection;
use crate::logic::sign_in_codes;
use crate::models;
use crate::protos::*;
use crate::schema::users;

/// Turns the one-time code of a `Login` made for this client (`code_challenge`) into the session it stands for. See
/// `logic::sign_in_codes`.
pub fn redeem_sign_in_code(
    request: RedeemSignInCodeRequest,
    conn: &mut PgPooledConnection,
) -> Result<RefreshTokenResponse, Status> {
    sign_in_codes::redeem(&request.code, &request.code_verifier, conn, |redeemed, conn| {
        let user = users::table
            .select(models::USER_COLUMNS)
            .find(redeemed.user_id)
            .first::<models::User>(conn)
            .map_err(|e| {
                log::error!("RedeemSignInCode failed: {:?}", crate::logic::log_redaction::safe_error(&e));
                Status::new(Code::Internal, "internal_error")
            })?;
        let expires_at = redeemed.refresh_token_expires_at.map(Into::into);
        let response = login_response(&user, &expires_at, request.device_name.as_deref(), conn);
        log::info!("Logged in via sign-in code, user_id={}", user.id);
        Ok(response)
    })
}
