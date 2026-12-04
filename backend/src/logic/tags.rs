//! User tagging in Posts and Events (`Tag` in posts.proto): who may tag whom, how a new tag is moderated, and which tags a
//! viewer gets to see. Tags live in `post_tags`; an Event is tagged through its own post.

use std::collections::{HashMap, HashSet};

use diesel::*;
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::marshaling::*;
use crate::models;
use crate::protos::*;
use crate::rpcs::validate_permission;
use crate::schema::{follows, post_tags, posts, users};

/// The most users a single post can have tagged.
pub const MAX_TAGS_PER_POST: usize = 25;

/// Whether `a` and `b` are friends: a passing `Follow` each way (the same definition as `get_users::get_friends`).
pub fn are_friends(a: i64, b: i64, conn: &mut PgPooledConnection) -> QueryResult<bool> {
    let count: i64 = follows::table
        .filter(
            follows::user_id
                .eq(a)
                .and(follows::target_user_id.eq(b))
                .or(follows::user_id.eq(b).and(follows::target_user_id.eq(a))),
        )
        .filter(follows::target_user_moderation.eq_any(crate::rpcs::validations::PASSING_MODERATIONS))
        .count()
        .get_result(conn)?;
    Ok(count == 2)
}

/// The moderation a tag of `tagged_user_id` gets when `tagger_id` (a post's author) adds it: `APPROVED` for a friend who
/// allows it with `friend_tag_moderation`; `PENDING` for everyone else. (An author can't tag themself -- see
/// `reject_self_tag` -- so that case never gets here.)
pub fn initial_tag_moderation(
    tagger_id: Option<i64>,
    tagged_user_id: i64,
    friend_setting: Option<&String>,
    conn: &mut PgPooledConnection,
) -> QueryResult<Moderation> {
    let Some(tagger_id) = tagger_id else {
        return Ok(Moderation::Pending);
    };
    let friends_need_approval = friend_setting
        .map(|s| s != &Moderation::Unmoderated.to_string_moderation())
        .unwrap_or(true);
    if !friends_need_approval && are_friends(tagger_id, tagged_user_id, conn)? {
        return Ok(Moderation::Approved);
    }
    Ok(Moderation::Pending)
}

/// Parses the proto IDs of users to tag, for `CreatePost`/`CreateEvent` (checked *before* anything is created, so a bad tag
/// can't leave a half-made post): at most `MAX_TAGS_PER_POST`, each an existing user. Returns the distinct DB IDs.
pub fn validate_tagged_users(
    tagged_user_ids: &[String],
    author_id: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<i64>, Status> {
    let mut ids: Vec<i64> = vec![];
    for id in tagged_user_ids {
        let id = id.to_db_id_or_err("tags")?;
        if !ids.contains(&id) {
            ids.push(id);
        }
    }
    if ids.len() > MAX_TAGS_PER_POST {
        return Err(Status::new(Code::InvalidArgument, "too_many_tags"));
    }
    reject_self_tag(Some(author_id), &ids)?;
    let existing: i64 = users::table
        .filter(users::id.eq_any(&ids))
        .count()
        .get_result(conn)
        .map_err(|_| Status::new(Code::Internal, "internal_error"))?;
    if existing as usize != ids.len() {
        return Err(Status::new(Code::NotFound, "tagged_user_not_found"));
    }
    Ok(ids)
}

/// An author can't tag themself: they're already named on the post. Refuses a tag list that includes `author_id`.
fn reject_self_tag(author_id: Option<i64>, tagged_user_ids: &[i64]) -> Result<(), Status> {
    if author_id.is_some_and(|author| tagged_user_ids.contains(&author)) {
        return Err(Status::new(Code::InvalidArgument, "cannot_tag_self"));
    }
    Ok(())
}

/// The proto IDs of the users a `CreatePost`/`CreateEvent` request's `tags` name.
pub fn requested_tag_user_ids(tags: &[Tag]) -> Vec<String> {
    tags.iter()
        .filter_map(|t| t.tagged_user.as_ref().map(|a| a.user_id.clone()))
        .collect()
}

/// Replaces the users tagged in `post` with `tagged_user_ids` on behalf of `actor` (the post's author, or an Admin). Existing
/// tags keep their moderation (including hidden `REJECTED` ones, which are never removed or re-tagged); tags for users no
/// longer listed are deleted; new ones get `initial_tag_moderation`.
pub fn set_post_tags(
    post: &models::Post,
    actor: &models::User,
    tagged_user_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<(), Status> {
    let is_admin = validate_permission(&Some(actor), Permission::Admin).is_ok();
    if post.user_id != Some(actor.id) && !is_admin {
        return Err(Status::new(Code::PermissionDenied, "not_post_author"));
    }
    if ![PostContext::Post, PostContext::Event]
        .iter()
        .any(|c| c.to_string_post_context() == post.context)
    {
        return Err(Status::new(Code::InvalidArgument, "tags_not_supported_for_context"));
    }
    let mut wanted: Vec<i64> = vec![];
    for id in tagged_user_ids {
        if !wanted.contains(id) {
            wanted.push(*id);
        }
    }
    if wanted.len() > MAX_TAGS_PER_POST {
        return Err(Status::new(Code::InvalidArgument, "too_many_tags"));
    }
    reject_self_tag(post.user_id, &wanted)?;
    let internal = |e: diesel::result::Error| {
        log::error!("Error setting post tags: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "internal_error")
    };
    // Each tagged user's `friend_tag_moderation`; a user missing from the result doesn't exist.
    let friend_settings: HashMap<i64, String> = users::table
        .select((users::id, users::friend_tag_moderation))
        .filter(users::id.eq_any(&wanted))
        .load::<(i64, String)>(conn)
        .map_err(internal)?
        .into_iter()
        .collect();
    if wanted.iter().any(|id| !friend_settings.contains_key(id)) {
        return Err(Status::new(Code::NotFound, "tagged_user_not_found"));
    }

    conn.transaction::<(), diesel::result::Error, _>(|conn| {
        // Edits of one post's tags run one at a time: the row lock makes a concurrent replacement wait, then read
        // what this one wrote -- so two edits can't each add `MAX_TAGS_PER_POST` users, and the stale-tag
        // delete below acts on current rows.
        posts::table.select(posts::id).find(post.id).for_update().first::<i64>(conn)?;
        let existing = models::get_post_tags(&[post.id], conn)?;
        let rejected = Moderation::Rejected.to_string_moderation();
        let stale: Vec<i64> = existing
            .iter()
            .filter(|t| t.moderation != rejected && !wanted.contains(&t.tagged_user_id))
            .map(|t| t.id)
            .collect();
        // Re-checks `moderation` in the delete itself: a tagged user may have rejected between the read above and
        // here (a rejection doesn't take the post lock), and that must not be erased.
        delete(
            post_tags::table
                .filter(post_tags::id.eq_any(stale))
                .filter(post_tags::moderation.ne(rejected.clone())),
        )
        .execute(conn)?;
        for tagged_user_id in &wanted {
            if existing.iter().any(|t| t.tagged_user_id == *tagged_user_id) {
                continue;
            }
            let moderation =
                initial_tag_moderation(post.user_id, *tagged_user_id, friend_settings.get(tagged_user_id), conn)?;
            insert_into(post_tags::table)
                .values(&models::NewPostTag {
                    post_id: post.id,
                    tagged_user_id: *tagged_user_id,
                    tagged_by_user_id: Some(actor.id),
                    moderation: moderation.to_string_moderation(),
                })
                .on_conflict_do_nothing()
                .execute(conn)?;
        }
        Ok(())
    })
    .map_err(internal)
}

/// Whether `viewer` may see `tag` on a post by `post_author_id`: everyone sees `APPROVED` tags; a `PENDING` one is also for the
/// post's author (and Admins) and the tagged user; a `REJECTED` one is only for the tagged user.
fn tag_visible_to(
    tag: &models::PostTag,
    post_author_id: Option<i64>,
    viewer_id: Option<i64>,
    viewer_is_admin: bool,
) -> bool {
    let is_tagged_user = viewer_id == Some(tag.tagged_user_id);
    match tag.moderation.to_proto_moderation() {
        Some(Moderation::Approved) | Some(Moderation::Unmoderated) => true,
        Some(Moderation::Pending) => {
            is_tagged_user || viewer_is_admin || (viewer_id.is_some() && viewer_id == post_author_id)
        }
        _ => is_tagged_user,
    }
}

/// Converts `tags` to protos, loading their authors and avatars.
pub fn tags_to_protos(tags: &[models::PostTag], conn: &mut PgPooledConnection) -> Vec<Tag> {
    let user_ids: Vec<i64> = tags
        .iter()
        .flat_map(|t| std::iter::once(t.tagged_user_id).chain(t.tagged_by_user_id))
        .collect::<HashSet<i64>>()
        .into_iter()
        .collect();
    let authors: HashMap<i64, models::Author> = models::get_authors(&user_ids, conn)
        .into_iter()
        .map(|a| (a.id, a))
        .collect();
    let media_ids: Vec<i64> = authors.values().filter_map(|a| a.avatar_media_id).collect();
    let media = load_media_lookup(media_ids, conn);
    tags.iter()
        .filter_map(|tag| {
            let tagged_user = authors.get(&tag.tagged_user_id)?;
            Some(Tag {
                post_id: tag.post_id.to_proto_id(),
                tagged_user: Some(tagged_user.to_proto(media.as_ref())),
                tagged_by: tag
                    .tagged_by_user_id
                    .and_then(|id| authors.get(&id))
                    .map(|a| a.to_proto(media.as_ref())),
                moderation: tag.moderation.to_proto_moderation().unwrap_or(Moderation::Pending) as i32,
                created_at: Some(tag.created_at.to_proto()),
                post: None,
            })
        })
        .collect()
}

/// `tags_to_protos`, plus each tagged post as `user` (the tagged user) may see it -- what `GetTags` and the Inbox return, so the
/// user can decide whether to approve the tag. `post` stays unset for a post they can't see.
pub fn tags_with_posts(tags: &[models::PostTag], user: &models::User, conn: &mut PgPooledConnection) -> Vec<Tag> {
    let mut protos = tags_to_protos(tags, conn);
    for tag in protos.iter_mut() {
        tag.post = crate::rpcs::get_posts(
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
    protos
}

/// The most `PENDING` tags, and the most other (approved/rejected) tags, an Inbox snapshot carries -- see `Inbox.tags`.
pub const INBOX_PENDING_TAGS: i64 = 100;
pub const INBOX_OTHER_TAGS: i64 = 50;

/// `Inbox.tags`: every `PENDING` tag of `user` (up to `INBOX_PENDING_TAGS`) plus their most recent others (up to
/// `INBOX_OTHER_TAGS`), newest first, with their posts.
pub fn inbox_tags(user: &models::User, conn: &mut PgPooledConnection) -> Result<Vec<Tag>, Status> {
    let internal = |e: diesel::result::Error| {
        log::error!("Error loading inbox tags: {:?}", crate::logic::log_redaction::safe_error(&e));
        Status::new(Code::Internal, "internal_error")
    };
    let pending = Moderation::Pending.to_string_moderation();
    let mut rows = post_tags::table
        .filter(post_tags::tagged_user_id.eq(user.id))
        .filter(post_tags::moderation.eq(&pending))
        .order((post_tags::created_at.desc(), post_tags::id.desc()))
        .limit(INBOX_PENDING_TAGS)
        .load::<models::PostTag>(conn)
        .map_err(internal)?;
    rows.extend(
        post_tags::table
            .filter(post_tags::tagged_user_id.eq(user.id))
            .filter(post_tags::moderation.ne(&pending))
            .order((post_tags::created_at.desc(), post_tags::id.desc()))
            .limit(INBOX_OTHER_TAGS)
            .load::<models::PostTag>(conn)
            .map_err(internal)?,
    );
    rows.sort_by(|a, b| (b.created_at, b.id).cmp(&(a.created_at, a.id)));
    Ok(tags_with_posts(&rows, user, conn))
}

/// Whether a snapshot taken just before `changed_tags` tag changes (distinct tags, as a stream coalesces them) may have left some of
/// `user`'s pending tags out (the oldest, past `INBOX_PENDING_TAGS`), which deciding the newest ones makes room for: a stream sends a
/// fresh snapshot after such a batch. Each change moves the pending count by at most one, so before the batch there were at most
/// `pending now + changed_tags`; more than `INBOX_PENDING_TAGS` means some were out.
pub fn pending_tags_may_have_overflowed(
    user: &models::User,
    changed_tags: i64,
    conn: &mut PgPooledConnection,
) -> Result<bool, Status> {
    let ids = post_tags::table
        .filter(post_tags::tagged_user_id.eq(user.id))
        .filter(post_tags::moderation.eq(Moderation::Pending.to_string_moderation()))
        .select(post_tags::id)
        .limit(INBOX_PENDING_TAGS)
        .load::<i64>(conn)
        .map_err(|e| {
            log::error!("Error counting pending tags: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "internal_error")
        })?;
    Ok(ids.len() as i64 + changed_tags > INBOX_PENDING_TAGS)
}

/// `user`'s own tag on `post_id`, with its post, as the Inbox sends it after a change -- `None` if they have no such tag (any more).
pub fn inbox_tag(post_id: i64, user: &models::User, conn: &mut PgPooledConnection) -> Result<Option<Tag>, Status> {
    let row = post_tags::table
        .filter(post_tags::tagged_user_id.eq(user.id))
        .filter(post_tags::post_id.eq(post_id))
        .first::<models::PostTag>(conn)
        .optional()
        .map_err(|e| {
            log::error!("Error loading inbox tag: {:?}", crate::logic::log_redaction::safe_error(&e));
            Status::new(Code::Internal, "internal_error")
        })?;
    Ok(row.and_then(|row| tags_with_posts(&[row], user, conn).into_iter().next()))
}

/// Fills in `tags` on `posts` (top-level posts and events' posts) with the tags `viewer` may see.
pub fn attach_tags(posts: Vec<&mut Post>, viewer: &Option<&models::User>, conn: &mut PgPooledConnection) {
    let post_ids: Vec<i64> = posts.iter().filter_map(|p| p.id.to_db_id().ok()).collect();
    let all_tags = match models::get_post_tags(&post_ids, conn) {
        Ok(tags) => tags,
        Err(e) => {
            log::error!("Error loading post tags: {:?}", crate::logic::log_redaction::safe_error(&e));
            return;
        }
    };
    if all_tags.is_empty() {
        return;
    }
    let viewer_id = viewer.map(|u| u.id);
    let viewer_is_admin = validate_permission(viewer, Permission::Admin).is_ok();
    let mut by_post: HashMap<i64, Vec<models::PostTag>> = HashMap::new();
    for tag in all_tags {
        by_post.entry(tag.post_id).or_default().push(tag);
    }
    let post_authors: Vec<Option<i64>> = posts
        .iter()
        .map(|p| p.author.as_ref().and_then(|a| a.user_id.to_db_id().ok()))
        .collect();
    // What each post's viewer may see, gathered first so all of it converts (authors, avatars) in one batch.
    let mut visible: Vec<models::PostTag> = vec![];
    let mut seen: HashSet<i64> = HashSet::new();
    for (post, post_author_id) in posts.iter().zip(&post_authors) {
        let Ok(post_id) = post.id.to_db_id() else { continue };
        if !seen.insert(post_id) {
            continue;
        }
        if let Some(tags) = by_post.get(&post_id) {
            visible.extend(
                tags.iter()
                    .filter(|t| tag_visible_to(t, *post_author_id, viewer_id, viewer_is_admin))
                    .cloned(),
            );
        }
    }
    let mut protos_by_post: HashMap<String, Vec<Tag>> = HashMap::new();
    for tag in tags_to_protos(&visible, conn) {
        protos_by_post.entry(tag.post_id.clone()).or_default().push(tag);
    }
    for post in posts {
        if let Some(tags) = protos_by_post.get(&post.id) {
            post.tags = tags.clone();
        }
    }
}
