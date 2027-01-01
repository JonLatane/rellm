//! Syncs every `SyncSource` whose time has come.

use std::time::{Duration, SystemTime};

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::logic::sync_source;
use crate::models::SyncSource;
use crate::schema::sync_sources;

pub fn run(conn: &mut PgPooledConnection) {
    let sources = sync_sources::table
        .load::<SyncSource>(conn)
        .expect("Failed to load SyncSources");

    let now = SystemTime::now();
    let due_sources: Vec<SyncSource> = sources
        .into_iter()
        .filter(|source| is_due(source, now))
        .collect();
    log::info!("{} SyncSource(s) due for sync.", due_sources.len());

    for source in due_sources {
        log::info!("Syncing SyncSource {}...", source.id);
        match sync_source(&source, conn) {
            Ok(()) => log::info!("Synced SyncSource {}.", source.id),
            Err(e) => log::error!(
                "Failed to sync SyncSource {}: {:?}. Proceeding through remaining sources.",
                source.id,
                crate::logic::log_redaction::safe_error(&e)
            ),
        }
    }
    log::info!("Done Syncing Sync Sources.");
}

/// A source with no prior sync is always due. Otherwise it's due once
/// `sync_interval_seconds` has elapsed since `last_synced_at`.
fn is_due(source: &SyncSource, now: SystemTime) -> bool {
    match source.last_synced_at {
        None => true,
        Some(last_synced_at) => {
            let interval = Duration::from_secs(source.sync_interval_seconds as u64);
            match last_synced_at.checked_add(interval) {
                Some(next_sync_at) => now >= next_sync_at,
                None => true,
            }
        }
    }
}
