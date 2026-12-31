use std::collections::HashMap;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use diesel::dsl::sql;
use diesel::sql_types::Double;
use diesel::*;
use diesel_full_text_search::{
    configuration::TsConfigurationByName, to_tsquery_with_search_config, ts_rank_cd,
    TsVectorExtensions,
};
use tonic::{Code, Status};

use crate::db_connection::PgPooledConnection;
use crate::logic::*;
use crate::logic::embeddings;
use crate::marshaling::*;
use crate::models;
use crate::models::get_group;
use crate::models::get_membership;
use crate::protos::*;
use crate::rpcs::validate_group_permission;
use crate::schema::{follows, group_posts, memberships, posts, users};

use crate::rpcs::validations::PASSING_MODERATIONS;

// The Elm client (`rellmPageSize` in `Components.Pages.PostsPage`) reads a response shorter than this as the
// last page, so changing it means changing that too.
pub const PAGE_SIZE: i64 = 200;

// The most search matches `get_search_posts` ranks per request (and so the deepest `page` a search can
// page through: `SEARCH_CANDIDATE_LIMIT / PAGE_SIZE` pages). The candidate ids are resolved by an
// unordered subquery before ranking (see there), so this bounds the cost of a very broad prefix term
// while still reaching well past the first page.
const SEARCH_CANDIDATE_LIMIT: i64 = 5000;

// Every paged listing ends its ORDER BY with `posts::id`: posts created together (a feed import, one
// transaction) share a `sort_published_at`, and without a total order Postgres may sort those ties
// differently for each `OFFSET`, so a page could repeat posts or skip them.
//
// How many rows to skip for `GetPostsRequest.page` (0-based; `PAGE_SIZE` rows each) -- applied by every
// feed-style listing so a client can keep scrolling past the first `PAGE_SIZE` posts.
fn page_offset(request: &GetPostsRequest) -> i64 {
    i64::from(request.page) * PAGE_SIZE
}

// The cutoff every listing branch (other than a single `post_id`/its replies) filters
// `posts::sort_published_at` against, per `GetPostsRequest.published_or_created_before`'s own
// doc comment -- `None` when unset, applying no cutoff. Cheap everywhere except
// `get_search_posts`: every other branch already orders by (and, per
// `2026-07-27-215959_add_sort_published_at_to_posts`, is indexed on) this exact column, so the
// filter rides the same index scan the ordering already needs; search instead resolves matches
// via its own GIN index on `search_text` first, so this filter there is a plain (still
// correct, just not index-assisted) predicate over that already-narrow candidate set.
fn published_or_created_before(request: &GetPostsRequest) -> Option<std::time::SystemTime> {
    request
        .published_or_created_before
        .as_ref()
        .map(|ts| ts.to_db())
}

// `GetPostsRequest.excluded_author_user_ids` as DB ids -- every feed-style listing below filters
// these authors out via `exclude_authors!`. Resolved up front so a malformed id is rejected the
// same way (`InvalidArgument`) whichever listing type the request lands on.
/// Which authors a feed-style listing may show: never `excluded`, and -- for a Rellm Subdomain
/// (`logic::subdomains`) -- only `only`. `only: None` means no restriction.
#[derive(Clone, Debug, Default)]
pub struct AuthorScope {
    pub excluded: Vec<i64>,
    pub only: Option<crate::logic::subdomains::AuthorSet>,
}

fn author_scope(request: &GetPostsRequest, only: &Option<crate::logic::subdomains::AuthorSet>) -> Result<AuthorScope, Status> {
    Ok(AuthorScope { excluded: excluded_author_db_ids(request)?, only: only.clone() })
}

fn excluded_author_db_ids(request: &GetPostsRequest) -> Result<Vec<i64>, Status> {
    request
        .excluded_author_user_ids
        .iter()
        .map(|id| id.to_db_id_or_err("excluded_author_user_ids"))
        .collect()
}

// Filters a `posts`-based query to authors not in `$excluded` (a `&[i64]`/`Vec<i64>` from
// `excluded_author_db_ids`). A no-op (`!= ALL('{}')` is true) when empty, so callers needn't branch
// -- and, since it's the same expression either way, it works on boxed and unboxed queries alike.
// Posts with no author at all are always kept, rather than dropped by SQL's NULL semantics.
macro_rules! exclude_authors {
    ($excluded:expr) => {
        posts::user_id
            .is_null()
            .or(posts::user_id.ne_all($excluded.excluded.to_vec()))
            // A subdomain's feed only ever shows its `only` authors (see `AuthorScope`) -- `true` otherwise.
            .and(
                // SQL *text*, not a bind parameter: with no subdomain scope (every normal request) it is the literal
                // `TRUE`, which Postgres folds away at plan time, so ordinary feeds plan exactly as they did before.
                // On a subdomain it is the owner-and-sharers condition with its `follows` subqueries.
                diesel::dsl::sql::<diesel::sql_types::Bool>(
                    &$excluded.only.as_ref().map_or("TRUE".to_string(), |set| set.sql_condition("posts.user_id")),
                ),
            )
    };
}

pub fn get_posts(
    request: GetPostsRequest,
    user: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<GetPostsResponse, Status> {
    get_posts_scoped(request, user, &None, conn)
}

/// `get_posts`, limited to the authors `only` (a Rellm Subdomain's visible authors) when set.
pub fn get_posts_scoped(
    request: GetPostsRequest,
    user: &Option<&models::User>,
    only: &Option<crate::logic::subdomains::AuthorSet>,
    conn: &mut PgPooledConnection,
) -> Result<GetPostsResponse, Status> {
    // Times each step of a search (one summary line when it ends, after the response is built): see
    // `logic::embeddings::search_timing`.
    let _timer = (request.post_id.is_none() && request.listing_type() == PostListingType::TextSearch)
        .then(|| embeddings::search_timing::begin(embeddings::EmbeddingKind::Post));
    let cutoff = published_or_created_before(&request);
    let excluded = author_scope(&request, only)?;
    let offset = page_offset(&request);
    // Every paged listing below fetches `PAGE_SIZE + 1` rows: the extra one only says there is a next page (it is dropped
    // before marshaling). A single post and a post's replies are not paged -- `GetPostsRequest.page` doesn't apply to
    // them -- so they never have a next page.
    let paged = request.post_id.is_none();
    let mut result = match (
        request.listing_type(),
        request.to_owned().post_id,
        request.to_owned().author_user_id,
    ) {
        (_, Some(post_id), _) => match request.reply_depth {
            None | Some(0) => get_by_post_id(user, &post_id, conn)?,
            Some(reply_depth) => get_replies_to_post_id(user, &post_id, reply_depth, conn)?,
        },
        (PostListingType::TextSearch, _, _) => get_search_posts(&request, &excluded, &user.clone(), conn)?,
        (PostListingType::RecentlyPopularPosts, _, _) => {
            get_recently_popular_posts(&request, &excluded, &user.clone(), conn)?
        }
        (_, _, Some(_author_user_id)) => get_user_posts(request, &excluded, &user.clone(), conn)?,
        (PostListingType::MyGroupsPosts, _, _) => get_my_group_posts(
            user.ok_or(Status::new(Code::Unauthenticated, "must_be_logged_in"))?,
            cutoff,
            &excluded,
            offset,
            conn,
        )?,
        (PostListingType::FollowingPosts, _, _) => get_following_posts(
            user.ok_or(Status::new(Code::Unauthenticated, "must_be_logged_in"))?,
            request.context(),
            cutoff,
            &excluded,
            offset,
            conn,
        )?,
        (PostListingType::GroupPosts, _, _) => get_group_posts(
            request
                .to_owned()
                .group_id
                .ok_or(Status::new(Code::InvalidArgument, "group_id_required"))?
                .to_db_id_or_err("group_id")?,
            &user.clone(),
            vec![Moderation::Unmoderated, Moderation::Approved],
            cutoff,
            &excluded,
            offset,
            conn,
        )?,
        (PostListingType::GroupPostsPendingModeration, _, _) => {
            let binding = Some(
                (*user)
                    .ok_or(Status::new(Code::Unauthenticated, "must_be_logged_in"))?,
            );
            get_group_posts(
                request
                    .to_owned()
                    .group_id
                    .ok_or(Status::new(Code::InvalidArgument, "group_id_required"))?
                    .to_db_id_or_err("group_id")?,
                &binding,
                vec![Moderation::Pending],
                cutoff,
                &excluded,
                offset,
                conn,
            )?
        }
        (_, None, _) => get_public_and_following_posts(&request, &excluded, user, conn),
    };

    let has_next_page = paged && result.len() > PAGE_SIZE as usize;
    if paged {
        result.truncate(PAGE_SIZE as usize);
    }

    let mut posts = convert_posts(&result, conn);
    crate::logic::attach_tags(posts.iter_mut().collect(), user, conn);
    crate::logic::stars::attach_stars(posts.iter_mut().collect(), user, conn);
    Ok(GetPostsResponse { posts, has_next_page: Some(has_next_page) })
}

macro_rules! query_visible_posts {
    ($user: expr) => {{
        query_visible_posts_unlimited!($user).limit(PAGE_SIZE + 1)
    }};
}

macro_rules! query_visible_posts_unlimited {
    ($user: expr) => {{
        posts::table
            .left_join(users::table.on(posts::user_id.eq(users::id.nullable())))
            .left_join(
                follows::table.on(posts::user_id
                    .eq(follows::target_user_id.nullable())
                    .and(follows::user_id.eq($user.as_ref().map(|u| u.id).unwrap_or(0)))),
            )
            .left_join(group_posts::table.on(posts::id.eq(group_posts::post_id)))
            .left_join(
                memberships::table.on(memberships::user_id
                    .eq($user.as_ref().map(|u| u.id).unwrap_or(0))
                    .and(memberships::group_id.eq(group_posts::group_id))),
            )
            .filter(
                posts::visibility
                    .eq_any(public_string_visibilities($user))
                    .or(posts::visibility
                        .eq(Visibility::Limited.to_string_visibility())
                        .and(follows::user_id.eq($user.as_ref().map(|u| u.id).unwrap_or(0))))
                    .or(posts::visibility
                        .eq(Visibility::Limited.to_string_visibility())
                        .and(memberships::user_moderation.eq_any(PASSING_MODERATIONS))
                        .and(memberships::group_moderation.eq_any(PASSING_MODERATIONS))
                        .and(memberships::user_id.eq($user.as_ref().map(|u| u.id).unwrap_or(0))))
                    // .or(posts::visibility
                    //     .eq(Visibility::Private.to_string_visibility())
                    //     .and(posts::user_id.eq($user.as_ref().map(|u| u.id).unwrap_or(0))))
                    .or(posts::user_id.eq($user.as_ref().map(|u| u.id).unwrap_or(0))),
            )
            .distinct()
    }};
}

fn get_by_post_id(
    user: &Option<&models::User>,
    post_id: &str,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    let post_db_id = match post_id.to_string().to_db_id() {
        Ok(db_id) => db_id,
        Err(_) => return Err(Status::new(Code::InvalidArgument, "post_id_invalid")),
    };
    let result: Vec<MarshalablePost> = query_visible_posts!(user)
        .filter(posts::id.eq(post_db_id))
        .select((models::POST_COLUMNS, models::AUTHOR_COLUMNS.nullable()))
        .load::<(models::Post, Option<models::Author>)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .iter()
        .map(|(post, author)| MarshalablePost(post.clone(), author.clone(), None, None, vec![]))
        .collect();

    if result.is_empty() {
        return Err(Status::new(Code::NotFound, "post_not_found"));
    }

    Ok(result)
}

/// Those of `post_ids` the user can see, by the same rule as `GetPosts` with a `post_id`.
pub fn visible_post_ids(
    user: &Option<&models::User>,
    post_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<i64>, Status> {
    if post_ids.is_empty() {
        return Ok(vec![]);
    }
    query_visible_posts_unlimited!(user)
        .filter(posts::id.eq_any(post_ids))
        .select(posts::id)
        .load::<i64>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))
}

/// Those of `post_ids` the user can see, complete (tags, stars), in no particular order.
pub fn get_visible_posts(
    user: &Option<&models::User>,
    post_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> Result<Vec<Post>, Status> {
    if post_ids.is_empty() {
        return Ok(vec![]);
    }
    let result: Vec<MarshalablePost> = query_visible_posts_unlimited!(user)
        .filter(posts::id.eq_any(post_ids))
        .select((models::POST_COLUMNS, models::AUTHOR_COLUMNS.nullable()))
        .load::<(models::Post, Option<models::Author>)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .into_iter()
        .map(|(post, author)| MarshalablePost(post, author, None, None, vec![]))
        .collect();
    let mut posts = convert_posts(&result, conn);
    crate::logic::attach_tags(posts.iter_mut().collect(), user, conn);
    crate::logic::stars::attach_stars(posts.iter_mut().collect(), user, conn);
    Ok(posts)
}

// `request.context()` defaults to `Post` (see `GetPostsRequest.context`'s proto doc comment).
// The `parent_post_id IS NULL` filter only makes sense for that default POST case - it's what
// keeps this a feed of top-level posts; a real REPLY always has a parent, so requesting REPLY
// context here (e.g. "browse all accessible replies") would otherwise always come back empty.
fn get_public_and_following_posts(
    request: &GetPostsRequest,
    excluded: &AuthorScope,
    user: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Vec<MarshalablePost> {
    let context = request.context();

    // `sort_published_at` has to be selected explicitly (not just referenced in `.order(...)`) -
    // `query_visible_posts!`'s joins can produce more than one row per post (e.g. one cross-posted
    // to several groups), so it applies `SELECT DISTINCT`, and Postgres requires every ORDER BY
    // expression under DISTINCT to appear in the select list.
    let mut query = query_visible_posts!(user)
        .select((
            models::POST_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            posts::sort_published_at,
        ))
        .filter(posts::context.eq(context.as_str_name()))
        .filter(posts::user_id.is_not_null())
        .filter(exclude_authors!(excluded))
        .order((posts::sort_published_at.desc(), posts::id.desc()))
        .limit(PAGE_SIZE + 1)
        .offset(page_offset(request))
        .into_boxed();

    if context == PostContext::Post {
        query = query.filter(posts::parent_post_id.is_null());
    }

    if let Some(cutoff) = published_or_created_before(request) {
        query = query.filter(posts::sort_published_at.lt(cutoff));
    }

    query
        .load::<(models::Post, Option<models::Author>, std::time::SystemTime)>(conn)
        .unwrap()
        .iter()
        .map(|(post, author, _)| MarshalablePost(post.clone(), author.clone(), None, None, vec![]))
        .collect()
}

// How far back `RECENTLY_POPULAR_POSTS` looks -- see that listing type's proto doc comment. Wide enough
// that a small server's handful of posts still fills a page, narrow enough that the candidate set
// (everything published in the window, scored in the database) stays cheap: it's a range scan over
// `idx_posts_recently_popular` (see `2026-10-20-000000_add_recently_popular_posts_index`).
const RECENTLY_POPULAR_WINDOW: Duration = Duration::from_secs(14 * 24 * 60 * 60);

// `RECENTLY_POPULAR_POSTS`' score, as a SQL expression -- see that listing type's proto doc comment
// for the formula: `(stars + 2 * responses + 1) / (age_hours + 2) ^ 1.5`, where age is measured from
// `reference_epoch_secs` (a literal -- `None` means "now"), clamped at 0 so a post scheduled into the
// future doesn't score above its own engagement.
//
// It's built as a literal (no bind parameters) on purpose: `query_visible_posts!`'s joins make the
// query `SELECT DISTINCT`, and Postgres then requires every `ORDER BY` expression to also appear in the
// select list -- which it only recognizes for structurally identical expressions, and two bind
// placeholders never are (see `get_search_posts`' own comment on `ts_rank_cd`). The only interpolated
// value is a number we formatted ourselves, so there's nothing to inject.
//
// `stars` are the server's accounts' and -- unless `PostSettings.unauthenticated_star_counts_enabled` is off -- everyone else's.
fn popularity_score_sql(reference_epoch_secs: Option<f64>, count_unauthenticated: bool) -> String {
    let unauthenticated = if count_unauthenticated { "posts.unauthenticated_star_count + " } else { "" };
    let reference = match reference_epoch_secs {
        Some(secs) => format!("{secs:.3}"),
        None => "extract(epoch from now())::float8".to_string(),
    };
    format!(
        "(({unauthenticated}posts.authenticated_star_count + 2 * posts.response_count + 1)::float8 \
         / power(greatest(({reference} - extract(epoch from posts.sort_published_at)::float8) / 3600.0, 0.0) + 2.0, 1.5))"
    )
}

// `RECENTLY_POPULAR_POSTS`: the same visibility/context/author scoping as
// `get_public_and_following_posts`/`get_user_posts` (whichever applies -- `author_user_id` narrows it
// to one user's posts), restricted to the last `RECENTLY_POPULAR_WINDOW` (before
// `published_or_created_before`, if given -- which then also becomes the "now" the score's age is
// measured from, so the list reads as "what was popular as of that time"), ordered by
// `popularity_score_sql` and then recency.
fn get_recently_popular_posts(
    request: &GetPostsRequest,
    excluded: &AuthorScope,
    user: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    let context = request.context();
    let author_user_id = request
        .author_user_id
        .as_ref()
        .map(|author_user_id| author_user_id.to_db_id_or_err("author_user_id"))
        .transpose()?;
    let cutoff = published_or_created_before(request);
    let reference_time = cutoff.unwrap_or_else(SystemTime::now);
    let reference_epoch_secs = cutoff.map(|cutoff| {
        cutoff
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0)
    });
    let score = popularity_score_sql(reference_epoch_secs, crate::logic::stars::unauthenticated_star_counts_enabled(conn));

    // `posts::sort_published_at` is selected (though unused below) for the same `SELECT DISTINCT` /
    // `ORDER BY` reason `get_public_and_following_posts` documents.
    let mut query = query_visible_posts!(user)
        .select((
            models::POST_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            sql::<Double>(&score),
            posts::sort_published_at,
        ))
        .filter(posts::context.eq(context.as_str_name()))
        .filter(posts::user_id.is_not_null())
        .filter(posts::sort_published_at.ge(reference_time - RECENTLY_POPULAR_WINDOW))
        .filter(exclude_authors!(excluded))
        .order((
            sql::<Double>(&score).desc(),
            posts::sort_published_at.desc(),
            posts::id.desc(),
        ))
        .limit(PAGE_SIZE + 1)
        .offset(page_offset(request))
        .into_boxed();

    if context == PostContext::Post {
        query = query.filter(posts::parent_post_id.is_null());
    }
    if let Some(author_user_id) = author_user_id {
        query = query.filter(posts::user_id.eq(author_user_id));
    }
    if cutoff.is_some() {
        query = query.filter(posts::sort_published_at.lt(reference_time));
    }

    let result: Vec<MarshalablePost> = query
        .load::<(models::Post, Option<models::Author>, f64, SystemTime)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .iter()
        .map(|(post, author, _, _)| {
            MarshalablePost(post.clone(), author.clone(), None, None, vec![])
        })
        .collect();

    Ok(result)
}

// Full-text search across accessible posts' author username/real name, title, link, and content.
// Filters on (posts::context, posts::search_text) and, when scoped to an author, also
// posts::user_id - matching the composite GIN indexes added alongside the search_text column, so
// each of those filter combinations is served by a single index scan.
fn get_search_posts(
    request: &GetPostsRequest,
    excluded: &AuthorScope,
    user: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    let search_text = request
        .search_text
        .as_deref()
        .map(str::trim)
        .filter(|search_text| !search_text.is_empty())
        .ok_or(Status::new(Code::InvalidArgument, "search_text_required"))?;
    let prefix_query_text = prefix_tsquery_text(search_text);
    if prefix_query_text.is_empty() {
        return Err(Status::new(Code::InvalidArgument, "search_text_required"));
    }
    let author_user_id = request
        .author_user_id
        .as_ref()
        .map(|author_user_id| author_user_id.to_db_id_or_err("author_user_id"))
        .transpose()?;

    // Prefix (not just whole/stemmed lexeme) matching - see `prefix_tsquery_text`'s doc comment.
    // "simple" (not "english") to match posts_build_search_text's indexing config - see
    // 2026-07-23-012047_add_search_text_no_stopwords - otherwise a query for a stopword like
    // "about" would get stripped from the query side even though it's indexed on the document side.
    let search_query =
        to_tsquery_with_search_config(TsConfigurationByName("simple"), prefix_query_text.clone());
    // A second, independent tsquery expression for the rank calculation below - `search_query`
    // above is consumed by `.matches(...)`, and the generated tsquery expression type isn't Clone.
    let rank_query =
        to_tsquery_with_search_config(TsConfigurationByName("simple"), prefix_query_text);

    // `query_visible_posts!`'s joins can produce more than one row per matching post, so it
    // applies `SELECT DISTINCT` - which Postgres requires every ORDER BY expression to appear in
    // the select list for. That's fine for a plain column (see the other GetPosts branches), but
    // `ts_rank_cd(...)` takes a bind parameter, and reusing the "same" Rust expression in both
    // `.select(...)` and `.order(...)` still emits two independent bind placeholders - which
    // Postgres treats as structurally different expressions and rejects just the same. So this
    // resolves the post ids DISTINCT-ly first (a plain `posts::id` has no such problem), then
    // ranks and orders the (already-unique) matches in a second, DISTINCT-free query.
    //
    // That unordered candidate set is capped at `SEARCH_CANDIDATE_LIMIT` rather than `PAGE_SIZE`, so a
    // later `page` still has matches to rank (it would otherwise be a fixed, arbitrary 200).
    let mut matching_post_ids = query_visible_posts_unlimited!(user)
        .limit(SEARCH_CANDIDATE_LIMIT)
        .filter(posts::context.eq(request.context().as_str_name()))
        .filter(posts::search_text.matches(search_query))
        .filter(exclude_authors!(excluded))
        .select(posts::id)
        .into_boxed();

    if let Some(author_user_id) = author_user_id {
        matching_post_ids = matching_post_ids.filter(posts::user_id.eq(author_user_id));
    }

    if let Some(cutoff) = published_or_created_before(request) {
        matching_post_ids = matching_post_ids.filter(posts::sort_published_at.lt(cutoff));
    }

    // Full-text matches, best first. Ordered by match quality first (best guess at what the user is
    // looking for), falling back to recency - `COALESCE(published_at, created_at)` - to keep
    // ordering stable across the (common, with prefix matching) rank ties rather than falling
    // through to unspecified/DB-natural order.
    let mut ranked_ids: Vec<i64> = embeddings::search_timing::timed(embeddings::search_timing::Stage::FullText, || {
        posts::table
            .filter(posts::id.eq_any(matching_post_ids))
            .order(ts_rank_cd(posts::search_text, rank_query).desc())
            .then_order_by(posts::sort_published_at.desc())
            .then_order_by(posts::id.desc())
            .select(posts::id)
            .limit(SEARCH_CANDIDATE_LIMIT)
            .load(conn)
    })
    .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?;

    // Semantic reranking (see `logic::embeddings`): also consider posts that are semantically close to the
    // query even though they share no words with it, and fuse the two rankings. Only ever ids the
    // visibility-filtered queries return.
    if embeddings::semantic_search_ready(conn) {
        // First the vector search service, if it's configured and up: it holds every vector, so take the nearest ids
        // anywhere, then keep only the ones this viewer may see (the very same visibility-checked query,
        // restricted to those ids). If it's absent, down or still building this is `None` and the Postgres scan
        // below answers instead -- the service is optional.
        let global = if embeddings::semantic_global_available() {
            match embeddings::semantic_ranking_global(conn, embeddings::EmbeddingKind::Post, search_text) {
                Some(mut nearest) if !nearest.is_empty() => {
                    let nearest_ids: Vec<i64> = nearest.iter().map(|(id, _)| *id).collect();
                    let mut visible = query_visible_posts_unlimited!(user)
                        .filter(posts::context.eq(request.context().as_str_name()))
                        .filter(exclude_authors!(excluded))
                        .filter(posts::id.eq_any(&nearest_ids))
                        .select(posts::id)
                        .into_boxed();
                    if let Some(author_user_id) = author_user_id {
                        visible = visible.filter(posts::user_id.eq(author_user_id));
                    }
                    if let Some(cutoff) = published_or_created_before(request) {
                        visible = visible.filter(posts::sort_published_at.lt(cutoff));
                    }
                    let visible: std::collections::HashSet<i64> = embeddings::search_timing::timed(embeddings::search_timing::Stage::Visibility, || visible.load::<i64>(conn))
                        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
                        .into_iter()
                        .collect();
                    nearest.retain(|(id, _)| visible.contains(id));
                    Some(nearest)
                }
                other => other,
            }
        } else {
            None
        };
        let semantic = if global.is_some() {
            global
        } else {
            // Scan the newest visible posts (plus the full-text matches) out of Postgres.
            let mut recent = query_visible_posts_unlimited!(user)
                .filter(posts::context.eq(request.context().as_str_name()))
                .filter(exclude_authors!(excluded))
                .order(posts::sort_published_at.desc())
                .select((posts::id, posts::sort_published_at))
                .limit(embeddings::SEMANTIC_SCAN_LIMIT)
                .into_boxed();
            if let Some(author_user_id) = author_user_id {
                recent = recent.filter(posts::user_id.eq(author_user_id));
            }
            if let Some(cutoff) = published_or_created_before(request) {
                recent = recent.filter(posts::sort_published_at.lt(cutoff));
            }
            let mut scope: Vec<i64> = embeddings::search_timing::timed(embeddings::search_timing::Stage::Candidates, || recent.load::<(i64, std::time::SystemTime)>(conn))
                .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
                .into_iter()
                .map(|(id, _)| id)
                .collect();
            scope.extend(ranked_ids.iter().copied());
            scope.sort_unstable();
            scope.dedup();
            embeddings::semantic_ranking(conn, embeddings::EmbeddingKind::Post, search_text, &scope)
        };
        if let Some(semantic) = semantic {
            ranked_ids = embeddings::fuse_rankings(&ranked_ids, &semantic);
        }
    }

    let page_ids: Vec<i64> = ranked_ids
        .into_iter()
        .skip(page_offset(request) as usize)
        .take(PAGE_SIZE as usize + 1)
        .collect();
    let mut rows: HashMap<i64, (models::Post, Option<models::Author>)> = embeddings::search_timing::timed(embeddings::search_timing::Stage::PageLoad, || {
        posts::table
            .left_join(users::table.on(posts::user_id.eq(users::id.nullable())))
            .filter(posts::id.eq_any(&page_ids))
            .select((models::POST_COLUMNS, models::AUTHOR_COLUMNS.nullable()))
            .load::<(models::Post, Option<models::Author>)>(conn)
    })
    .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .into_iter()
        .map(|row| (row.0.id, row))
        .collect();
    let result: Vec<MarshalablePost> = page_ids
        .iter()
        .filter_map(|id| rows.remove(id))
        .map(|(post, author)| MarshalablePost(post, author, None, None, vec![]))
        .collect();

    Ok(result)
}

fn get_my_group_posts(
    user: &models::User,
    cutoff: Option<std::time::SystemTime>,
    excluded: &AuthorScope,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    // let is_admin = user
    //     .permissions
    //     .to_proto_permissions()
    //     .contains(&Permission::Admin);

    let mut query = query_visible_posts!(&Some(user))
        .filter(posts::context.eq(PostContext::Post.as_str_name()))
        .filter(memberships::user_id.eq(user.id))
        .filter(group_posts::group_moderation.eq_any(PASSING_MODERATIONS))
        .filter(exclude_authors!(excluded))
        .order((posts::sort_published_at.desc(), posts::id.desc()))
        .select((
            models::POST_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            posts::sort_published_at,
        ))
        .offset(offset)
        .into_boxed();

    if let Some(cutoff) = cutoff {
        query = query.filter(posts::sort_published_at.lt(cutoff));
    }

    let result: Vec<MarshalablePost> = query
        .load::<(models::Post, Option<models::Author>, std::time::SystemTime)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .iter()
        .map(|(post, author, _)| MarshalablePost(post.clone(), author.clone(), None, None, vec![]))
        .collect();

    Ok(result)
}

fn get_group_posts(
    group_id: i64,
    user: &Option<&models::User>,
    moderations: Vec<Moderation>,
    cutoff: Option<std::time::SystemTime>,
    excluded: &AuthorScope,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    let group = get_group(group_id, conn);
    match group {
        Ok(group) => {
            let membership = user
                .map(|u| get_membership(group_id, u.id, conn).ok())
                .flatten();
            validate_group_permission(&group, &membership.as_ref(), user, Permission::ViewPosts)?;
            let group_post_users = alias!(users as group_post_users);
            let mut query = query_visible_posts!(user)
                .left_join(
                    group_post_users.on(group_posts::user_id.eq(group_post_users.field(users::id))),
                )
                .filter(posts::context.eq(PostContext::Post.as_str_name()))
                .filter(group_posts::group_id.eq(group_id))
                .filter(group_posts::group_moderation.eq_any(moderations.to_string_moderations()))
                .filter(exclude_authors!(excluded))
                .order((posts::sort_published_at.desc(), posts::id.desc()))
                .select((
                    models::POST_COLUMNS,
                    models::AUTHOR_COLUMNS.nullable(),
                    group_posts::all_columns.nullable(),
                    group_post_users.fields(models::AUTHOR_COLUMNS.nullable()),
                    posts::sort_published_at,
                ))
                .offset(offset)
                .into_boxed();

            if let Some(cutoff) = cutoff {
                query = query.filter(posts::sort_published_at.lt(cutoff));
            }

            let result: Vec<MarshalablePost> = query
                .load::<(
                    models::Post,
                    Option<models::Author>,
                    Option<models::GroupPost>,
                    Option<models::Author>,
                    std::time::SystemTime,
                )>(conn)
                .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
                .iter()
                .map(|(post, author, group_post, group_post_author, _)| {
                    MarshalablePost(
                        post.clone(),
                        author.clone(),
                        group_post.clone(),
                        group_post_author.clone(),
                        vec![],
                    )
                })
                .collect();

            Ok(result)
        }
        Err(_) => Err(Status::new(Code::NotFound, "group_not_found")),
    }
}

fn get_user_posts(
    request: GetPostsRequest,
    excluded: &AuthorScope,
    // user_id: i64,
    current_user: &Option<&models::User>,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    let user_id = request
        .author_user_id
        .as_ref()
        .unwrap()
        .to_string()
        .to_db_id_or_err("user_id")?;

    let mut query = query_visible_posts!(current_user)
        .filter(posts::context.eq(request.context().as_str_name()))
        .filter(posts::user_id.eq(user_id))
        .filter(exclude_authors!(excluded))
        .select((
            models::POST_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            posts::sort_published_at,
        ))
        .order((posts::sort_published_at.desc(), posts::id.desc()))
        .offset(page_offset(&request))
        .into_boxed();

    if let Some(cutoff) = published_or_created_before(&request) {
        query = query.filter(posts::sort_published_at.lt(cutoff));
    }

    let result: Vec<MarshalablePost> = query
        .load::<(models::Post, Option<models::Author>, std::time::SystemTime)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .iter()
        .map(|(post, author, _)| MarshalablePost(post.clone(), author.clone(), None, None, vec![]))
        .collect();

    Ok(result)
}

fn get_following_posts(
    user: &models::User,
    context: PostContext,
    cutoff: Option<std::time::SystemTime>,
    excluded: &AuthorScope,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    // Scoped to what `idx_posts_following_feed` covers (top-level `POST`s by a real author, ordered
    // by `sort_published_at`): `query_visible_posts!`'s `follows` join is already keyed on
    // `follows(user_id, target_user_id)` (`idx_follows`), so this reads each followed author's newest
    // posts straight off that index. Only *approved* follows count -- a pending follow request to a
    // user who approves followers hasn't earned their posts yet.
    let mut query = query_visible_posts!(&Some(user))
        .filter(posts::context.eq(context.as_str_name()))
        .filter(follows::user_id.eq(user.id))
        .filter(follows::target_user_moderation.eq_any(PASSING_MODERATIONS))
        .filter(exclude_authors!(excluded))
        .select((
            models::POST_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            posts::sort_published_at,
        ))
        .order((posts::sort_published_at.desc(), posts::id.desc()))
        .offset(offset)
        .into_boxed();

    // Like `get_public_and_following_posts`: the default `POST` context is a feed of top-level posts
    // (what `idx_posts_following_feed` covers); a `REPLY` is always a child, so filtering it would
    // return nothing.
    if context == PostContext::Post {
        query = query.filter(posts::parent_post_id.is_null());
    }

    if let Some(cutoff) = cutoff {
        query = query.filter(posts::sort_published_at.lt(cutoff));
    }

    let result: Vec<MarshalablePost> = query
        .load::<(models::Post, Option<models::Author>, std::time::SystemTime)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?
        .iter()
        .map(|(post, author, _)| MarshalablePost(post.clone(), author.clone(), None, None, vec![]))
        .collect();

    Ok(result)
}

fn get_replies_to_post_id(
    user: &Option<&models::User>,
    post_id: &str,
    reply_depth: u32,
    conn: &mut PgPooledConnection,
) -> Result<Vec<MarshalablePost>, Status> {
    let post_db_id = match post_id.to_string().to_db_id() {
        Ok(db_id) => db_id,
        Err(_) => {
            return Err(Status::new(
                Code::InvalidArgument,
                "replies_to_post_id_invalid",
            ))
        }
    };
    let mut replies_by_parent = get_replies_to_post_ids(user, &[post_db_id], reply_depth, conn)?;
    Ok(replies_by_parent.remove(&post_db_id).unwrap_or_default())
}

// Fetches replies to a batch of parent post ids, `reply_depth` levels deep, keyed
// by parent post id. Each depth level is a single query covering every post at
// that level (via `eq_any`), so getting replies `reply_depth` levels deep for any
// number of posts takes exactly `reply_depth` queries, not one query per post.
fn get_replies_to_post_ids(
    user: &Option<&models::User>,
    post_ids: &[i64],
    reply_depth: u32,
    conn: &mut PgPooledConnection,
) -> Result<HashMap<i64, Vec<MarshalablePost>>, Status> {
    if reply_depth == 0 || post_ids.is_empty() {
        return Ok(HashMap::new());
    }

    let level = query_visible_posts!(user)
        .filter(posts::parent_post_id.eq_any(post_ids))
        .filter(posts::user_id.is_not_null().or(posts::response_count.gt(0)))
        .select((
            models::POST_COLUMNS,
            models::AUTHOR_COLUMNS.nullable(),
            posts::sort_published_at,
        ))
        .order(posts::sort_published_at.desc())
        .limit(PAGE_SIZE)
        .load::<(models::Post, Option<models::Author>, std::time::SystemTime)>(conn)
        .map_err(|_| Status::new(Code::Internal, "error_loading_posts"))?;

    let child_ids: Vec<i64> = level.iter().map(|(post, ..)| post.id).collect();
    let mut grandchildren = get_replies_to_post_ids(user, &child_ids, reply_depth - 1, conn)?;

    let mut replies_by_parent: HashMap<i64, Vec<MarshalablePost>> = HashMap::new();
    for (post, author, _) in level {
        let replies = grandchildren.remove(&post.id).unwrap_or_default();
        replies_by_parent
            .entry(post.parent_post_id.unwrap_or(0))
            .or_default()
            .push(MarshalablePost(post, author, None, None, replies));
    }

    Ok(replies_by_parent)
}
