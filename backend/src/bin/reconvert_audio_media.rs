use rellm::logic::MetadataBackfill;
use rellm::{db_connection, init_bin_logging, init_crypto, jobs, object_storage_connection};

/// See `jobs::reconvert_audio_media`.
#[tokio::main]
async fn main() {
    let mut which = MetadataBackfill { stored: false, calculated: false };
    for arg in std::env::args().skip(1) {
        match arg.as_str() {
            "--stored-metadata-only" => which.stored = true,
            "--calculated-metadata-only" => which.calculated = true,
            other => {
                eprintln!(
                    "Unknown argument {other:?}. Usage: reconvert_audio_media [--stored-metadata-only] [--calculated-metadata-only]"
                );
                std::process::exit(2);
            }
        }
    }

    init_crypto();
    init_bin_logging();
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    let bucket = object_storage_connection::get_and_test_bucket()
        .await
        .expect("Failed to connect to object storage");
    jobs::reconvert_audio_media::run(which, &mut conn, &bucket).await;
}
