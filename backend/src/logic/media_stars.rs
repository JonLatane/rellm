//! Stars and saves on media (`StarMedia`, `SaveMedia`, `GetMediaStars`, `GetStarredMedia`, `GetSavedMedia`): `logic::stars` for media items. The
//! differences: one set of RPCs serves this server's items and other Rellm servers' alike (`MediaStarRequest.media_id` names either), only
//! accounts can star, and an item's own proto says nothing about its stars -- clients ask every server, the item's own included.

use std::collections::{HashMap, HashSet};

use tonic::{Code, Status};

use super::stars::{internal, starred_by_page, MARKS_PAGE_SIZE, MAX_FEDERATED_STARS};
use crate::db_connection::PgPooledConnection;
use crate::logic::public_string_visibilities;
use crate::marshaling::*;
use crate::models::{self, PostMark};
use crate::protos::*;

/// What a request's media ID names: one of this server's items, or one elsewhere.
enum AnyMediaId {
    Local(i64),
    Federated(String),
}

fn parse_any_media_id(raw: &str, own_hosts: &[String]) -> Result<AnyMediaId, Status> {
    let local = |id: &str| {
        id.to_string()
            .to_db_id()
            .map(AnyMediaId::Local)
            .map_err(|_| Status::new(Code::InvalidArgument, "invalid_federated_media_id"))
    };
    if !raw.contains('@') {
        return local(raw);
    }
    let id = FederatedMediaId::parse_or_err(raw)?;
    match id.is_on(own_hosts) {
        Some(media_id) => local(media_id),
        None => Ok(AnyMediaId::Federated(id.to_string())),
    }
}

/// `StarMedia`/`UnstarMedia`/`SaveMedia`/`UnsaveMedia`: puts `mark` on a media item for the user, or takes it off. As for posts, only an item of
/// this server that the user can see can be marked. Taking a mark off needs no such check, but then the answer doesn't say how many stars an
/// item the user can't see has.
pub fn mark_media(
    mark: PostMark,
    on: bool,
    request: MediaStarRequest,
    user: &models::User,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<MediaStars, Status> {
    let stars = match parse_any_media_id(&request.media_id, own_hosts)? {
        AnyMediaId::Local(id) => {
            let visible = !crate::rpcs::visible_media_ids(&Some(user), &[id], conn)?.is_empty();
            if on && !visible {
                return Err(Status::new(Code::NotFound, "media_not_found"));
            }
            models::set_media_mark(mark, on, user.id, id, conn).map_err(internal)?;
            let mut stars = load_local(&[id], &Some(user), conn)?.remove(&id).unwrap_or_default();
            if !visible {
                stars.star_count = 0;
            }
            Some(stars)
        }
        AnyMediaId::Federated(id) => {
            models::set_federated_media_mark(mark, on, user.id, &id, conn).map_err(internal)?;
            load_federated(std::slice::from_ref(&id), &Some(user), conn)?.remove(&id)
        }
    };
    Ok(stars.unwrap_or_default())
}

/// The stars of this server's items, zeroes included.
fn load_local(
    ids: &[i64],
    viewer: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<HashMap<i64, MediaStars>, Status> {
    let mut stars: HashMap<i64, MediaStars> =
        ids.iter().map(|id| (*id, MediaStars { media_id: id.to_proto_id(), ..Default::default() })).collect();
    if ids.is_empty() {
        return Ok(stars);
    }
    for (id, count) in models::get_media_star_counts(ids, conn).map_err(internal)? {
        stars.entry(id).or_default().star_count = count;
    }
    if let Some(viewer) = viewer {
        for (id, at) in models::get_media_marks(PostMark::Star, viewer.id, ids, conn).map_err(internal)? {
            stars.entry(id).or_default().current_user_starred_at = Some(at.to_proto());
        }
        for (id, at) in models::get_media_marks(PostMark::Save, viewer.id, ids, conn).map_err(internal)? {
            stars.entry(id).or_default().current_user_saved_at = Some(at.to_proto());
        }
    }
    Ok(stars)
}

/// The stars of items that live elsewhere, by canonical ID, zeroes included.
fn load_federated(
    ids: &[String],
    viewer: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<HashMap<String, MediaStars>, Status> {
    let mut stars: HashMap<String, MediaStars> =
        ids.iter().map(|id| (id.clone(), MediaStars { media_id: id.clone(), ..Default::default() })).collect();
    if ids.is_empty() {
        return Ok(stars);
    }
    for (id, count) in models::get_federated_media_star_counts(ids, conn).map_err(internal)? {
        stars.entry(id).or_default().star_count = count;
    }
    if let Some(viewer) = viewer {
        for (id, at) in models::get_federated_media_marks(PostMark::Star, viewer.id, ids, conn).map_err(internal)? {
            stars.entry(id).or_default().current_user_starred_at = Some(at.to_proto());
        }
        for (id, at) in models::get_federated_media_marks(PostMark::Save, viewer.id, ids, conn).map_err(internal)? {
            stars.entry(id).or_default().current_user_saved_at = Some(at.to_proto());
        }
    }
    Ok(stars)
}

/// `GetMediaStars`: see the RPC's documentation.
pub fn media_stars(
    request: GetMediaStarsRequest,
    viewer: &Option<&models::User>,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<GetMediaStarsResponse, Status> {
    if request.media_ids.len() > MAX_FEDERATED_STARS {
        return Err(Status::new(Code::InvalidArgument, "too_many_media_ids"));
    }
    // (One that isn't valid is left out: it must not cost the others of a client's batch their stars.)
    let ids: Vec<AnyMediaId> = request.media_ids.iter().filter_map(|raw| parse_any_media_id(raw, own_hosts).ok()).collect();
    let local_ids: Vec<i64> = ids.iter().filter_map(|id| if let AnyMediaId::Local(id) = id { Some(*id) } else { None }).collect();
    let federated_ids: Vec<String> =
        ids.iter().filter_map(|id| if let AnyMediaId::Federated(id) = id { Some(id.clone()) } else { None }).collect();
    let visible = crate::rpcs::visible_media_ids(viewer, &local_ids, conn)?;
    let local = load_local(&visible, viewer, conn)?;
    let federated = load_federated(&federated_ids, viewer, conn)?;

    let mut answered: HashSet<String> = HashSet::new();
    let stars: Vec<MediaStars> = ids
        .iter()
        .filter_map(|id| match id {
            AnyMediaId::Local(id) => local.get(id).cloned(),
            AnyMediaId::Federated(id) => federated.get(id).cloned(),
        })
        .filter(|stars| answered.insert(stars.media_id.clone()))
        .collect();

    let mut response = GetMediaStarsResponse { stars, ..Default::default() };
    if let ([id], 1) = (ids.as_slice(), request.media_ids.len()) {
        let visibilities = public_string_visibilities(viewer);
        let viewer_id = viewer.map(|u| u.id);
        // One more than a page: seeing it is how the response knows there is a next page.
        let (limit, offset) = (MARKS_PAGE_SIZE + 1, i64::from(request.page) * MARKS_PAGE_SIZE);
        let starrers = match id {
            AnyMediaId::Local(id) if visible.contains(id) => {
                models::get_media_starrers(*id, &visibilities, viewer_id, limit, offset, conn)
            }
            AnyMediaId::Local(_) => Ok(vec![]),
            AnyMediaId::Federated(id) => {
                models::get_federated_media_starrers(id, &visibilities, viewer_id, limit, offset, conn)
            }
        }
        .map_err(internal)?;
        let (people, has_next_page) = starred_by_page(starrers, conn);
        response.starred_by =
            people.into_iter().map(|(user, at)| MediaStar { user: Some(user), starred_at: Some(at) }).collect();
        response.has_next_page = has_next_page;
    }
    Ok(response)
}

/// A page of all the media the user put `mark` on, newest first, and whether another page follows.
pub fn marked_media(
    mark: PostMark,
    page: u32,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(Vec<MarkedMedia>, bool), Status> {
    let mut rows = models::get_user_media_marks(mark, user.id, MARKS_PAGE_SIZE + 1, i64::from(page) * MARKS_PAGE_SIZE, conn)
        .map_err(internal)?;
    let has_next_page = rows.len() as i64 > MARKS_PAGE_SIZE;
    rows.truncate(MARKS_PAGE_SIZE as usize);

    let ids: Vec<i64> = rows.iter().filter_map(|row| row.media_id).collect();
    let mut media: HashMap<String, Media> =
        crate::rpcs::get_visible_media(&Some(user), &ids, conn)?.into_iter().map(|media| (media.id.clone(), media)).collect();
    let marked = rows
        .into_iter()
        .map(|row| {
            let media_id = row.media_id.map(|id| id.to_proto_id()).or(row.federated_media_id).unwrap_or_default();
            MarkedMedia { media: media.remove(&media_id), media_id, marked_at: Some(row.created_at.to_precise_proto()) }
        })
        .collect();
    Ok((marked, has_next_page))
}
