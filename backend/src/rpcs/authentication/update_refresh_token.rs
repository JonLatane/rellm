use diesel::*;
use tonic::{Code, Status};

use super::get_current_user_refresh_tokens::{session_metadata, SessionRow, SESSION_COLUMNS};
use crate::db_connection::PgPooledConnection;
use crate::logic::device_names::validate_device_name;
use crate::models;
use crate::protos::*;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;

/// Renames a session's device (`RefreshTokenMetadata.device_name`): the *current* session's by default, or, with `id`, another of
/// the caller's own (never anyone else's, nor one that has expired -- those aren't listed either). An empty name clears it.
pub fn update_refresh_token(
    request: UpdateRefreshTokenRequest,
    user: &models::User,
    current_refresh_token_id: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<RefreshTokenMetadata, Status> {
    let not_found = || Status::new(Code::NotFound, "refresh_token_not_found");
    let device_name = validate_device_name(&request.device_name)?;
    let id = match (request.id, current_refresh_token_id) {
        (Some(id), _) => i64::try_from(id).map_err(|_| not_found())?,
        (None, Some(current)) => current,
        (None, None) => {
            return Err(Status::new(
                Code::FailedPrecondition,
                "current_session_unknown",
            ))
        }
    };

    let row = update(
        user_refresh_tokens::user_refresh_tokens
            .filter(user_refresh_tokens::id.eq(id))
            .filter(user_refresh_tokens::user_id.eq(user.id))
            .filter(
                user_refresh_tokens::expires_at
                    .is_null()
                    .or(user_refresh_tokens::expires_at.gt(diesel::dsl::now.nullable())),
            ),
    )
    // From now on the name is theirs: `AccessToken` stops keeping it current (an empty name is a choice too).
    .set((
        user_refresh_tokens::device_name.eq(device_name),
        user_refresh_tokens::device_name_customized.eq(true),
    ))
    .returning(SESSION_COLUMNS)
    .get_result::<SessionRow>(conn)
    .optional()
    .map_err(|e| {
        log::error!(
            "Failed to rename refresh token: {:?}",
            crate::logic::log_redaction::safe_error(&e)
        );
        Status::new(Code::Internal, "data_error")
    })?
    .ok_or_else(not_found)?;

    let mut metadata = session_metadata(row, current_refresh_token_id);
    // The rename is already saved: a failure to list the registrations (logged there) must not report it as failed.
    if super::session_push::attach_push_registrations(&mut [&mut metadata], conn).is_err() {
        metadata.push_registrations.clear();
    }
    Ok(metadata)
}
