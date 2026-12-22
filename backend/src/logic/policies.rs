//! Acceptance of the server's privacy and media policies. Each policy's version is when its text last changed
//! (`ServerInfo.*_policy_updated_at`, whole seconds, set only by the server); `user_policy_acceptances` records which
//! version each user accepted. A user has a policy to accept when it has text and a version newer than what they did.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use diesel::*;
use prost_wkt_types::Timestamp;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::protos::{PendingPolicies, ServerInfo};
use crate::schema::user_policy_acceptances as acceptances;

use super::log_redaction::safe_error;

/// Sets `incoming`'s two update times from how it differs from `existing`, ignoring whatever the client sent.
pub fn stamp_policy_updates(existing: Option<&ServerInfo>, incoming: &mut ServerInfo, now: SystemTime) {
    incoming.privacy_policy_updated_at = next_version(
        existing.and_then(|i| i.privacy_policy.as_deref()),
        existing.and_then(|i| i.privacy_policy_updated_at.as_ref()),
        incoming.privacy_policy.as_deref(),
        now,
    );
    incoming.media_policy_updated_at = next_version(
        existing.and_then(|i| i.media_policy.as_deref()),
        existing.and_then(|i| i.media_policy_updated_at.as_ref()),
        incoming.media_policy.as_deref(),
        now,
    );
}

/// Line endings and surrounding whitespace don't make a policy different (a form may rewrite them on every save).
fn normalized(text: Option<&str>) -> String {
    text.unwrap_or_default().replace("\r\n", "\n").replace('\r', "\n").trim().to_string()
}

fn next_version(
    old_text: Option<&str>,
    old_version: Option<&Timestamp>,
    new_text: Option<&str>,
    now: SystemTime,
) -> Option<Timestamp> {
    if normalized(old_text) == normalized(new_text) {
        return old_version.copied();
    }
    let now = now.duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
    // Always later than the last one, so two changes within a second are still two versions.
    let seconds = old_version.map_or(now, |v| now.max(v.seconds + 1));
    Some(Timestamp { seconds, nanos: 0 })
}

/// The version of a policy that needs accepting at all: it has text and has changed since versions were recorded.
fn current_version(text: Option<&str>, version: Option<&Timestamp>) -> Option<i64> {
    version.filter(|_| !normalized(text).is_empty()).map(|v| v.seconds)
}

fn to_system_time(seconds: i64) -> SystemTime {
    UNIX_EPOCH + Duration::from_secs(seconds.max(0) as u64)
}

/// What `user_id` still has to accept of `server_info`'s policies, `None` if nothing.
pub fn pending_policies(
    server_info: &ServerInfo,
    user_id: i64,
    conn: &mut PgPooledConnection,
) -> Option<PendingPolicies> {
    let privacy = current_version(
        server_info.privacy_policy.as_deref(),
        server_info.privacy_policy_updated_at.as_ref(),
    );
    let media = current_version(
        server_info.media_policy.as_deref(),
        server_info.media_policy_updated_at.as_ref(),
    );
    if privacy.is_none() && media.is_none() {
        return None;
    }
    let accepted: (Option<SystemTime>, Option<SystemTime>) = acceptances::table
        .find(user_id)
        .select((acceptances::privacy_policy_version, acceptances::media_policy_version))
        .first(conn)
        .optional()
        .map_err(|e| log::error!("Failed to read policy acceptance: {}", safe_error(&e)))
        .ok()?
        .unwrap_or_default();
    let pending = |current: Option<i64>, accepted: Option<SystemTime>| {
        current
            .filter(|v| accepted.is_none_or(|a| a < to_system_time(*v)))
            .map(|seconds| Timestamp { seconds, nanos: 0 })
    };
    let result = PendingPolicies {
        privacy_policy_updated_at: pending(privacy, accepted.0),
        media_policy_updated_at: pending(media, accepted.1),
    };
    (result.privacy_policy_updated_at.is_some() || result.media_policy_updated_at.is_some()).then_some(result)
}

/// Records the versions a user was shown and accepted. A version that isn't the current one is recorded for neither
/// policy (`policy_changed`): the user hasn't seen what is in force.
pub fn accept_policies(
    server_info: &ServerInfo,
    user_id: i64,
    privacy: Option<&Timestamp>,
    media: Option<&Timestamp>,
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let stale = |shown: Option<&Timestamp>, current: Option<&Timestamp>| {
        shown.is_some_and(|s| current.is_none_or(|c| c.seconds != s.seconds))
    };
    if stale(privacy, server_info.privacy_policy_updated_at.as_ref())
        || stale(media, server_info.media_policy_updated_at.as_ref())
    {
        return Err(Status::new(Code::FailedPrecondition, "policy_changed"));
    }
    record(user_id, privacy, media, conn).map_err(|e| {
        log::error!("Failed to record policy acceptance: {}", safe_error(&e));
        Status::new(Code::Internal, "data_error")
    })
}

/// `accept_policies` for a signup: what matches the current version is recorded and the rest is left to be asked for
/// again, never failing the account that was just made.
pub fn record_signup_acceptance(
    server_info: &ServerInfo,
    user_id: i64,
    privacy: Option<&Timestamp>,
    media: Option<&Timestamp>,
    conn: &mut PgPooledConnection,
) {
    let current = |shown: Option<&Timestamp>, current: Option<&Timestamp>| {
        shown.copied().filter(|s| current.is_some_and(|c| c.seconds == s.seconds))
    };
    let privacy = current(privacy, server_info.privacy_policy_updated_at.as_ref());
    let media = current(media, server_info.media_policy_updated_at.as_ref());
    if let Err(e) = record(user_id, privacy.as_ref(), media.as_ref(), conn) {
        log::error!("Failed to record policy acceptance for a new account: {}", safe_error(&e));
    }
}

fn record(
    user_id: i64,
    privacy: Option<&Timestamp>,
    media: Option<&Timestamp>,
    conn: &mut PgPooledConnection,
) -> Result<(), diesel::result::Error> {
    let now = SystemTime::now();
    let ensure_row = || {
        insert_into(acceptances::table)
            .values(acceptances::user_id.eq(user_id))
            .on_conflict_do_nothing()
    };
    if let Some(version) = privacy {
        ensure_row().execute(conn)?;
        update(acceptances::table.find(user_id))
            .set((
                acceptances::privacy_policy_version.eq(to_system_time(version.seconds)),
                acceptances::privacy_policy_accepted_at.eq(now),
            ))
            .execute(conn)?;
    }
    if let Some(version) = media {
        ensure_row().execute(conn)?;
        update(acceptances::table.find(user_id))
            .set((
                acceptances::media_policy_version.eq(to_system_time(version.seconds)),
                acceptances::media_policy_accepted_at.eq(now),
            ))
            .execute(conn)?;
    }
    Ok(())
}
