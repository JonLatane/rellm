//! Converts uploaded media (see `logic::media::media_conversion`) with whichever of the tools there are.

use crate::db_connection::PgPooledConnection;
use crate::logic::{
    acquire_cluster_lock, convert_media, media_pending_conversion, release_cluster_lock, FFmpeg,
    ImageMagick, VIDEO_CONVERTIBLE_CONTENT_TYPES,
};
use crate::protos::{ClusterResource, ClusterResources};
use crate::{object_storage_connection, rpcs};

/// Processes Media in batches of this size per run -- background_jobs.sh re-invokes this binary
/// on an interval, so a large backlog just gets worked down over several runs rather than one
/// long-running process.
const BATCH_SIZE: i64 = 20;

/// Returns how many items were converted.
pub async fn run(imagemagick: Option<&ImageMagick>, ffmpeg: Option<&FFmpeg>, conn: &mut PgPooledConnection) -> usize {
    let pending = media_pending_conversion(conn, BATCH_SIZE)
        .expect("Failed to load Media pending conversion");
    log::info!("Got {} Media item(s) to convert.", pending.len());

    if pending.is_empty() {
        log::info!("No Media pending conversion, exiting.");
        return 0;
    }

    // If this server is part of a cluster (see `ClusterResources`'s own doc in
    // server_configuration.proto), only up to each resource's configured `ClusterResourceLimit`
    // instances may run `ffmpeg`/ImageMagick conversions at once -- acquire whichever of those
    // this batch actually needs from the conductor before touching object storage/running either tool
    // below. Servers not configured with `cluster_resources` skip this entirely (single-instance
    // mode, unchanged from before this existed).
    let cluster_resources: Option<ClusterResources> = rpcs::get_server_configuration_model(conn)
        .expect("Failed to load server configuration")
        .cluster_resources
        .and_then(|v| serde_json::from_value(v).ok());

    let mut wanted_resources = Vec::new();
    if ffmpeg.is_some()
        && pending.iter().any(|m| {
            m.original()
                .is_some_and(|o| VIDEO_CONVERTIBLE_CONTENT_TYPES.contains(&o.content_type.as_str()))
        })
    {
        wanted_resources.push(ClusterResource::Ffmpeg);
    }
    if imagemagick.is_some()
        && pending.iter().any(|m| {
            m.original()
                .is_some_and(|o| !VIDEO_CONVERTIBLE_CONTENT_TYPES.contains(&o.content_type.as_str()))
        })
    {
        wanted_resources.push(ClusterResource::Imagemagick);
    }

    if let Some(resources) = cluster_resources.as_ref().filter(|_| !wanted_resources.is_empty()) {
        log::info!(
            "Cluster resources configured; acquiring {:?} lock(s) from conductor...",
            wanted_resources
        );
        if !acquire_cluster_lock(resources, &wanted_resources).await {
            log::warn!("Could not acquire cluster resource lock(s) in time; skipping this run.");
            return 0;
        }
    }

    let bucket = object_storage_connection::get_and_test_bucket()
        .await
        .expect("Failed to connect to object storage");

    let tmp_dir = tempfile::tempdir().expect("Failed to create temp dir");

    let mut converted = 0;
    for item in pending.iter() {
        log::info!(
            "Converting Media {}: {}",
            item.id,
            item.original().map(|o| o.object_storage_path).unwrap_or_default()
        );
        match convert_media(
            item,
            imagemagick,
            ffmpeg,
            &bucket,
            tmp_dir.path(),
            conn,
        )
        .await
        {
            Ok(_) => {
                log::info!("Converted Media {}.", item.id);
                converted += 1;
            }
            Err(e) => log::error!("Failed to convert Media {}: {:?}", item.id, crate::logic::log_redaction::safe_error(&e)),
        }
    }

    if let Some(resources) = cluster_resources.as_ref().filter(|_| !wanted_resources.is_empty()) {
        release_cluster_lock(resources, &wanted_resources).await;
    }

    log::info!("Done converting Media sizes.");
    converted
}
