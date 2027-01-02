use rellm::jobs::set_permission::{self, Change};
use rellm::{db_connection, init_bin_logging, init_crypto};

/// See `jobs::set_permission`.
pub fn main() {
    init_crypto();
    init_bin_logging();

    let args: Vec<String> = std::env::args().skip(1).collect();
    match Change::parse(&args) {
        Ok(change) => {
            log::info!("Connecting to DB...");
            set_permission::run(&change, &mut db_connection::establish_connection());
        }
        Err(error) => log::info!("{}\n\n{}", rellm::logic::log_redaction::safe_error(&error), set_permission::help()),
    }
}
