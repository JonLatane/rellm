use bcrypt::{hash, DEFAULT_COST};
use diesel::NotFound;
use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::user_refresh_tokens;
use crate::schema::users;

use crate::rpcs::validations::*;

/// Sets a password, ending every session of the user it's for -- see
/// [`reset_password_keeping_session`]. This form has no session to keep.
pub fn reset_password(
    request: ResetPasswordRequest,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    reset_password_keeping_session(request, current_user, None, conn)
}

/// Sets a password (their own, or -- as an Admin -- someone else's) and *signs the user out
/// everywhere*: every refresh token of the user is deleted (taking its access tokens with it), so
/// a copy someone else took of a session -- the whole reason to change a password after a leak --
/// stops working. Refresh tokens don't expire by default, so without this nothing would ever end
/// one. (Only for a caller who proved who they are: setting a *first* password -- nothing to present --
/// leaves the other sessions alone.) Resetting your own password requires the current one (`current_password`) when the account has a password.
/// The exception is `keep_refresh_token_id`, the session making the request (ignored when an
/// Admin resets another user's password): changing your own password doesn't sign you out of the
/// device you're doing it on.
pub fn reset_password_keeping_session(
    request: ResetPasswordRequest,
    current_user: &models::User,
    keep_refresh_token_id: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let user_id = match &request.user_id {
        Some(id) => id.to_db_id_or_err("user_id")?,
        None => current_user.id,
    };
    let self_delete = user_id == current_user.id;
    let admin = match validate_permission(&Some(current_user), Permission::Admin) {
        Ok(_) => true,
        Err(e) => {
            if !self_delete {
                return Err(e);
            } else {
                false
            }
        }
    };
    log::info!("self_delete: {}, admin: {}", self_delete, admin);

    // Resetting one's *own* password has to prove who is asking: an access token (which authorizes this
    // RPC, and travels in media/avatar URLs) isn't proof of the person behind it, and a thief with one could
    // otherwise set a new password and, with the sign-out below, lock the owner out of every device. An
    // account with no password yet (passwordless sign-in) has nothing to prove and sets its first one
    // freely; an Admin resetting someone else's password is vouched for by their permission.
    if self_delete && current_user.has_password {
        let current = match request.current_password.as_deref() {
            None | Some("") => {
                return Err(Status::new(Code::InvalidArgument, "current_password_required"))
            }
            Some(current) => current,
        };
        if !matches!(
            bcrypt::verify(current, &current_user.password_salted_hash),
            Ok(true)
        ) {
            log::info!("ResetPassword: wrong current password");
            return Err(Status::new(Code::PermissionDenied, "incorrect_current_password"));
        }
    }

    // A password that sign-in would reject mustn't count as "has a password" -- setting one is what
    // unlocks a passwordless account's sign-in contact methods (see `update_user`).
    validate_password(&request.password)?;
    let hashed_password = hash(&request.password, DEFAULT_COST).unwrap();

    // Ending the account's other sessions is what makes changing a password the remedy for a leaked token -- so it
    // only follows from a caller who *proved* who they are: the owner presenting their current password, or an Admin
    // acting on someone else's account. Setting a *first* password (nothing to present) is neither: a leaked access
    // token could do it, and signing the owner's other devices out too would only help the thief.
    let proved_ownership = !(self_delete && !current_user.has_password);

    // The password change and the sign-out of every other session succeed or fail together.
    let db_result = conn.transaction::<usize, diesel::result::Error, _>(|conn| {
        let updated = update(users::table.find(user_id))
            .set((
                users::password_salted_hash.eq(hashed_password),
                // Setting a password is what makes a passwordless account's sign-in contact methods
                // removable (see `update_user`).
                users::has_password.eq(true),
            ))
            .execute(conn)?;
        if updated > 0 && proved_ownership {
            let keep = if self_delete { keep_refresh_token_id } else { None };
            // (Two statements rather than `id <> keep` with a nullable `keep`: `<> NULL` matches nothing.)
            let revoked = match keep {
                Some(keep) => delete(
                    user_refresh_tokens::table
                        .filter(user_refresh_tokens::user_id.eq(user_id))
                        .filter(user_refresh_tokens::id.ne(keep)),
                )
                .execute(conn)?,
                None => delete(
                    user_refresh_tokens::table.filter(user_refresh_tokens::user_id.eq(user_id)),
                )
                .execute(conn)?,
            };
            log::info!("ResetPassword: signed out {} session(s)", revoked);
        }
        Ok(updated)
    });

    let result = match db_result {
        Ok(size) if size == 0 => Err(Status::new(Code::NotFound, "user_not_found")),
        Ok(_) => Ok(()),
        Err(NotFound) => Err(Status::new(Code::NotFound, "user_not_found")),
        Err(e) => {
            log::error!("Error resetting password: {:?}", crate::logic::log_redaction::safe_error(&e));
            Err(Status::new(Code::Internal, "data_error"))
        }
    };
    log::info!("ResetPassword: user_id={}, ok={}", user_id, result.is_ok());

    result
}
