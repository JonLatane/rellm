use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::post_tags;

/// `UpdateTag`: the tagged user approves or rejects a tag of themself. A rejected tag stays on record (hidden), so the
/// post's author can't simply re-tag them; the user can approve it again later.
pub fn update_tag(
    request: Tag,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Tag, Status> {
    let post_id = request.post_id.to_db_id_or_err("post_id")?;
    let tagged_user_id = request
        .tagged_user
        .as_ref()
        .map(|a| a.user_id.to_db_id_or_err("tagged_user"))
        .transpose()?
        .unwrap_or(user.id);
    if tagged_user_id != user.id {
        return Err(Status::new(Code::PermissionDenied, "not_tagged_user"));
    }
    let moderation = match request.moderation() {
        m @ (Moderation::Approved | Moderation::Rejected) => m,
        _ => return Err(Status::new(Code::InvalidArgument, "invalid_moderation")),
    };
    let row = update(
        post_tags::table
            .filter(post_tags::post_id.eq(post_id))
            .filter(post_tags::tagged_user_id.eq(user.id)),
    )
    .set((
        post_tags::moderation.eq(moderation.to_string_moderation()),
        post_tags::updated_at.eq(std::time::SystemTime::now()),
    ))
    .get_result::<models::PostTag>(conn)
    .map_err(|e| match e {
        result::Error::NotFound => Status::new(Code::NotFound, "tag_not_found"),
        e => {
            log::error!("Error updating tag: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "internal_error")
        }
    })?;
    log::info!("UpdateTag: post_id={} user_id={} moderation={:?}", post_id, user.id, moderation);
    crate::logic::tags_to_protos(&[row], conn)
        .into_iter()
        .next()
        .ok_or(Status::new(Code::NotFound, "tag_not_found"))
}
