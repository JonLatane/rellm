use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::generate_embeddings`.
pub fn main() {
    init_crypto();
    init_bin_logging();
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    jobs::generate_embeddings::run(&mut conn);
}
