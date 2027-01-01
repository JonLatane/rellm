use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::delete_expired_tokens`.
pub fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Connecting to DB...");
    jobs::delete_expired_tokens::run(&mut db_connection::establish_connection());
}
