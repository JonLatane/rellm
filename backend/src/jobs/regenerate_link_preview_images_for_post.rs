//! Generates a preview image (page metadata image if the server prefers that, else browser-found main
//! image, else a page screenshot) for one post's link and adds it to the post, even if it already has generated
//! previews. May need a Chrome/Brave install (see
//! `logic::media::link_preview_generation::find_browser_executable`), so it's only shipped in the
//! preview_generator image.
//!
//! Usage: regenerate_link_preview_images_for_post <post id>
//! where the ID is either the integer DB ID (all digits) or the proto/string (base58) ID.

use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::logic::{generate_previews_for_post, link_preview_settings, LazyBrowser};
use crate::marshaling::*;
use crate::models::{Post, POST_COLUMNS};
use crate::object_storage_connection;
use crate::schema::posts;

/// `arg` is the post's ID, in either form.
pub async fn run(arg: &str, conn: &mut PgPooledConnection) {
    let post_id: i64 = match arg.parse::<i64>() {
        Ok(id) => id,
        Err(_) => arg.to_string().to_db_id().expect("Invalid Proto ID Format"),
    };

    let post = posts::table
        .filter(posts::id.eq(post_id))
        .select(POST_COLUMNS)
        .first::<Post>(conn)
        .expect("Post not found");
    if post.link.is_none() {
        panic!("Post {} has no link.", post_id);
    }

    let bucket = object_storage_connection::get_and_test_bucket()
        .await
        .expect("Failed to connect to object storage");
    // No cluster lock here (a deliberate one-off), and the browser only starts if the page's
    // metadata step is skipped or doesn't pan out.
    let mut browser = LazyBrowser::new(None);

    let settings = link_preview_settings(conn).expect("Failed to load server configuration");
    generate_previews_for_post(&post, settings.prefer_metadata, &mut browser, conn, &bucket)
        .await
        .expect("Failed to generate previews");
    browser.release().await;
    log::info!("Done: added generated previews to post {}.", post_id.to_proto_id());
}
