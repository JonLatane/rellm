use diesel::*;
use tonic::Status;

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::post_tags;

const PAGE_SIZE: i64 = 50;

/// `GetTags`: the current user's own tags (posts and events they're tagged in), newest first, each with the post when the
/// user can see it.
pub fn get_tags(
    request: GetTagsRequest,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<GetTagsResponse, Status> {
    let mut query = post_tags::table
        .filter(post_tags::tagged_user_id.eq(user.id))
        .into_boxed();
    if let Some(moderation) = request.moderation {
        // `moderation` is an arbitrary integer off the wire: convert it with the checked `TryFrom` (the
        // `ToProtoModeration for i32` transmutes) and only accept what a tag can actually be.
        match Moderation::try_from(moderation) {
            Ok(m @ (Moderation::Pending | Moderation::Approved | Moderation::Rejected)) => {
                query = query.filter(post_tags::moderation.eq(m.to_string_moderation()));
            }
            _ => return Err(Status::new(tonic::Code::InvalidArgument, "invalid_moderation")),
        }
    }
    let rows = query
        .order((post_tags::created_at.desc(), post_tags::id.desc()))
        .limit(PAGE_SIZE)
        .offset(request.page as i64 * PAGE_SIZE)
        .load::<models::PostTag>(conn)
        .map_err(|e| {
            log::error!("Error loading tags: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(tonic::Code::Internal, "internal_error")
        })?;
    let mut tags = crate::logic::tags_to_protos(&rows, conn);
    for tag in tags.iter_mut() {
        tag.post = super::get_posts(
            GetPostsRequest {
                post_id: Some(tag.post_id.clone()),
                ..Default::default()
            },
            &Some(user),
            conn,
        )
        .ok()
        .and_then(|r| r.posts.into_iter().next());
    }
    Ok(GetTagsResponse { tags })
}
