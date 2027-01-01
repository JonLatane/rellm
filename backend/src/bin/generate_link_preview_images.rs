use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::generate_link_preview_images`.
#[tokio::main]
async fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Generating preview images...");
    log::info!("Connecting to DB...");
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    jobs::generate_link_preview_images::run(&mut conn).await;
}
