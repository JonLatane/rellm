use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::update_user_counts`.
pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Updating User counts...");
    log::info!("Connecting to DB...");
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    jobs::update_user_counts::run(&mut conn);
}
