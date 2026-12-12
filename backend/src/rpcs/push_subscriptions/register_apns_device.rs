use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;
use crate::rpcs::validations::*;

/// Registers (or re-registers) `user`'s native-app device token -- see `RegisterApnsDevice`'s own RPC
/// doc comment. Like `register_push_subscription` it doesn't check that the server has APNs
/// credentials: a token with nothing configured to send to it is harmless, and refusing it would make
/// the app special-case a server setting it has no other reason to know about.
pub fn register_apns_device(
    request: RegisterApnsDeviceRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    validate_apns_device_token(&request.device_token)?;
    validate_length(&request.bundle_id, "bundle_id", 1, 155)?;
    // A bundle identifier is reverse-DNS letters, digits, hyphens and dots; it becomes a request header.
    if !request.bundle_id.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-') {
        return Err(Status::new(Code::InvalidArgument, "invalid_bundle_id"));
    }
    let sandbox = request.environment() == ApnsEnvironment::ApnsSandbox;
    models::upsert_apns_device(
        &models::NewApnsDevice { user_id: user.id, device_token: request.device_token, bundle_id: request.bundle_id, sandbox },
        conn,
    )?;
    Ok(())
}

/// A device token is up to 100 bytes, which iOS hands over as hex (the app lowercases it); anything
/// else would only ever fail at Apple, and ends up in a URL path.
fn validate_apns_device_token(token: &str) -> Result<(), Status> {
    if token.len() < 32 || token.len() > 200 || !token.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err(Status::new(Code::InvalidArgument, "invalid_device_token"));
    }
    Ok(())
}
