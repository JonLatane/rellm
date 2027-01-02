use rellm::{db_connection, init_bin_logging, init_crypto, jobs};

/// See `jobs::regenerate_link_preview_images_for_post`.
#[tokio::main]
async fn main() {
    init_crypto();
    init_bin_logging();
    let arg = std::env::args()
        .nth(1)
        .expect("Usage: regenerate_link_preview_images_for_post <post id (integer or proto ID)>");
    let pool = db_connection::establish_job_pool();
    let mut conn = pool.get().expect("Failed to get DB connection");
    jobs::regenerate_link_preview_images_for_post::run(&arg, &mut conn).await;
}
