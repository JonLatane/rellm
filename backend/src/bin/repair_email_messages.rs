use rellm::{db_connection, init_bin_logging, init_crypto, jobs, object_storage_connection};

/// See `jobs::repair_email_messages`.
#[tokio::main]
async fn main() {
    init_crypto();
    init_bin_logging();
    log::info!("Connecting to DB and object storage...");
    let mut conn = db_connection::establish_connection();
    let bucket = object_storage_connection::get_and_test_bucket()
        .await
        .expect("Failed to connect to object storage");
    jobs::repair_email_messages::run(&mut conn, &bucket).await;
}
