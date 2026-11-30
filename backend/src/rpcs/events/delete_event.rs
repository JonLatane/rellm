use diesel::*;
use tonic::{Code, Status};

use crate::{
    db_connection::PgPooledConnection,
    models::{self, get_event},
    protos::*,
    rpcs::validate_permission,
    schema::{events, occasions, post_tags, posts},
};

use super::event_permissions::event_post_id;

pub fn delete_event(
    request: Event,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Event, Status> {
    let admin = validate_permission(&Some(current_user), Permission::Admin).is_ok();
    // let moderator = validate_permission(&Some(current_user), Permission::ModerateEvents).is_ok();

    let event = get_event(event_post_id(&request)?, &Some(current_user), conn)?;
    let event_post = posts::table
        .select(models::POST_COLUMNS)
        .filter(posts::id.eq(event.post_id))
        .first::<models::Post>(conn)
        .map_err(|_| Status::new(Code::NotFound, "event_post_not_found"))?;

    if event_post.user_id != Some(current_user.id) && !admin {
        return Err(Status::new(Code::PermissionDenied, "permission_denied"));
    }

    // Captured before the delete -- refresh the actual owner's counts, not necessarily
    // `current_user` (an admin can delete another user's event).
    let event_owner_id = event_post.user_id;

    let transaction_result: Result<(), diesel::result::Error> = conn
        .transaction::<(), diesel::result::Error, _>(|conn| {
            // The occasions' own posts, read before the `events` row (and with it the `occasions` rows) goes.
            let mut container_post_ids: Vec<i64> = occasions::table
                .filter(occasions::event_id.eq(event.post_id))
                .select(occasions::post_id)
                .load(conn)?;
            container_post_ids.push(event.post_id);

            diesel::delete(events::table)
                .filter(events::post_id.eq(event.post_id))
                .execute(conn)?;

            // The event's and its occasions' container posts keep their rows (ids, and replies hang off them) but are
            // soft-deleted exactly as `DeletePost` does it: anonymous, with no title, text, link or media, and no tags (the
            // tags' foreign-key cleanup only runs when a row goes). Takes the post-row locks before touching `post_tags`,
            // the same order `logic::tags::set_post_tags` uses, so a delete and a tag edit wait for each other.
            posts::table.select(posts::id).filter(posts::id.eq_any(&container_post_ids)).for_update().load::<i64>(conn)?;
            diesel::delete(post_tags::table.filter(post_tags::post_id.eq_any(&container_post_ids))).execute(conn)?;
            diesel::update(posts::table.filter(posts::id.eq_any(&container_post_ids)))
                .set((
                    posts::user_id.eq(None::<i64>),
                    posts::title.eq(None::<String>),
                    posts::content.eq(None::<String>),
                    posts::link.eq(None::<String>),
                    posts::media.eq(Vec::<Option<i64>>::new()),
                    posts::updated_at.eq(Some(std::time::SystemTime::now())),
                ))
                .execute(conn)?;

            if let Some(owner_id) = event_owner_id {
                crate::logic::update_event_counts(owner_id, conn)?;
            }
            Ok(())
        });

    if transaction_result.is_err() {
        return Err(Status::new(Code::Internal, "error_during_delete"));
    }

    Ok(request)
}
