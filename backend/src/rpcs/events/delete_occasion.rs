use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::schema::{occasions, posts};

use super::delete_removed_occasions::delete_occasions_and_refresh_counts;
use super::event_permissions::validate_event_edit_permission;

/// A `Status` that can leave `Connection::transaction` (which needs `From<diesel::result::Error>`).
struct TxError(Status);

impl From<diesel::result::Error> for TxError {
    fn from(e: diesel::result::Error) -> Self {
        log::error!("Failed to delete the occasion: {:?}", crate::logic::log_redaction::safe_error(&e));
        TxError(Status::new(Code::Internal, "failed_to_delete_occasions"))
    }
}

/// Deletes the one `Occasion` the request names (`post.id`; its own `Post` is left behind, as with
/// `DeleteRemovedOccasions`) and nothing else, then returns the event with the occasions that remain.
///
/// Unlike `DeleteRemovedOccasions`, which deletes every occasion *missing* from a list the client sends -- so a client that
/// can't see all of them (a private date owned by someone else, or more than `GetEvents` returns) deletes those too -- this
/// needs no list: whatever the caller can't see is untouched. `event_id`, when sent, must be the occasion's own event (a
/// stale or mixed-up pair is refused rather than trusted). Same permission as the other occasion edits: the event's owner,
/// or an `Admin`/`ModeratePosts`/`ModerateEvents`. Deleting the last occasion leaves an event `GetEvents` won't return,
/// exactly as `DeleteRemovedOccasions` does -- the reply is then just the event's id with no `occasions`.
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

    // Permission first: whether this date belongs to the event the caller named is only told to someone who may edit it
    // (otherwise a mismatch vs. a match would reveal which event a private date hangs off).
    let event = models::get_event(occasion.event_id, &Some(current_user), conn)?;
    validate_event_edit_permission(&event, current_user, conn)?;

    if !request.event_id.is_empty() && request.event_id.to_db_id_or_err("event_id")? != occasion.event_id {
        return Err(Status::new(Code::InvalidArgument, "occasion_not_in_event"));
    }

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

    // The row and the counts change together or not at all.
    conn.transaction::<(), TxError, _>(|conn| {
        delete_occasions_and_refresh_counts(&[occasion_post_id], owner_ids, current_user, conn).map_err(TxError)
    })
    .map_err(|e| e.0)?;

    // The date is gone whatever happens below: an event with nothing left that the caller can see (its last date, or only
    // other people's private ones) simply isn't returned by `GetEvents`, and that is not a failed delete.
    let remaining = super::get_events(
        GetEventsRequest {
            post_id: Some(event.post_id.to_proto_id()),
            ..Default::default()
        },
        &Some(current_user),
        conn,
    )
    .ok()
    .and_then(|response| response.events.into_iter().next());
    Ok(remaining.unwrap_or_else(|| Event {
        post: Some(Post {
            id: event.post_id.to_proto_id(),
            ..Default::default()
        }),
        ..Default::default()
    }))
}
