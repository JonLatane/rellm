//! Deletes the throwaway users the end-to-end simulation videos (`e2e/video/`) leave behind on live servers (Jonline.io,
//! Rellm.org) when a run is cancelled or crashes -- together with their posts, events, replies and tags (`DeleteUser`
//! cascades). See `logic::ci_cleanup` for exactly which users qualify: `ci_author_<id>` / `ci_tagee_<id>` accounts that
//! sign in with the CI password and are older than `--older-than-minutes` (default 30, so a run in progress is left alone).
//!
//!   ci_cleanup [--dry-run] [--all] [--older-than-minutes N]
//!
//! `--all` deletes every such CI user whatever its age (a CI run in progress loses its users). It does NOT widen *which* accounts
//! qualify: an account that isn't a CI throwaway (name and CI password) is never deleted.
//!
//! Runs periodically (`background_jobs.sh`, every 30 minutes at a random offset) and can be run by hand: `rellm ci_cleanup`
//! (tarball/Homebrew) or `/opt/ci_cleanup` in the server image.
//! Needs DATABASE_URL and the OBJECT_STORAGE_* variables (a deleted user's media is removed from object storage).
//! Logs counts and IDs only -- never usernames.
extern crate diesel;
extern crate rellm;

use std::time::{Duration, SystemTime};

use rellm::logic::ci_cleanup::find_ci_users;
use rellm::marshaling::*;
use rellm::{db_connection, init_bin_logging, init_crypto, object_storage_connection, rpcs};

/// A CI run that is still going has its users for well under this long.
const DEFAULT_OLDER_THAN_MINUTES: u64 = 30;

#[tokio::main]
async fn main() {
    init_crypto();
    init_bin_logging();

    let mut dry_run = false;
    let mut all = false;
    let mut older_than_minutes: u64 = DEFAULT_OLDER_THAN_MINUTES;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--dry-run" => dry_run = true,
            "--all" => all = true,
            "--older-than-minutes" => {
                older_than_minutes = args.next().and_then(|v| v.parse().ok()).unwrap_or_else(|| {
                    eprintln!("--older-than-minutes needs a number");
                    std::process::exit(2)
                })
            }
            _ => {
                eprintln!("usage: ci_cleanup [--dry-run] [--all] [--older-than-minutes N]");
                std::process::exit(2)
            }
        }
    }

    // Say what this run does, and how to change it, every time (it also runs unattended as a background job).
    if all {
        log::info!(
            "ci_cleanup --all: deleting ALL CI throwaway users (ci_author_*/ci_tagee_* with the CI password), whatever their age -- a CI run in progress loses its users.{}",
            if dry_run { " [dry run]" } else { "" }
        );
    } else {
        log::info!(
            "ci_cleanup: deleting CI throwaway users (ci_author_*/ci_tagee_* with the CI password) older than {} minutes{}. Pass --all to delete all of them regardless of age (--older-than-minutes N changes the cutoff).{}",
            older_than_minutes,
            if older_than_minutes == DEFAULT_OLDER_THAN_MINUTES { " (the default)" } else { "" },
            if dry_run { " [dry run]" } else { "" }
        );
    }
    if all {
        older_than_minutes = 0;
    }
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get a database connection");
    let users = find_ci_users(&mut conn, Duration::from_secs(older_than_minutes * 60), SystemTime::now()).expect("Failed to look up users");
    log::info!("Found {} leftover CI user(s).", users.len());
    if dry_run || users.is_empty() {
        for user in &users {
            log::info!("Would delete user_id={}", user.id);
        }
        return;
    }

    let bucket = object_storage_connection::get_and_test_bucket().await.expect("Failed to connect to object storage");
    let (mut deleted, mut failed) = (0, 0);
    for user in users {
        // The account deletes itself, which is exactly what the simulation's own clean-up step does through the UI.
        match rpcs::delete_user(user.to_proto(&None, &None, None, &None, None), &user, &mut conn, &bucket).await {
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
    if failed > 0 {
        std::process::exit(1);
    }
}
