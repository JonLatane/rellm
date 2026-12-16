//! The FCM service account an admin saves in the server's configuration (`FcmConfig`), stored in `fcm_credentials` (at most one row).
//!
//! The twin of `apns_config`, with one slot: the Google service account key file (a JSON document with the account's RSA private
//! key) that `fcm` signs requests with. It is **write-only**: `config_proto` reports that one is stored and which Firebase project and
//! service account it belongs to (neither is secret), never the file, and a save that leaves it blank keeps the stored one -- a
//! settings save that echoes the configuration as an admin read it can never erase or replace the key. It is never logged (problems
//! are named by `fcm::KeyProblem`, which carries no key material, and database errors are `safe_error`ed), and only an admin's
//! `GetServerConfiguration`/`ConfigureServer` carries even the project and email.

use diesel::prelude::*;
use tonic::{Code, Status};

use super::fcm::{FcmCredentials, KeyProblem};
use crate::db_connection::PgPooledConnection;
use crate::protos::FcmConfig;
use crate::schema::fcm_credentials;

/// A real service account file is about 2.4 KB; this is only a guard against pasting something else.
const MAX_JSON_BYTES: usize = 16 * 1024;

/// The saved service account file, or `None` when nothing is saved.
pub fn stored_json(conn: &mut PgPooledConnection) -> Result<Option<String>, diesel::result::Error> {
    fcm_credentials::table.select(fcm_credentials::service_account_json).first::<String>(conn).optional()
}

/// The credentials to send with. With nothing saved the process environment decides (`from_env`); once a key is saved it alone does,
/// whatever the variable says (a saved key that no longer parses sends nothing, and says so in the log).
pub fn credentials_for(saved: Option<&str>) -> Option<FcmCredentials> {
    match saved {
        None => FcmCredentials::from_env(),
        Some(json) => match FcmCredentials::parse_checked(json) {
            Ok(credentials) => Some(credentials),
            Err(problem) => {
                log::warn!("The saved FCM service account is unusable: {}", problem.describe());
                None
            }
        },
    }
}

/// The saved key as an admin sees it: whether one is stored and whose it is, never the file. `None` when nothing is saved and the
/// process environment holds no usable key either (so the editor has nothing to say).
pub fn config_proto(conn: &mut PgPooledConnection) -> Option<FcmConfig> {
    let saved = stored_json(conn)
        .map_err(|e| log::error!("Failed to read the FCM service account: {:?}", crate::logic::log_redaction::safe_error(&e)))
        .ok()?;
    let credentials = credentials_for(saved.as_deref());
    let using_environment = saved.is_none() && credentials.is_some();
    if saved.is_none() && !using_environment {
        return None;
    }
    Some(FcmConfig {
        service_account_json: String::new(),
        clear_service_account: false,
        service_account_set: saved.is_some(),
        project_id: credentials.as_ref().map(|c| c.project_id().to_string()).unwrap_or_default(),
        client_email: credentials.as_ref().map(|c| c.client_email().to_string()).unwrap_or_default(),
        using_environment,
    })
}

/// The refusal for a file that can't be used: a code naming what is wrong with it, nothing from its content.
fn refusal(problem: KeyProblem) -> Status {
    Status::new(
        Code::InvalidArgument,
        match problem {
            KeyProblem::NotJson => "fcm_service_account_not_json",
            KeyProblem::MissingField(_) | KeyProblem::NotAServiceAccount | KeyProblem::UnusableProjectId => "fcm_service_account_invalid",
            KeyProblem::KeyNotPem | KeyProblem::KeyNotRsa => "fcm_private_key_invalid",
        },
    )
}

/// Applies `config`: a non-blank file replaces the saved one (after checking that it can sign), a blank one keeps it, and
/// `clear_service_account` removes it. The caller leaves the message out entirely to leave everything alone. Answers whether what is
/// stored changed, so the caller refreshes the sender (and drops its cached access token) only then, not on an unrelated save that
/// echoes the configuration.
pub fn save(config: &FcmConfig, conn: &mut PgPooledConnection) -> Result<bool, Status> {
    let json = config.service_account_json.trim();
    let internal = |e: diesel::result::Error| {
        log::error!("Failed to save the FCM service account: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_save_fcm")
    };
    if json.is_empty() {
        if config.clear_service_account {
            return Ok(diesel::delete(fcm_credentials::table).execute(conn).map_err(internal)? > 0);
        }
        return Ok(false);
    }
    if json.len() > MAX_JSON_BYTES {
        return Err(Status::new(Code::InvalidArgument, "fcm_service_account_too_large"));
    }
    // (Only the *kind* of problem is reported: what's wrong with the file's shape, never a piece of it.)
    FcmCredentials::parse_checked(json).map_err(refusal)?;
    // One statement decides "unchanged": the conflicting row is locked and re-checked as it is updated, so another admin's rotation
    // committed meanwhile is overwritten (never skipped on a stale read), and the row count says whether anything was written.
    let written = diesel::sql_query(
        "INSERT INTO fcm_credentials (id, service_account_json) VALUES (TRUE, $1) \
         ON CONFLICT (id) DO UPDATE SET service_account_json = EXCLUDED.service_account_json, updated_at = NOW() \
         WHERE fcm_credentials.service_account_json IS DISTINCT FROM EXCLUDED.service_account_json",
    )
    .bind::<diesel::sql_types::Text, _>(json)
    .execute(conn)
    .map_err(internal)?;
    // (No `FcmSender::invalidate()` here: the caller's transaction may not have committed yet, and a send that reads the old row in
    // between would cache it afresh. `ConfigureServer` invalidates once it has committed.)
    Ok(written > 0)
}
