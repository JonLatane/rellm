//! What the background jobs and maintenance tools do once they are connected: each `src/bin/<name>.rs` is only its arguments,
//! its connections and a call of `<name>` here, where specs can call it too (`tests/job_tests.rs`).

pub mod ci_cleanup;
pub mod convert_media_sizes;
pub mod delete_expired_tokens;
pub mod disable_cdn_grpc;
pub mod fix_duplicate_synced_events;
pub mod free_all_cluster_resources;
pub mod generate_embeddings;
pub mod generate_link_preview_images;
pub mod reconvert_audio_media;
pub mod reencode_quicktime_media;
pub mod regenerate_link_preview_images_for_post;
pub mod renew_market_subscriptions;
pub mod repair_email_messages;
pub mod set_permission;
pub mod sync_sources;
pub mod update_user_counts;
