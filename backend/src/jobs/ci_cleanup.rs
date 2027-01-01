//! Deletes the throwaway users that cancelled CI runs left on a live server; which ones those are is `logic::ci_cleanup`'s to say.

use std::time::{Duration, SystemTime};

use crate::db_connection::PgPooledConnection;
use crate::logic::ci_cleanup::find_ci_users;
use crate::marshaling::*;
use crate::{object_storage_connection, rpcs};

/// Returns how many users should have gone but couldn't be deleted.
pub async fn run(older_than: Duration, dry_run: bool, conn: &mut PgPooledConnection) -> usize {
    let users = find_ci_users(conn, older_than, SystemTime::now()).expect("Failed to look up users");
    log::info!("Found {} leftover CI user(s).", users.len());
    if dry_run || users.is_empty() {
        for user in &users {
            log::info!("Would delete user_id={}", user.id);
        }
        return 0;
    }

    let bucket = object_storage_connection::get_and_test_bucket().await.expect("Failed to connect to object storage");
    let (mut deleted, mut failed) = (0, 0);
    for user in users {
        // The account deletes itself, which is exactly what the simulation's own clean-up step does through the UI.
        match rpcs::delete_user(user.to_proto(&None, &None, None, &None, None), &user, conn, &bucket).await {
            Ok(()) => {
                deleted += 1;
                log::info!("Deleted user_id={}", user.id);
            }
            Err(e) => {
                failed += 1;
                log::error!("Could not delete user_id={}: code={:?}", user.id, e.code());
            }
        }
    }
    log::info!("Done: {} deleted, {} failed.", deleted, failed);
    failed
}
