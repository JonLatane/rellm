use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::sync_sources`.
pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Syncing Sync Sources...");
    log::info!("Connecting to DB...");
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    jobs::sync_sources::run(&mut conn);
}
