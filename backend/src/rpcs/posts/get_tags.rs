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
    let mut rows = query
        .order((post_tags::created_at.desc(), post_tags::id.desc()))
        .limit(PAGE_SIZE + 1)
        .offset(request.page as i64 * PAGE_SIZE)
        .load::<models::PostTag>(conn)
        .map_err(|e| {
            log::error!("Error loading tags: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(tonic::Code::Internal, "internal_error")
        })?;
    // The extra row (`PAGE_SIZE + 1`) only says there is a next page.
    let has_next_page = rows.len() > PAGE_SIZE as usize;
    rows.truncate(PAGE_SIZE as usize);
    Ok(GetTagsResponse {
        tags: crate::logic::tags_with_posts(&rows, user, conn),
        has_next_page: Some(has_next_page),
    })
}
