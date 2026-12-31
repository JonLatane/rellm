use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::protos::*;
use crate::schema::user_refresh_tokens::dsl as user_refresh_tokens;
use crate::schema::users;

/// Signs out of sessions: deletes refresh tokens of the current user (their access tokens go with
/// them, by `ON DELETE CASCADE`). By default the *current* session's -- what a client's "Sign Out"
/// calls so a copy of its tokens stops working; with `ids`, those of them that are the caller's own
/// (it is an error only if none is); with `others`, every one but the current session's.
pub fn delete_refresh_tokens(
    request: DeleteRefreshTokensRequest,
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
    // Which sessions? Settled before touching the database, so a bad request changes nothing.
    enum Target {
        These(Vec<i64>),
        AllBut(i64),
    }
    let by_id = !request.ids.is_empty();
    let target = match (by_id, request.others, current_refresh_token_id) {
        (true, true, _) => {
            return Err(Status::new(
                Code::InvalidArgument,
                "ids_and_others_are_mutually_exclusive",
            ))
        }
        // (An ID too big for the database is nobody's.)
        (true, false, _) => Target::These(
            request.ids.iter().filter_map(|id| i64::try_from(*id).ok()).collect(),
        ),
        (false, true, Some(current)) => Target::AllBut(current),
        (false, false, Some(current)) => Target::These(vec![current]),
        // The caller's own session couldn't be resolved: say so rather than report a sign-out that
        // deleted nothing, or sign them out of everything else unasked.
        (false, _, None) => {
            return Err(Status::new(
                Code::FailedPrecondition,
                "current_session_unknown",
            ))
        }
    };

    // Serialized with `AccessToken` (which holds a share lock on the user's row while it checks and
    // renews a refresh token) and `ResetPassword`: waiting for a renewal that is under way to finish,
    // so what is deleted below is everything there is, and nothing can slip a session past it.
    let deleted = conn
        .transaction::<_, diesel::result::Error, _>(|conn| {
            users::table
                .find(user.id)
                .select(users::id)
                .for_no_key_update()
                .first::<i64>(conn)?;
            let own = user_refresh_tokens::user_refresh_tokens
                .filter(user_refresh_tokens::user_id.eq(user.id));
            match target {
                Target::These(ids) => {
                    delete(own.filter(user_refresh_tokens::id.eq_any(ids))).execute(conn)
                },
                Target::AllBut(current) => {
                    // A sign-in on its way to another device counts as one.
                    crate::logic::sign_in_codes::revoke_all(user.id, conn)?;
                    delete(own.filter(user_refresh_tokens::id.ne(current))).execute(conn)
                }
            }
        })
        .map_err(internal)?;

    // Asked for specific sessions, none of which is there (or theirs); "everyone else" finding nobody
    // is fine.
    if by_id && deleted == 0 {
        return Err(Status::new(Code::NotFound, "refresh_token_not_found"));
    }
    log::info!("DeleteRefreshTokens: signed out {} session(s)", deleted);
    Ok(())
}
