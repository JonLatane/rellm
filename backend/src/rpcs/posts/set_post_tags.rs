use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;

/// `SetPostTags`: replaces the users tagged in a post or event -- see `logic::tags::set_post_tags` for the rules.
/// Returns the post as `GetPosts` would, for the caller.
pub fn set_post_tags(
    request: SetPostTagsRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Post, Status> {
    let post_id = request.post_id.to_db_id_or_err("post_id")?;
    let mut tagged = vec![];
    for id in &request.tagged_user_ids {
        tagged.push(id.to_db_id_or_err("tagged_user_ids")?);
    }
    let post = models::get_post(post_id, conn)?;
    crate::logic::set_post_tags(&post, user, &tagged, conn)?;
    // Only the post is logged (an id, like every RPC's own log line), nothing derived from who was tagged.
    log::info!("SetPostTags: post_id={}", post.id);
    super::get_posts(
        GetPostsRequest {
            post_id: Some(request.post_id),
            ..Default::default()
        },
        &Some(user),
        conn,
    )?
    .posts
    .into_iter()
    .next()
    .ok_or(Status::new(Code::NotFound, "post_not_found"))
}
