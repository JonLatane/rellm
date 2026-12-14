use diesel::Connection;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;
use crate::rpcs::validations::*;

/// Registers (or re-registers) `user`'s native Android app registration token -- see `RegisterFcmDevice`'s own RPC doc comment.
/// Like `register_apns_device` it doesn't check that the server has FCM credentials: a token with nothing configured to send to
/// it is harmless, and refusing it would make the app special-case a server setting it has no other reason to know about. The registration
/// belongs to the calling `session` and goes when it does (sign-out, password reset, expiry); the app registers again whenever it signs in.
pub fn register_fcm_device(
    request: RegisterFcmDeviceRequest,
    user: &models::User,
    session: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    validate_fcm_registration_token(&request.registration_token)?;
    validate_length(&request.package_name, "package_name", 1, 155)?;
    // A package name is reverse-DNS letters, digits, underscores and dots.
    if !request.package_name.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '_') {
        return Err(Status::new(Code::InvalidArgument, "invalid_package_name"));
    }
    // Optionally only the operator's own apps.
    if !models::package_name_allowed(&request.package_name, std::env::var("FCM_ALLOWED_PACKAGE_NAMES").ok().as_deref()) {
        return Err(Status::new(Code::InvalidArgument, "invalid_package_name"));
    }
    let registration_token = request.registration_token.clone();
    let new_device = models::NewFcmDevice { user_id: user.id, registration_token: request.registration_token, package_name: request.package_name, refresh_token_id: session };
    // One account's registrations are changed one at a time, all or nothing: the token is put in as the *newest* row (a phone
    // that registers again is the one in use, so a full account sheds its least recently registered devices, never it), and the
    // trim that follows sees exactly this state.
    let mut failure: Option<Status> = None;
    let outcome = conn.transaction::<(), diesel::result::Error, _>(|conn| {
        let step = (|| {
            models::lock_session_for_device_registration(user.id, session, conn)?;
            models::lock_fcm_devices_of(user.id, conn)?;
            models::delete_fcm_device(user.id, &registration_token, conn)?;
            models::upsert_fcm_device(&new_device, conn)?;
            models::trim_fcm_devices(user.id, &registration_token, MAX_FCM_DEVICES_PER_USER, conn)
        })();
        step.map_err(|status| {
            failure = Some(status);
            diesel::result::Error::RollbackTransaction
        })
    });
    match (outcome, failure) {
        (_, Some(status)) => Err(status),
        (Err(_), None) => Err(Status::new(Code::Internal, "error_registering_fcm_device")),
        (Ok(()), None) => Ok(()),
    }
}

/// How many Android devices one account keeps registered (a notification fans out to each).
pub const MAX_FCM_DEVICES_PER_USER: i64 = 20;

#[cfg(test)]
mod tests {
    use crate::models::package_name_allowed;

    #[test]
    fn any_package_unless_the_operator_lists_theirs() {
        assert!(package_name_allowed("org.rellm.app", None));
        assert!(package_name_allowed("org.rellm.app", Some("  ")));
        assert!(package_name_allowed("org.rellm.app", Some("org.rellm.app, org.rellm.jonline")));
        assert!(package_name_allowed("ORG.rellm.jonline", Some("org.rellm.app, org.rellm.jonline")));
        assert!(!package_name_allowed("com.other.app", Some("org.rellm.app,org.rellm.jonline")));
    }
}

/// An FCM registration token is a long opaque string of URL-safe characters (`A-Za-z0-9_-:`); anything else would only ever
/// fail at Google, and the token ends up in a JSON request body.
fn validate_fcm_registration_token(token: &str) -> Result<(), Status> {
    if token.len() < 32 || token.len() > 4096 || !token.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | ':' | '.' | '=')) {
        return Err(Status::new(Code::InvalidArgument, "invalid_registration_token"));
    }
    Ok(())
}
