use rellm::{db_connection, init_bin_logging, init_crypto, jobs, object_storage_connection};

/// See `jobs::reencode_quicktime_media`.
#[tokio::main]
async fn main() {
    init_crypto();
    init_bin_logging();
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    let bucket = object_storage_connection::get_and_test_bucket()
        .await
        .expect("Failed to connect to object storage");
    jobs::reencode_quicktime_media::run(&mut conn, &bucket).await;
}
