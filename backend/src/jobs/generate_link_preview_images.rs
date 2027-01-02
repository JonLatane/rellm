//! Generates preview images for posts with links that have none yet (see `logic::media::link_preview_generation`).

use crate::db_connection::PgPooledConnection;
use crate::logic::{
    generate_previews_for_post, link_preview_settings, posts_needing_previews,
    record_failed_attempt, BrowserUnavailable, LazyBrowser,
};
use crate::protos::ClusterResources;
use crate::{object_storage_connection, rpcs};

pub async fn run(conn: &mut PgPooledConnection) {
    let settings = link_preview_settings(conn).expect("Failed to load server configuration");
    if !settings.generation_enabled {
        log::info!("Link preview image generation is disabled in MediaSettings, exiting.");
        return;
    }

    let posts_to_update = posts_needing_previews(100, conn).unwrap();
    log::info!("Got {} posts to update.", posts_to_update.len());

    if posts_to_update.is_empty() {
        log::info!("No posts to update, exiting.");
        return;
    }

    log::info!("Connecting to object storage...");
    let bucket = object_storage_connection::get_and_test_bucket()
        .await
        .expect("Failed to connect to object storage");

    // Only posts that get past the no-browser metadata step start a browser (and, in a cluster,
    // take the conductor's browser lock) -- see `LazyBrowser`.
    let cluster_resources: Option<ClusterResources> = rpcs::get_server_configuration_model(conn)
        .expect("Failed to load server configuration")
        .cluster_resources
        .and_then(|v| serde_json::from_value(v).ok());
    let mut browser = LazyBrowser::new(cluster_resources);

    for post in posts_to_update {
        if let Err(e) = generate_previews_for_post(&post, settings.prefer_metadata, &mut browser, conn, &bucket).await {
            if e.downcast_ref::<BrowserUnavailable>().is_some() {
                // Not the post's fault, so don't count an attempt against it -- and the rest of
                // the batch would hit the same wall, so skip them (metadata-only posts get
                // another chance next run).
                log::warn!("{}; ending this run early.", crate::logic::log_redaction::safe_error(&e));
                break;
            }
            log::error!("Failed to generate previews for post {}: {}", post.id, crate::logic::log_redaction::safe_error(&e));
            record_failed_attempt(post.id, conn);
        }
    }

    browser.release().await;

    log::info!("Done generating preview images.");
}
