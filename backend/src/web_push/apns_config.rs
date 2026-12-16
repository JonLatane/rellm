//! The APNs provider keys an admin saves in the server's configuration (`ApnsConfig`), stored in `apns_credentials`.
//!
//! Three slots, mirroring `apns`' environment variables: `shared` (`APNS_KEY_ID`/`APNS_TEAM_ID`/`APNS_PRIVATE_KEY` -- one key for
//! both Apple environments, or just the team ID the per-environment keys share), `production` (`APNS_PRODUCTION_*`) and
//! `sandbox` (`APNS_SANDBOX_*`). The rules for which key serves which environment are `ApnsCredentials::from_vars`' own: the
//! saved rows are simply presented to it as variables.
//!
//! The private key is **write-only**: `config_proto` reports only that one is stored, and a save that leaves it blank keeps the
//! stored one. It is never logged (errors are `safe_error`ed, messages carry no key material) and only an admin's
//! `GetServerConfiguration`/`ConfigureServer` carries the rest.

use diesel::prelude::*;
use tonic::{Code, Status};

use super::apns::{ApnsCredentials, ApnsEnvironment};
use crate::db_connection::PgPooledConnection;
use crate::protos::{ApnsConfig, ApnsKey};
use crate::schema::apns_credentials;

pub const SHARED: &str = "shared";
pub const PRODUCTION: &str = "production";
pub const SANDBOX: &str = "sandbox";

/// One saved slot.
#[derive(Debug, Clone, PartialEq, Eq, Queryable, Selectable)]
#[diesel(table_name = apns_credentials)]
pub struct StoredKey {
    pub slot: String,
    pub team_id: String,
    pub key_id: String,
    pub private_key: String,
}

pub fn stored_keys(conn: &mut PgPooledConnection) -> Result<Vec<StoredKey>, diesel::result::Error> {
    apns_credentials::table.order(apns_credentials::slot.asc()).select(StoredKey::as_select()).load(conn)
}

/// The credentials for one Apple environment. With nothing saved, the process environment decides (`from_env`); once any slot is
/// saved the saved keys alone do -- an environment they have no key for is never sent to, whatever the variables say.
pub fn credentials_for(keys: &[StoredKey], environment: ApnsEnvironment) -> Option<ApnsCredentials> {
    if keys.is_empty() {
        return ApnsCredentials::from_env(environment);
    }
    ApnsCredentials::from_vars(environment, &|name| {
        let (slot, field) = match name.strip_prefix("APNS_") {
            Some(rest) => match rest.strip_prefix("PRODUCTION_") {
                Some(field) => (PRODUCTION, field),
                None => match rest.strip_prefix("SANDBOX_") {
                    Some(field) => (SANDBOX, field),
                    None => (SHARED, rest),
                },
            },
            None => return None,
        };
        let key = keys.iter().find(|k| k.slot == slot)?;
        let value = match field {
            "TEAM_ID" => &key.team_id,
            "KEY_ID" => &key.key_id,
            "PRIVATE_KEY" => &key.private_key,
            _ => return None,
        };
        Some(value.trim().to_string()).filter(|v| !v.is_empty())
    })
}

fn key_proto(key: &StoredKey) -> ApnsKey {
    ApnsKey {
        team_id: key.team_id.clone(),
        key_id: key.key_id.clone(),
        private_key: String::new(),
        private_key_set: !key.private_key.trim().is_empty(),
    }
}

/// The saved keys as an admin sees them: IDs shown, private keys never (only whether one is stored). `None` when nothing is saved
/// and the process environment holds no keys either (so the editor has nothing to say).
pub fn config_proto(conn: &mut PgPooledConnection) -> Option<ApnsConfig> {
    let keys = stored_keys(conn)
        .map_err(|e| log::error!("Failed to read APNs keys: {:?}", crate::logic::log_redaction::safe_error(&e)))
        .ok()?;
    let using_environment =
        keys.is_empty() && [ApnsEnvironment::Production, ApnsEnvironment::Sandbox].into_iter().any(|e| ApnsCredentials::from_env(e).is_some());
    if keys.is_empty() && !using_environment {
        return None;
    }
    let slot = |name: &str| keys.iter().find(|k| k.slot == name).map(key_proto);
    Some(ApnsConfig { shared: slot(SHARED), production: slot(PRODUCTION), sandbox: slot(SANDBOX), using_environment })
}

/// Apple's team and key IDs are 10 letters or digits; anything else can never authenticate, so it is refused at save time.
fn is_apple_id(id: &str) -> bool {
    id.len() == 10 && id.chars().all(|c| c.is_ascii_alphanumeric())
}

/// What every slot holds after applying `config` to the `stored` rows (`None` = no row), or the refusal. Pure, so it is the same
/// whatever the database says, and every slot is checked *as it will be stored*: a key that can't sign is refused now rather than at
/// the first push, and the result as a whole -- the shared slot is a key (key ID + private key + team ID) or just the team ID the
/// per-environment keys share, a per-environment key needs a team ID from its own slot or the shared one, and the saved rows must
/// include a key (a lone team ID would replace working environment variables with nothing to sign with).
///
/// A slot the request leaves out (`None`) is left alone. **A request for a slot that already holds a key and carries no private key
/// changes nothing**: the team ID, key ID and private key are one credential (a key under another ID or team is one that can't
/// authenticate), so a settings save that echoes a slot as the admin saw it -- possibly an older copy than another admin's rotation --
/// can never pair old IDs with the newly stored key. Changing a saved key's IDs means sending its private key with them (or clearing
/// the slot). A team-only shared slot holds no key, so its team ID changes freely.
fn plan(stored: &[StoredKey], config: &ApnsConfig) -> Result<Vec<(&'static str, Option<StoredKey>)>, Status> {
    let requested = [(SHARED, &config.shared), (PRODUCTION, &config.production), (SANDBOX, &config.sandbox)];
    let mut next: Vec<(&'static str, Option<StoredKey>)> = Vec::new();
    for (slot, key) in requested {
        let current = stored.iter().find(|k| k.slot == slot).cloned();
        let Some(key) = key else {
            next.push((slot, current));
            continue;
        };
        let (team_id, key_id, private_key) = (key.team_id.trim(), key.key_id.trim(), key.private_key.trim());
        if team_id.is_empty() && key_id.is_empty() && private_key.is_empty() {
            next.push((slot, None));
            continue;
        }
        let row = match current {
            // An echo of a saved key: its team ID, key ID and private key are one credential and stay together.
            Some(current) if private_key.is_empty() && !current.private_key.trim().is_empty() => current,
            current => StoredKey {
                slot: slot.to_string(),
                team_id: team_id.to_string(),
                key_id: key_id.to_string(),
                private_key: if private_key.is_empty() { current.map(|c| c.private_key).unwrap_or_default() } else { private_key.to_string() },
            },
        };
        next.push((slot, Some(row)));
    }
    // A per-environment key that names no team of its own signs for the shared slot's. When the shared slot moves to another team (or is
    // cleared), a key the request leaves as it was keeps the team it was saved under: its issuer is part of the credential, and a key that
    // signs as a team it doesn't belong to can never authenticate.
    let stored_shared_team = stored.iter().find(|k| k.slot == SHARED).map(|k| k.team_id.clone()).unwrap_or_default();
    let new_shared_team = next.iter().find(|(slot, _)| *slot == SHARED).and_then(|(_, k)| k.as_ref()).map(|k| k.team_id.clone()).unwrap_or_default();
    if !stored_shared_team.is_empty() && stored_shared_team != new_shared_team {
        for (slot, key) in next.iter_mut() {
            let Some(key) = key else { continue };
            if *slot != SHARED && key.team_id.is_empty() && stored.iter().any(|s| s == key) {
                key.team_id = stored_shared_team.clone();
            }
        }
    }
    let shared_team = next.iter().find(|(slot, _)| *slot == SHARED).and_then(|(_, k)| k.as_ref()).map(|k| k.team_id.clone()).unwrap_or_default();
    for (slot, key) in &next {
        let Some(key) = key else { continue };
        let has_key = !key.key_id.is_empty() || !key.private_key.is_empty();
        if *slot != SHARED && !has_key {
            // (A per-environment slot with only a team ID is no key for anything.)
            return Err(Status::new(Code::InvalidArgument, "apns_key_required"));
        }
        if !key.team_id.is_empty() && !is_apple_id(&key.team_id) {
            return Err(Status::new(Code::InvalidArgument, "apns_team_id_invalid"));
        }
        if has_key {
            if key.key_id.is_empty() || key.private_key.is_empty() {
                return Err(Status::new(
                    Code::InvalidArgument,
                    if key.private_key.is_empty() { "apns_private_key_required" } else { "apns_key_id_required" },
                ));
            }
            if !is_apple_id(&key.key_id) {
                return Err(Status::new(Code::InvalidArgument, "apns_key_id_invalid"));
            }
            let team = if key.team_id.is_empty() { shared_team.as_str() } else { key.team_id.as_str() };
            if team.is_empty() {
                return Err(Status::new(Code::InvalidArgument, "apns_team_id_required"));
            }
            // (No message from `parse` is passed on: it describes the key's shape, never its content, but the code is enough.)
            ApnsCredentials::parse(&key.key_id, team, &key.private_key).map_err(|_| Status::new(Code::InvalidArgument, "apns_private_key_invalid"))?;
        }
    }
    let saved: Vec<&StoredKey> = next.iter().filter_map(|(_, k)| k.as_ref()).collect();
    if !saved.is_empty() && saved.iter().all(|k| k.key_id.is_empty() && k.private_key.is_empty()) {
        // Saved rows replace the environment variables entirely, so they must be able to sign for something.
        return Err(Status::new(Code::InvalidArgument, "apns_key_required"));
    }
    Ok(next)
}

/// Saves the slots the request carries (`None` leaves a slot alone; see `plan` for what is checked). The read of the stored rows and
/// the writes are one transaction under an advisory lock, so two admins saving different slots at once can't each restore the
/// other's old row.
pub fn save(config: &ApnsConfig, conn: &mut PgPooledConnection) -> Result<(), Status> {
    let internal = |e: diesel::result::Error| {
        log::error!("Failed to save APNs keys: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "failed_to_save_apns")
    };
    if config.shared.is_none() && config.production.is_none() && config.sandbox.is_none() {
        return Ok(());
    }
    let outcome = conn
        .transaction::<Result<(), Status>, diesel::result::Error, _>(|conn| {
            diesel::sql_query("SELECT pg_advisory_xact_lock(hashtext('apns_credentials'))").execute(conn)?;
            let stored = stored_keys(conn)?;
            let next = match plan(&stored, config) {
                Ok(next) => next,
                Err(status) => return Ok(Err(status)),
            };
            for (slot, key) in &next {
                match key {
                    Some(key) => {
                        diesel::insert_into(apns_credentials::table)
                            .values((
                                apns_credentials::slot.eq(*slot),
                                apns_credentials::team_id.eq(&key.team_id),
                                apns_credentials::key_id.eq(&key.key_id),
                                apns_credentials::private_key.eq(&key.private_key),
                            ))
                            .on_conflict(apns_credentials::slot)
                            .do_update()
                            .set((
                                apns_credentials::team_id.eq(&key.team_id),
                                apns_credentials::key_id.eq(&key.key_id),
                                apns_credentials::private_key.eq(&key.private_key),
                                apns_credentials::updated_at.eq(diesel::dsl::now),
                            ))
                            .execute(conn)?;
                    }
                    None => {
                        diesel::delete(apns_credentials::table.filter(apns_credentials::slot.eq(*slot))).execute(conn)?;
                    }
                }
            }
            Ok(Ok(()))
        })
        .map_err(internal)?;
    // (No `ApnsSender::invalidate()` here: the caller's transaction may not have committed yet, and a send that reads the old rows
    // in between would cache them afresh. `ConfigureServer` invalidates once it has committed.)
    outcome?;
    Ok(())
}
