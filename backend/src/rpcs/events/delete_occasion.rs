use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::{occasions, posts};

use super::delete_removed_occasions::delete_occasions_and_refresh_counts;
use super::event_permissions::validate_event_edit_permission;

/// Deletes the one `Occasion` the request names (`post.id`; its own `Post` is left behind, as with
/// `DeleteRemovedOccasions`) and nothing else, then returns the event with the occasions that remain.
///
/// Unlike `DeleteRemovedOccasions`, which deletes every occasion *missing* from a list the client sends -- so a client that
/// can't see all of them (a private date owned by someone else, or more than `GetEvents` returns) deletes those too -- this
/// needs no list: whatever the caller can't see is untouched. `event_id`, when sent, must be the occasion's own event (a
/// stale or mixed-up pair is refused rather than trusted). Same permission as the other occasion edits: the event's owner,
/// or an `Admin`/`ModeratePosts`/`ModerateEvents`. Deleting the last occasion leaves an event `GetEvents` won't return,
/// exactly as `DeleteRemovedOccasions` does.
pub fn delete_occasion(
    request: Occasion,
    current_user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Event, Status> {
    let occasion_post_id = request
        .post
        .as_ref()
        .ok_or_else(|| Status::new(Code::InvalidArgument, "post_required"))?
        .id
        .to_db_id_or_err("post.id")?;

    let occasion = occasions::table
        .select(models::OCCASION_COLUMNS)
        .filter(occasions::post_id.eq(occasion_post_id))
        .first::<models::Occasion>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Failed to load occasion: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "failed_to_load_occasion")
        })?
        .ok_or_else(|| Status::new(Code::NotFound, "occasion_not_found"))?;

    if !request.event_id.is_empty() && request.event_id.to_db_id_or_err("event_id")? != occasion.event_id {
        return Err(Status::new(Code::InvalidArgument, "occasion_not_in_event"));
    }

    let event = models::get_event(occasion.event_id, &Some(current_user), conn)?;
    validate_event_edit_permission(&event, current_user, conn)?;

    // Whoever owns the occasion's own Post has their event count refreshed too (an admin deleting someone else's).
    let owner_ids: Vec<i64> = posts::table
        .select(posts::user_id)
        .filter(posts::id.eq(occasion_post_id))
        .first::<Option<i64>>(conn)
        .optional()
        .map_err(|_| Status::new(Code::Internal, "failed_to_load_occasion"))?
        .flatten()
        .into_iter()
        .collect();

    delete_occasions_and_refresh_counts(&[occasion_post_id], owner_ids, current_user, conn)?;

    Ok(super::get_events(
        GetEventsRequest {
            post_id: Some(event.post_id.to_proto_id()),
            ..Default::default()
        },
        &Some(current_user),
        conn,
    )?
    .events[0]
        .clone())
}
