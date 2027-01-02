use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::fix_duplicate_synced_events`.
pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Connecting to DB...");
    jobs::fix_duplicate_synced_events::run(&mut db_connection::establish_connection());
}
