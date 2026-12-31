//! Stars and saves (`StarPost`, `SavePost`, their `*FederatedPost` twins, `GetFederatedStars`, `GetStarredPosts`, `GetSavedPosts`).
//!
//! A *star* is public and counted. One made by an account is a row in `user_starred_posts` (this server's posts) or
//! `user_starred_federated_posts` (posts of other Rellm servers, Mastodon and Bluesky, named by `marshaling::FederatedPostId`); one made by nobody
//! in particular is only a number, `posts.unauthenticated_star_count`, which `PostSettings.unauthenticated_star_counts_enabled` can
//! switch off. A *save* is private and always an account's.

use std::collections::{HashMap, HashSet};
use std::time::SystemTime;

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::public_string_visibilities;
use crate::marshaling::*;
use crate::models::{self, PostMark};
use crate::protos::*;
use crate::schema::{posts, server_configurations};

/// The most posts one `GetFederatedStars` may ask about.
pub const MAX_FEDERATED_STARS: usize = 500;
/// A page of `GetFederatedStars.starred_by`, `GetStarredPosts` and `GetSavedPosts`.
pub const MARKS_PAGE_SIZE: i64 = 100;

pub(super) fn internal(e: diesel::result::Error) -> Status {
    log::error!("Stars: {:?}", crate::logic::log_redaction::safe_error(&e));
    Status::new(Code::Internal, "data_error")
}

/// `PostSettings.unauthenticated_star_counts_enabled`; on unless an admin turned it off.
pub fn unauthenticated_star_counts_enabled(conn: &mut PgPooledConnection) -> bool {
    server_configurations::table
        .filter(server_configurations::active.eq(true))
        .select(server_configurations::post_settings)
        .first::<serde_json::Value>(conn)
        .ok()
        .and_then(|settings| settings.get("unauthenticated_star_counts_enabled")?.as_bool())
        .unwrap_or(true)
}

/// Fills in what `ToProtoMarshalablePost` can't know (it has no viewer): each post's account stars and the viewer's own marks -- and
/// hides the unauthenticated count while the server doesn't count those. For every post in a response, replies included.
pub fn attach_stars(mut posts: Vec<&mut Post>, viewer: &Option<&models::User>, conn: &mut PgPooledConnection) {
    fn collect_ids(post: &Post, ids: &mut Vec<i64>) {
        ids.extend(post.id.to_db_id().ok());
        post.replies.iter().for_each(|reply| collect_ids(reply, ids));
    }
    let mut ids = vec![];
    posts.iter().for_each(|post| collect_ids(post, &mut ids));
    if ids.is_empty() {
        return;
    }
    let loaded = load_stars(&ids, viewer, conn).map_err(internal).unwrap_or_default();

    fn apply(post: &mut Post, loaded: &HashMap<i64, PostStars>) {
        if let Some(stars) = post.id.to_db_id().ok().and_then(|id| loaded.get(&id)) {
            post.authenticated_star_count = stars.authenticated;
            post.unauthenticated_star_count = stars.unauthenticated;
            post.current_user_starred_at = stars.starred_at.map(|t| t.to_proto());
            post.current_user_saved_at = stars.saved_at.map(|t| t.to_proto());
        }
        post.replies.iter_mut().for_each(|reply| apply(reply, loaded));
    }
    posts.iter_mut().for_each(|post| apply(post, &loaded));
}

/// The stars of one of this server's posts, as one viewer sees them.
#[derive(Debug, Default, Clone)]
struct PostStars {
    authenticated: i64,
    unauthenticated: i64,
    starred_at: Option<SystemTime>,
    saved_at: Option<SystemTime>,
}

fn load_stars(
    ids: &[i64],
    viewer: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> QueryResult<HashMap<i64, PostStars>> {
    let count_unauthenticated = unauthenticated_star_counts_enabled(conn);
    let mut stars: HashMap<i64, PostStars> = models::get_post_star_counts(ids, conn)?
        .into_iter()
        .map(|(id, authenticated, unauthenticated)| {
            let unauthenticated = if count_unauthenticated { unauthenticated } else { 0 };
            (id, PostStars { authenticated, unauthenticated, ..Default::default() })
        })
        .collect();
    if let Some(viewer) = viewer {
        for (id, at) in models::get_post_marks(PostMark::Star, viewer.id, ids, conn)? {
            stars.entry(id).or_default().starred_at = Some(at);
        }
        for (id, at) in models::get_post_marks(PostMark::Save, viewer.id, ids, conn)? {
            stars.entry(id).or_default().saved_at = Some(at);
        }
    }
    Ok(stars)
}

/// `StarPost`/`UnstarPost`/`SavePost`/`UnsavePost` for a signed-in user: puts `mark` on one of this server's posts, or takes it off.
/// Answers with the request's post and its fresh counts and marks.
///
/// Only a post the user can see can be marked. Taking a mark off needs no such check: a post that has since been hidden from the user
/// must still be removable from their lists. The answer then doesn't say how many stars it has.
pub fn mark_post(
    mark: PostMark,
    on: bool,
    mut post: Post,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<Post, Status> {
    let id = post.id.to_db_id_or_err("invalid_post_id")?;
    let visible = !crate::rpcs::visible_post_ids(&Some(user), &[id], conn)?.is_empty();
    if on && !visible {
        return Err(Status::new(Code::NotFound, "post_not_found"));
    }
    models::set_post_mark(mark, on, user.id, id, conn).map_err(internal)?;
    // The counts are the server's to say, not the request's, whether or not reading them works.
    clear_stars(&mut post);
    attach_own_stars(&mut post, &Some(user), conn);
    if !visible {
        clear_star_counts(&mut post);
    }
    Ok(post)
}

/// `StarPost`/`UnstarPost` for someone who isn't signed in: only the number changes, and only while the server counts such stars. How many
/// stars a post has is only said of one that everyone can see.
pub fn star_anonymously(starring: bool, mut post: Post, conn: &mut PgPooledConnection) -> Result<Post, Status> {
    let id = post.id.to_db_id_or_err("invalid_post_id")?;
    if unauthenticated_star_counts_enabled(conn) {
        let count = posts::unauthenticated_star_count;
        let changed = if starring {
            update(posts::table.find(id)).set(count.eq(count + 1)).execute(conn)
        } else {
            // One statement, so that two of these at once can't take the count below 0.
            update(posts::table.find(id)).filter(count.gt(0)).set(count.eq(count - 1)).execute(conn)
        };
        changed.map_err(internal)?;
    }
    clear_stars(&mut post);
    if !crate::rpcs::visible_post_ids(&None, &[id], conn)?.is_empty() {
        attach_own_stars(&mut post, &None, conn);
    }
    Ok(post)
}

/// `attach_stars` for a post that came with a request: not for the replies in it, which nobody has checked the viewer may see (they
/// go back without any stars).
fn attach_own_stars(post: &mut Post, viewer: &Option<&models::User>, conn: &mut PgPooledConnection) {
    let mut replies = std::mem::take(&mut post.replies);
    attach_stars(vec![post], viewer, conn);
    fn clear(replies: &mut [Post]) {
        for reply in replies {
            clear_stars(reply);
            clear(&mut reply.replies);
        }
    }
    clear(&mut replies);
    post.replies = replies;
}

fn clear_star_counts(post: &mut Post) {
    post.authenticated_star_count = 0;
    post.unauthenticated_star_count = 0;
}

fn clear_stars(post: &mut Post) {
    clear_star_counts(post);
    post.current_user_starred_at = None;
    post.current_user_saved_at = None;
}

/// The frontend hosts this server is known by, lower case: the one an admin configured, and the one this request was sent to.
/// A federated post ID naming one of them is a post of this server.
pub fn own_hosts(request_host: Option<&str>, conn: &mut PgPooledConnection) -> Vec<String> {
    let configured = crate::rpcs::get_server_configuration_proto(conn)
        .ok()
        .and_then(|c| c.external_cdn_config)
        .into_iter()
        .flat_map(|c| [c.frontend_host, c.backend_host]);
    configured.chain(request_host.map(str::to_string)).filter(|h| !h.is_empty()).map(|h| h.to_ascii_lowercase()).collect()
}

/// What a request's post ID names: one of this server's posts, or one elsewhere.
enum AnyPostId {
    Local(i64),
    Federated(FederatedPostId),
}

fn parse_any_post_id(raw: &str, own_hosts: &[String]) -> Result<AnyPostId, Status> {
    // Only a plain post ID has neither a host nor a URI scheme (see `FederatedPostRequest.post_id`).
    if !raw.contains('@') && !raw.starts_with("at://") {
        return raw
            .to_string()
            .to_db_id()
            .map(AnyPostId::Local)
            .map_err(|_| Status::new(Code::InvalidArgument, "invalid_federated_post_id"));
    }
    let id = FederatedPostId::parse_or_err(raw)?;
    match id.is_on(own_hosts) {
        Some(post_id) => Ok(AnyPostId::Local(post_id.to_string().to_db_id_or_err("post_id")?)),
        None => Ok(AnyPostId::Federated(id)),
    }
}

/// The four `*FederatedPost` RPCs: puts `mark` on a post of any network for the user, or takes it off.
pub fn mark_federated_post(
    mark: PostMark,
    on: bool,
    request: FederatedPostRequest,
    user: &models::User,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<FederatedPostStars, Status> {
    match parse_any_post_id(&request.post_id, own_hosts)? {
        AnyPostId::Local(id) => {
            let post = mark_post(mark, on, Post { id: id.to_proto_id(), ..Default::default() }, user, conn)?;
            Ok(FederatedPostStars {
                post_id: post.id,
                star_count: post.authenticated_star_count,
                unauthenticated_star_count: post.unauthenticated_star_count,
                current_user_starred_at: post.current_user_starred_at,
                current_user_saved_at: post.current_user_saved_at,
            })
        }
        AnyPostId::Federated(id) => {
            let id = id.to_string();
            models::set_federated_post_mark(mark, on, user.id, &id, conn).map_err(internal)?;
            let mut stars = load_federated_stars(std::slice::from_ref(&id), &Some(user), conn).map_err(internal)?;
            Ok(stars.remove(&id).unwrap_or_default())
        }
    }
}

/// The stars of posts that live elsewhere, by canonical ID, zeroes included.
fn load_federated_stars(
    ids: &[String],
    viewer: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> QueryResult<HashMap<String, FederatedPostStars>> {
    let mut stars: HashMap<String, FederatedPostStars> = ids
        .iter()
        .map(|id| (id.clone(), FederatedPostStars { post_id: id.clone(), ..Default::default() }))
        .collect();
    if ids.is_empty() {
        return Ok(stars);
    }
    for (id, count) in models::get_federated_post_star_counts(ids, conn)? {
        stars.entry(id).or_default().star_count = count;
    }
    if let Some(viewer) = viewer {
        for (id, at) in models::get_federated_post_marks(PostMark::Star, viewer.id, ids, conn)? {
            stars.entry(id).or_default().current_user_starred_at = Some(at.to_proto());
        }
        for (id, at) in models::get_federated_post_marks(PostMark::Save, viewer.id, ids, conn)? {
            stars.entry(id).or_default().current_user_saved_at = Some(at.to_proto());
        }
    }
    Ok(stars)
}

/// `GetFederatedStars`: see the RPC's documentation.
pub fn federated_stars(
    request: GetFederatedStarsRequest,
    viewer: &Option<&models::User>,
    own_hosts: &[String],
    conn: &mut PgPooledConnection,
) -> Result<GetFederatedStarsResponse, Status> {
    if request.post_ids.len() > MAX_FEDERATED_STARS {
        return Err(Status::new(Code::InvalidArgument, "too_many_post_ids"));
    }
    // (One that isn't valid is left out: it must not cost the others of a client's batch their stars.)
    let ids: Vec<AnyPostId> = request.post_ids.iter().filter_map(|raw| parse_any_post_id(raw, own_hosts).ok()).collect();

    let local_ids: Vec<i64> = ids.iter().filter_map(|id| if let AnyPostId::Local(id) = id { Some(*id) } else { None }).collect();
    let visible = crate::rpcs::visible_post_ids(viewer, &local_ids, conn)?;
    let local = if visible.is_empty() { HashMap::new() } else { load_stars(&visible, viewer, conn).map_err(internal)? };
    let federated_ids: Vec<String> =
        ids.iter().filter_map(|id| if let AnyPostId::Federated(id) = id { Some(id.to_string()) } else { None }).collect();
    let federated = load_federated_stars(&federated_ids, viewer, conn).map_err(internal)?;

    let mut answered: HashSet<String> = HashSet::new();
    let stars: Vec<FederatedPostStars> = ids
        .iter()
        .filter_map(|id| match id {
            AnyPostId::Local(id) => local.get(id).map(|stars| FederatedPostStars {
                post_id: id.to_proto_id(),
                star_count: stars.authenticated,
                unauthenticated_star_count: stars.unauthenticated,
                current_user_starred_at: stars.starred_at.map(|t| t.to_proto()),
                current_user_saved_at: stars.saved_at.map(|t| t.to_proto()),
            }),
            AnyPostId::Federated(id) => federated.get(&id.to_string()).cloned(),
        })
        .filter(|stars| answered.insert(stars.post_id.clone()))
        .collect();

    let mut response = GetFederatedStarsResponse { stars, ..Default::default() };
    if let ([id], 1) = (ids.as_slice(), request.post_ids.len()) {
        let visibilities = public_string_visibilities(viewer);
        let viewer_id = viewer.map(|u| u.id);
        // One more than a page: seeing it is how the response knows there is a next page.
        let (limit, offset) = (MARKS_PAGE_SIZE + 1, i64::from(request.page) * MARKS_PAGE_SIZE);
        let starrers = match id {
            AnyPostId::Local(id) if visible.contains(id) => {
                models::get_post_starrers(*id, &visibilities, viewer_id, limit, offset, conn)
            }
            AnyPostId::Local(_) => Ok(vec![]),
            AnyPostId::Federated(id) => {
                models::get_federated_post_starrers(&id.to_string(), &visibilities, viewer_id, limit, offset, conn)
            }
        }
        .map_err(internal)?;
        let (people, has_next_page) = starred_by_page(starrers, conn);
        response.starred_by =
            people.into_iter().map(|(user, at)| PostStar { user: Some(user), starred_at: Some(at) }).collect();
        response.has_next_page = has_next_page;
    }
    Ok(response)
}

/// Who the `(user id, when)`s of a "starred by" page are, avatars included, and whether another page follows: `starrers` was read with one
/// more than a page.
pub(super) fn starred_by_page(
    mut starrers: Vec<(i64, SystemTime)>,
    conn: &mut PgPooledConnection,
) -> (Vec<(Author, prost_wkt_types::Timestamp)>, bool) {
    let has_next_page = starrers.len() as i64 > MARKS_PAGE_SIZE;
    starrers.truncate(MARKS_PAGE_SIZE as usize);
    let authors = models::get_authors(&starrers.iter().map(|(id, _)| *id).collect::<Vec<i64>>(), conn);
    let media = load_media_lookup(authors.iter().filter_map(|a| a.avatar_media_id).collect(), conn);
    let by_id: HashMap<i64, &models::Author> = authors.iter().map(|a| (a.id, a)).collect();
    let people = starrers
        .into_iter()
        .filter_map(|(id, at)| Some((by_id.get(&id)?.to_proto(media.as_ref()), at.to_proto())))
        .collect();
    (people, has_next_page)
}

/// A page of everything the user put `mark` on, newest first, and whether another page follows.
pub fn marked_posts(
    mark: PostMark,
    page: u32,
    user: &models::User,
    conn: &mut PgPooledConnection,
) -> Result<(Vec<MarkedPost>, bool), Status> {
    let mut rows = models::get_user_marks(mark, user.id, MARKS_PAGE_SIZE + 1, i64::from(page) * MARKS_PAGE_SIZE, conn)
        .map_err(internal)?;
    let has_next_page = rows.len() as i64 > MARKS_PAGE_SIZE;
    rows.truncate(MARKS_PAGE_SIZE as usize);

    let ids: Vec<i64> = rows.iter().filter_map(|row| row.post_id).collect();
    let mut posts: HashMap<String, Post> =
        crate::rpcs::get_visible_posts(&Some(user), &ids, conn)?.into_iter().map(|post| (post.id.clone(), post)).collect();
    let marked = rows
        .into_iter()
        .map(|row| {
            let post_id = row.post_id.map(|id| id.to_proto_id()).or(row.federated_post_id).unwrap_or_default();
            MarkedPost { post: posts.remove(&post_id), post_id, marked_at: Some(row.created_at.to_precise_proto()) }
        })
        .collect();
    Ok((marked, has_next_page))
}
