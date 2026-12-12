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
    // Optionally only the operator's own apps (a team-wide key may be allowed to send to other apps of the team too, and an
    // account's message previews must not be sendable to those).
    if !bundle_id_allowed(&request.bundle_id, std::env::var("APNS_ALLOWED_BUNDLE_IDS").ok().as_deref()) {
        return Err(Status::new(Code::InvalidArgument, "invalid_bundle_id"));
    }
    let sandbox = request.environment() == ApnsEnvironment::ApnsSandbox;
    let device_token = request.device_token.clone();
    models::upsert_apns_device(
        &models::NewApnsDevice { user_id: user.id, device_token: request.device_token, bundle_id: request.bundle_id, sandbox },
        conn,
    )?;
    models::trim_apns_devices(user.id, &device_token, MAX_APNS_DEVICES_PER_USER, conn)?;
    Ok(())
}

/// How many devices one account keeps registered (a notification fans out to each).
pub const MAX_APNS_DEVICES_PER_USER: i64 = 20;

/// Whether `bundle_id` may be registered, given `APNS_ALLOWED_BUNDLE_IDS` (comma-separated; unset or blank = any).
fn bundle_id_allowed(bundle_id: &str, allowed: Option<&str>) -> bool {
    let list: Vec<&str> = allowed.map(|a| a.split(',').map(str::trim).filter(|s| !s.is_empty()).collect()).unwrap_or_default();
    list.is_empty() || list.iter().any(|allowed| allowed.eq_ignore_ascii_case(bundle_id))
}

#[cfg(test)]
mod tests {
    use super::bundle_id_allowed;

    #[test]
    fn any_bundle_unless_the_operator_lists_theirs() {
        assert!(bundle_id_allowed("org.rellm.app", None));
        assert!(bundle_id_allowed("org.rellm.app", Some("  ")));
        assert!(bundle_id_allowed("org.rellm.app", Some("org.rellm.app, org.rellm.jonline")));
        assert!(bundle_id_allowed("ORG.rellm.jonline", Some("org.rellm.app, org.rellm.jonline")));
        assert!(!bundle_id_allowed("com.other.app", Some("org.rellm.app,org.rellm.jonline")));
    }
}

/// A device token is up to 100 bytes, which iOS hands over as hex (the app lowercases it); anything
/// else would only ever fail at Apple, and ends up in a URL path.
fn validate_apns_device_token(token: &str) -> Result<(), Status> {
    if token.len() < 32 || token.len() > 200 || !token.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err(Status::new(Code::InvalidArgument, "invalid_device_token"));
    }
    Ok(())
}
