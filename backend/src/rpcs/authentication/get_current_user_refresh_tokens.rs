use std::time::SystemTime;

use diesel::*;
use prost_wkt_types::Timestamp;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;

/// The current user's sessions: their refresh tokens that haven't expired, newest first, as metadata
/// only (never the tokens themselves). `current_refresh_token_id` is the one the request's access
/// token was minted from, marked `is_this_device`.
pub fn get_current_user_refresh_tokens(
    _request: (),
    user: &models::User,
    current_refresh_token_id: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<UserRefreshTokensResponse, Status> {
    let rows = user_refresh_tokens::user_refresh_tokens
        .filter(user_refresh_tokens::user_id.eq(user.id))
        .filter(
            user_refresh_tokens::expires_at
                .is_null()
                .or(user_refresh_tokens::expires_at.gt(diesel::dsl::now.nullable())),
        )
        .order((
            user_refresh_tokens::last_active_at.desc(),
            user_refresh_tokens::created_at.desc(),
        ))
        .select(SESSION_COLUMNS)
        .load::<SessionRow>(conn)
        .map_err(|e| {
            log::error!(
                "Failed to load refresh tokens: {:?}",
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "data_error")
        })?;

    let mut refresh_tokens: Vec<RefreshTokenMetadata> = rows
        .into_iter()
        .map(|row| session_metadata(row, current_refresh_token_id))
        .collect();
    super::session_push::attach_push_registrations(&mut refresh_tokens.iter_mut().collect::<Vec<_>>(), conn)?;
    Ok(UserRefreshTokensResponse { refresh_tokens })
}

/// The `user_refresh_tokens` columns that make up a session as clients see it (`SessionRow`).
pub(super) const SESSION_COLUMNS: (
    user_refresh_tokens::id,
    user_refresh_tokens::expires_at,
    user_refresh_tokens::device_name,
    user_refresh_tokens::third_party,
    user_refresh_tokens::created_at,
    user_refresh_tokens::last_active_at,
) = (
    user_refresh_tokens::id,
    user_refresh_tokens::expires_at,
    user_refresh_tokens::device_name,
    user_refresh_tokens::third_party,
    user_refresh_tokens::created_at,
    user_refresh_tokens::last_active_at,
);

/// One `user_refresh_tokens` row (`SESSION_COLUMNS`) as the metadata clients see.
pub(super) type SessionRow = (i64, Option<SystemTime>, Option<String>, bool, SystemTime, SystemTime);

pub(super) fn session_metadata(
    (id, expires_at, device_name, third_party, created_at, last_active_at): SessionRow,
    current_refresh_token_id: Option<i64>,
) -> RefreshTokenMetadata {
    RefreshTokenMetadata {
        id: id as u64,
        expires_at: expires_at.map(Timestamp::from),
        device_name,
        is_this_device: Some(id) == current_refresh_token_id,
        third_party,
        created_at: Some(Timestamp::from(created_at)),
        last_active_at: Some(Timestamp::from(last_active_at)),
        // Filled in by `session_push::attach_push_registrations` (one query for every session, not one each).
        push_registrations: vec![],
    }
}
