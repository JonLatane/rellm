//! Sweeps up after the end-to-end *simulation videos* (`e2e/video/`: "Jonline.io Simulation", "Rellm.org Simulation"), which create
//! throwaway users on live servers (`ci_author_<run>`, `ci_tagee_<run>`) and normally delete them again themselves. A run that
//! was cancelled or crashed leaves its users, posts, events and comments behind: the `ci_cleanup` binary finds those users and
//! deletes them (`DeleteUser` removes everything a user made with them).
//!
//! Deleting accounts on a live server must never hit a real person, so a user is only a candidate when ALL of these hold:
//!   * the username is exactly `ci_author_<id>` / `ci_tagee_<id>` (`<id>`: 4-16 lowercase letters and digits, a base-36 time);
//!   * their password is the well-known e2e password (`CI_PASSWORD`, `e2e/grpc_web.cjs`'s `PASSWORD`) -- nobody but CI picks it;
//!   * they were created more than `older_than` ago (default 30 minutes; `--all` makes it zero), so a run still in progress keeps its users.
use std::time::{Duration, SystemTime};

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::models;
use crate::schema::users;

/// The password every e2e/CI account is created with (`PASSWORD` in `e2e/grpc_web.cjs`).
pub const CI_PASSWORD: &str = "e2e-password-1234";

/// Whether `username` is shaped like one of the simulation videos' throwaway users.
pub fn is_ci_throwaway_username(username: &str) -> bool {
    let id = match username.strip_prefix("ci_author_").or_else(|| username.strip_prefix("ci_tagee_")) {
        Some(id) => id,
        None => return false,
    };
    (4..=16).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
}

/// Whether the account signs in with the CI password (a bcrypt check, as `Login` does).
pub fn has_ci_password(user: &models::User) -> bool {
    bcrypt::verify(CI_PASSWORD, &user.password_salted_hash).unwrap_or(false)
}

/// The users `ci_cleanup` may delete: throwaway-shaped username, CI password, created before `now - older_than`.
pub fn find_ci_users(conn: &mut PgPooledConnection, older_than: Duration, now: SystemTime) -> Result<Vec<models::User>, diesel::result::Error> {
    let cutoff = now.checked_sub(older_than).unwrap_or(SystemTime::UNIX_EPOCH);
    let candidates = users::table
        .select(models::USER_COLUMNS)
        // (`_` is a LIKE wildcard: this only narrows the scan, `is_ci_throwaway_username` is the real test.)
        .filter(users::username.like("ci\\_%"))
        .filter(users::created_at.lt(cutoff))
        .order(users::id.asc())
        .load::<models::User>(conn)?;
    Ok(candidates.into_iter().filter(|u| is_ci_throwaway_username(&u.username) && has_ci_password(u)).collect())
}
