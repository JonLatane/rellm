use std::time::SystemTime;

use diesel::sql_types::{BigInt, Nullable, Timestamp, VarChar};
use diesel::*;

use crate::db_connection::PgPooledConnection;
use crate::schema::{
    posts, user_saved_federated_posts, user_saved_posts, user_starred_federated_posts, user_starred_posts, users,
};

/// The two things a user can do to a post that only say something about the user: star it (public, counted) or save it (private).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PostMark {
    Star,
    Save,
}

/// One of a user's marks: a post of this server (`post_id`) or a federated one (`federated_post_id`), never both.
#[derive(Debug, QueryableByName, Clone)]
pub struct MarkRow {
    #[diesel(sql_type = Nullable<BigInt>)]
    pub post_id: Option<i64>,
    #[diesel(sql_type = Nullable<VarChar>)]
    pub federated_post_id: Option<String>,
    #[diesel(sql_type = Timestamp)]
    pub created_at: SystemTime,
}

/// Puts `mark` on this server's post for the user, or (`on` false) takes it off. Repeating either changes nothing; a mark keeps
/// the time it was first made.
pub fn set_post_mark(mark: PostMark, on: bool, user_id: i64, post_id: i64, conn: &mut PgPooledConnection) -> QueryResult<()> {
    macro_rules! set {
        ($table:ident) => {
            if on {
                insert_into($table::table)
                    .values(($table::user_id.eq(user_id), $table::post_id.eq(post_id)))
                    .on_conflict_do_nothing()
                    .execute(conn)
            } else {
                delete($table::table.find((user_id, post_id))).execute(conn)
            }
        };
    }
    match mark {
        PostMark::Star => set!(user_starred_posts),
        PostMark::Save => set!(user_saved_posts),
    }
    .map(|_| ())
}

/// `set_post_mark` for a post that lives elsewhere. `federated_post_id` must be `FederatedPostId`'s canonical spelling.
pub fn set_federated_post_mark(
    mark: PostMark,
    on: bool,
    user_id: i64,
    federated_post_id: &str,
    conn: &mut PgPooledConnection,
) -> QueryResult<()> {
    macro_rules! set {
        ($table:ident) => {
            if on {
                insert_into($table::table)
                    .values(($table::user_id.eq(user_id), $table::federated_post_id.eq(federated_post_id)))
                    .on_conflict_do_nothing()
                    .execute(conn)
            } else {
                delete($table::table.find((user_id, federated_post_id))).execute(conn)
            }
        };
    }
    match mark {
        PostMark::Star => set!(user_starred_federated_posts),
        PostMark::Save => set!(user_saved_federated_posts),
    }
    .map(|_| ())
}

/// When the user put `mark` on each of `post_ids`; posts without it are left out.
pub fn get_post_marks(
    mark: PostMark,
    user_id: i64,
    post_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(i64, SystemTime)>> {
    macro_rules! load {
        ($table:ident) => {
            $table::table
                .filter($table::user_id.eq(user_id))
                .filter($table::post_id.eq_any(post_ids))
                .select(($table::post_id, $table::created_at))
                .load(conn)
        };
    }
    match mark {
        PostMark::Star => load!(user_starred_posts),
        PostMark::Save => load!(user_saved_posts),
    }
}

/// `get_post_marks` for posts that live elsewhere.
pub fn get_federated_post_marks(
    mark: PostMark,
    user_id: i64,
    federated_post_ids: &[String],
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(String, SystemTime)>> {
    macro_rules! load {
        ($table:ident) => {
            $table::table
                .filter($table::user_id.eq(user_id))
                .filter($table::federated_post_id.eq_any(federated_post_ids))
                .select(($table::federated_post_id, $table::created_at))
                .load(conn)
        };
    }
    match mark {
        PostMark::Star => load!(user_starred_federated_posts),
        PostMark::Save => load!(user_saved_federated_posts),
    }
}

/// `(id, authenticated_star_count, unauthenticated_star_count)` of this server's posts.
pub fn get_post_star_counts(post_ids: &[i64], conn: &mut PgPooledConnection) -> QueryResult<Vec<(i64, i64, i64)>> {
    posts::table
        .filter(posts::id.eq_any(post_ids))
        .select((posts::id, posts::authenticated_star_count, posts::unauthenticated_star_count))
        .load(conn)
}

/// How many of this server's accounts starred each federated post; posts nobody starred are left out.
pub fn get_federated_post_star_counts(
    federated_post_ids: &[String],
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(String, i64)>> {
    user_starred_federated_posts::table
        .filter(user_starred_federated_posts::federated_post_id.eq_any(federated_post_ids))
        .group_by(user_starred_federated_posts::federated_post_id)
        .select((user_starred_federated_posts::federated_post_id, dsl::count_star()))
        .load(conn)
}

/// Everything the user put `mark` on, here and elsewhere, newest first.
pub fn get_user_marks(
    mark: PostMark,
    user_id: i64,
    limit: i64,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<MarkRow>> {
    let (local, federated) = match mark {
        PostMark::Star => ("user_starred_posts", "user_starred_federated_posts"),
        PostMark::Save => ("user_saved_posts", "user_saved_federated_posts"),
    };
    // The table names are the literals above; the values are bound. The last two sort keys only make the order total, so pages
    // can't overlap.
    sql_query(format!(
        "SELECT post_id, NULL::VARCHAR AS federated_post_id, created_at FROM {local} WHERE user_id = $1
         UNION ALL
         SELECT NULL::BIGINT AS post_id, federated_post_id, created_at FROM {federated} WHERE user_id = $1
         ORDER BY created_at DESC, post_id DESC, federated_post_id
         LIMIT $2 OFFSET $3"
    ))
    .bind::<BigInt, _>(user_id)
    .bind::<BigInt, _>(limit)
    .bind::<BigInt, _>(offset)
    .load(conn)
}

/// Who starred a post, newest star first: only users of `visibilities`, and `viewer_id` whatever theirs is.
pub fn get_post_starrers(
    post_id: i64,
    visibilities: &[String],
    viewer_id: Option<i64>,
    limit: i64,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(i64, SystemTime)>> {
    user_starred_posts::table
        .inner_join(users::table)
        .filter(user_starred_posts::post_id.eq(post_id))
        .filter(users::visibility.eq_any(visibilities).or(users::id.eq(viewer_id.unwrap_or(0))))
        .order((user_starred_posts::created_at.desc(), user_starred_posts::user_id.desc()))
        .select((user_starred_posts::user_id, user_starred_posts::created_at))
        .limit(limit)
        .offset(offset)
        .load(conn)
}

/// `get_post_starrers` for a post that lives elsewhere.
pub fn get_federated_post_starrers(
    federated_post_id: &str,
    visibilities: &[String],
    viewer_id: Option<i64>,
    limit: i64,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(i64, SystemTime)>> {
    user_starred_federated_posts::table
        .inner_join(users::table)
        .filter(user_starred_federated_posts::federated_post_id.eq(federated_post_id))
        .filter(users::visibility.eq_any(visibilities).or(users::id.eq(viewer_id.unwrap_or(0))))
        .order((user_starred_federated_posts::created_at.desc(), user_starred_federated_posts::user_id.desc()))
        .select((user_starred_federated_posts::user_id, user_starred_federated_posts::created_at))
        .limit(limit)
        .offset(offset)
        .load(conn)
}
