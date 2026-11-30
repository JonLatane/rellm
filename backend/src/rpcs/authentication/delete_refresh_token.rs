use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;

/// Signs out of sessions: deletes refresh tokens of the current user (their access tokens go with
/// them, by `ON DELETE CASCADE`). By default the *current* session's -- what a client's "Sign Out"
/// calls so a copy of its tokens stops working; with `id`, that one (it must be the caller's own);
/// with `others`, every one but the current session's.
pub fn delete_refresh_token(
    request: DeleteRefreshTokenRequest,
    user: &models::User,
    current_refresh_token_id: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let internal = |e: diesel::result::Error| {
        log::error!(
            "Failed to delete refresh token(s): {:?}",
            crate::logic::log_redaction::safe_error(&e)
        );
        Status::new(Code::Internal, "data_error")
    };
    let own = user_refresh_tokens::user_refresh_tokens.filter(user_refresh_tokens::user_id.eq(user.id));

    let deleted = match (request.id, request.others) {
        (Some(_), true) => {
            return Err(Status::new(
                Code::InvalidArgument,
                "id_and_others_are_mutually_exclusive",
            ))
        }
        (Some(id), false) => {
            let id = i64::try_from(id).map_err(|_| Status::new(Code::NotFound, "refresh_token_not_found"))?;
            delete(own.filter(user_refresh_tokens::id.eq(id)))
                .execute(conn)
                .map_err(internal)?
        }
        (None, true) => match current_refresh_token_id {
            Some(current) => delete(own.filter(user_refresh_tokens::id.ne(current)))
                .execute(conn)
                .map_err(internal)?,
            // No session to keep: refuse rather than sign the caller out unasked.
            None => {
                return Err(Status::new(
                    Code::FailedPrecondition,
                    "current_session_unknown",
                ))
            }
        },
        (None, false) => match current_refresh_token_id {
            Some(current) => delete(own.filter(user_refresh_tokens::id.eq(current)))
                .execute(conn)
                .map_err(internal)?,
            None => 0,
        },
    };

    // Asked for one specific session that isn't there (or isn't theirs); "others" and "this session" are fine
    // to find nothing to delete.
    if request.id.is_some() && deleted == 0 {
        return Err(Status::new(Code::NotFound, "refresh_token_not_found"));
    }
    log::info!("DeleteRefreshToken: signed out {} session(s)", deleted);
    Ok(())
}
