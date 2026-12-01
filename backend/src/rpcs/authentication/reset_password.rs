use bcrypt::{hash, DEFAULT_COST};
use diesel::NotFound;
use diesel::*;
use tonic::{Code, Status};

use std::time::{Duration, SystemTime};

use crate::db_connection::PgPooledConnection;
use crate::logic::*;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::password_guesses;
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
/// one. Resetting your own password requires proof first -- the current one (`current_password`), or, for an
/// account setting its first password, a code sent to a verified sign-in contact (`verification_code`) -- so a
/// copied access token can't take an account over.
/// The exception is `keep_refresh_token_id`, the session making the request (ignored when an
/// Admin resets another user's password): changing your own password doesn't sign you out of the
/// device you're doing it on.
pub fn reset_password_keeping_session(
    request: ResetPasswordRequest,
    current_user: &models::User,
    keep_refresh_token_id: Option<i64>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    reset_password_at(None, request, current_user, keep_refresh_token_id, conn)
}

/// Same as `reset_password_keeping_session`, but sends the first-password SMS/email code via an arbitrary
/// provider API `base_url` (see `send_verification_code`) -- lets specs point at a local mock server.
pub fn reset_password_at(
    base_url: Option<&str>,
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
        reserve_guess(current_user.id, conn)?;
        if !matches!(
            bcrypt::verify(current, &current_user.password_salted_hash),
            Ok(true)
        ) {
            log::info!("ResetPassword: wrong current password");
            return Err(Status::new(Code::PermissionDenied, "incorrect_current_password"));
        }
        clear_guesses(current_user.id, conn);
    }

    // A password that sign-in would reject mustn't count as "has a password" -- setting one is what
    // unlocks a passwordless account's sign-in contact methods (see `update_user`).
    validate_password(&request.password)?;
    // A *first* password has no current one to present, so the proof is control of a verified sign-in contact
    // method: a code sent to it (the same one-time codes SMS/email sign-in uses).
    if self_delete && !current_user.has_password {
        // The session making the request: only a contact method verified *before it began* can confirm the password
        // (see `confirm_contact_control`). No session (not an RPC -- a spec, say) means no such condition.
        let session_started_at = match keep_refresh_token_id {
            None => None,
            Some(session) => Some(
                user_refresh_tokens::table
                    .find(session)
                    .select(user_refresh_tokens::created_at)
                    .first::<SystemTime>(conn)
                    .map_err(|_| Status::new(Code::Unauthenticated, "invalid_auth_token"))?,
            ),
        };
        confirm_contact_control(base_url, request.verification_code.as_deref(), current_user, session_started_at, conn)?;
    }
    let hashed_password = hash(&request.password, DEFAULT_COST).unwrap();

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
        if updated > 0 {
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
    log::info!("ResetPassword: ok={}", result.is_ok());

    result
}

/// How long after a session began a contact method may have been verified and still count as established before it: the
/// sign-up that creates a session verifies the contact an instant before the session's own row is stamped.
const SESSION_START_GRACE: Duration = Duration::from_secs(60);

/// Proof, for an account setting its first password, that the person asking controls one of its verified sign-in
/// contact methods (phone/email) -- an access token alone is not that: they travel in media URLs, and without this
/// whoever finds one could set a password only they know, then remove the owner's sign-in methods.
///
/// Two phases, like SMS/email `Login`: without a code, one is sent to each such contact method (subject to the usual
/// consent, resend-cooldown and hourly-send limits) and `verification_required` is returned; with a code, it is
/// checked (wrong guesses are counted against the code's attempt cap) and, if right, the caller may go on.
///
/// Only contact methods verified *before the requesting session began* count (`session_started_at`, with a short grace
/// for a contact verified by the very sign-up that created the session). Otherwise whoever holds the session's access
/// token could add a phone number or email of their own to the account, verify it, and have the code sent there.
fn confirm_contact_control(
    base_url: Option<&str>,
    code: Option<&str>,
    user: &models::User,
    session_started_at: Option<SystemTime>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let verified_before_the_session = |contact: &ContactMethod| match (contact.verified_at.as_ref(), session_started_at) {
        (None, _) => false,
        (Some(_), None) => true,
        (Some(verified_at), Some(started)) => verified_at.to_db() <= started + SESSION_START_GRACE,
    };
    let contacts: Vec<(ContactKind, ContactMethod)> = [ContactKind::Phone, ContactKind::Email]
        .into_iter()
        .filter_map(|kind| {
            user_contact(user, kind)
                .filter(|c| verified_before_the_session(c) && c.use_for_sign_in == Some(true))
                .map(|c| (kind, c))
        })
        .collect();
    if contacts.is_empty() {
        return Err(Status::new(
            Code::FailedPrecondition,
            "no_verified_contact_to_confirm",
        ));
    }

    match code.filter(|c| !c.is_empty()) {
        None => {
            // Whether a code is now (or already was, within the resend cooldown) on its way to someone -- so the
            // caller is only told to expect one when that's true.
            let mut code_on_its_way = false;
            for (kind, contact) in &contacts {
                let Some(value) = contact.value.clone() else { continue };
                if cooldown_active(contact) {
                    code_on_its_way = true;
                    continue;
                }
                if !consent_granted(contact) {
                    continue;
                }
                if !matches!(contact_send_cap_reached(conn, &value), Ok(false)) {
                    continue;
                }
                match begin_user_contact_verification(base_url, conn, user.id, *kind, &value, false) {
                    Ok(_) => code_on_its_way = true,
                    Err(e) => log::warn!(
                        "ResetPassword: {:?} code could not be sent: {}",
                        kind,
                        crate::logic::log_redaction::safe_error(&e.message())
                    ),
                }
            }
            if code_on_its_way {
                Err(Status::new(Code::FailedPrecondition, "verification_required"))
            } else {
                // Nothing was (or could be) sent -- no consent to message, a send limit, or the provider failing:
                // not "check your phone", and not something retrying this instant will fix.
                Err(Status::new(Code::FailedPrecondition, "verification_could_not_be_sent"))
            }
        }
        Some(code) => {
            for (kind, contact) in &contacts {
                let Some(value) = contact.value.clone() else { continue };
                // Judged and recorded under a lock on the freshly reloaded contact, so two guesses can't both
                // redeem one code or lose attempt counts.
                let verdict = with_locked_user_contact(conn, user.id, *kind, &value, |_conn, contact| {
                    // Sign-in may have been switched off since: a disabled contact mustn't redeem a code.
                    if contact.use_for_sign_in != Some(true) {
                        return Ok(CodeVerdict::NotStarted);
                    }
                    Ok(check_contact_code(contact, code))
                })?
                .unwrap_or(CodeVerdict::NotStarted);
                if verdict == CodeVerdict::Valid {
                    return Ok(());
                }
            }
            log::info!("ResetPassword: first-password code rejected");
            Err(Status::new(Code::InvalidArgument, "incorrect_code"))
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Limiting guesses at the current password
// ---------------------------------------------------------------------------------------------------------------

/// Attempts at `current_password` allowed per account within [`GUESS_WINDOW`]. Checking one is a guessing oracle for
/// anyone holding a copy of the account's access token, so it must not be free to hammer: after this many the account
/// refuses further tries -- even a right one -- until the window passes. Kept in the database (`password_guesses`), so the
/// limit holds across replicas and restarts.
const MAX_GUESSES: i64 = 5;
const GUESS_WINDOW: Duration = Duration::from_secs(15 * 60);

/// Counts an attempt against `user_id`'s allowance, or says there are none left (`too_many_attempts`). The attempt is
/// recorded *before* the password is checked, under a lock on the user's row, so concurrent requests can't all slip
/// through on the same count; a right password then clears the account's attempts ([`clear_guesses`]).
fn reserve_guess(user_id: i64, conn: &mut PgPooledConnection) -> Result<(), Status> {
    let allowed = conn
        .transaction::<bool, diesel::result::Error, _>(|conn| {
            users::table
                .find(user_id)
                .select(users::id)
                .for_no_key_update()
                .first::<i64>(conn)?;
            let recent: i64 = password_guesses::table
                .filter(password_guesses::user_id.eq(user_id))
                .filter(password_guesses::guessed_at.gt(SystemTime::now() - GUESS_WINDOW))
                .count()
                .get_result(conn)?;
            if recent >= MAX_GUESSES {
                return Ok(false);
            }
            insert_into(password_guesses::table)
                .values(password_guesses::user_id.eq(user_id))
                .execute(conn)?;
            Ok(true)
        })
        .map_err(|e| {
            log::error!(
                "Failed to count a password guess: {:?}",
                crate::logic::log_redaction::safe_error(&e)
            );
            Status::new(Code::Internal, "data_error")
        })?;
    if allowed {
        Ok(())
    } else {
        log::warn!("ResetPassword: too many current-password attempts");
        Err(Status::new(Code::ResourceExhausted, "too_many_attempts"))
    }
}

/// The right password was given: start the account's count again.
fn clear_guesses(user_id: i64, conn: &mut PgPooledConnection) {
    if let Err(e) = delete(password_guesses::table.filter(password_guesses::user_id.eq(user_id))).execute(conn) {
        log::warn!(
            "Failed to clear password guesses: {:?}",
            crate::logic::log_redaction::safe_error(&e)
        );
    }
}
