use std::time::SystemTime;

use diesel::sql_types::{BigInt, Nullable, Timestamp, VarChar};
use diesel::*;

use super::PostMark;
use crate::db_connection::PgPooledConnection;
use crate::schema::{
    user_saved_federated_media, user_saved_media, user_starred_federated_media, user_starred_media, users,
};

/// One of a user's marks: a media item of this server (`media_id`) or a federated one (`federated_media_id`), never both. The media
/// counterpart of `MarkRow`; everything in this file mirrors `star_models`.
#[derive(Debug, QueryableByName, Clone)]
pub struct MediaMarkRow {
    #[diesel(sql_type = Nullable<BigInt>)]
    pub media_id: Option<i64>,
    #[diesel(sql_type = Nullable<VarChar>)]
    pub federated_media_id: Option<String>,
    #[diesel(sql_type = Timestamp)]
    pub created_at: SystemTime,
}

/// Puts `mark` on this server's media item for the user, or (`on` false) takes it off. Repeating either changes nothing; a mark keeps
/// the time it was first made.
pub fn set_media_mark(mark: PostMark, on: bool, user_id: i64, media_id: i64, conn: &mut PgPooledConnection) -> QueryResult<()> {
    macro_rules! set {
        ($table:ident) => {
            if on {
                insert_into($table::table)
                    .values(($table::user_id.eq(user_id), $table::media_id.eq(media_id)))
                    .on_conflict_do_nothing()
                    .execute(conn)
            } else {
                delete($table::table.find((user_id, media_id))).execute(conn)
            }
        };
    }
    match mark {
        PostMark::Star => set!(user_starred_media),
        PostMark::Save => set!(user_saved_media),
    }
    .map(|_| ())
}

/// `set_media_mark` for an item that lives elsewhere. `federated_media_id` must be `FederatedMediaId`'s canonical spelling.
pub fn set_federated_media_mark(
    mark: PostMark,
    on: bool,
    user_id: i64,
    federated_media_id: &str,
    conn: &mut PgPooledConnection,
) -> QueryResult<()> {
    macro_rules! set {
        ($table:ident) => {
            if on {
                insert_into($table::table)
                    .values(($table::user_id.eq(user_id), $table::federated_media_id.eq(federated_media_id)))
                    .on_conflict_do_nothing()
                    .execute(conn)
            } else {
                delete($table::table.find((user_id, federated_media_id))).execute(conn)
            }
        };
    }
    match mark {
        PostMark::Star => set!(user_starred_federated_media),
        PostMark::Save => set!(user_saved_federated_media),
    }
    .map(|_| ())
}

/// When the user put `mark` on each of `media_ids`; items without it are left out.
pub fn get_media_marks(
    mark: PostMark,
    user_id: i64,
    media_ids: &[i64],
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(i64, SystemTime)>> {
    macro_rules! load {
        ($table:ident) => {
            $table::table
                .filter($table::user_id.eq(user_id))
                .filter($table::media_id.eq_any(media_ids))
                .select(($table::media_id, $table::created_at))
                .load(conn)
        };
    }
    match mark {
        PostMark::Star => load!(user_starred_media),
        PostMark::Save => load!(user_saved_media),
    }
}

/// `get_media_marks` for items that live elsewhere.
pub fn get_federated_media_marks(
    mark: PostMark,
    user_id: i64,
    federated_media_ids: &[String],
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(String, SystemTime)>> {
    macro_rules! load {
        ($table:ident) => {
            $table::table
                .filter($table::user_id.eq(user_id))
                .filter($table::federated_media_id.eq_any(federated_media_ids))
                .select(($table::federated_media_id, $table::created_at))
                .load(conn)
        };
    }
    match mark {
        PostMark::Star => load!(user_starred_federated_media),
        PostMark::Save => load!(user_saved_federated_media),
    }
}

/// How many of this server's accounts starred each of its media items; items nobody starred are left out.
pub fn get_media_star_counts(media_ids: &[i64], conn: &mut PgPooledConnection) -> QueryResult<Vec<(i64, i64)>> {
    user_starred_media::table
        .filter(user_starred_media::media_id.eq_any(media_ids))
        .group_by(user_starred_media::media_id)
        .select((user_starred_media::media_id, dsl::count_star()))
        .load(conn)
}

/// How many of this server's accounts starred each federated item; items nobody starred are left out.
pub fn get_federated_media_star_counts(
    federated_media_ids: &[String],
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(String, i64)>> {
    user_starred_federated_media::table
        .filter(user_starred_federated_media::federated_media_id.eq_any(federated_media_ids))
        .group_by(user_starred_federated_media::federated_media_id)
        .select((user_starred_federated_media::federated_media_id, dsl::count_star()))
        .load(conn)
}

/// Everything the user put `mark` on, here and elsewhere, newest first.
pub fn get_user_media_marks(
    mark: PostMark,
    user_id: i64,
    limit: i64,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<MediaMarkRow>> {
    let (local, federated) = match mark {
        PostMark::Star => ("user_starred_media", "user_starred_federated_media"),
        PostMark::Save => ("user_saved_media", "user_saved_federated_media"),
    };
    // The table names are the literals above; the values are bound. The last two sort keys only make the order total, so pages
    // can't overlap.
    sql_query(format!(
        "SELECT media_id, NULL::VARCHAR AS federated_media_id, created_at FROM {local} WHERE user_id = $1
         UNION ALL
         SELECT NULL::BIGINT AS media_id, federated_media_id, created_at FROM {federated} WHERE user_id = $1
         ORDER BY created_at DESC, media_id DESC, federated_media_id
         LIMIT $2 OFFSET $3"
    ))
    .bind::<BigInt, _>(user_id)
    .bind::<BigInt, _>(limit)
    .bind::<BigInt, _>(offset)
    .load(conn)
}

/// Who starred a media item, newest star first: only users of `visibilities`, and `viewer_id` whatever theirs is.
pub fn get_media_starrers(
    media_id: i64,
    visibilities: &[String],
    viewer_id: Option<i64>,
    limit: i64,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(i64, SystemTime)>> {
    user_starred_media::table
        .inner_join(users::table)
        .filter(user_starred_media::media_id.eq(media_id))
        .filter(users::visibility.eq_any(visibilities).or(users::id.eq(viewer_id.unwrap_or(0))))
        .order((user_starred_media::created_at.desc(), user_starred_media::user_id.desc()))
        .select((user_starred_media::user_id, user_starred_media::created_at))
        .limit(limit)
        .offset(offset)
        .load(conn)
}

/// `get_media_starrers` for an item that lives elsewhere.
pub fn get_federated_media_starrers(
    federated_media_id: &str,
    visibilities: &[String],
    viewer_id: Option<i64>,
    limit: i64,
    offset: i64,
    conn: &mut PgPooledConnection,
) -> QueryResult<Vec<(i64, SystemTime)>> {
    user_starred_federated_media::table
        .inner_join(users::table)
        .filter(user_starred_federated_media::federated_media_id.eq(federated_media_id))
        .filter(users::visibility.eq_any(visibilities).or(users::id.eq(viewer_id.unwrap_or(0))))
        .order((user_starred_federated_media::created_at.desc(), user_starred_federated_media::user_id.desc()))
        .select((user_starred_federated_media::user_id, user_starred_federated_media::created_at))
        .limit(limit)
        .offset(offset)
        .load(conn)
}
