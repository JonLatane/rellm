use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::free_all_cluster_resources`.
pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Connecting to DB...");
    jobs::free_all_cluster_resources::run(&mut db_connection::establish_connection());
}
